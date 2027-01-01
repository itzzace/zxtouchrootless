#ifndef ZX_SCREEN_PIXELS_H
#define ZX_SCREEN_PIXELS_H

#import <CoreGraphics/CoreGraphics.h>
#include <stdint.h>
#include <stdlib.h>

// RGBA, 4 bytes per pixel, no row padding. The caller frees it.
static inline uint8_t *zxCopyPixels(CGImageRef image, size_t *width, size_t *height) {
    *width = CGImageGetWidth(image);
    *height = CGImageGetHeight(image);
    if (*width == 0 || *height == 0) return NULL;
    uint8_t *pixels = (uint8_t *)calloc(*width * *height, 4);
    if (!pixels) return NULL;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixels, *width, *height, 8, *width * 4, space,
                                                 (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (!context) {
        free(pixels);
        return NULL;
    }
    CGContextDrawImage(context, CGRectMake(0, 0, *width, *height), image);
    CGContextRelease(context);
    return pixels;
}

#endif
