#import "ZXVideoEncoder.h"
#import "ZXVideoProfileCheck.h"
#import <CoreImage/CoreImage.h>
#import <CoreMedia/CoreMedia.h>
#import <ImageIO/ImageIO.h>
#import <Metal/Metal.h>
#import <VideoToolbox/VideoToolbox.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static const int32_t kZXMaxInFlightEncodedFrames = 2;
static const NSUInteger kZXDiagMaxSamples = 512;
static const double kZXDiagReportIntervalSec = 5.0;

static uint64_t zxEncoderNowNs(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

static int zxCompareUInt32(const void *a, const void *b)
{
    uint32_t va = *(const uint32_t *)a;
    uint32_t vb = *(const uint32_t *)b;
    return (va > vb) - (va < vb);
}

static double zxPercentileMs(const uint32_t *sortedUs, NSUInteger count, double p)
{
    if (count == 0) return 0.0;
    double idx = p * (double)(count - 1);
    NSUInteger i = (NSUInteger)(idx + 0.5);
    if (i >= count) i = count - 1;
    return (double)sortedUs[i] / 1000.0;
}

static CFStringRef zxVTProfileLevelForConfig(ZXVideoH264Profile profile)
{
    switch (profile) {
        case ZXVideoH264ProfileBaseline:
            return kVTProfileLevel_H264_Baseline_AutoLevel;
        case ZXVideoH264ProfileConstrainedBaseline:
            return kVTProfileLevel_H264_ConstrainedBaseline_AutoLevel;
        case ZXVideoH264ProfileMain:
            return kVTProfileLevel_H264_Main_AutoLevel;
        case ZXVideoH264ProfileHigh:
            return kVTProfileLevel_H264_High_AutoLevel;
        case ZXVideoH264ProfileConstrainedHigh:
            return kVTProfileLevel_H264_ConstrainedHigh_AutoLevel;
        case ZXVideoH264ProfileAuto:
        default:
            return NULL;
    }
}

static NSString *zxFormatCFValue(CFTypeRef value)
{
    if (!value) return @"<nil>";
    CFTypeID typeID = CFGetTypeID(value);
    if (typeID == CFBooleanGetTypeID()) {
        return CFBooleanGetValue((CFBooleanRef)value) ? @"true" : @"false";
    }
    if (typeID == CFStringGetTypeID()) {
        return (__bridge NSString *)value;
    }
    if (typeID == CFNumberGetTypeID()) {
        return [(__bridge NSNumber *)value stringValue];
    }
    if (typeID == CFArrayGetTypeID()) {
        NSArray *arr = (__bridge NSArray *)value;
        NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithCapacity:arr.count];
        for (id item in arr) {
            [parts addObject:zxFormatCFValue((__bridge CFTypeRef)item)];
        }
        return [NSString stringWithFormat:@"[%@]", [parts componentsJoinedByString:@","]];
    }
    return [NSString stringWithFormat:@"%@", (__bridge id)value];
}

static OSStatus zxSetVTProperty(VTSessionRef session,
                                CFStringRef key,
                                CFTypeRef value,
                                const char *label,
                                NSMutableArray<NSString *> *logParts)
{
    OSStatus st = VTSessionSetProperty(session, key, value);
    if (logParts) {
        if (st == noErr) {
            [logParts addObject:[NSString stringWithFormat:@"%s=ok", label]];
        } else {
            [logParts addObject:[NSString stringWithFormat:@"%s=err(%d)", label, (int)st]];
        }
    }
    return st;
}

static NSString *zxCopyVTPropertyString(VTSessionRef session, CFStringRef key)
{
    CFTypeRef val = NULL;
    OSStatus st = VTSessionCopyProperty(session, key, kCFAllocatorDefault, &val);
    if (st != noErr) {
        return [NSString stringWithFormat:@"<err:%d>", (int)st];
    }
    if (!val) {
        return @"<nil>";
    }
    NSString *formatted = zxFormatCFValue(val);
    CFRelease(val);
    return formatted;
}

@implementation ZXEncodedVideoFrame

- (instancetype)initWithPayload:(NSData *)payload
                          codec:(ZXVideoCodec)codec
                          width:(uint16_t)width
                         height:(uint16_t)height
                    orientation:(uint8_t)orientation
                     rotationCW:(uint8_t)rotationCW
                          flags:(uint8_t)flags
                          ptsUs:(uint64_t)ptsUs
                       sequence:(uint32_t)sequence
{
    self = [super init];
    if (self) {
        _payload = payload;
        _codec = codec;
        _width = width;
        _height = height;
        _orientation = orientation;
        _rotationCW = rotationCW;
        _flags = flags;
        _ptsUs = ptsUs;
        _sequence = sequence;
    }
    return self;
}

@end

@interface ZXVideoFrameContext : NSObject
@property (nonatomic, assign) uint16_t width;
@property (nonatomic, assign) uint16_t height;
@property (nonatomic, assign) uint8_t orientation;
@property (nonatomic, assign) uint8_t rotationCW;
@property (nonatomic, assign) uint64_t ptsUs;
@property (nonatomic, assign) uint64_t encodeSubmitNs;
@property (nonatomic, assign) uint64_t encoderGeneration;
@property (nonatomic, assign) BOOL geometryChanged;
@end

@implementation ZXVideoFrameContext
@end

@implementation ZXVideoEncoder {
    ZXVideoStreamConfig _config;
    ZXVideoEncodedFrameHandler _frameHandler;
    dispatch_queue_t _encodeQueue;

    VTCompressionSessionRef _compressionSession;
    int _encodedWidth;
    int _encodedHeight;
    int _lastEmittedWidth;
    int _lastEmittedHeight;
    uint8_t _lastEmittedOrientation;
    uint8_t _lastEmittedRotationCW;
    BOOL _hasEmittedFrame;
    uint64_t _encoderGeneration;
    uint64_t _loggedSPSGeneration;
    uint32_t _sequence;
    volatile int32_t _inFlightFrames;
    volatile int32_t _forceKeyFrameRequested;
    BOOL _invalidated;

    // Aggregated diagnostic metrics (updated on _encodeQueue, drops via atomics)
    uint64_t _diagWindowStartNs;
    uint32_t _diagFrames;
    uint32_t _diagIDRs;
    uint64_t _diagBytes;
    uint32_t _scaleSamplesUs[kZXDiagMaxSamples];
    NSUInteger _scaleSampleCount;
    uint32_t _encodeSamplesUs[kZXDiagMaxSamples];
    NSUInteger _encodeSampleCount;
    volatile int64_t _dropCounts[ZXVideoDropReasonCount];
    int64_t _lastReportedDrops[ZXVideoDropReasonCount];

    // iOS 16+ VideoToolbox transfer & rotation sessions
    VTPixelTransferSessionRef _transferSession;
    VTPixelRotationSessionRef _rotationSession;
    unsigned _rotationSessionQuarterTurns;

    // Reusable scaled pixel pools
    CVPixelBufferPoolRef _intermediatePool;
    int _intermediateWidth;
    int _intermediateHeight;

    CVPixelBufferPoolRef _outputPool;
    int _outputPoolWidth;
    int _outputPoolHeight;
    OSType _outputPoolFormat;

    // iOS 15 fallback Metal-backed CIContext
    CIContext *_ciContext;
}

- (instancetype)initWithConfig:(ZXVideoStreamConfig)config
                  frameHandler:(ZXVideoEncodedFrameHandler)frameHandler
{
    self = [super init];
    if (!self || !frameHandler) {
        return nil;
    }
    _config = config;
    _frameHandler = [frameHandler copy];
    _encodeQueue = dispatch_queue_create("com.zjx.zxtouch.video.encode", DISPATCH_QUEUE_SERIAL);
    _encoderGeneration = 1;
    _forceKeyFrameRequested = 1;
    _diagWindowStartNs = zxEncoderNowNs();
    return self;
}

- (void)recordDrop:(ZXVideoDropReason)reason
{
    if (reason < ZXVideoDropReasonCount) {
        __sync_fetch_and_add(&_dropCounts[reason], 1);
    }
}

- (void)recordScaleDurationUs:(uint32_t)durUs
{
    if (_scaleSampleCount < kZXDiagMaxSamples) {
        _scaleSamplesUs[_scaleSampleCount++] = durUs;
    }
}

- (void)recordEncodeDurationUs:(uint32_t)durUs
{
    if (_encodeSampleCount < kZXDiagMaxSamples) {
        _encodeSamplesUs[_encodeSampleCount++] = durUs;
    }
}

- (void)flushDiagnosticsLockedForce:(BOOL)force
{
    uint64_t nowNs = zxEncoderNowNs();
    double elapsedSec = (double)(nowNs - _diagWindowStartNs) / 1e9;
    if (!force && elapsedSec < kZXDiagReportIntervalSec) {
        return;
    }
    if (elapsedSec <= 0.001) {
        elapsedSec = 0.001;
    }

    int64_t deltaDrops[ZXVideoDropReasonCount];
    int64_t totalDrops = 0;
    for (int i = 0; i < ZXVideoDropReasonCount; i++) {
        int64_t cur = __sync_fetch_and_add(&_dropCounts[i], 0);
        deltaDrops[i] = cur - _lastReportedDrops[i];
        _lastReportedDrops[i] = cur;
        totalDrops += deltaDrops[i];
    }

    if (_diagFrames == 0 && totalDrops == 0) {
        _diagWindowStartNs = nowNs;
        return;
    }

    double actualFps = (double)_diagFrames / elapsedSec;
    double actualKbps = ((double)_diagBytes * 8.0) / (elapsedSec * 1000.0);

    double scaleP50 = 0.0, scaleP95 = 0.0, scaleP99 = 0.0;
    if (_scaleSampleCount > 0) {
        uint32_t sorted[kZXDiagMaxSamples];
        memcpy(sorted, _scaleSamplesUs, _scaleSampleCount * sizeof(uint32_t));
        qsort(sorted, _scaleSampleCount, sizeof(uint32_t), zxCompareUInt32);
        scaleP50 = zxPercentileMs(sorted, _scaleSampleCount, 0.50);
        scaleP95 = zxPercentileMs(sorted, _scaleSampleCount, 0.95);
        scaleP99 = zxPercentileMs(sorted, _scaleSampleCount, 0.99);
    }

    double encP50 = 0.0, encP95 = 0.0, encP99 = 0.0;
    if (_encodeSampleCount > 0) {
        uint32_t sorted[kZXDiagMaxSamples];
        memcpy(sorted, _encodeSamplesUs, _encodeSampleCount * sizeof(uint32_t));
        qsort(sorted, _encodeSampleCount, sizeof(uint32_t), zxCompareUInt32);
        encP50 = zxPercentileMs(sorted, _encodeSampleCount, 0.50);
        encP95 = zxPercentileMs(sorted, _encodeSampleCount, 0.95);
        encP99 = zxPercentileMs(sorted, _encodeSampleCount, 0.99);
    }

    NSLog(@"### ZXVideoDiag stats[%s %dx%d]: win=%.2fs frames=%u fps=%.1f kbps=%.0f idr=%u "
          @"scale_ms(p50/p95/p99)=%.2f/%.2f/%.2f enc_ms(p50/p95/p99)=%.2f/%.2f/%.2f "
          @"drops(total=%lld cap_pool=%lld geom=%lld inflight=%lld prep=%lld sess=%lld submit=%lld cb_err=%lld vt_drop=%lld tcp_bp=%lld)",
          (_config.codec == ZXVideoCodecMJPEG) ? "mjpeg" : "h264",
          _encodedWidth, _encodedHeight,
          elapsedSec, _diagFrames, actualFps, actualKbps, _diagIDRs,
          scaleP50, scaleP95, scaleP99,
          encP50, encP95, encP99,
          totalDrops,
          deltaDrops[ZXVideoDropCapturePool],
          deltaDrops[ZXVideoDropGeometryTransition],
          deltaDrops[ZXVideoDropInFlightLimit],
          deltaDrops[ZXVideoDropPrepareFailed],
          deltaDrops[ZXVideoDropSessionUnavailable],
          deltaDrops[ZXVideoDropEncodeSubmitFailed],
          deltaDrops[ZXVideoDropCallbackError],
          deltaDrops[ZXVideoDropVTDropped],
          deltaDrops[ZXVideoDropTCPBackpressure]);

    _diagWindowStartNs = nowNs;
    _diagFrames = 0;
    _diagIDRs = 0;
    _diagBytes = 0;
    _scaleSampleCount = 0;
    _encodeSampleCount = 0;
}

- (void)computeOutputGeometryForSnapshot:(ZXDisplaySnapshot)snapshot
                                outWidth:(int *)outWidth
                               outHeight:(int *)outHeight
                           outRotationCW:(uint8_t *)outRotationCW
{
    unsigned rawTurns = ZXRenderQuarterTurns(snapshot.orientation, snapshot.landscapeRenderSurface ? 1 : 0);
    int srcW = snapshot.surfaceWidth;
    int srcH = snapshot.surfaceHeight;
    uint8_t headerRotationCW = 0;

    if (_config.rotateMode == ZXVideoRotateAuto) {
        if (rawTurns & 1u) {
            int tmp = srcW;
            srcW = srcH;
            srcH = tmp;
        }
        headerRotationCW = 0;
    } else {
        headerRotationCW = (uint8_t)rawTurns;
    }

    int scaledW = 0;
    int scaledH = 0;
    ZXScaledEvenSize(srcW, srcH, _config.maxDim, &scaledW, &scaledH);

    if (outWidth) *outWidth = scaledW;
    if (outHeight) *outHeight = scaledH;
    if (outRotationCW) *outRotationCW = headerRotationCW;
}

- (BOOL)ensureTransferSessionLockedWithError:(NSString **)outError
{
    if (@available(iOS 16.0, *)) {
        if (_transferSession) {
            return YES;
        }
        OSStatus createSt = VTPixelTransferSessionCreate(kCFAllocatorDefault, &_transferSession);
        if (createSt != noErr || !_transferSession) {
            if (outError) {
                *outError = [NSString stringWithFormat:@"VTPixelTransferSessionCreate failed (OSStatus=%d)", (int)createSt];
            }
            return NO;
        }
        OSStatus scaleSt = VTSessionSetProperty(_transferSession,
                                                kVTPixelTransferPropertyKey_ScalingMode,
                                                kVTScalingMode_Normal);
        if (_config.downsampling == ZXVideoDownsamplingAverage ||
            _config.downsampling == ZXVideoDownsamplingDecimate) {
            CFStringRef dsValue = (_config.downsampling == ZXVideoDownsamplingAverage)
                ? kVTDownsamplingMode_Average
                : kVTDownsamplingMode_Decimate;
            OSStatus dsSt = VTSessionSetProperty(_transferSession,
                                                 kVTPixelTransferPropertyKey_DownsamplingMode,
                                                 dsValue);
            NSLog(@"### ZXVideoDiag transfer: scaling=ok(%d) downsampling=%s(%d)",
                  (int)scaleSt, zxVideoDownsamplingName(_config.downsampling), (int)dsSt);
            if (dsSt != noErr) {
                VTPixelTransferSessionInvalidate(_transferSession);
                CFRelease(_transferSession);
                _transferSession = NULL;
                if (outError) {
                    *outError = [NSString stringWithFormat:@"Requested downsampling '%s' rejected by VTPixelTransferSession (OSStatus=%d)",
                                 zxVideoDownsamplingName(_config.downsampling), (int)dsSt];
                }
                return NO;
            }
        }
        return YES;
    }

    if (_config.downsampling != ZXVideoDownsamplingAuto) {
        if (outError) {
            *outError = [NSString stringWithFormat:@"Requested downsampling '%s' requires iOS 16.0 or later",
                         zxVideoDownsamplingName(_config.downsampling)];
        }
        return NO;
    }
    return YES;
}

- (BOOL)prepareForSnapshot:(ZXDisplaySnapshot)snapshot
              errorMessage:(NSString **)outError
{
    __block BOOL ok = NO;
    __block NSString *err = nil;
    dispatch_sync(_encodeQueue, ^{
        @autoreleasepool {
            if (_invalidated) {
                err = @"Video encoder invalidated";
                return;
            }
            int outW = 0;
            int outH = 0;
            uint8_t rotCW = 0;
            [self computeOutputGeometryForSnapshot:snapshot
                                          outWidth:&outW
                                         outHeight:&outH
                                     outRotationCW:&rotCW];
            if (outW <= 0 || outH <= 0) {
                err = @"Invalid video output dimensions";
                return;
            }
            if (_config.downsampling != ZXVideoDownsamplingAuto) {
                if (![self ensureTransferSessionLockedWithError:&err]) {
                    return;
                }
            }
            if (_config.codec == ZXVideoCodecMJPEG) {
                ok = YES;
                return;
            }
            ok = [self ensureCompressionSessionLockedForWidth:outW height:outH errorMessage:&err];
        }
    });
    if (!ok && outError) {
        *outError = err ?: @"Video encoder unavailable";
    }
    return ok;
}

- (void)requestKeyFrame
{
    __sync_lock_test_and_set(&_forceKeyFrameRequested, 1);
}

- (void)invalidate
{
    dispatch_sync(_encodeQueue, ^{
        [self flushDiagnosticsLockedForce:YES];
        _invalidated = YES;
        _encoderGeneration += 1;
        [self teardownCompressionSessionLocked];
        [self teardownTransformResourcesLocked];
        _frameHandler = nil;
    });
}

- (void)teardownCompressionSessionLocked
{
    if (_compressionSession) {
        VTCompressionSessionCompleteFrames(_compressionSession, kCMTimeInvalid);
        VTCompressionSessionInvalidate(_compressionSession);
        CFRelease(_compressionSession);
        _compressionSession = NULL;
    }
    _encodedWidth = 0;
    _encodedHeight = 0;
}

- (void)teardownTransformResourcesLocked
{
    if (_transferSession) {
        VTPixelTransferSessionInvalidate(_transferSession);
        CFRelease(_transferSession);
        _transferSession = NULL;
    }
    if (@available(iOS 16.0, *)) {
        if (_rotationSession) {
            VTPixelRotationSessionInvalidate(_rotationSession);
            CFRelease(_rotationSession);
            _rotationSession = NULL;
        }
    }
    _rotationSessionQuarterTurns = 0;
    if (_intermediatePool) {
        CVPixelBufferPoolRelease(_intermediatePool);
        _intermediatePool = NULL;
    }
    _intermediateWidth = 0;
    _intermediateHeight = 0;
    if (_outputPool) {
        CVPixelBufferPoolRelease(_outputPool);
        _outputPool = NULL;
    }
    _outputPoolWidth = 0;
    _outputPoolHeight = 0;
    _outputPoolFormat = 0;
    _ciContext = nil;
}

static CVPixelBufferPoolRef zxCreatePixelBufferPool(int width, int height, OSType pixelFormat)
{
    NSDictionary *poolAttrs = @{
        (__bridge NSString *)kCVPixelBufferPoolMinimumBufferCountKey: @2,
    };
    NSDictionary *pbAttrs = @{
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(pixelFormat),
        (__bridge NSString *)kCVPixelBufferWidthKey: @(width),
        (__bridge NSString *)kCVPixelBufferHeightKey: @(height),
        (__bridge NSString *)kCVPixelBufferIOSurfacePropertiesKey: @{},
        (__bridge NSString *)kCVPixelBufferMetalCompatibilityKey: @YES,
    };
    CVPixelBufferPoolRef pool = NULL;
    CVReturn status = CVPixelBufferPoolCreate(kCFAllocatorDefault,
                                              (__bridge CFDictionaryRef)poolAttrs,
                                              (__bridge CFDictionaryRef)pbAttrs,
                                              &pool);
    if (status != kCVReturnSuccess) {
        return NULL;
    }
    return pool;
}

static CVPixelBufferRef zxAcquirePooledBuffer(CVPixelBufferPoolRef pool)
{
    if (!pool) return NULL;
    NSDictionary *aux = @{
        (__bridge NSString *)kCVPixelBufferPoolAllocationThresholdKey: @3,
    };
    CVPixelBufferRef buffer = NULL;
    CVReturn status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
        kCFAllocatorDefault,
        pool,
        (__bridge CFDictionaryRef)aux,
        &buffer);
    if (status != kCVReturnSuccess) {
        return NULL;
    }
    return buffer;
}

- (CVPixelBufferRef)preparePixelBufferLocked:(CVPixelBufferRef)sourceBuffer
                                 applyTurns:(unsigned)applyTurns
                                   outWidth:(int)outWidth
                                  outHeight:(int)outHeight
{
    OSType desiredFormat = (_config.codec == ZXVideoCodecH264)
        ? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        : kCVPixelFormatType_32BGRA;

    if (@available(iOS 16.0, *)) {
        if (!_outputPool || _outputPoolWidth != outWidth || _outputPoolHeight != outHeight || _outputPoolFormat != desiredFormat) {
            if (_outputPool) {
                CVPixelBufferPoolRelease(_outputPool);
                _outputPool = NULL;
            }
            _outputPool = zxCreatePixelBufferPool(outWidth, outHeight, desiredFormat);
            _outputPoolWidth = outWidth;
            _outputPoolHeight = outHeight;
            _outputPoolFormat = desiredFormat;
        }
        if (!_outputPool) {
            return NULL;
        }

        if (![self ensureTransferSessionLockedWithError:NULL]) {
            return NULL;
        }

        CVPixelBufferRef dst = zxAcquirePooledBuffer(_outputPool);
        if (!dst) {
            return NULL;
        }

        if (applyTurns == 0) {
            OSStatus st = VTPixelTransferSessionTransferImage(_transferSession, sourceBuffer, dst);
            if (st != noErr) {
                CVPixelBufferRelease(dst);
                return NULL;
            }
            return dst;
        }

        // Scale before rotating so rotation operates on the downscaled buffer.
        int scaledRawW = (applyTurns & 1u) ? outHeight : outWidth;
        int scaledRawH = (applyTurns & 1u) ? outWidth : outHeight;
        if (!_intermediatePool || _intermediateWidth != scaledRawW || _intermediateHeight != scaledRawH) {
            if (_intermediatePool) {
                CVPixelBufferPoolRelease(_intermediatePool);
                _intermediatePool = NULL;
            }
            _intermediatePool = zxCreatePixelBufferPool(scaledRawW, scaledRawH, desiredFormat);
            _intermediateWidth = scaledRawW;
            _intermediateHeight = scaledRawH;
        }
        CVPixelBufferRef scaled = zxAcquirePooledBuffer(_intermediatePool);
        if (!scaled) {
            CVPixelBufferRelease(dst);
            return NULL;
        }

        OSStatus st = VTPixelTransferSessionTransferImage(_transferSession, sourceBuffer, scaled);
        if (st != noErr) {
            CVPixelBufferRelease(scaled);
            CVPixelBufferRelease(dst);
            return NULL;
        }

        if (!_rotationSession || _rotationSessionQuarterTurns != applyTurns) {
            if (_rotationSession) {
                VTPixelRotationSessionInvalidate(_rotationSession);
                CFRelease(_rotationSession);
                _rotationSession = NULL;
            }
            if (VTPixelRotationSessionCreate(kCFAllocatorDefault, &_rotationSession) != noErr) {
                CVPixelBufferRelease(scaled);
                CVPixelBufferRelease(dst);
                return NULL;
            }
            CFStringRef rotValue = kVTRotation_0;
            switch (applyTurns & 3u) {
                case 1: rotValue = kVTRotation_CW90; break;
                case 2: rotValue = kVTRotation_180; break;
                case 3: rotValue = kVTRotation_CCW90; break;
                default: rotValue = kVTRotation_0; break;
            }
            VTSessionSetProperty(_rotationSession, kVTPixelRotationPropertyKey_Rotation, rotValue);
            _rotationSessionQuarterTurns = applyTurns;
        }

        st = VTPixelRotationSessionRotateImage(_rotationSession, scaled, dst);
        CVPixelBufferRelease(scaled);
        if (st != noErr) {
            CVPixelBufferRelease(dst);
            return NULL;
        }
        return dst;
    }

    // iOS 15 fallback: Metal-backed CIContext renders scaled + rotated 32BGRA
    // into a pooled IOSurface-backed CVPixelBuffer (accepted directly by H.264 VT).
    OSType bgraFormat = kCVPixelFormatType_32BGRA;
    if (!_outputPool || _outputPoolWidth != outWidth || _outputPoolHeight != outHeight || _outputPoolFormat != bgraFormat) {
        if (_outputPool) {
            CVPixelBufferPoolRelease(_outputPool);
            _outputPool = NULL;
        }
        _outputPool = zxCreatePixelBufferPool(outWidth, outHeight, bgraFormat);
        _outputPoolWidth = outWidth;
        _outputPoolHeight = outHeight;
        _outputPoolFormat = bgraFormat;
    }
    if (!_outputPool) {
        return NULL;
    }

    if (!_ciContext) {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSDictionary *ciOpts = @{
            kCIContextWorkingColorSpace: [NSNull null],
            kCIContextCacheIntermediates: @NO,
        };
        _ciContext = device ? [CIContext contextWithMTLDevice:device options:ciOpts]
                            : [CIContext contextWithOptions:ciOpts];
    }

    CVPixelBufferRef dst = zxAcquirePooledBuffer(_outputPool);
    if (!dst) {
        return NULL;
    }

    CIImage *image = [CIImage imageWithCVPixelBuffer:sourceBuffer];
    if (applyTurns != 0) {
        CGImagePropertyOrientation cgOrient = kCGImagePropertyOrientationUp;
        switch (applyTurns & 3u) {
            case 1: cgOrient = kCGImagePropertyOrientationRight; break;
            case 2: cgOrient = kCGImagePropertyOrientationDown; break;
            case 3: cgOrient = kCGImagePropertyOrientationLeft; break;
            default: cgOrient = kCGImagePropertyOrientationUp; break;
        }
        image = [image imageByApplyingCGOrientation:cgOrient];
    }
    CGRect extent = image.extent;
    if (extent.size.width <= 0 || extent.size.height <= 0) {
        CVPixelBufferRelease(dst);
        return NULL;
    }
    CGAffineTransform tx = CGAffineTransformMakeTranslation(-extent.origin.x, -extent.origin.y);
    tx = CGAffineTransformConcat(tx, CGAffineTransformMakeScale((CGFloat)outWidth / extent.size.width,
                                                                (CGFloat)outHeight / extent.size.height));
    image = [image imageByApplyingTransform:tx];
    [_ciContext render:image toCVPixelBuffer:dst];
    return dst;
}

static void zxVTOutputCallback(void *outputCallbackRefCon,
                               void *sourceFrameRefCon,
                               OSStatus status,
                               VTEncodeInfoFlags infoFlags,
                               CMSampleBufferRef sampleBuffer)
{
    ZXVideoEncoder *encoder = (__bridge ZXVideoEncoder *)outputCallbackRefCon;
    ZXVideoFrameContext *ctx = sourceFrameRefCon
        ? (ZXVideoFrameContext *)CFBridgingRelease(sourceFrameRefCon)
        : nil;
    if (!encoder) {
        return;
    }
    __sync_sub_and_fetch(&encoder->_inFlightFrames, 1);

    if (status != noErr || !sampleBuffer || !CMSampleBufferDataIsReady(sampleBuffer)) {
        [encoder recordDrop:ZXVideoDropCallbackError];
        return;
    }
    if (infoFlags & kVTEncodeInfo_FrameDropped) {
        [encoder recordDrop:ZXVideoDropVTDropped];
        return;
    }

    [encoder handleEncodedSampleBuffer:sampleBuffer context:ctx];
}

- (BOOL)isLegacyDefaultH264Config
{
    return _config.profile == ZXVideoH264ProfileAuto &&
           _config.lowLatencyRateControl == ZXVideoTriStateAuto &&
           _config.enableLTR == ZXVideoTriStateAuto &&
           _config.referenceBufferCount == 0 &&
           _config.gop == 0 &&
           _config.maxQP == 0 &&
           _config.vbrPeakPercent == 0;
}

- (void)logAppliedSessionProperties:(VTCompressionSessionRef)session
                              width:(int)width
                             height:(int)height
                      useLowLatency:(BOOL)useLowLatency
                       setLogParts:(NSArray<NSString *> *)setLogParts
{
    NSString *encoderID = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_EncoderID);
    NSString *profile = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_ProfileLevel);
    NSString *realTime = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_RealTime);
    NSString *reorder = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_AllowFrameReordering);
    NSString *fps = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_ExpectedFrameRate);
    NSString *bitrate = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_AverageBitRate);
    NSString *gopFrames = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_MaxKeyFrameInterval);
    NSString *gopSec = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration);
    NSString *maxDelay = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_MaxFrameDelayCount);
    NSString *ltr = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_EnableLTR);
    NSString *entropy = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_H264EntropyMode);
    NSString *maxQP = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_MaxAllowedFrameQP);
    NSString *rateLimits = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_DataRateLimits);
    NSString *refs = @"<ios<16>";
    if (@available(iOS 16.0, *)) {
        refs = zxCopyVTPropertyString(session, kVTCompressionPropertyKey_ReferenceBufferCount);
    }

    NSLog(@"### ZXVideoDiag session[%dx%d]: req(profile=%s llrc=%s ltr=%s refs=%d gop=%d max_qp=%d vbr_peak=%d ds=%s fps=%d br=%d) "
          @"active_llrc=%d set=[%@] "
          @"actual(encoderID=%@ profile=%@ realTime=%@ reorder=%@ fps=%@ br=%@ gop=%@/%@s maxDelay=%@ ltr=%@ refs=%@ entropy=%@ maxQP=%@ rateLimits=%@)",
          width, height,
          zxVideoH264ProfileName(_config.profile),
          zxVideoTriStateName(_config.lowLatencyRateControl),
          zxVideoTriStateName(_config.enableLTR),
          _config.referenceBufferCount,
          _config.gop,
          _config.maxQP,
          _config.vbrPeakPercent,
          zxVideoDownsamplingName(_config.downsampling),
          _config.fps,
          _config.bitrate,
          useLowLatency ? 1 : 0,
          [setLogParts componentsJoinedByString:@" "],
          encoderID, profile, realTime, reorder, fps, bitrate, gopFrames, gopSec,
          maxDelay, ltr, refs, entropy, maxQP, rateLimits);
}

- (BOOL)configureAndPrepareSession:(VTCompressionSessionRef)session
                             width:(int)width
                            height:(int)height
                     useLowLatency:(BOOL)useLowLatency
                      errorMessage:(NSString **)outError
{
    NSMutableArray<NSString *> *setLog = [NSMutableArray array];
    BOOL legacyDefaults = [self isLegacyDefaultH264Config];

    zxSetVTProperty(session, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue, "RealTime", setLog);
    zxSetVTProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse, "AllowReordering", setLog);

    int expectedFps = _config.fps;
    CFNumberRef fpsNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &expectedFps);
    if (fpsNum) {
        zxSetVTProperty(session, kVTCompressionPropertyKey_ExpectedFrameRate, fpsNum, "ExpectedFPS", setLog);
        CFRelease(fpsNum);
    }

    int bitrate = _config.bitrate;
    CFNumberRef brNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &bitrate);
    if (brNum) {
        zxSetVTProperty(session, kVTCompressionPropertyKey_AverageBitRate, brNum, "AverageBitRate", setLog);
        CFRelease(brNum);
    }

    // ProfileLevel: preserve exact legacy behavior for profile=auto,
    // and strictly enforce explicit profiles (never silently switch).
    CFStringRef requestedProfileLevel = zxVTProfileLevelForConfig(_config.profile);
    if (requestedProfileLevel != NULL) {
        OSStatus profSt = zxSetVTProperty(session,
                                          kVTCompressionPropertyKey_ProfileLevel,
                                          requestedProfileLevel,
                                          "ProfileLevel",
                                          setLog);
        if (profSt != noErr) {
            NSLog(@"### ZXVideoDiag config failed: profile=%s llrc=%d ProfileLevel status=%d set=[%@]",
                  zxVideoH264ProfileName(_config.profile), useLowLatency ? 1 : 0, (int)profSt,
                  [setLog componentsJoinedByString:@" "]);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Requested H.264 profile '%s' rejected (llrc=%s, OSStatus=%d)",
                             zxVideoH264ProfileName(_config.profile),
                             useLowLatency ? "on" : "off",
                             (int)profSt];
            }
            return NO;
        }

        // Match H.264 entropy coding to the explicitly requested profile.
        CFStringRef entropyMode = (_config.profile == ZXVideoH264ProfileBaseline ||
                                   _config.profile == ZXVideoH264ProfileConstrainedBaseline)
            ? kVTH264EntropyMode_CAVLC
            : kVTH264EntropyMode_CABAC;
        zxSetVTProperty(session, kVTCompressionPropertyKey_H264EntropyMode, entropyMode, "EntropyMode", setLog);
    } else if (!useLowLatency) {
        zxSetVTProperty(session,
                        kVTCompressionPropertyKey_ProfileLevel,
                        kVTProfileLevel_H264_Main_AutoLevel,
                        "ProfileLevel(fallbackMain)",
                        setLog);
    }

    // Bound frame delay when running outside LLRC with non-legacy explicit config.
    if (!legacyDefaults && !useLowLatency) {
        int maxDelay = 1;
        CFNumberRef delayNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maxDelay);
        if (delayNum) {
            zxSetVTProperty(session, kVTCompressionPropertyKey_MaxFrameDelayCount, delayNum, "MaxFrameDelay", setLog);
            CFRelease(delayNum);
        }
    }

    // Optional LTR control (iOS 15.0+). Fail explicitly if rejected.
    if (_config.enableLTR == ZXVideoTriStateOff || _config.enableLTR == ZXVideoTriStateOn) {
        CFBooleanRef ltrVal = (_config.enableLTR == ZXVideoTriStateOn) ? kCFBooleanTrue : kCFBooleanFalse;
        const char *ltrLabel = (_config.enableLTR == ZXVideoTriStateOn) ? "EnableLTR(on)" : "EnableLTR(off)";
        OSStatus ltrSt = zxSetVTProperty(session, kVTCompressionPropertyKey_EnableLTR, ltrVal, ltrLabel, setLog);
        if (ltrSt != noErr) {
            NSLog(@"### ZXVideoDiag config failed: ltr=%s rejected (profile=%s llrc=%d status=%d) set=[%@]",
                  zxVideoTriStateName(_config.enableLTR), zxVideoH264ProfileName(_config.profile),
                  useLowLatency ? 1 : 0, (int)ltrSt, [setLog componentsJoinedByString:@" "]);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Requested ltr=%s rejected by VideoToolbox (profile=%s, llrc=%s, OSStatus=%d)",
                             zxVideoTriStateName(_config.enableLTR),
                             zxVideoH264ProfileName(_config.profile),
                             useLowLatency ? "on" : "off",
                             (int)ltrSt];
            }
            return NO;
        }
    }

    // Optional reference buffer count (iOS 16.0+). Fail explicitly if unsupported or rejected.
    if (_config.referenceBufferCount > 0) {
        if (@available(iOS 16.0, *)) {
            int refCount = _config.referenceBufferCount;
            CFNumberRef refNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &refCount);
            OSStatus refSt = kVTParameterErr;
            if (refNum) {
                refSt = zxSetVTProperty(session, kVTCompressionPropertyKey_ReferenceBufferCount, refNum, "RefBufCount", setLog);
                CFRelease(refNum);
            }
            if (refSt != noErr) {
                NSLog(@"### ZXVideoDiag config failed: refs=%d rejected (profile=%s llrc=%d status=%d) set=[%@]",
                      _config.referenceBufferCount, zxVideoH264ProfileName(_config.profile),
                      useLowLatency ? 1 : 0, (int)refSt, [setLog componentsJoinedByString:@" "]);
                if (outError) {
                    *outError = [NSString stringWithFormat:@"Requested refs=%d rejected by VideoToolbox (profile=%s, llrc=%s, OSStatus=%d)",
                                 _config.referenceBufferCount,
                                 zxVideoH264ProfileName(_config.profile),
                                 useLowLatency ? "on" : "off",
                                 (int)refSt];
                }
                return NO;
            }
        } else {
            [setLog addObject:@"RefBufCount=unsupported(ios<16)"];
            NSLog(@"### ZXVideoDiag config failed: refs=%d requires iOS 16.0+", _config.referenceBufferCount);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Requested refs=%d requires iOS 16.0 or later",
                             _config.referenceBufferCount];
            }
            return NO;
        }
    }

    // GOP interval (0 = auto -> legacy fps * 2 and 2.0s).
    int gop = (_config.gop > 0) ? _config.gop : (expectedFps * 2);
    CFNumberRef gopNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &gop);
    if (gopNum) {
        zxSetVTProperty(session, kVTCompressionPropertyKey_MaxKeyFrameInterval, gopNum, "MaxKeyInterval", setLog);
        CFRelease(gopNum);
    }
    double gopSec = (_config.gop > 0 && expectedFps > 0) ? ((double)_config.gop / (double)expectedFps) : 2.0;
    CFNumberRef gopSecNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &gopSec);
    if (gopSecNum) {
        zxSetVTProperty(session, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, gopSecNum, "MaxKeyDur", setLog);
        CFRelease(gopSecNum);
    }

    // Optional upper QP bound (iOS 15.0+). Fail explicitly if rejected.
    if (_config.maxQP > 0) {
        int maxQP = _config.maxQP;
        CFNumberRef qpNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &maxQP);
        OSStatus qpSt = kVTParameterErr;
        if (qpNum) {
            qpSt = zxSetVTProperty(session, kVTCompressionPropertyKey_MaxAllowedFrameQP, qpNum, "MaxQP", setLog);
            CFRelease(qpNum);
        }
        if (qpSt != noErr) {
            NSLog(@"### ZXVideoDiag config failed: max_qp=%d rejected (profile=%s llrc=%d status=%d) set=[%@]",
                  _config.maxQP, zxVideoH264ProfileName(_config.profile),
                  useLowLatency ? 1 : 0, (int)qpSt, [setLog componentsJoinedByString:@" "]);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Requested max_qp=%d rejected by VideoToolbox (profile=%s, llrc=%s, OSStatus=%d)",
                             _config.maxQP,
                             zxVideoH264ProfileName(_config.profile),
                             useLowLatency ? "on" : "off",
                             (int)qpSt];
            }
            return NO;
        }
    }

    // Optional controlled VBR peak ceiling via DataRateLimits (bytes per 1.0s window).
    // Fail explicitly if rejected.
    if (_config.vbrPeakPercent > 0) {
        int64_t bytesPerSec = ((int64_t)bitrate * (int64_t)_config.vbrPeakPercent) / (100LL * 8LL);
        if (bytesPerSec < 12500) bytesPerSec = 12500;
        NSArray *limits = @[@(bytesPerSec), @(1.0)];
        OSStatus rlSt = zxSetVTProperty(session,
                                        kVTCompressionPropertyKey_DataRateLimits,
                                        (__bridge CFArrayRef)limits,
                                        "DataRateLimits",
                                        setLog);
        if (rlSt != noErr) {
            NSLog(@"### ZXVideoDiag config failed: vbr_peak=%d rejected (profile=%s llrc=%d status=%d) set=[%@]",
                  _config.vbrPeakPercent, zxVideoH264ProfileName(_config.profile),
                  useLowLatency ? 1 : 0, (int)rlSt, [setLog componentsJoinedByString:@" "]);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Requested vbr_peak=%d rejected by VideoToolbox (profile=%s, llrc=%s, OSStatus=%d)",
                             _config.vbrPeakPercent,
                             zxVideoH264ProfileName(_config.profile),
                             useLowLatency ? "on" : "off",
                             (int)rlSt];
            }
            return NO;
        }
    }

    OSStatus prepSt = VTCompressionSessionPrepareToEncodeFrames(session);
    if (prepSt != noErr) {
        NSLog(@"### ZXVideoDiag prepare failed: profile=%s llrc=%d status=%d set=[%@]",
              zxVideoH264ProfileName(_config.profile), useLowLatency ? 1 : 0, (int)prepSt,
              [setLog componentsJoinedByString:@" "]);
        if (outError) {
            *outError = [NSString stringWithFormat:@"VideoToolbox prepare failed (profile=%s, llrc=%s, OSStatus=%d)",
                         zxVideoH264ProfileName(_config.profile),
                         useLowLatency ? "on" : "off",
                         (int)prepSt];
        }
        return NO;
    }

    // Strictly verify ProfileLevel readback when an explicit profile was requested:
    // - Copy error or NULL value is treated as verification failure (no silent bypass).
    // - Accepts both AutoLevel and concrete level strings for the same profile.
    if (requestedProfileLevel != NULL) {
        CFTypeRef actualProfile = NULL;
        OSStatus copySt = VTSessionCopyProperty(session,
                                                kVTCompressionPropertyKey_ProfileLevel,
                                                kCFAllocatorDefault,
                                                &actualProfile);
        if (copySt != noErr || actualProfile == NULL) {
            if (actualProfile) {
                CFRelease(actualProfile);
            }
            NSLog(@"### ZXVideoDiag profile verify failed: requested=%s copyStatus=%d actual=NULL llrc=%d",
                  zxVideoH264ProfileName(_config.profile), (int)copySt, useLowLatency ? 1 : 0);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Unable to verify requested H.264 profile '%s' (llrc=%s, OSStatus=%d)",
                             zxVideoH264ProfileName(_config.profile),
                             useLowLatency ? "on" : "off",
                             (int)copySt];
            }
            return NO;
        }

        BOOL matched = NO;
        NSString *actualStr = zxFormatCFValue(actualProfile);
        if (CFGetTypeID(actualProfile) == CFStringGetTypeID()) {
            const char *utf8 = [actualStr UTF8String];
            matched = zxVideoVTProfileStringMatchesC((uint8_t)_config.profile, utf8);
        }
        CFRelease(actualProfile);

        if (!matched) {
            NSLog(@"### ZXVideoDiag profile mismatch: requested=%@ actual=%@ llrc=%d",
                  (__bridge NSString *)requestedProfileLevel, actualStr, useLowLatency ? 1 : 0);
            if (outError) {
                *outError = [NSString stringWithFormat:@"Encoder switched profile from '%s' to '%@' (llrc=%s)",
                             zxVideoH264ProfileName(_config.profile),
                             actualStr,
                             useLowLatency ? "on" : "off"];
            }
            return NO;
        }
    }

    [self logAppliedSessionProperties:session
                                width:width
                               height:height
                        useLowLatency:useLowLatency
                          setLogParts:setLog];
    return YES;
}

- (VTCompressionSessionRef)createAndConfigureSessionLockedForWidth:(int)width
                                                            height:(int)height
                                                     useLowLatency:(BOOL)useLowLatency
                                                      errorMessage:(NSString **)outError
{
    NSDictionary *spec = useLowLatency
        ? @{ (__bridge NSString *)kVTVideoEncoderSpecification_EnableLowLatencyRateControl: @YES }
        : nil;

    VTCompressionSessionRef session = NULL;
    OSStatus status = VTCompressionSessionCreate(kCFAllocatorDefault,
                                                 width,
                                                 height,
                                                 kCMVideoCodecType_H264,
                                                 (__bridge CFDictionaryRef)spec,
                                                 NULL,
                                                 NULL,
                                                 zxVTOutputCallback,
                                                 (__bridge void *)self,
                                                 &session);
    if (status != noErr || !session) {
        NSLog(@"### ZXVideoDiag create failed: %dx%d profile=%s llrc=%d status=%d",
              width, height, zxVideoH264ProfileName(_config.profile), useLowLatency ? 1 : 0, (int)status);
        if (outError) {
            *outError = [NSString stringWithFormat:@"VTCompressionSessionCreate failed (profile=%s, llrc=%s, OSStatus=%d)",
                         zxVideoH264ProfileName(_config.profile),
                         useLowLatency ? "on" : "off",
                         (int)status];
        }
        return NULL;
    }

    if (![self configureAndPrepareSession:session
                                    width:width
                                   height:height
                            useLowLatency:useLowLatency
                             errorMessage:outError]) {
        VTCompressionSessionInvalidate(session);
        CFRelease(session);
        return NULL;
    }

    return session;
}

- (BOOL)ensureCompressionSessionLockedForWidth:(int)width
                                        height:(int)height
                                  errorMessage:(NSString **)outError
{
    if (_compressionSession && _encodedWidth == width && _encodedHeight == height) {
        return YES;
    }

    [self teardownCompressionSessionLocked];
    _encoderGeneration += 1;

    VTCompressionSessionRef session = NULL;
    NSString *firstErr = nil;

    if (_config.lowLatencyRateControl == ZXVideoTriStateOn) {
        // Explicit llrc=on: no silent fallback to llrc=off.
        session = [self createAndConfigureSessionLockedForWidth:width
                                                         height:height
                                                  useLowLatency:YES
                                                   errorMessage:&firstErr];
        if (!session) {
            if (outError) *outError = firstErr;
            return NO;
        }
    } else if (_config.lowLatencyRateControl == ZXVideoTriStateOff) {
        session = [self createAndConfigureSessionLockedForWidth:width
                                                         height:height
                                                  useLowLatency:NO
                                                   errorMessage:&firstErr];
        if (!session) {
            if (outError) *outError = firstErr;
            return NO;
        }
    } else {
        // llrc=auto: try low-latency first, then fallback to standard RealTime
        // (preserving any explicitly requested profile; never silently switching profile).
        session = [self createAndConfigureSessionLockedForWidth:width
                                                         height:height
                                                  useLowLatency:YES
                                                   errorMessage:&firstErr];
        if (!session) {
            NSLog(@"### ZXVideoDiag llrc=auto fallback to llrc=off after error: %@", firstErr);
            NSString *fallbackErr = nil;
            session = [self createAndConfigureSessionLockedForWidth:width
                                                             height:height
                                                      useLowLatency:NO
                                                       errorMessage:&fallbackErr];
            if (!session) {
                if (outError) *outError = fallbackErr ?: firstErr;
                return NO;
            }
        }
    }

    _compressionSession = session;
    _encodedWidth = width;
    _encodedHeight = height;
    __sync_lock_test_and_set(&_forceKeyFrameRequested, 1);
    return YES;
}

- (void)handleEncodedSampleBuffer:(CMSampleBufferRef)sampleBuffer context:(ZXVideoFrameContext *)ctx
{
    @autoreleasepool {
        if (!ctx) return;

        BOOL isKeyframe = YES;
        CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, false);
        if (attachments && CFArrayGetCount(attachments) > 0) {
            CFDictionaryRef dict = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
            if (dict) {
                CFBooleanRef notSync = (CFBooleanRef)CFDictionaryGetValue(dict, kCMSampleAttachmentKey_NotSync);
                if (notSync && CFBooleanGetValue(notSync)) {
                    isKeyframe = NO;
                }
            }
        }

        CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sampleBuffer);
        if (!fmt) return;

        int nalLengthFieldSize = 4;
        size_t paramCount = 0;
        OSStatus fmtStatus = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
            fmt, 0, NULL, NULL, &paramCount, &nalLengthFieldSize);
        if (fmtStatus != noErr || (nalLengthFieldSize != 1 && nalLengthFieldSize != 2 && nalLengthFieldSize != 4)) {
            return;
        }

        CMBlockBufferRef blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer);
        if (!blockBuffer) return;

        size_t totalLength = CMBlockBufferGetDataLength(blockBuffer);
        if (totalLength == 0 || totalLength > kZXVideoMaxPayloadBytes) return;

        NSMutableData *avccCopy = nil;
        const uint8_t *srcBytes = NULL;
        size_t lengthAtOffset = 0;
        char *dataPointer = NULL;
        OSStatus bbStatus = CMBlockBufferGetDataPointer(blockBuffer, 0, &lengthAtOffset, NULL, &dataPointer);
        if (bbStatus == kCMBlockBufferNoErr && lengthAtOffset >= totalLength && dataPointer != NULL) {
            srcBytes = (const uint8_t *)dataPointer;
        } else {
            avccCopy = [NSMutableData dataWithLength:totalLength];
            if (!avccCopy || CMBlockBufferCopyDataBytes(blockBuffer, 0, totalLength, avccCopy.mutableBytes) != kCMBlockBufferNoErr) {
                return;
            }
            srcBytes = (const uint8_t *)avccCopy.bytes;
        }

        static const uint8_t kStartCode[4] = {0x00, 0x00, 0x00, 0x01};
        NSMutableData *annexB = [NSMutableData dataWithCapacity:totalLength + 128];
        uint8_t flags = 0;
        BOOL hasSPSHeader = NO;
        uint8_t spsProfileIdc = 0;
        uint8_t spsConstraints = 0;
        uint8_t spsLevelIdc = 0;

        if (isKeyframe) {
            flags |= ZXVideoFrameFlagKeyframe;
            BOOL wroteParamSet = NO;
            for (size_t i = 0; i < paramCount; i++) {
                const uint8_t *psPtr = NULL;
                size_t psSize = 0;
                if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, i, &psPtr, &psSize, NULL, NULL) == noErr &&
                    psPtr != NULL && psSize > 0) {
                    if (!hasSPSHeader && psSize >= 4 && (psPtr[0] & 0x1F) == 7) {
                        hasSPSHeader = YES;
                        spsProfileIdc = psPtr[1];
                        spsConstraints = psPtr[2];
                        spsLevelIdc = psPtr[3];
                    }
                    [annexB appendBytes:kStartCode length:4];
                    [annexB appendBytes:psPtr length:psSize];
                    wroteParamSet = YES;
                }
            }
            if (wroteParamSet) {
                flags |= ZXVideoFrameFlagConfig;
            }
        }

        size_t offset = 0;
        while (offset + (size_t)nalLengthFieldSize <= totalLength) {
            uint32_t nalLen = 0;
            for (int b = 0; b < nalLengthFieldSize; b++) {
                nalLen = (nalLen << 8) | (uint32_t)srcBytes[offset + (size_t)b];
            }
            offset += (size_t)nalLengthFieldSize;
            if (nalLen == 0 || offset + (size_t)nalLen > totalLength) {
                return;
            }
            [annexB appendBytes:kStartCode length:4];
            [annexB appendBytes:srcBytes + offset length:(NSUInteger)nalLen];
            offset += (size_t)nalLen;
        }

        if (annexB.length == 0 || annexB.length > kZXVideoMaxPayloadBytes) {
            return;
        }

        uint64_t encodeDoneNs = zxEncoderNowNs();
        uint32_t encodeDurUs = (ctx.encodeSubmitNs > 0 && encodeDoneNs >= ctx.encodeSubmitNs)
            ? (uint32_t)((encodeDoneNs - ctx.encodeSubmitNs) / 1000ULL)
            : 0;

        // Dispatch delivery onto _encodeQueue to serialize sequence numbers,
        // commit orientation transitions only on successful output, and drop
        // frames from stale invalidated generations cleanly.
        dispatch_async(_encodeQueue, ^{
            if (_invalidated || !_frameHandler || ctx.encoderGeneration != _encoderGeneration) {
                return;
            }
            if (hasSPSHeader && _loggedSPSGeneration != _encoderGeneration) {
                _loggedSPSGeneration = _encoderGeneration;
                NSLog(@"### ZXVideoDiag sps[%dx%d]: profile_level_id=%02x%02x%02x (profile_idc=%u constraints=0x%02x level_idc=%u)",
                      (int)ctx.width, (int)ctx.height,
                      (unsigned)spsProfileIdc, (unsigned)spsConstraints, (unsigned)spsLevelIdc,
                      (unsigned)spsProfileIdc, (unsigned)spsConstraints, (unsigned)spsLevelIdc);

                if (_config.profile != ZXVideoH264ProfileAuto &&
                    !zxVideoSPSMatchesProfileC((uint8_t)_config.profile, spsProfileIdc, spsConstraints)) {
                    NSString *mismatchErr = [NSString stringWithFormat:
                                             @"Emitted SPS profile_level_id=%02x%02x%02x does not match requested profile '%s'",
                                             (unsigned)spsProfileIdc,
                                             (unsigned)spsConstraints,
                                             (unsigned)spsLevelIdc,
                                             zxVideoH264ProfileName(_config.profile)];
                    NSLog(@"### ZXVideoDiag FATAL: %@", mismatchErr);
                    _invalidated = YES;
                    _encoderGeneration += 1;
                    [self teardownCompressionSessionLocked];
                    void (^fatalHandler)(NSString *) = self.onFatalError;
                    self.onFatalError = nil;
                    _frameHandler = nil;
                    if (fatalHandler) {
                        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                            fatalHandler(mismatchErr);
                        });
                    }
                    return;
                }
            }

            _diagFrames += 1;
            _diagBytes += annexB.length;
            if (isKeyframe) {
                _diagIDRs += 1;
            }
            if (encodeDurUs > 0) {
                [self recordEncodeDurationUs:encodeDurUs];
            }
            [self flushDiagnosticsLockedForce:NO];

            uint8_t finalFlags = flags;
            if (_hasEmittedFrame &&
                (_lastEmittedWidth != (int)ctx.width ||
                 _lastEmittedHeight != (int)ctx.height ||
                 _lastEmittedOrientation != ctx.orientation ||
                 _lastEmittedRotationCW != ctx.rotationCW)) {
                finalFlags |= ZXVideoFrameFlagOrientation | ZXVideoFrameFlagDiscontinuity;
            }
            _lastEmittedWidth = (int)ctx.width;
            _lastEmittedHeight = (int)ctx.height;
            _lastEmittedOrientation = ctx.orientation;
            _lastEmittedRotationCW = ctx.rotationCW;
            _hasEmittedFrame = YES;

            uint32_t seq = _sequence++;
            ZXEncodedVideoFrame *frame = [[ZXEncodedVideoFrame alloc] initWithPayload:[annexB copy]
                                                                                codec:ZXVideoCodecH264
                                                                                width:ctx.width
                                                                               height:ctx.height
                                                                          orientation:ctx.orientation
                                                                           rotationCW:ctx.rotationCW
                                                                                flags:finalFlags
                                                                                ptsUs:ctx.ptsUs
                                                                             sequence:seq];
            _frameHandler(frame);
        });
    }
}

- (void)encodeMJPEGLocked:(CVPixelBufferRef)preparedBuffer
                    width:(int)width
                   height:(int)height
              orientation:(uint8_t)orientation
               rotationCW:(uint8_t)rotationCW
                    ptsUs:(uint64_t)ptsUs
          geometryChanged:(BOOL)geometryChanged
{
    CGImageRef cgImage = NULL;
    if (VTCreateCGImageFromCVPixelBuffer(preparedBuffer, NULL, &cgImage) != noErr || !cgImage) {
        return;
    }

    NSMutableData *jpegData = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)jpegData,
                                                                  CFSTR("public.jpeg"),
                                                                  1,
                                                                  NULL);
    if (dest) {
        NSDictionary *opts = @{
            (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @((double)_config.quality / 100.0),
        };
        CGImageDestinationAddImage(dest, cgImage, (__bridge CFDictionaryRef)opts);
        BOOL ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        if (ok && jpegData.length > 0 && jpegData.length <= kZXVideoMaxPayloadBytes && _frameHandler) {
            uint8_t flags = ZXVideoFrameFlagKeyframe;
            if (_hasEmittedFrame &&
                (_lastEmittedWidth != width ||
                 _lastEmittedHeight != height ||
                 _lastEmittedOrientation != orientation ||
                 _lastEmittedRotationCW != rotationCW)) {
                flags |= ZXVideoFrameFlagOrientation | ZXVideoFrameFlagDiscontinuity;
            }
            _lastEmittedWidth = width;
            _lastEmittedHeight = height;
            _lastEmittedOrientation = orientation;
            _lastEmittedRotationCW = rotationCW;
            _hasEmittedFrame = YES;

            uint32_t seq = _sequence++;
            ZXEncodedVideoFrame *frame = [[ZXEncodedVideoFrame alloc] initWithPayload:[jpegData copy]
                                                                                codec:ZXVideoCodecMJPEG
                                                                                width:(uint16_t)width
                                                                               height:(uint16_t)height
                                                                          orientation:orientation
                                                                           rotationCW:rotationCW
                                                                                flags:flags
                                                                                ptsUs:ptsUs
                                                                             sequence:seq];
            _frameHandler(frame);
        }
    }
    CGImageRelease(cgImage);
}

- (void)encodePixelBuffer:(CVPixelBufferRef)sourceBuffer
                 snapshot:(ZXDisplaySnapshot)snapshot
                    ptsUs:(uint64_t)ptsUs
             releaseInput:(dispatch_block_t)releaseInput
{
    if (!sourceBuffer) {
        if (releaseInput) releaseInput();
        return;
    }

    CVPixelBufferRetain(sourceBuffer);
    dispatch_async(_encodeQueue, ^{
        @autoreleasepool {
            if (_invalidated || !_frameHandler) {
                CVPixelBufferRelease(sourceBuffer);
                if (releaseInput) releaseInput();
                return;
            }

            if (_config.codec == ZXVideoCodecH264 &&
                __sync_fetch_and_add(&_inFlightFrames, 0) >= kZXMaxInFlightEncodedFrames) {
                [self recordDrop:ZXVideoDropInFlightLimit];
                CVPixelBufferRelease(sourceBuffer);
                if (releaseInput) releaseInput();
                return;
            }

            int outW = 0;
            int outH = 0;
            uint8_t headerRotationCW = 0;
            [self computeOutputGeometryForSnapshot:snapshot
                                          outWidth:&outW
                                         outHeight:&outH
                                     outRotationCW:&headerRotationCW];
            if (outW <= 0 || outH <= 0) {
                [self recordDrop:ZXVideoDropPrepareFailed];
                CVPixelBufferRelease(sourceBuffer);
                if (releaseInput) releaseInput();
                return;
            }

            unsigned rawTurns = ZXRenderQuarterTurns(snapshot.orientation, snapshot.landscapeRenderSurface ? 1 : 0);
            unsigned applyTurns = (_config.rotateMode == ZXVideoRotateAuto) ? rawTurns : 0u;

            uint64_t scaleStartNs = zxEncoderNowNs();
            CVPixelBufferRef prepared = [self preparePixelBufferLocked:sourceBuffer
                                                            applyTurns:applyTurns
                                                              outWidth:outW
                                                             outHeight:outH];
            uint64_t scaleEndNs = zxEncoderNowNs();
            // Release full-resolution BGRA capture slot immediately after scaling/conversion.
            CVPixelBufferRelease(sourceBuffer);
            if (releaseInput) releaseInput();

            if (!prepared) {
                [self recordDrop:ZXVideoDropPrepareFailed];
                return;
            }
            if (scaleEndNs >= scaleStartNs) {
                [self recordScaleDurationUs:(uint32_t)((scaleEndNs - scaleStartNs) / 1000ULL)];
            }

            BOOL geometryChanged = (_hasEmittedFrame &&
                                    (_lastEmittedWidth != outW ||
                                     _lastEmittedHeight != outH ||
                                     _lastEmittedOrientation != (uint8_t)snapshot.orientation ||
                                     _lastEmittedRotationCW != headerRotationCW));

            if (_config.codec == ZXVideoCodecMJPEG) {
                _encodedWidth = outW;
                _encodedHeight = outH;
                [self encodeMJPEGLocked:prepared
                                  width:outW
                                 height:outH
                            orientation:(uint8_t)snapshot.orientation
                             rotationCW:headerRotationCW
                                  ptsUs:ptsUs
                        geometryChanged:geometryChanged];
                CVPixelBufferRelease(prepared);
                return;
            }

            if (![self ensureCompressionSessionLockedForWidth:outW height:outH errorMessage:NULL]) {
                [self recordDrop:ZXVideoDropSessionUnavailable];
                CVPixelBufferRelease(prepared);
                return;
            }

            BOOL forceKeyFrame = (__sync_lock_test_and_set(&_forceKeyFrameRequested, 0) != 0) || geometryChanged;
            NSDictionary *frameProps = forceKeyFrame
                ? @{ (__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame: @YES }
                : nil;

            ZXVideoFrameContext *ctx = [[ZXVideoFrameContext alloc] init];
            ctx.width = (uint16_t)outW;
            ctx.height = (uint16_t)outH;
            ctx.orientation = (uint8_t)snapshot.orientation;
            ctx.rotationCW = headerRotationCW;
            ctx.ptsUs = ptsUs;
            ctx.encodeSubmitNs = zxEncoderNowNs();
            ctx.encoderGeneration = _encoderGeneration;
            ctx.geometryChanged = geometryChanged;

            CMTime pts = CMTimeMake((int64_t)ptsUs, 1000000);
            CMTime duration = CMTimeMake(1, _config.fps > 0 ? _config.fps : 30);

            __sync_add_and_fetch(&_inFlightFrames, 1);
            void *refCon = (void *)CFBridgingRetain(ctx);
            VTEncodeInfoFlags infoFlags = 0;
            OSStatus st = VTCompressionSessionEncodeFrame(_compressionSession,
                                                          prepared,
                                                          pts,
                                                          duration,
                                                          (__bridge CFDictionaryRef)frameProps,
                                                          refCon,
                                                          &infoFlags);
            CVPixelBufferRelease(prepared);
            if (st != noErr) {
                __sync_sub_and_fetch(&_inFlightFrames, 1);
                CFBridgingRelease(refCon);
                [self recordDrop:ZXVideoDropEncodeSubmitFailed];
                // Preserve keyframe request and recreate the session on next tick.
                __sync_lock_test_and_set(&_forceKeyFrameRequested, 1);
                [self teardownCompressionSessionLocked];
            }
        }
    });
}

- (void)dealloc
{
    [self teardownCompressionSessionLocked];
    [self teardownTransformResourcesLocked];
}

@end
