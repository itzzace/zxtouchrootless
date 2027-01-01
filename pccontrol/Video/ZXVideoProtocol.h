#ifndef ZX_VIDEO_PROTOCOL_H
#define ZX_VIDEO_PROTOCOL_H

#import <Foundation/Foundation.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

static const uint8_t kZXVideoProtocolVersion = 1;
static const uint16_t kZXVideoFrameHeaderSize = 32;
static const uint32_t kZXVideoMaxPayloadBytes = 16u * 1024u * 1024u;

typedef NS_ENUM(uint8_t, ZXVideoCodec) {
    ZXVideoCodecH264 = 1,
    ZXVideoCodecMJPEG = 2,
};

typedef NS_ENUM(uint8_t, ZXVideoRotateMode) {
    ZXVideoRotateAuto = 0, // Rotate on device into upright display coordinates
    ZXVideoRotateRaw = 1,  // Keep raw hardware surface orientation + send rotation_cw
};

typedef NS_ENUM(uint8_t, ZXVideoH264Profile) {
    ZXVideoH264ProfileAuto = 0,
    ZXVideoH264ProfileBaseline = 1,
    ZXVideoH264ProfileConstrainedBaseline = 2,
    ZXVideoH264ProfileMain = 3,
    ZXVideoH264ProfileHigh = 4,
    ZXVideoH264ProfileConstrainedHigh = 5,
};

typedef NS_ENUM(uint8_t, ZXVideoTriState) {
    ZXVideoTriStateAuto = 0,
    ZXVideoTriStateOff = 1,
    ZXVideoTriStateOn = 2,
};

typedef NS_ENUM(uint8_t, ZXVideoDownsamplingMode) {
    ZXVideoDownsamplingAuto = 0,
    ZXVideoDownsamplingAverage = 1,
    ZXVideoDownsamplingDecimate = 2,
};

typedef NS_OPTIONS(uint8_t, ZXVideoFrameFlags) {
    ZXVideoFrameFlagKeyframe = 0x01,
    ZXVideoFrameFlagConfig = 0x02,
    ZXVideoFrameFlagOrientation = 0x04,
    ZXVideoFrameFlagDiscontinuity = 0x08,
};

typedef struct {
    uint8_t version;
    ZXVideoCodec codec;
    ZXVideoRotateMode rotateMode;
    int fps;
    int maxDim;
    int bitrate;
    int quality;

    // H.264 VideoToolbox options (0 = auto / preserve legacy defaults)
    ZXVideoH264Profile profile;
    ZXVideoTriState lowLatencyRateControl; // llrc=auto|on|off
    ZXVideoTriState enableLTR;             // ltr=auto|on|off
    int referenceBufferCount;              // refs=auto (0) or 1..8
    int gop;                               // gop=0 (auto: fps*2) or 1..600 frames
    int maxQP;                             // max_qp=auto (0) or 10..51
    int vbrPeakPercent;                    // vbr_peak=auto (0) or 100..300
    ZXVideoDownsamplingMode downsampling;  // downsampling=auto|average|decimate

    // Per-subscriber handshake option (does not affect encoder equality)
    BOOL requestCaps;                      // caps=1 -> append 10th field "caps=..."
} ZXVideoStreamConfig;

BOOL zxVideoParseRequest(const char *rawArgs, size_t rawArgsLength, ZXVideoStreamConfig *outConfig, NSString **outError);
BOOL zxVideoConfigEqual(const ZXVideoStreamConfig *a, const ZXVideoStreamConfig *b);
NSString *zxVideoMimeType(ZXVideoCodec codec);
const char *zxVideoH264ProfileName(ZXVideoH264Profile profile);
const char *zxVideoTriStateName(ZXVideoTriState state);
const char *zxVideoDownsamplingName(ZXVideoDownsamplingMode mode);
NSData *zxVideoAcceptanceHeaderData(const ZXVideoStreamConfig *config,
                                    int width,
                                    int height,
                                    uint8_t orientation,
                                    uint8_t rotationCW);

void zxVideoSerializeFrameHeader(uint8_t outHeader[32],
                                 uint8_t flags,
                                 uint16_t width,
                                 uint16_t height,
                                 uint8_t orientation,
                                 ZXVideoCodec codec,
                                 uint8_t rotationCW,
                                 uint64_t ptsUs,
                                 uint32_t payloadLength,
                                 uint32_t sequence);

#ifdef __cplusplus
}
#endif

#endif
