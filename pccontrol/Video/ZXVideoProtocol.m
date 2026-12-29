#import "ZXVideoProtocol.h"
#import <CoreFoundation/CoreFoundation.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

static BOOL zxParseStrictInt(NSString *value, long long minVal, long long maxVal, int *outValue)
{
    if (!value || value.length == 0) {
        return NO;
    }
    const char *utf8 = [value UTF8String];
    if (!utf8 || utf8[0] == '\0' || utf8[0] == ' ' || utf8[0] == '\t' || utf8[0] == '+') {
        return NO;
    }
    errno = 0;
    char *endPtr = NULL;
    long long parsed = strtoll(utf8, &endPtr, 10);
    if (errno != 0 || endPtr == utf8 || *endPtr != '\0') {
        return NO;
    }
    if (parsed < minVal || parsed > maxVal) {
        return NO;
    }
    if (outValue) {
        *outValue = (int)parsed;
    }
    return YES;
}

static BOOL zxParseTriState(NSString *value, ZXVideoTriState *outState)
{
    if ([value isEqualToString:@"auto"]) {
        if (outState) *outState = ZXVideoTriStateAuto;
        return YES;
    }
    if ([value isEqualToString:@"off"]) {
        if (outState) *outState = ZXVideoTriStateOff;
        return YES;
    }
    if ([value isEqualToString:@"on"]) {
        if (outState) *outState = ZXVideoTriStateOn;
        return YES;
    }
    return NO;
}

BOOL zxVideoParseRequest(const char *rawArgs, size_t rawArgsLength, ZXVideoStreamConfig *outConfig, NSString **outError)
{
    if (!outConfig) {
        return NO;
    }

    BOOL sawVersion = NO;
    BOOL sawCodec = NO;
    BOOL sawFps = NO;
    BOOL sawMaxDim = NO;
    BOOL sawBitrate = NO;
    BOOL sawQuality = NO;
    BOOL sawRotate = NO;
    BOOL sawProfile = NO;
    BOOL sawLLRC = NO;
    BOOL sawLTR = NO;
    BOOL sawRefs = NO;
    BOOL sawGop = NO;
    BOOL sawMaxQP = NO;
    BOOL sawVbrPeak = NO;
    BOOL sawDownsampling = NO;
    BOOL sawCaps = NO;

    ZXVideoStreamConfig cfg;
    memset(&cfg, 0, sizeof(cfg));
    cfg.version = kZXVideoProtocolVersion;
    cfg.codec = ZXVideoCodecH264;
    cfg.rotateMode = ZXVideoRotateAuto;
    cfg.fps = 0;
    cfg.maxDim = 0;
    cfg.bitrate = 4000000;
    cfg.quality = 75;
    cfg.profile = ZXVideoH264ProfileAuto;
    cfg.lowLatencyRateControl = ZXVideoTriStateAuto;
    cfg.enableLTR = ZXVideoTriStateAuto;
    cfg.referenceBufferCount = 0;
    cfg.gop = 0;
    cfg.maxQP = 0;
    cfg.vbrPeakPercent = 0;
    cfg.downsampling = ZXVideoDownsamplingAuto;
    cfg.requestCaps = NO;

    if (rawArgs && rawArgsLength > 0) {
        if (rawArgsLength > 1024) {
            if (outError) *outError = @"Video stream request exceeds maximum length";
            return NO;
        }
        if (memchr(rawArgs, '\0', rawArgsLength) != NULL) {
            if (outError) *outError = @"Malformed video stream parameters";
            return NO;
        }
        NSString *argString = [[NSString alloc] initWithBytes:rawArgs
                                                       length:rawArgsLength
                                                     encoding:NSASCIIStringEncoding];
        if (!argString) {
            if (outError) *outError = @"Malformed video stream parameters";
            return NO;
        }

        NSArray<NSString *> *parts = [argString componentsSeparatedByString:@";;"];
        for (NSString *part in parts) {
            if (part.length == 0) {
                if (outError) *outError = @"Empty parameter in video stream request";
                return NO;
            }
            NSRange eqRange = [part rangeOfString:@"="];
            if (eqRange.location == NSNotFound || eqRange.location == 0 || eqRange.location + 1 >= part.length) {
                if (outError) *outError = [NSString stringWithFormat:@"Malformed parameter: %@", part];
                return NO;
            }
            NSString *key = [part substringToIndex:eqRange.location];
            NSString *val = [part substringFromIndex:eqRange.location + 1];

            if ([key isEqualToString:@"v"]) {
                if (sawVersion) {
                    if (outError) *outError = @"Duplicate parameter: v";
                    return NO;
                }
                int v = 0;
                if (!zxParseStrictInt(val, 1, 1, &v)) {
                    if (outError) *outError = @"Unsupported video protocol version";
                    return NO;
                }
                cfg.version = (uint8_t)v;
                sawVersion = YES;
            } else if ([key isEqualToString:@"codec"]) {
                if (sawCodec) {
                    if (outError) *outError = @"Duplicate parameter: codec";
                    return NO;
                }
                if ([val isEqualToString:@"h264"]) {
                    cfg.codec = ZXVideoCodecH264;
                } else if ([val isEqualToString:@"mjpeg"]) {
                    cfg.codec = ZXVideoCodecMJPEG;
                } else {
                    if (outError) *outError = @"Unsupported video codec";
                    return NO;
                }
                sawCodec = YES;
            } else if ([key isEqualToString:@"fps"]) {
                if (sawFps) {
                    if (outError) *outError = @"Duplicate parameter: fps";
                    return NO;
                }
                if (!zxParseStrictInt(val, 1, 60, &cfg.fps)) {
                    if (outError) *outError = @"Invalid fps: expected 1-60";
                    return NO;
                }
                sawFps = YES;
            } else if ([key isEqualToString:@"max_dim"]) {
                if (sawMaxDim) {
                    if (outError) *outError = @"Duplicate parameter: max_dim";
                    return NO;
                }
                if (!zxParseStrictInt(val, 160, 4096, &cfg.maxDim)) {
                    if (outError) *outError = @"Invalid max_dim: expected 160-4096";
                    return NO;
                }
                sawMaxDim = YES;
            } else if ([key isEqualToString:@"bitrate"]) {
                if (sawBitrate) {
                    if (outError) *outError = @"Duplicate parameter: bitrate";
                    return NO;
                }
                if (!zxParseStrictInt(val, 100000, 50000000, &cfg.bitrate)) {
                    if (outError) *outError = @"Invalid bitrate: expected 100000-50000000";
                    return NO;
                }
                sawBitrate = YES;
            } else if ([key isEqualToString:@"quality"]) {
                if (sawQuality) {
                    if (outError) *outError = @"Duplicate parameter: quality";
                    return NO;
                }
                if (!zxParseStrictInt(val, 1, 100, &cfg.quality)) {
                    if (outError) *outError = @"Invalid quality: expected 1-100";
                    return NO;
                }
                sawQuality = YES;
            } else if ([key isEqualToString:@"rotate"]) {
                if (sawRotate) {
                    if (outError) *outError = @"Duplicate parameter: rotate";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.rotateMode = ZXVideoRotateAuto;
                } else if ([val isEqualToString:@"raw"]) {
                    cfg.rotateMode = ZXVideoRotateRaw;
                } else {
                    if (outError) *outError = @"Invalid rotate: expected auto or raw";
                    return NO;
                }
                sawRotate = YES;
            } else if ([key isEqualToString:@"profile"]) {
                if (sawProfile) {
                    if (outError) *outError = @"Duplicate parameter: profile";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.profile = ZXVideoH264ProfileAuto;
                } else if ([val isEqualToString:@"baseline"]) {
                    cfg.profile = ZXVideoH264ProfileBaseline;
                } else if ([val isEqualToString:@"constrained_baseline"]) {
                    cfg.profile = ZXVideoH264ProfileConstrainedBaseline;
                } else if ([val isEqualToString:@"main"]) {
                    cfg.profile = ZXVideoH264ProfileMain;
                } else if ([val isEqualToString:@"high"]) {
                    cfg.profile = ZXVideoH264ProfileHigh;
                } else if ([val isEqualToString:@"constrained_high"]) {
                    cfg.profile = ZXVideoH264ProfileConstrainedHigh;
                } else {
                    if (outError) *outError = @"Invalid profile: expected auto, baseline, constrained_baseline, main, high, or constrained_high";
                    return NO;
                }
                sawProfile = YES;
            } else if ([key isEqualToString:@"llrc"]) {
                if (sawLLRC) {
                    if (outError) *outError = @"Duplicate parameter: llrc";
                    return NO;
                }
                if (!zxParseTriState(val, &cfg.lowLatencyRateControl)) {
                    if (outError) *outError = @"Invalid llrc: expected auto, on, or off";
                    return NO;
                }
                sawLLRC = YES;
            } else if ([key isEqualToString:@"ltr"]) {
                if (sawLTR) {
                    if (outError) *outError = @"Duplicate parameter: ltr";
                    return NO;
                }
                if (!zxParseTriState(val, &cfg.enableLTR)) {
                    if (outError) *outError = @"Invalid ltr: expected auto, on, or off";
                    return NO;
                }
                sawLTR = YES;
            } else if ([key isEqualToString:@"refs"]) {
                if (sawRefs) {
                    if (outError) *outError = @"Duplicate parameter: refs";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.referenceBufferCount = 0;
                } else if (!zxParseStrictInt(val, 1, 8, &cfg.referenceBufferCount)) {
                    if (outError) *outError = @"Invalid refs: expected auto or 1-8";
                    return NO;
                }
                sawRefs = YES;
            } else if ([key isEqualToString:@"gop"]) {
                if (sawGop) {
                    if (outError) *outError = @"Duplicate parameter: gop";
                    return NO;
                }
                if (!zxParseStrictInt(val, 0, 600, &cfg.gop)) {
                    if (outError) *outError = @"Invalid gop: expected 0-600";
                    return NO;
                }
                sawGop = YES;
            } else if ([key isEqualToString:@"max_qp"]) {
                if (sawMaxQP) {
                    if (outError) *outError = @"Duplicate parameter: max_qp";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.maxQP = 0;
                } else if (!zxParseStrictInt(val, 10, 51, &cfg.maxQP)) {
                    if (outError) *outError = @"Invalid max_qp: expected auto or 10-51";
                    return NO;
                }
                sawMaxQP = YES;
            } else if ([key isEqualToString:@"vbr_peak"]) {
                if (sawVbrPeak) {
                    if (outError) *outError = @"Duplicate parameter: vbr_peak";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.vbrPeakPercent = 0;
                } else if (!zxParseStrictInt(val, 100, 300, &cfg.vbrPeakPercent)) {
                    if (outError) *outError = @"Invalid vbr_peak: expected auto or 100-300";
                    return NO;
                }
                sawVbrPeak = YES;
            } else if ([key isEqualToString:@"downsampling"]) {
                if (sawDownsampling) {
                    if (outError) *outError = @"Duplicate parameter: downsampling";
                    return NO;
                }
                if ([val isEqualToString:@"auto"]) {
                    cfg.downsampling = ZXVideoDownsamplingAuto;
                } else if ([val isEqualToString:@"average"]) {
                    cfg.downsampling = ZXVideoDownsamplingAverage;
                } else if ([val isEqualToString:@"decimate"]) {
                    cfg.downsampling = ZXVideoDownsamplingDecimate;
                } else {
                    if (outError) *outError = @"Invalid downsampling: expected auto, average, or decimate";
                    return NO;
                }
                sawDownsampling = YES;
            } else if ([key isEqualToString:@"caps"]) {
                if (sawCaps) {
                    if (outError) *outError = @"Duplicate parameter: caps";
                    return NO;
                }
                int capsVal = 0;
                if (!zxParseStrictInt(val, 0, 1, &capsVal)) {
                    if (outError) *outError = @"Invalid caps: expected 0 or 1";
                    return NO;
                }
                cfg.requestCaps = (capsVal != 0);
                sawCaps = YES;
            } else {
                if (outError) *outError = [NSString stringWithFormat:@"Unknown video parameter: %@", key];
                return NO;
            }
        }
    }

    if (cfg.codec == ZXVideoCodecH264 && sawQuality) {
        if (outError) *outError = @"quality parameter is only valid for mjpeg codec";
        return NO;
    }
    if (cfg.codec == ZXVideoCodecMJPEG) {
        if (sawBitrate) {
            if (outError) *outError = @"bitrate parameter is only valid for h264 codec";
            return NO;
        }
        if (sawProfile || sawLLRC || sawLTR || sawRefs || sawGop || sawMaxQP || sawVbrPeak) {
            if (outError) *outError = @"H.264 encoder parameters are only valid for h264 codec";
            return NO;
        }
    }

    if (!sawFps) {
        cfg.fps = (cfg.codec == ZXVideoCodecH264) ? 30 : 15;
    }
    if (!sawMaxDim) {
        cfg.maxDim = (cfg.codec == ZXVideoCodecH264) ? 1280 : 960;
    }

    *outConfig = cfg;
    return YES;
}

BOOL zxVideoConfigEqual(const ZXVideoStreamConfig *a, const ZXVideoStreamConfig *b)
{
    if (!a || !b) return NO;
    if (a->version != b->version ||
        a->codec != b->codec ||
        a->rotateMode != b->rotateMode ||
        a->fps != b->fps ||
        a->maxDim != b->maxDim ||
        a->downsampling != b->downsampling) {
        return NO;
    }
    if (a->codec == ZXVideoCodecH264) {
        return a->bitrate == b->bitrate &&
               a->profile == b->profile &&
               a->lowLatencyRateControl == b->lowLatencyRateControl &&
               a->enableLTR == b->enableLTR &&
               a->referenceBufferCount == b->referenceBufferCount &&
               a->gop == b->gop &&
               a->maxQP == b->maxQP &&
               a->vbrPeakPercent == b->vbrPeakPercent;
    }
    return a->quality == b->quality;
}

NSString *zxVideoMimeType(ZXVideoCodec codec)
{
    return (codec == ZXVideoCodecMJPEG) ? @"video/mjpeg" : @"video/h264";
}

const char *zxVideoH264ProfileName(ZXVideoH264Profile profile)
{
    switch (profile) {
        case ZXVideoH264ProfileAuto: return "auto";
        case ZXVideoH264ProfileBaseline: return "baseline";
        case ZXVideoH264ProfileConstrainedBaseline: return "constrained_baseline";
        case ZXVideoH264ProfileMain: return "main";
        case ZXVideoH264ProfileHigh: return "high";
        case ZXVideoH264ProfileConstrainedHigh: return "constrained_high";
    }
    return "unknown";
}

const char *zxVideoTriStateName(ZXVideoTriState state)
{
    switch (state) {
        case ZXVideoTriStateAuto: return "auto";
        case ZXVideoTriStateOff: return "off";
        case ZXVideoTriStateOn: return "on";
    }
    return "unknown";
}

const char *zxVideoDownsamplingName(ZXVideoDownsamplingMode mode)
{
    switch (mode) {
        case ZXVideoDownsamplingAuto: return "auto";
        case ZXVideoDownsamplingAverage: return "average";
        case ZXVideoDownsamplingDecimate: return "decimate";
    }
    return "unknown";
}

NSData *zxVideoAcceptanceHeaderData(const ZXVideoStreamConfig *config,
                                    int width,
                                    int height,
                                    uint8_t orientation,
                                    uint8_t rotationCW)
{
    if (config->requestCaps) {
        NSString *caps = (config->codec == ZXVideoCodecH264) ? @"idr" : @"none";
        NSString *line = [NSString stringWithFormat:@"0;;%@;;%u;;%u;;%d;;%d;;%d;;%u;;%u;;caps=%@\r\n",
                          zxVideoMimeType(config->codec),
                          (unsigned)config->version,
                          (unsigned)kZXVideoFrameHeaderSize,
                          width,
                          height,
                          config->fps,
                          (unsigned)orientation,
                          (unsigned)(rotationCW & 3u),
                          caps];
        return [line dataUsingEncoding:NSASCIIStringEncoding];
    }

    NSString *line = [NSString stringWithFormat:@"0;;%@;;%u;;%u;;%d;;%d;;%d;;%u;;%u\r\n",
                      zxVideoMimeType(config->codec),
                      (unsigned)config->version,
                      (unsigned)kZXVideoFrameHeaderSize,
                      width,
                      height,
                      config->fps,
                      (unsigned)orientation,
                      (unsigned)(rotationCW & 3u)];
    return [line dataUsingEncoding:NSASCIIStringEncoding];
}

void zxVideoSerializeFrameHeader(uint8_t outHeader[32],
                                 uint8_t flags,
                                 uint16_t width,
                                 uint16_t height,
                                 uint8_t orientation,
                                 ZXVideoCodec codec,
                                 uint8_t rotationCW,
                                 uint64_t ptsUs,
                                 uint32_t payloadLength,
                                 uint32_t sequence)
{
    outHeader[0] = 'Z';
    outHeader[1] = 'X';
    outHeader[2] = 'V';
    outHeader[3] = 'F';
    outHeader[4] = kZXVideoProtocolVersion;
    outHeader[5] = flags;

    uint16_t hdrSizeBE = CFSwapInt16HostToBig(kZXVideoFrameHeaderSize);
    uint16_t widthBE = CFSwapInt16HostToBig(width);
    uint16_t heightBE = CFSwapInt16HostToBig(height);
    memcpy(outHeader + 6, &hdrSizeBE, 2);
    memcpy(outHeader + 8, &widthBE, 2);
    memcpy(outHeader + 10, &heightBE, 2);

    outHeader[12] = orientation;
    outHeader[13] = (uint8_t)codec;
    outHeader[14] = (uint8_t)(rotationCW & 3u);
    outHeader[15] = 0;

    uint64_t ptsBE = CFSwapInt64HostToBig(ptsUs);
    uint32_t lenBE = CFSwapInt32HostToBig(payloadLength);
    uint32_t seqBE = CFSwapInt32HostToBig(sequence);
    memcpy(outHeader + 16, &ptsBE, 8);
    memcpy(outHeader + 24, &lenBE, 4);
    memcpy(outHeader + 28, &seqBE, 4);
}
