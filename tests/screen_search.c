// Checks pccontrol/ScreenSearch.h against made-up screens.
#undef NDEBUG
#include <assert.h>
#include <stdio.h>
#include "../pccontrol/ScreenSearch.h"

enum { W = 400, H = 600, SIZE = 48 };
static uint8_t screen[W * H * 4], button[SIZE * SIZE * 4], blue[SIZE * SIZE * 4];
static const ZXSearchArea everywhere = {0, 0, 0, 0};

static void set(uint8_t *pixels, int width, int x, int y, int r, int g, int b) {
    uint8_t *pixel = pixels + (y * width + x) * 4;
    pixel[0] = (uint8_t)r; pixel[1] = (uint8_t)g; pixel[2] = (uint8_t)b; pixel[3] = 255;
}

static void drawButton(uint8_t *pixels, int width, int atX, int atY, int size, bool isBlue) {
    for (int y = 0; y < size; y++) {
        for (int x = 0; x < size; x++) {
            int px = x * SIZE / size, py = y * SIZE / size;
            bool mark = (px > 10 && px < 20 && py > 8 && py < 40) || (px > 18 && px < 38 && py > 28 && py < 36);
            if (mark) set(pixels, width, atX + x, atY + y, 250, 250, 250);
            else if (isBlue) set(pixels, width, atX + x, atY + y, 30, 60, 220);
            else set(pixels, width, atX + x, atY + y, 200, 30, 40);
        }
    }
}

static void clearScreen(void) {
    unsigned seed = 7;
    for (int y = 0; y < H; y++) {
        for (int x = 0; x < W; x++) {
            seed = seed * 1103515245 + 12345;
            int value = 90 + y / 10 + (int)((seed >> 16) % 9);
            set(screen, W, x, y, value, value, value);
        }
    }
}

static int find(const uint8_t *image, int size, ZXSearchArea area, bool otherSizes, int limit, ZXImageHit *hits) {
    float best;
    return zxFindImage(screen, W, H, area, image, size, size, 0.8f, otherSizes ? 1.6 : 1, limit, hits, &best);
}

static void testImages(void) {
    ZXImageHit hits[10];
    drawButton(button, SIZE, 0, 0, SIZE, false);
    drawButton(blue, SIZE, 0, 0, SIZE, true);

    clearScreen();
    assert(find(button, SIZE, everywhere, false, 10, hits) == 0);

    // Every position against the small copy's grid, and the corners.
    for (int i = 0; i < 12; i++) {
        clearScreen();
        drawButton(screen, W, 100 + i, 200 + i * 5, SIZE, false);
        assert(find(button, SIZE, everywhere, false, 1, hits) == 1);
        assert(hits[0].x == 100 + i && hits[0].y == 200 + i * 5 && hits[0].score > 0.99f);
    }
    clearScreen();
    drawButton(screen, W, 0, 0, SIZE, false);
    drawButton(screen, W, W - SIZE, H - SIZE, SIZE, false);
    drawButton(screen, W, 150, 301, SIZE, false);
    drawButton(screen, W, 250, 301, SIZE, true);
    assert(find(button, SIZE, everywhere, false, 10, hits) == 3);
    assert(find(button, SIZE, everywhere, false, 2, hits) == 2);

    // Same shape, other color.
    assert(find(blue, SIZE, everywhere, false, 10, hits) == 1 && hits[0].x == 250 && hits[0].y == 301);

    // The whole image has to be inside the area.
    assert(find(button, SIZE, (ZXSearchArea){140, 290, 80, 80}, false, 10, hits) == 1 && hits[0].x == 150);
    assert(find(button, SIZE, (ZXSearchArea){175, 290, 60, 80}, false, 10, hits) == 0);
    assert(find(button, SIZE, (ZXSearchArea){0, 0, 20, 20}, false, 10, hits) == 0);
    assert(find(button, SIZE, (ZXSearchArea){W, 0, 0, 0}, false, 10, hits) == 0);
    assert(find(button, SIZE, (ZXSearchArea){-1, 0, 0, 0}, false, 10, hits) == 0);

    clearScreen();
    drawButton(screen, W, 120, 240, 60, false);
    assert(find(button, SIZE, everywhere, true, 1, hits) == 1);
    assert(abs(hits[0].x - 120) <= 2 && abs(hits[0].y - 240) <= 2 && abs(hits[0].width - 60) <= 3);

    uint8_t flat[20 * 20 * 4];
    memset(flat, 120, sizeof(flat));
    assert(find(flat, 20, everywhere, false, 1, hits) == ZX_SEARCH_FLAT_IMAGE);
}

static void testTurnedImages(void) {
    ZXImageHit hits[5];
    float best;
    enum { BIG = 72 };
    static uint8_t big[BIG * BIG * 4];
    drawButton(big, BIG, 0, 0, BIG, false);
    for (int degrees = 0; degrees < 360; degrees += 23) {
        clearScreen();
        double angle = degrees * M_PI / 180;
        for (int y = -60; y <= 60; y++) {
            for (int x = -60; x <= 60; x++) {
                // Where this spot was before the button was turned clockwise.
                int fromX = (int)lround(35.5 + x * cos(angle) + y * sin(angle)), fromY = (int)lround(35.5 - x * sin(angle) + y * cos(angle));
                if (fromX < 0 || fromY < 0 || fromX >= BIG || fromY >= BIG) continue;
                const uint8_t *pixel = big + (fromY * BIG + fromX) * 4;
                set(screen, W, 210 + x, 330 + y, pixel[0], pixel[1], pixel[2]);
            }
        }
        assert(zxFindTurnedImage(screen, W, H, everywhere, big, BIG, BIG, 0.8f, 5, hits, &best) == 1);
        assert(abs(hits[0].x + BIG / 2 - 210) <= 2 && abs(hits[0].y + BIG / 2 - 330) <= 2);
        float off = fabsf(hits[0].angle - degrees);
        assert(off < 6 || off > 354);
    }
    clearScreen();
    assert(zxFindTurnedImage(screen, W, H, everywhere, big, BIG, BIG, 0.8f, 5, hits, &best) == 0);
    // A frame: plenty to see, but not in the middle.
    for (int i = 0; i < BIG * BIG; i++) {
        int x = i % BIG, y = i / BIG;
        bool edge = x < 6 || y < 6 || x >= BIG - 6 || y >= BIG - 6;
        set(big, BIG, x, y, edge ? 250 : 40, edge ? 250 : 40, edge ? 250 : 40);
    }
    assert(zxFindTurnedImage(screen, W, H, everywhere, big, BIG, BIG, 0.8f, 5, hits, &best) == ZX_SEARCH_FLAT_MIDDLE);
    assert(zxFindTurnedImage(screen, W, H, everywhere, big, 9, 9, 0.8f, 5, hits, &best) <= 0);
}

static int colors(ZXSearchArea area, const ZXColorPoint *points, int count, int tolerance, int spacing, int limit, ZXColorHit *hits) {
    return zxFindColors(screen, W, H, area, points, count, tolerance, spacing, limit, hits);
}

static void testColors(void) {
    ZXColorHit hits[10];
    clearScreen();
    drawButton(screen, W, 50, 60, SIZE, false);
    drawButton(screen, W, 300, 500, SIZE, false);
    drawButton(screen, W, 200, 60, SIZE, true);
    ZXColorPoint red = {200, 30, 40, 0, 0}, nearly = {205, 25, 44, 0, 0};
    ZXColorPoint pattern[] = {{200, 30, 40, 0, 0}, {250, 250, 250, 15, 20}, {200, 30, 40, 47, 47}};

    assert(colors(everywhere, &red, 1, 0, 1, 1, hits) == 1 && hits[0].x == 50 && hits[0].y == 60);
    assert(colors(everywhere, &nearly, 1, 4, 1, 1, hits) == 0);
    assert(colors(everywhere, &nearly, 1, 5, 1, 1, hits) == 1);
    assert(colors(everywhere, &red, 1, 0, 60, 10, hits) == 2 && hits[1].x == 300 && hits[1].y == 500);
    assert(colors(everywhere, pattern, 3, 0, 60, 10, hits) == 2);
    assert(colors((ZXSearchArea){0, 300, 0, 0}, pattern, 3, 0, 60, 10, hits) == 1 && hits[0].x == 300);
    // The other points may be outside the area, but not outside the screen.
    assert(colors((ZXSearchArea){50, 60, 1, 1}, pattern, 3, 0, 60, 10, hits) == 1);
    pattern[2].dx = 2000000000;
    assert(colors(everywhere, pattern, 3, 255, 60, 10, hits) == 0);
    pattern[2].dx = -2000000000;
    assert(colors(everywhere, pattern, 3, 255, 60, 10, hits) == 0);
    assert(colors((ZXSearchArea){0, H, 0, 0}, &red, 1, 0, 1, 1, hits) == 0);
    assert(colors(everywhere, &red, 1, 0, 0, 10, hits) == 10);
}

int main(void) {
    testImages();
    testTurnedImages();
    testColors();
    puts("ok");
    return 0;
}
