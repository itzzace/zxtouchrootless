#include <assert.h>
#include <stdio.h>
#include "../pccontrol/Video/ZXVideoProfileCheck.h"

int main(void)
{
    // 1. VideoToolbox ProfileLevel string matching (AutoLevel + concrete levels + NULL/errors)
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_AUTO, NULL));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_AUTO, ""));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_AUTO, "H264_High_AutoLevel"));

    // Explicit profiles MUST reject NULL, empty, and missing level suffix
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, NULL));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, ""));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_High_"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, NULL));

    // Same profile accepts both AutoLevel and concrete levels
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_BASELINE, "H264_Baseline_AutoLevel"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_BASELINE, "H264_Baseline_3_1"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_BASELINE, "H264_Baseline_4_1"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_BASELINE, "H264_ConstrainedBaseline_AutoLevel"));

    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, "H264_ConstrainedBaseline_AutoLevel"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, "H264_ConstrainedBaseline_3_2"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, "H264_Baseline_AutoLevel"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, "H264_High_AutoLevel"));

    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_MAIN, "H264_Main_AutoLevel"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_MAIN, "H264_Main_4_0"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_MAIN, "H264_High_4_0"));

    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_High_AutoLevel"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_High_4_0"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_High_5_1"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_ConstrainedHigh_AutoLevel"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_HIGH, "H264_Main_AutoLevel"));

    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_HIGH, "H264_ConstrainedHigh_AutoLevel"));
    assert(zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_HIGH, "H264_ConstrainedHigh_4_0"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_HIGH, "H264_High_AutoLevel"));
    assert(!zxVideoVTProfileStringMatchesC(ZX_H264_PROFILE_CONSTRAINED_HIGH, "H264_High_4_0"));

    // 2. SPS profile_idc + constraint_set_flags verification
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_AUTO, 100, 0x00));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_AUTO, 66, 0xE0));

    // Constrained Baseline requires profile_idc=66 AND constraint_set1_flag (0x40)
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 66, 0xE0));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 66, 0x40));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 66, 0x00));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 66, 0x80));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 77, 0x40));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_BASELINE, 100, 0xE0));

    // Baseline requires profile_idc=66
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_BASELINE, 66, 0x00));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_BASELINE, 66, 0xE0));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_BASELINE, 77, 0x00));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_BASELINE, 100, 0x00));

    // Main requires profile_idc=77
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_MAIN, 77, 0x00));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_MAIN, 77, 0x40));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_MAIN, 66, 0xE0));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_MAIN, 100, 0x00));

    // High requires profile_idc=100
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_HIGH, 100, 0x00));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_HIGH, 100, 0x0C));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_HIGH, 77, 0x00));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_HIGH, 66, 0xE0));

    // Constrained High requires profile_idc=100 AND constraint_set4_flag (0x08) AND constraint_set5_flag (0x04)
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 100, 0x0C));
    assert(zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 100, 0x0E));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 100, 0x00));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 100, 0x08));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 100, 0x04));
    assert(!zxVideoSPSMatchesProfileC(ZX_H264_PROFILE_CONSTRAINED_HIGH, 77, 0x0C));

    printf("video_profile_check: OK\n");
    return 0;
}
