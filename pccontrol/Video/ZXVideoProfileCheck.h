#ifndef ZX_VIDEO_PROFILE_CHECK_H
#define ZX_VIDEO_PROFILE_CHECK_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// Mirror ZXVideoH264Profile enum values for pure-C testability without Foundation.
enum {
    ZX_H264_PROFILE_AUTO = 0,
    ZX_H264_PROFILE_BASELINE = 1,
    ZX_H264_PROFILE_CONSTRAINED_BASELINE = 2,
    ZX_H264_PROFILE_MAIN = 3,
    ZX_H264_PROFILE_HIGH = 4,
    ZX_H264_PROFILE_CONSTRAINED_HIGH = 5,
};

// Returns true if a VideoToolbox ProfileLevel CFString (UTF-8) matches the
// requested profile, accepting both AutoLevel and concrete levels (e.g.
// "H264_High_AutoLevel" or "H264_High_4_0" for ZX_H264_PROFILE_HIGH) while
// strictly distinguishing Baseline vs ConstrainedBaseline and High vs ConstrainedHigh.
static inline bool zxVideoVTProfileStringMatchesC(uint8_t requestedProfile, const char *actualProfileUTF8)
{
    if (requestedProfile == ZX_H264_PROFILE_AUTO) {
        return true;
    }
    if (!actualProfileUTF8 || actualProfileUTF8[0] == '\0') {
        return false;
    }

    const char *prefix = NULL;
    switch (requestedProfile) {
        case ZX_H264_PROFILE_BASELINE:
            prefix = "H264_Baseline_";
            break;
        case ZX_H264_PROFILE_CONSTRAINED_BASELINE:
            prefix = "H264_ConstrainedBaseline_";
            break;
        case ZX_H264_PROFILE_MAIN:
            prefix = "H264_Main_";
            break;
        case ZX_H264_PROFILE_HIGH:
            prefix = "H264_High_";
            break;
        case ZX_H264_PROFILE_CONSTRAINED_HIGH:
            prefix = "H264_ConstrainedHigh_";
            break;
        default:
            return false;
    }

    size_t prefixLen = strlen(prefix);
    if (strncmp(actualProfileUTF8, prefix, prefixLen) != 0) {
        return false;
    }
    // Must have a non-empty level suffix ("AutoLevel", "3_1", "4_0", etc.).
    return actualProfileUTF8[prefixLen] != '\0';
}

// Verifies raw SPS NAL bytes (starting at NAL header byte, nal_unit_type == 7)
// against the requested H.264 profile, checking both profile_idc and
// constraint_set_flags per ITU-T H.264 Annex A.2:
// - Baseline:            profile_idc == 66
// - ConstrainedBaseline: profile_idc == 66 && constraint_set1_flag (0x40) == 1
// - Main:                profile_idc == 77
// - High:                profile_idc == 100
// - ConstrainedHigh:     profile_idc == 100 && constraint_set4_flag (0x08) == 1
//                                           && constraint_set5_flag (0x04) == 1
static inline bool zxVideoSPSMatchesProfileC(uint8_t requestedProfile,
                                             uint8_t spsProfileIdc,
                                             uint8_t spsConstraintFlags)
{
    switch (requestedProfile) {
        case ZX_H264_PROFILE_AUTO:
            return true;
        case ZX_H264_PROFILE_BASELINE:
            return spsProfileIdc == 66;
        case ZX_H264_PROFILE_CONSTRAINED_BASELINE:
            return spsProfileIdc == 66 && (spsConstraintFlags & 0x40u) != 0;
        case ZX_H264_PROFILE_MAIN:
            return spsProfileIdc == 77;
        case ZX_H264_PROFILE_HIGH:
            return spsProfileIdc == 100;
        case ZX_H264_PROFILE_CONSTRAINED_HIGH:
            return spsProfileIdc == 100 && (spsConstraintFlags & 0x0Cu) == 0x0Cu;
        default:
            return false;
    }
}

#endif
