#include "ScreenMatch.h"
#include "Screen.h"
#import <UIKit/UIKit.h>
#import "ScreenSearch.h"
#import "ScreenPixels.h"

CGRect screenMatchFromRawData(UInt8 *eventData, NSError **error)
{
    NSArray *data = [[NSString stringWithUTF8String:(const char *)eventData] componentsSeparatedByString:@";;"];
    NSString *templatePath = data[0];
    int maxTryTimes = 2;
    float acceptableValue = 0.8;
    float scaleRation = 0.8;
    if ([data count] == 4)
    {
        maxTryTimes = [data[1] intValue];
        acceptableValue = [data[2] floatValue];
        scaleRation = [data[3] floatValue];
    }
    else if ([data count] != 1)
    {
        *error = [NSError errorWithDomain:@"com.zjx.zxtouchsp" code:999 userInfo:@{NSLocalizedDescriptionKey:@"-1;;The data format should be \"template_path[;;max_try_times;;acceptable_value;;scaleRation]\"\r\n"}];
        return CGRect();
    }
    return [ScreenMatch matchCurrentScreenWithTemplate:templatePath maxTryTimes:maxTryTimes acceptableValue:acceptableValue scaleRation:scaleRation error:error];
}

static NSError *imageSearchError(NSString *message) {
    return [NSError errorWithDomain:@"com.zjx.zxtouchsp" code:999
                           userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"-1;;%@\r\n", message]}];
}

// Searching takes about 24 bytes for every pixel, in the same process as the
// home screen. This is well above the biggest iPad screen.
static BOOL isTooBig(CGImageRef image) { return CGImageGetWidth(image) * CGImageGetHeight(image) > 8000000; }

// Returns the number of hits, or -1 with an error.
// A reach of 0 looks for it turned to any angle. Looks inside another picture
// instead of on the screen when there is one.
static int findImageOnScreen(NSString *path, NSString *picture, float threshold, double reach, int limit, ZXSearchArea area,
                             ZXImageHit *hits, float *best, NSError **error)
{
    UIImage *file = [UIImage imageWithContentsOfFile:path];
    if (!file.CGImage) {
        BOOL exists = [[NSFileManager defaultManager] fileExistsAtPath:path];
        *error = imageSearchError([NSString stringWithFormat:exists ? @"Not an image ZXTouch can open: %@" : @"Image not found: %@", path]);
        return -1;
    }
    CGImageRef screen = NULL;
    NSString *big = isTooBig(file.CGImage) ? path : nil;
    if (picture.length) {
        screen = CGImageRetain([UIImage imageWithContentsOfFile:picture].CGImage);
        if (screen && isTooBig(screen)) big = picture;
        if (!screen) {
            *error = imageSearchError([NSString stringWithFormat:@"Unable to open the picture to look in: %@", picture]);
            return -1;
        }
    }
    if (big) {
        CGImageRelease(screen);
        *error = imageSearchError([NSString stringWithFormat:@"This picture is too big to search. Make it about the size of the screen: %@", big]);
        return -1;
    }
    size_t width = 0, height = 0, imageWidth = 0, imageHeight = 0;
    uint8_t *image = zxCopyPixels(file.CGImage, &imageWidth, &imageHeight);
    if (!screen) screen = [Screen createScreenShotCGImageRef];
    uint8_t *pixels = screen ? zxCopyPixels(screen, &width, &height) : NULL;
    CGImageRelease(screen);
    if (!image || !pixels) {
        free(image);
        free(pixels);
        *error = imageSearchError(@"Unable to capture the screen for the image search.");
        return -1;
    }
    int count = reach > 0
        ? zxFindImage(pixels, (int)width, (int)height, area, image, (int)imageWidth, (int)imageHeight, threshold, reach, limit, hits, best)
        : zxFindTurnedImage(pixels, (int)width, (int)height, area, image, (int)imageWidth, (int)imageHeight, threshold, limit, hits, best);
    free(image);
    free(pixels);
    if (count == ZX_SEARCH_FLAT_IMAGE) {
        *error = imageSearchError(@"This image is all one color, so there is nothing to recognize. Use find_color instead.");
        return -1;
    }
    if (count == ZX_SEARCH_FLAT_MIDDLE) {
        *error = imageSearchError(@"The middle of this image is all one color. A turned search only compares the middle, so cut out a part with something in the center.");
        return -1;
    }
    if (count < 0) {
        *error = imageSearchError(@"Not enough memory for the image search.");
        return -1;
    }
    return count;
}

// path;;other sizes (0 or 1), or 2 for turned;;threshold;;limit;;x;;y;;width;;height[;;picture to look in]
NSString *screenMatchesFromRawData(UInt8 *eventData, NSError **error)
{
    NSArray<NSString *> *data = [[NSString stringWithUTF8String:(const char *)eventData] componentsSeparatedByString:@";;"];
    if (data.count != 8 && data.count != 9) return nil;

    float best = 0;
    ZXImageHit hits[ZX_SEARCH_MAX_HITS];
    int count = findImageOnScreen(data[0], data.count > 8 ? data[8] : nil, data[2].floatValue,
                                  data[1].intValue == 2 ? 0 : data[1].intValue == 1 ? 1.6 : 1,
                                  MIN(data[3].intValue, ZX_SEARCH_MAX_HITS),
                                  (ZXSearchArea){data[4].intValue, data[5].intValue, data[6].intValue, data[7].intValue},
                                  hits, &best, error);
    if (count < 0) return nil;
    NSMutableArray *found = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        [found addObject:[NSString stringWithFormat:@"%d,,%d,,%d,,%d,,%.3f,,%.1f", hits[i].x, hits[i].y, hits[i].width, hits[i].height, hits[i].score, hits[i].angle]];
    }
    return [found componentsJoinedByString:@";;"];
}

@implementation ScreenMatch

// mtt and sr say how far the size may be off: each try goes one step further up and down.
+ (CGRect)matchCurrentScreenWithTemplate:(NSString*)templatePath maxTryTimes:(int)mtt acceptableValue:(float)av scaleRation:(float)sr error:(NSError**)err {
    if (!(sr > 0.05f && sr < 1)) sr = 0.8f;
    double reach = MIN(pow(1 / sr, MAX(0, MIN(mtt, 8))), 4);
    float best = 0;
    ZXImageHit hit;
    int count = findImageOnScreen(templatePath, nil, av, reach, 1, (ZXSearchArea){0, 0, 0, 0}, &hit, &best, err);
    if (count < 0) return CGRectZero;
    if (count == 0) {
        *err = imageSearchError([NSString stringWithFormat:@"image_match: no match found (best score: %.3f, required: %.3f)", best, av]);
        return CGRectZero;
    }
    return CGRectMake(hit.x, hit.y, hit.width, hit.height);
}

@end
