/* One-pass 8-bit grayscale renderer for the Kindle calendar. */
#define _GNU_SOURCE
#define STB_TRUETYPE_IMPLEMENTATION
#include "vendor/stb_truetype.h"
#include <errno.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    int width, height;
    unsigned char *pixels;
} GrayImage;

static int token(FILE *file, char *out, size_t capacity) {
    int ch;
    do {
        ch = fgetc(file);
        if (ch == '#') {
            while (ch != '\n' && ch != EOF) ch = fgetc(file);
        }
    } while (ch != EOF && ch <= ' ');
    if (ch == EOF) return 0;
    size_t used = 0;
    while (ch != EOF && ch > ' ') {
        if (used + 1 >= capacity) return 0;
        out[used++] = (char) ch;
        ch = fgetc(file);
    }
    out[used] = '\0';
    return 1;
}

static GrayImage load_pgm(const char *path) {
    GrayImage result = {0};
    char word[64];
    FILE *file = fopen(path, "rb");
    if (!file) return result;
    if (!token(file, word, sizeof(word)) || strcmp(word, "P5") ||
        !token(file, word, sizeof(word))) goto fail;
    result.width = atoi(word);
    if (!token(file, word, sizeof(word))) goto fail;
    result.height = atoi(word);
    if (!token(file, word, sizeof(word)) || atoi(word) != 255 ||
        result.width <= 0 || result.height <= 0 ||
        result.width > 2000 || result.height > 2000) goto fail;
    size_t count = (size_t) result.width * (size_t) result.height;
    result.pixels = malloc(count);
    if (!result.pixels || fread(result.pixels, 1, count, file) != count) goto fail;
    fclose(file);
    return result;
fail:
    free(result.pixels);
    result.pixels = NULL;
    fclose(file);
    return result;
}

static int save_pgm(const char *path, const GrayImage *image) {
    FILE *file = fopen(path, "wb");
    if (!file) return 0;
    fprintf(file, "P5\n%d %d\n255\n", image->width, image->height);
    size_t count = (size_t) image->width * (size_t) image->height;
    int okay = fwrite(image->pixels, 1, count, file) == count;
    if (fclose(file)) okay = 0;
    return okay;
}

static void paste(GrayImage *canvas, const GrayImage *asset, int x, int y) {
    for (int row = 0; row < asset->height; ++row) {
        int target_y = y + row;
        if (target_y < 0 || target_y >= canvas->height) continue;
        for (int col = 0; col < asset->width; ++col) {
            int target_x = x + col;
            if (target_x < 0 || target_x >= canvas->width) continue;
            canvas->pixels[target_y * canvas->width + target_x] =
                asset->pixels[row * asset->width + col];
        }
    }
}

static int next_utf8(const unsigned char **at) {
    const unsigned char *s = *at;
    if (!*s) return 0;
    int code, size;
    if (*s < 0x80) { code = *s; size = 1; }
    else if ((*s & 0xe0) == 0xc0) { code = *s & 0x1f; size = 2; }
    else if ((*s & 0xf0) == 0xe0) { code = *s & 0x0f; size = 3; }
    else if ((*s & 0xf8) == 0xf0) { code = *s & 0x07; size = 4; }
    else { ++*at; return '?'; }
    for (int index = 1; index < size; ++index) {
        if (!s[index] || (s[index] & 0xc0) != 0x80) {
            ++*at; return '?';
        }
        code = (code << 6) | (s[index] & 0x3f);
    }
    *at += size;
    return code;
}

static void draw_text(GrayImage *canvas, stbtt_fontinfo *font,
                      int x, int y, int size, int ink, const char *value) {
    float scale = stbtt_ScaleForPixelHeight(font, (float) size * 1.3f);
    int ascent, descent, linegap;
    stbtt_GetFontVMetrics(font, &ascent, &descent, &linegap);
    int baseline = y + (int) lroundf(ascent * scale);
    float cursor = (float) x;
    const unsigned char *at = (const unsigned char *) value;
    int previous = 0;
    while (*at) {
        int code = next_utf8(&at);
        if (code == '\n' || code == '\r') break;
        if (previous) cursor += scale * stbtt_GetCodepointKernAdvance(font, previous, code);
        int width, height, xoff, yoff;
        unsigned char *glyph = stbtt_GetCodepointBitmap(font, 0.0f, scale, code,
            &width, &height, &xoff, &yoff);
        if (glyph) {
            int origin_x = (int) lroundf(cursor) + xoff;
            int origin_y = baseline + yoff;
            for (int row = 0; row < height; ++row) {
                int target_y = origin_y + row;
                if (target_y < 0 || target_y >= canvas->height) continue;
                for (int col = 0; col < width; ++col) {
                    int target_x = origin_x + col;
                    if (target_x < 0 || target_x >= canvas->width) continue;
                    int alpha = glyph[row * width + col];
                    unsigned char *pixel = &canvas->pixels[target_y * canvas->width + target_x];
                    *pixel = (unsigned char) ((*pixel * (255 - alpha) + ink * alpha) / 255);
                }
            }
            stbtt_FreeBitmap(glyph, NULL);
        }
        int advance, bearing;
        stbtt_GetCodepointHMetrics(font, code, &advance, &bearing);
        cursor += scale * advance;
        previous = code;
        if (cursor > canvas->width - 45) break;
    }
}

static int color(const char *name) {
    if (!strcmp(name, "GRAY7")) return 85;
    if (!strcmp(name, "GRAYB")) return 175;
    return 17;
}

static unsigned char *load_bytes(const char *path) {
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    if (fseek(file, 0, SEEK_END)) { fclose(file); return NULL; }
    long length = ftell(file);
    if (length <= 0 || length > 40000000L || fseek(file, 0, SEEK_SET)) {
        fclose(file); return NULL;
    }
    unsigned char *bytes = malloc((size_t) length);
    if (!bytes || fread(bytes, 1, (size_t) length, file) != (size_t) length) {
        free(bytes); fclose(file); return NULL;
    }
    fclose(file);
    return bytes;
}

int main(int argc, char **argv) {
    if (argc != 4) {
        fprintf(stderr, "Usage: render_frame FONT OPS OUTPUT\n");
        return 2;
    }
    unsigned char *font_bytes = load_bytes(argv[1]);
    if (!font_bytes) return 3;
    stbtt_fontinfo font;
    if (!stbtt_InitFont(&font, font_bytes, stbtt_GetFontOffsetForIndex(font_bytes, 0))) {
        free(font_bytes); return 4;
    }
    FILE *ops = fopen(argv[2], "rb");
    if (!ops) { free(font_bytes); return 5; }
    GrayImage canvas = {0};
    char *line = NULL;
    size_t capacity = 0;
    int okay = 1;
    while (getline(&line, &capacity, ops) >= 0) {
        line[strcspn(line, "\r\n")] = '\0';
        char *save = NULL;
        char *kind = strtok_r(line, "\t", &save);
        if (!kind) continue;
        if (!strcmp(kind, "IMAGE")) {
            char *x = strtok_r(NULL, "\t", &save);
            char *y = strtok_r(NULL, "\t", &save);
            char *path = strtok_r(NULL, "\t", &save);
            if (!x || !y || !path) { okay = 0; break; }
            GrayImage asset = load_pgm(path);
            if (!asset.pixels) { okay = 0; break; }
            if (!canvas.pixels) {
                canvas = asset;
            } else {
                paste(&canvas, &asset, atoi(x), atoi(y));
                free(asset.pixels);
            }
        } else if (!strcmp(kind, "TEXT")) {
            char *x = strtok_r(NULL, "\t", &save);
            char *y = strtok_r(NULL, "\t", &save);
            char *size = strtok_r(NULL, "\t", &save);
            char *shade = strtok_r(NULL, "\t", &save);
            char *value = save;
            if (!canvas.pixels || !x || !y || !size || !shade || !value) {
                okay = 0; break;
            }
            draw_text(&canvas, &font, atoi(x), atoi(y), atoi(size), color(shade), value);
        }
    }
    if (okay && canvas.pixels) okay = save_pgm(argv[3], &canvas);
    free(line);
    free(canvas.pixels);
    fclose(ops);
    free(font_bytes);
    if (!okay) {
        fprintf(stderr, "Unable to render full-screen image\n");
        return 6;
    }
    return 0;
}
