#ifndef ZX_SCREEN_SEARCH_H
#define ZX_SCREEN_SEARCH_H

// Finds images and color patterns in a screenshot. Plain C so the tests can
// run it on a Mac. Images are RGBA, 4 bytes per pixel, no row padding.

#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef struct { int x, y, width, height; } ZXSearchArea;
typedef struct { int x, y, width, height; float score, angle; } ZXImageHit;
typedef struct { int red, green, blue, dx, dy; } ZXColorPoint;
typedef struct { int x, y; } ZXColorHit;

#define ZX_SEARCH_MAX_HITS 100
#define ZX_SEARCH_NO_MEMORY -1
#define ZX_SEARCH_FLAT_IMAGE -2
#define ZX_SEARCH_FLAT_MIDDLE -3

// Cuts the area to the screen. A width or height of 0 means "up to the edge".
static inline bool zxClampArea(ZXSearchArea *area, int width, int height) {
    if (area->x < 0 || area->y < 0 || area->x >= width || area->y >= height) return false;
    if (area->width <= 0 || area->width > width - area->x) area->width = width - area->x;
    if (area->height <= 0 || area->height > height - area->y) area->height = height - area->y;
    return true;
}

#pragma mark - Colors

static inline bool zxPixelIs(const uint8_t *pixel, const ZXColorPoint *color, int tolerance) {
    return abs(pixel[0] - color->red) <= tolerance &&
           abs(pixel[1] - color->green) <= tolerance &&
           abs(pixel[2] - color->blue) <= tolerance;
}

// Every point has to match at its offset from the first one. The first point
// stays inside the area, the others only have to be on the screen. Hits are at
// least `spacing` pixels apart, so one button is not reported hundreds of times.
static int zxFindColors(const uint8_t *screen, int width, int height, ZXSearchArea area,
                        const ZXColorPoint *points, int pointCount, int tolerance,
                        int spacing, int limit, ZXColorHit *hits) {
    int count = 0;
    if (pointCount < 1 || limit < 1 || !zxClampArea(&area, width, height)) return 0;
    for (int y = area.y; y < area.y + area.height; y++) {
        const uint8_t *row = screen + (size_t)y * width * 4;
        for (int x = area.x; x < area.x + area.width; x++) {
            if (!zxPixelIs(row + (size_t)x * 4, &points[0], tolerance)) continue;
            bool matches = true;
            for (int i = 1; i < pointCount && matches; i++) {
                long px = (long)x + points[i].dx, py = (long)y + points[i].dy;
                matches = px >= 0 && py >= 0 && px < width && py < height &&
                          zxPixelIs(screen + ((size_t)py * width + px) * 4, &points[i], tolerance);
            }
            if (!matches) continue;
            int skipTo = -1;
            for (int i = 0; i < count && skipTo < 0; i++) {
                if (abs(hits[i].x - x) < spacing && abs(hits[i].y - y) < spacing) skipTo = hits[i].x + spacing;
            }
            if (skipTo >= 0) {
                x = skipTo - 1;
                continue;
            }
            hits[count++] = (ZXColorHit){x, y};
            if (count == limit) return count;
        }
    }
    return count;
}

#pragma mark - Images

typedef struct {
    int width, height;
    float *gray;
    double *sum, *squares;      // running totals, (width + 1) * (height + 1)
} ZXGray;

static void zxFreeGray(ZXGray *image) {
    free(image->gray);
    free(image->sum);
    free(image->squares);
    memset(image, 0, sizeof(*image));
}

static bool zxAddTotals(ZXGray *image) {
    size_t stride = (size_t)image->width + 1;
    image->sum = (double *)calloc(stride * (image->height + 1), sizeof(double));
    image->squares = (double *)calloc(stride * (image->height + 1), sizeof(double));
    if (!image->sum || !image->squares) return false;
    for (int y = 0; y < image->height; y++) {
        double sum = 0, squares = 0;
        for (int x = 0; x < image->width; x++) {
            double value = image->gray[(size_t)y * image->width + x];
            sum += value;
            squares += value * value;
            size_t at = (size_t)(y + 1) * stride + x + 1;
            image->sum[at] = image->sum[at - stride] + sum;
            image->squares[at] = image->squares[at - stride] + squares;
        }
    }
    return true;
}

static inline double zxTotal(const double *totals, int imageWidth, int x, int y, int w, int h) {
    size_t stride = (size_t)imageWidth + 1;
    const double *top = totals + (size_t)y * stride + x, *bottom = top + (size_t)h * stride;
    return bottom[w] - bottom[0] - top[w] + top[0];
}

static bool zxMakeGray(const uint8_t *pixels, int pixelsWidth, ZXSearchArea area, ZXGray *out) {
    memset(out, 0, sizeof(*out));
    out->width = area.width;
    out->height = area.height;
    out->gray = (float *)malloc((size_t)area.width * area.height * sizeof(float));
    if (!out->gray) return false;
    for (int y = 0; y < area.height; y++) {
        const uint8_t *from = pixels + ((size_t)(area.y + y) * pixelsWidth + area.x) * 4;
        float *to = out->gray + (size_t)y * area.width;
        for (int x = 0; x < area.width; x++, from += 4) to[x] = 0.299f * from[0] + 0.587f * from[1] + 0.114f * from[2];
    }
    return true;
}

// Averages blocks of factor x factor pixels, starting at (x, y).
static bool zxShrink(const ZXGray *image, int factor, int x, int y, ZXGray *out) {
    memset(out, 0, sizeof(*out));
    out->width = (image->width - x) / factor;
    out->height = (image->height - y) / factor;
    if (out->width < 1 || out->height < 1) return true;
    out->gray = (float *)malloc((size_t)out->width * out->height * sizeof(float));
    if (!out->gray) return false;
    for (int row = 0; row < out->height; row++) {
        for (int column = 0; column < out->width; column++) {
            out->gray[(size_t)row * out->width + column] = (float)(zxTotal(image->sum, image->width,
                x + column * factor, y + row * factor, factor, factor) / (factor * factor));
        }
    }
    return true;
}

// Subtracts the average and returns what is left of the energy.
static double zxCenter(ZXGray *image) {
    vDSP_Length n = (vDSP_Length)image->width * image->height;
    float mean = 0, energy = 0;
    vDSP_meanv(image->gray, 1, &mean, n);
    mean = -mean;
    vDSP_vsadd(image->gray, 1, &mean, image->gray, 1, n);
    vDSP_svesq(image->gray, 1, &energy, n);
    return energy;
}

// How alike the shapes are, from -1 to 1. Brightness and contrast don't count.
static inline float zxLikeness(const ZXGray *image, const ZXGray *centered, double energy, int x, int y) {
    int w = centered->width, h = centered->height;
    double n = (double)w * h;
    double sum = zxTotal(image->sum, image->width, x, y, w, h);
    double imageEnergy = zxTotal(image->squares, image->width, x, y, w, h) - sum * sum / n;
    if (imageEnergy < n * 0.25) return 0;       // one flat color
    double dot = 0;
    for (int row = 0; row < h; row++) {
        float part = 0;
        vDSP_dotpr(image->gray + (size_t)(y + row) * image->width + x, 1,
                   centered->gray + (size_t)row * w, 1, &part, w);
        dot += part;
    }
    return (float)(dot / sqrt(imageEnergy * energy));
}

static void zxAverageColor(const uint8_t *pixels, int pixelsWidth, int x, int y, int w, int h, double color[3]) {
    double total[3] = {0, 0, 0};
    for (int row = 0; row < h; row++) {
        const uint8_t *pixel = pixels + ((size_t)(y + row) * pixelsWidth + x) * 4;
        for (int column = 0; column < w; column++, pixel += 4) {
            for (int c = 0; c < 3; c++) total[c] += pixel[c];
        }
    }
    for (int c = 0; c < 3; c++) color[c] = total[c] / ((double)w * h);
}

static int zxCompareHits(const void *a, const void *b) {
    float left = ((const ZXImageHit *)a)->score, right = ((const ZXImageHit *)b)->score;
    return left < right ? 1 : left > right ? -1 : 0;
}

// Adds a hit to a list of the best ones. Hits closer than half an image count
// as the same one, and the better of them stays.
static int zxKeepHit(ZXImageHit *hits, int count, int room, ZXImageHit hit, int nearX, int nearY) {
    int worst = 0;
    bool better = false;
    for (int i = 0; i < count; i++) {
        if (abs(hits[i].x - hit.x) < nearX && abs(hits[i].y - hit.y) < nearY) {
            if (hits[i].score >= hit.score) return count;
            if (better) {
                hits[i--] = hits[--count];
            } else {
                hits[i] = hit;
                better = true;
            }
        } else if (hits[i].score < hits[worst].score) {
            worst = i;
        }
    }
    if (better) return count;
    if (count < room) {
        hits[count++] = hit;
    } else if (hits[worst].score < hit.score) {
        hits[worst] = hit;
    }
    return count;
}

// Moves the hit to the best spot within `distance` pixels.
static void zxSearchAround(const ZXGray *gray, const ZXGray *image, double energy, int distance, int stride, ZXImageHit *hit) {
    int startX = hit->x, startY = hit->y;
    for (int y = startY - distance; y <= startY + distance; y += stride) {
        for (int x = startX - distance; x <= startX + distance; x += stride) {
            if (x < 0 || y < 0 || x + image->width > gray->width || y + image->height > gray->height) continue;
            float score = zxLikeness(gray, image, energy, x, y);
            if (score > hit->score) { hit->x = x; hit->y = y; hit->score = score; }
        }
    }
}

// Looks for one size of the image. First on a small copy of the screen, then
// pixel by pixel around the promising spots.
static int zxFindOneSize(const uint8_t *screen, int screenWidth, ZXSearchArea area, const ZXGray *gray,
                         const uint8_t *image, int w, int h, float threshold, int limit,
                         ZXImageHit *hits, float *bestScore) {
    if (w < 2 || h < 2 || w > gray->width || h > gray->height) return 0;
    int result = ZX_SEARCH_NO_MEMORY, count = 0, candidateCount = 0;
    int room = limit * 2 + 60;
    int shorter = w < h ? w : h;
    int factor = shorter / 8;
    if (factor < 1) factor = 1;
    if (factor > 16) factor = 16;
    int half = 0;
    double color[3];
    ZXGray full = {0}, small = {0}, part = {0};
    ZXImageHit *candidates = (ZXImageHit *)malloc(room * sizeof(ZXImageHit));
    double energy = 0, smallEnergy = 0;
    if (!candidates || !zxMakeGray(image, w, (ZXSearchArea){0, 0, w, h}, &full) || !zxAddTotals(&full)) goto done;
    if (!zxShrink(&full, factor, 0, 0, &small)) goto done;
    energy = zxCenter(&full);
    if (energy < (double)w * h * 0.25) { result = ZX_SEARCH_FLAT_IMAGE; goto done; }
    smallEnergy = zxCenter(&small);
    // Fine patterns can average out to nothing, so shrink those less.
    while (factor > 1 && smallEnergy * factor * factor < energy * 0.1) {
        factor /= 2;
        zxFreeGray(&small);
        if (!zxShrink(&full, factor, 0, 0, &small)) goto done;
        smallEnergy = zxCenter(&small);
    }
    half = factor / 2;
    zxAverageColor(image, w, 0, 0, w, h, color);

    // The small copy is made up to four times, each shifted by half a block,
    // so an image that sits between two blocks is not missed.
    for (int shiftY = 0; shiftY <= half; shiftY += half ? half : 1) {
        for (int shiftX = 0; shiftX <= half; shiftX += half ? half : 1) {
            bool shrunk = factor > 1;
            if (shrunk) {
                if (!zxShrink(gray, factor, shiftX, shiftY, &part) || (part.gray && !zxAddTotals(&part))) goto done;
            } else {
                part = *gray;
            }
            for (int y = 0; y + small.height <= part.height; y++) {
                for (int x = 0; x + small.width <= part.width; x++) {
                    float score = zxLikeness(&part, &small, smallEnergy, x, y);
                    if (score < threshold - 0.3f) continue;
                    ZXImageHit hit = {x * factor + shiftX, y * factor + shiftY, w, h, score, 0};
                    candidateCount = zxKeepHit(candidates, candidateCount, room, hit, w / 2 + 1, h / 2 + 1);
                }
            }
            if (shrunk) zxFreeGray(&part); else memset(&part, 0, sizeof(part));
        }
    }

    for (int i = 0; i < candidateCount; i++) {
        // A few spots around it first, then every pixel around the best of those.
        int stride = factor / 4 > 1 ? factor / 4 : 1;
        ZXImageHit best = {candidates[i].x, candidates[i].y, w, h, -1, 0};
        zxSearchAround(gray, &full, energy, factor, stride, &best);
        if (stride > 1 && best.score > threshold - 0.3f) zxSearchAround(gray, &full, energy, stride - 1, 1, &best);
        if (best.score < 0) continue;
        best.x += area.x;
        best.y += area.y;
        // Shape alone can't tell a red button from a blue one.
        double found[3], furthest = 0;
        zxAverageColor(screen, screenWidth, best.x, best.y, w, h, found);
        for (int c = 0; c < 3; c++) furthest = fmax(furthest, fabs(found[c] - color[c]));
        best.score *= (float)(1 - furthest / 255);
        if (best.score > *bestScore) *bestScore = best.score;
        if (best.score >= threshold) count = zxKeepHit(hits, count, limit, best, w / 2 + 1, h / 2 + 1);
    }
    qsort(hits, count, sizeof(ZXImageHit), zxCompareHits);
    result = count;
done:
    zxFreeGray(&small);
    zxFreeGray(&full);
    if (part.gray != gray->gray) zxFreeGray(&part);
    free(candidates);
    return result;
}

// The middle of the image, turned clockwise. Only as much as is filled at any
// angle, so the corners never have to be guessed. The caller frees it.
static uint8_t *zxTurnedMiddle(const uint8_t *image, int width, int height, double degrees, int *side) {
    int shorter = width < height ? width : height;
    *side = (int)floor((shorter - 1) / sqrt(2));
    if (*side < 8) return NULL;
    uint8_t *turned = (uint8_t *)malloc((size_t)*side * *side * 4);
    if (!turned) return NULL;
    double angle = degrees * M_PI / 180, c = cos(angle), s = sin(angle);
    double middleX = (width - 1) / 2.0, middleY = (height - 1) / 2.0, half = (*side - 1) / 2.0;
    for (int row = 0; row < *side; row++) {
        for (int column = 0; column < *side; column++) {
            double dx = column - half, dy = row - half;
            double x = middleX + dx * c + dy * s, y = middleY - dx * s + dy * c;
            int left = (int)x, top = (int)y;
            int right = left + 1 < width ? left + 1 : left, below = top + 1 < height ? top + 1 : top;
            double fx = x - left, fy = y - top;
            for (int channel = 0; channel < 4; channel++) {
                #define ZX_AT(px, py) image[((size_t)(py) * width + (px)) * 4 + channel]
                double value = (ZX_AT(left, top) * (1 - fx) + ZX_AT(right, top) * fx) * (1 - fy)
                             + (ZX_AT(left, below) * (1 - fx) + ZX_AT(right, below) * fx) * fy;
                #undef ZX_AT
                turned[((size_t)row * *side + column) * 4 + channel] = (uint8_t)(value + 0.5);
            }
        }
    }
    return turned;
}

// Like zxFindImage, for an image that may be turned. Tries every 10 degrees,
// then closer to the best one.
static int zxFindTurnedImage(const uint8_t *screen, int screenWidth, int screenHeight, ZXSearchArea area,
                             const uint8_t *image, int imageWidth, int imageHeight,
                             float threshold, int limit, ZXImageHit *hits, float *bestScore) {
    *bestScore = 0;
    if (limit < 1 || !zxClampArea(&area, screenWidth, screenHeight)) return 0;
    ZXGray gray = {0};
    ZXImageHit *tried = (ZXImageHit *)malloc(limit * sizeof(ZXImageHit));
    int found = ZX_SEARCH_NO_MEMORY;
    double bestAngle = 0;
    if (!tried || !zxMakeGray(screen, screenWidth, area, &gray) || !zxAddTotals(&gray)) goto done;
    found = 0;
    // 36 rough angles, then 2 steps of halving around the best.
    for (int step = 0; step < 40; step++) {
        double angle = step < 36 ? step * 10 : bestAngle + (step % 2 ? -1 : 1) * (step < 38 ? 5 : 2.5);
        if (step >= 36 && *bestScore < threshold - 0.3f) break;
        int side = 0;
        uint8_t *turned = zxTurnedMiddle(image, imageWidth, imageHeight, angle, &side);
        if (!turned) break;
        float best = 0;
        int count = zxFindOneSize(screen, screenWidth, area, &gray, turned, side, side, threshold, limit, tried, &best);
        free(turned);
        if (count == ZX_SEARCH_NO_MEMORY || count == ZX_SEARCH_FLAT_IMAGE) {
            found = count == ZX_SEARCH_FLAT_IMAGE ? ZX_SEARCH_FLAT_MIDDLE : count;
            break;
        }
        if (best <= *bestScore) continue;
        *bestScore = best;
        bestAngle = angle;
        for (int i = 0; i < count; i++) {
            // From the middle part back to the whole image.
            hits[i] = tried[i];
            hits[i].x += side / 2 - imageWidth / 2;
            hits[i].y += side / 2 - imageHeight / 2;
            hits[i].width = imageWidth;
            hits[i].height = imageHeight;
            hits[i].angle = (float)fmod(angle + 360, 360);
        }
        if (count > 0) found = count;
    }
done:
    free(tried);
    zxFreeGray(&gray);
    return found;
}

// Fills `hits`, best first, and returns how many there are. `hits` needs room
// for `limit`. With a `reach` above 1 it also tries other sizes, up to that many
// times larger or smaller, and uses the size that fits best.
static int zxFindImage(const uint8_t *screen, int screenWidth, int screenHeight, ZXSearchArea area,
                       const uint8_t *image, int imageWidth, int imageHeight,
                       float threshold, double reach, int limit,
                       ZXImageHit *hits, float *bestScore) {
    *bestScore = 0;
    if (limit < 1 || !zxClampArea(&area, screenWidth, screenHeight)) return 0;
    ZXGray gray = {0};
    ZXImageHit *tried = (ZXImageHit *)malloc(limit * sizeof(ZXImageHit));
    int found = ZX_SEARCH_NO_MEMORY;
    if (!tried || !zxMakeGray(screen, screenWidth, area, &gray) || !zxAddTotals(&gray)) goto done;
    found = zxFindOneSize(screen, screenWidth, area, &gray, image, imageWidth, imageHeight,
                          threshold, limit, hits, bestScore);
    for (int step = 1; found >= 0 && *bestScore < 0.97f; step++) {
        double scale = pow(1.06, (step + 1) / 2);
        if (scale > reach) break;
        if (step % 2 == 0) scale = 1 / scale;
        int w = (int)lround(imageWidth * scale), h = (int)lround(imageHeight * scale);
        if (w < 8 || h < 8 || w > area.width || h > area.height) continue;
        uint8_t *resized = (uint8_t *)malloc((size_t)w * h * 4);
        vImage_Buffer from = {(void *)image, (vImagePixelCount)imageHeight, (vImagePixelCount)imageWidth, (size_t)imageWidth * 4};
        vImage_Buffer to = {resized, (vImagePixelCount)h, (vImagePixelCount)w, (size_t)w * 4};
        float best = 0;
        int count = ZX_SEARCH_NO_MEMORY;
        if (resized && vImageScale_ARGB8888(&from, &to, NULL, kvImageEdgeExtend) == kvImageNoError) {
            count = zxFindOneSize(screen, screenWidth, area, &gray, resized, w, h, threshold, limit, tried, &best);
        }
        free(resized);
        if (count == ZX_SEARCH_NO_MEMORY) {
            found = count;
        } else if (best > *bestScore) {
            *bestScore = best;
            if (count > 0) {
                memcpy(hits, tried, count * sizeof(ZXImageHit));
                found = count;
            }
        }
    }
done:
    free(tried);
    zxFreeGray(&gray);
    return found;
}

#endif
