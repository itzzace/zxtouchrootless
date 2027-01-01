#import "ZXVideoStreamer.h"
#import "ZXCaptureEngine.h"
#import "ZXDisplayState.h"
#import "ZXVideoEncoder.h"
#import "ZXVideoTCPSink.h"
#include <time.h>

static const NSUInteger kZXMaxVideoSubscribers = 4;
static const double kZXMinForcedIDRIntervalSec = 0.25;

static double zxStreamerNowSec(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

@interface ZXVideoStreamer : NSObject
+ (instancetype)sharedStreamer;
- (dispatch_block_t)subscribeFD:(int)fd
                        rawArgs:(const char *)rawArgs
                  rawArgsLength:(size_t)rawArgsLength
           closeConnectionBlock:(dispatch_block_t)closeConnectionBlock
                fdReleasedBlock:(dispatch_block_t)fdReleasedBlock
                requestIDRBlock:(dispatch_block_t *)outRequestIDRBlock
                   errorMessage:(NSString **)outErrorMessage;
@end

@implementation ZXVideoStreamer {
    dispatch_queue_t _controlQueue;
    NSMutableArray<ZXVideoTCPSink *> *_subscribers;
    BOOL _hasActiveConfig;
    ZXVideoStreamConfig _activeConfig;
    ZXCaptureEngine *_captureEngine;
    ZXVideoEncoder *_encoder;
    uint64_t _pipelineGeneration;
    uint64_t _deferredIDRToken;
    double _lastForcedIDRSec;
    BOOL _deferredIDRScheduled;

    dispatch_source_t _memoryPressureSource;
    id _thermalObserver;
}

+ (instancetype)sharedStreamer
{
    static ZXVideoStreamer *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        shared = [[ZXVideoStreamer alloc] init];
    });
    return shared;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _controlQueue = dispatch_queue_create("com.zjx.zxtouch.video.streamer", DISPATCH_QUEUE_SERIAL);
        _subscribers = [NSMutableArray array];
    }
    return self;
}

- (NSUInteger)effectiveFPSForConfigLocked:(ZXVideoStreamConfig)config
{
    NSUInteger fps = (NSUInteger)config.fps;
    NSProcessInfoThermalState thermal = [NSProcessInfo processInfo].thermalState;
    if (thermal == NSProcessInfoThermalStateCritical) {
        if (fps > 5) fps = 5;
    } else if (thermal == NSProcessInfoThermalStateSerious) {
        if (fps > 12) fps = 12;
    }
    return fps;
}

- (void)startSystemMonitorsLocked
{
    if (!_memoryPressureSource) {
        dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_MEMORYPRESSURE,
                                                       0,
                                                       DISPATCH_MEMORYPRESSURE_WARN | DISPATCH_MEMORYPRESSURE_CRITICAL,
                                                       _controlQueue);
        if (src) {
            __weak typeof(self) weakSelf = self;
            dispatch_source_set_event_handler(src, ^{
                ZXVideoStreamer *strongSelf = weakSelf;
                if (!strongSelf) return;
                dispatch_source_memorypressure_flags_t flags = dispatch_source_get_data(src);
                if (flags & DISPATCH_MEMORYPRESSURE_CRITICAL) {
                    [strongSelf disconnectAllSubscribersLocked];
                } else if (flags & DISPATCH_MEMORYPRESSURE_WARN) {
                    if (strongSelf->_captureEngine && strongSelf->_hasActiveConfig) {
                        NSUInteger throttled = (NSUInteger)MIN(strongSelf->_activeConfig.fps, 10);
                        [strongSelf->_captureEngine setTargetFPS:throttled];
                    }
                }
            });
            _memoryPressureSource = src;
            dispatch_resume(src);
        }
    }

    if (!_thermalObserver) {
        __weak typeof(self) weakSelf = self;
        _thermalObserver = [[NSNotificationCenter defaultCenter]
            addObserverForName:NSProcessInfoThermalStateDidChangeNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification *note) {
                        (void)note;
                        ZXVideoStreamer *strongSelf = weakSelf;
                        if (!strongSelf) return;
                        dispatch_async(strongSelf->_controlQueue, ^{
                            if (strongSelf->_captureEngine && strongSelf->_hasActiveConfig) {
                                [strongSelf->_captureEngine setTargetFPS:[strongSelf effectiveFPSForConfigLocked:strongSelf->_activeConfig]];
                            }
                        });
                    }];
    }
}

- (void)stopSystemMonitorsLocked
{
    if (_memoryPressureSource) {
        dispatch_source_cancel(_memoryPressureSource);
        _memoryPressureSource = nil;
    }
    if (_thermalObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_thermalObserver];
        _thermalObserver = nil;
    }
}

- (void)disconnectAllSubscribersLocked
{
    NSArray<ZXVideoTCPSink *> *copy = [_subscribers copy];
    for (ZXVideoTCPSink *sink in copy) {
        [sink close];
    }
}

- (void)stopPipelineIfIdleLocked
{
    if (_subscribers.count > 0) {
        return;
    }
    _pipelineGeneration += 1;
    _deferredIDRToken += 1;
    _deferredIDRScheduled = NO;
    if (_captureEngine) {
        [_captureEngine stop];
        _captureEngine = nil;
    }
    if (_encoder) {
        [_encoder invalidate];
        _encoder = nil;
    }
    _hasActiveConfig = NO;
    [self stopSystemMonitorsLocked];
}

- (void)fanoutEncodedFrame:(ZXEncodedVideoFrame *)frame generation:(uint64_t)generation
{
    if (!frame) return;
    dispatch_async(_controlQueue, ^{
        if (generation != _pipelineGeneration) {
            return;
        }
        for (ZXVideoTCPSink *sink in _subscribers) {
            [sink enqueueFrame:frame];
        }
    });
}

- (void)scheduleDeferredIDRLockedForGeneration:(uint64_t)generation delaySec:(double)delaySec
{
    if (delaySec < 0.01) delaySec = 0.01;
    _deferredIDRScheduled = YES;
    _deferredIDRToken += 1;
    uint64_t token = _deferredIDRToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delaySec * (double)NSEC_PER_SEC)),
                   _controlQueue,
                   ^{
        ZXVideoStreamer *strongSelf = weakSelf;
        if (!strongSelf) return;
        if (strongSelf->_deferredIDRToken != token ||
            strongSelf->_pipelineGeneration != generation ||
            !strongSelf->_encoder ||
            strongSelf->_subscribers.count == 0) {
            return;
        }
        double now = zxStreamerNowSec();
        double elapsed = now - strongSelf->_lastForcedIDRSec;
        if (elapsed < kZXMinForcedIDRIntervalSec) {
            [strongSelf scheduleDeferredIDRLockedForGeneration:generation
                                                      delaySec:(kZXMinForcedIDRIntervalSec - elapsed)];
            return;
        }
        strongSelf->_deferredIDRScheduled = NO;
        strongSelf->_lastForcedIDRSec = now;
        [strongSelf->_encoder requestKeyFrame];
    });
}

- (void)requestCoalescedIDRForce:(BOOL)immediate generation:(uint64_t)generation
{
    dispatch_async(_controlQueue, ^{
        if (!_encoder || generation != _pipelineGeneration || _subscribers.count == 0) return;
        double now = zxStreamerNowSec();
        double elapsed = now - _lastForcedIDRSec;
        if (immediate || elapsed >= kZXMinForcedIDRIntervalSec) {
            _lastForcedIDRSec = now;
            _deferredIDRScheduled = NO;
            _deferredIDRToken += 1; // Invalidate any pending deferred timer
            [_encoder requestKeyFrame];
            return;
        }
        if (!_deferredIDRScheduled) {
            [self scheduleDeferredIDRLockedForGeneration:generation
                                                delaySec:(kZXMinForcedIDRIntervalSec - elapsed)];
        }
    });
}

- (dispatch_block_t)subscribeFD:(int)fd
                        rawArgs:(const char *)rawArgs
                  rawArgsLength:(size_t)rawArgsLength
           closeConnectionBlock:(dispatch_block_t)closeConnectionBlock
                fdReleasedBlock:(dispatch_block_t)fdReleasedBlock
                requestIDRBlock:(dispatch_block_t *)outRequestIDRBlock
                   errorMessage:(NSString **)outErrorMessage
{
    ZXVideoStreamConfig cfg;
    NSString *parseErr = nil;
    if (!zxVideoParseRequest(rawArgs, rawArgsLength, &cfg, &parseErr)) {
        if (outErrorMessage) *outErrorMessage = parseErr ?: @"Invalid video stream parameters";
        return nil;
    }

    // Always fetch a fresh snapshot outside _controlQueue so a stream opened
    // after an idle period reflects the current display orientation and state.
    ZXDisplaySnapshot snapshot = zxDisplayStateRefreshNow();
    if (!snapshot.valid || snapshot.surfaceWidth <= 0 || snapshot.surfaceHeight <= 0) {
        if (outErrorMessage) *outErrorMessage = @"Display geometry unavailable";
        return nil;
    }

    __block dispatch_block_t cancelBlock = nil;
    __block dispatch_block_t clientIDRBlock = nil;
    __block NSString *subscribeError = nil;

    dispatch_sync(_controlQueue, ^{
        if (_subscribers.count >= kZXMaxVideoSubscribers) {
            subscribeError = @"Video subscriber limit reached";
            return;
        }
        if (_hasActiveConfig && !zxVideoConfigEqual(&_activeConfig, &cfg)) {
            subscribeError = @"Active video stream has incompatible settings";
            return;
        }

        if (!_hasActiveConfig) {
            _pipelineGeneration += 1;
            uint64_t pipelineGen = _pipelineGeneration;
            __weak typeof(self) weakSelf = self;
            ZXVideoEncoder *encoder = [[ZXVideoEncoder alloc] initWithConfig:cfg
                                                                frameHandler:^(ZXEncodedVideoFrame *frame) {
                [weakSelf fanoutEncodedFrame:frame generation:pipelineGen];
            }];
            encoder.onFatalError = ^(NSString *fatalMsg) {
                NSLog(@"### ZXVideoStreamer closing active stream due to encoder fatal error: %@", fatalMsg);
                ZXVideoStreamer *strongSelf = weakSelf;
                if (!strongSelf) return;
                dispatch_async(strongSelf->_controlQueue, ^{
                    if (strongSelf->_pipelineGeneration == pipelineGen) {
                        [strongSelf disconnectAllSubscribersLocked];
                    }
                });
            };
            NSString *encoderErr = nil;
            if (!encoder || ![encoder prepareForSnapshot:snapshot errorMessage:&encoderErr]) {
                [encoder invalidate];
                subscribeError = encoderErr ?: @"Video encoder unavailable";
                return;
            }

            ZXCaptureEngine *engine = [[ZXCaptureEngine alloc] initWithTargetFPS:[self effectiveFPSForConfigLocked:cfg]
                                                                    frameHandler:^(ZXCaptureSlot *slot,
                                                                                   ZXDisplaySnapshot snap,
                                                                                   uint64_t ptsUs,
                                                                                   dispatch_block_t releaseSlot) {
                [encoder encodePixelBuffer:slot.pixelBuffer
                                  snapshot:snap
                                     ptsUs:ptsUs
                              releaseInput:releaseSlot];
            }];
            if (!engine) {
                [encoder invalidate];
                subscribeError = @"Unable to initialize video capture engine";
                return;
            }
            engine.onDropBlock = ^(BOOL isCapturePool) {
                [encoder recordDrop:isCapturePool ? ZXVideoDropCapturePool : ZXVideoDropGeometryTransition];
            };

            _encoder = encoder;
            _captureEngine = engine;
            _activeConfig = cfg;
            _hasActiveConfig = YES;
            [self startSystemMonitorsLocked];
        }

        uint64_t activeGen = _pipelineGeneration;
        ZXVideoEncoder *activeEncoder = _encoder;
        int outW = 0;
        int outH = 0;
        uint8_t rotationCW = 0;
        [_encoder computeOutputGeometryForSnapshot:snapshot
                                          outWidth:&outW
                                         outHeight:&outH
                                     outRotationCW:&rotationCW];
        NSData *acceptHeader = zxVideoAcceptanceHeaderData(&cfg,
                                                           outW,
                                                           outH,
                                                           (uint8_t)snapshot.orientation,
                                                           rotationCW);
        if (!acceptHeader) {
            [self stopPipelineIfIdleLocked];
            subscribeError = @"Unable to build video acceptance header";
            return;
        }

        __weak typeof(self) weakSelf = self;
        __block ZXVideoTCPSink *sinkRef = nil;
        ZXVideoTCPSink *sink = [[ZXVideoTCPSink alloc] initWithFD:fd
                                                            codec:cfg.codec
                                                 acceptanceHeader:acceptHeader
                                                   requestIDRBlock:^{
            [activeEncoder recordDrop:ZXVideoDropTCPBackpressure];
            [weakSelf requestCoalescedIDRForce:NO generation:activeGen];
        }
                                                     onCloseBlock:^{
            ZXVideoStreamer *strongSelf = weakSelf;
            ZXVideoTCPSink *closingSink = sinkRef;
            if (strongSelf && closingSink) {
                dispatch_async(strongSelf->_controlQueue, ^{
                    [strongSelf->_subscribers removeObjectIdenticalTo:closingSink];
                    [strongSelf stopPipelineIfIdleLocked];
                });
            }
            if (closeConnectionBlock) {
                closeConnectionBlock();
            }
        }
                                                  fdReleasedBlock:fdReleasedBlock];
        if (!sink) {
            [self stopPipelineIfIdleLocked];
            subscribeError = @"Unable to initialize video stream sink";
            return;
        }
        sinkRef = sink;

        BOOL wasEmpty = (_subscribers.count == 0);
        [_subscribers addObject:sink];
        [sink start];

        if (wasEmpty) {
            [_captureEngine start];
        }
        // Immediately request an IDR so the joining viewer starts decoding right away.
        _lastForcedIDRSec = zxStreamerNowSec();
        _deferredIDRScheduled = NO;
        _deferredIDRToken += 1; // Invalidate any pending deferred timer
        [_encoder requestKeyFrame];

        if (cfg.codec == ZXVideoCodecH264) {
            clientIDRBlock = ^{
                [weakSelf requestCoalescedIDRForce:NO generation:activeGen];
            };
        } else {
            clientIDRBlock = ^{};
        }

        cancelBlock = ^{
            [sink close];
        };
    });

    if (subscribeError) {
        if (outErrorMessage) *outErrorMessage = subscribeError;
        return nil;
    }
    if (outRequestIDRBlock) {
        *outRequestIDRBlock = clientIDRBlock;
    }
    return cancelBlock;
}

@end

dispatch_block_t zxVideoSubscribeTCPClient(int fd,
                                           const char *rawArgs,
                                           size_t rawArgsLength,
                                           dispatch_block_t closeConnectionBlock,
                                           dispatch_block_t fdReleasedBlock,
                                           dispatch_block_t *outRequestIDRBlock,
                                           NSString **outErrorMessage)
{
    return [[ZXVideoStreamer sharedStreamer] subscribeFD:fd
                                                 rawArgs:rawArgs
                                           rawArgsLength:rawArgsLength
                                    closeConnectionBlock:closeConnectionBlock
                                         fdReleasedBlock:fdReleasedBlock
                                         requestIDRBlock:outRequestIDRBlock
                                            errorMessage:outErrorMessage];
}
