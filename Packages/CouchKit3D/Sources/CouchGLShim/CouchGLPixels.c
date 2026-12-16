#include "CouchGLShim.h"
#include <string.h>

// TexImageSource conversion: RGBA8 image pixels to the format / type a WebGL upload names, with the WebGL unpack
// transforms (premultiply / unpremultiply, flip). Platform independent so the macOS tests cover it.

enum {
    GL_ALPHA_ = 0x1906, GL_RGB_ = 0x1907, GL_RGBA_ = 0x1908, GL_LUMINANCE_ = 0x1909, GL_LUMINANCE_ALPHA_ = 0x190A,
    GL_RED_ = 0x1903, GL_RG_ = 0x8227, GL_RED_INTEGER_ = 0x8D94, GL_RG_INTEGER_ = 0x8228, GL_RGB_INTEGER_ = 0x8D98,
    GL_RGBA_INTEGER_ = 0x8D99,
    GL_UNSIGNED_BYTE_ = 0x1401, GL_FLOAT_ = 0x1406, GL_HALF_FLOAT_ = 0x140B,
    GL_UNSIGNED_SHORT_4_4_4_4_ = 0x8033, GL_UNSIGNED_SHORT_5_5_5_1_ = 0x8034, GL_UNSIGNED_SHORT_5_6_5_ = 0x8363,
    GL_UNSIGNED_INT_2_10_10_10_REV_ = 0x8368,
};

// Channels written per texel, as indices into the (r, g, b, a) source: 4 means "none".
typedef struct { int count; int ch[4]; bool integer; } Channels;

static bool channels_for(uint32_t format, Channels *out) {
    switch (format) {
        case GL_RGBA_: *out = (Channels){ 4, { 0, 1, 2, 3 }, false }; return true;
        case GL_RGB_: *out = (Channels){ 3, { 0, 1, 2, 4 }, false }; return true;
        case GL_RG_: *out = (Channels){ 2, { 0, 1, 4, 4 }, false }; return true;
        case GL_RED_: *out = (Channels){ 1, { 0, 4, 4, 4 }, false }; return true;
        case GL_LUMINANCE_ALPHA_: *out = (Channels){ 2, { 0, 3, 4, 4 }, false }; return true;  // luminance is red
        case GL_LUMINANCE_: *out = (Channels){ 1, { 0, 4, 4, 4 }, false }; return true;
        case GL_ALPHA_: *out = (Channels){ 1, { 3, 4, 4, 4 }, false }; return true;
        case GL_RGBA_INTEGER_: *out = (Channels){ 4, { 0, 1, 2, 3 }, true }; return true;
        case GL_RGB_INTEGER_: *out = (Channels){ 3, { 0, 1, 2, 4 }, true }; return true;
        case GL_RG_INTEGER_: *out = (Channels){ 2, { 0, 1, 4, 4 }, true }; return true;
        case GL_RED_INTEGER_: *out = (Channels){ 1, { 0, 4, 4, 4 }, true }; return true;
        default: return false;
    }
}

size_t couch_gl_image_texel_size(uint32_t format, uint32_t type) {
    Channels c;
    if (!channels_for(format, &c)) return 0;
    if (c.integer) return type == GL_UNSIGNED_BYTE_ ? (size_t)c.count : 0;
    switch (type) {
        case GL_UNSIGNED_BYTE_: return (size_t)c.count;
        case GL_HALF_FLOAT_: return (size_t)c.count * 2;
        case GL_FLOAT_: return (size_t)c.count * 4;
        case GL_UNSIGNED_SHORT_4_4_4_4_: case GL_UNSIGNED_SHORT_5_5_5_1_: return format == GL_RGBA_ ? 2 : 0;
        case GL_UNSIGNED_SHORT_5_6_5_: return format == GL_RGB_ ? 2 : 0;
        case GL_UNSIGNED_INT_2_10_10_10_REV_: return format == GL_RGBA_ ? 4 : 0;
        default: return 0;
    }
}

// IEEE half from a value in [0, 1] (8-bit unorm sources only reach 0 and normal halves), rounded to nearest even.
static uint16_t half_from_unorm8(uint8_t v) {
    if (v == 0) return 0;
    float f = (float)v / 255.0f;
    uint32_t bits;
    memcpy(&bits, &f, sizeof(bits));
    uint32_t exp = ((bits >> 23) & 0xFF) - 127 + 15;
    uint32_t mant = bits & 0x7FFFFF;
    uint32_t half = (exp << 10) | (mant >> 13);
    uint32_t rest = mant & 0x1FFF;
    if (rest > 0x1000 || (rest == 0x1000 && (half & 1))) half++;  // a carry into the exponent is still correct
    return (uint16_t)half;
}

static inline uint8_t premultiply8(uint8_t c, uint8_t a) { return (uint8_t)(((unsigned)c * a + 127) / 255); }
static inline uint8_t unpremultiply8(uint8_t c, uint8_t a) {
    if (a == 0) return 0;
    unsigned v = ((unsigned)c * 255 + a / 2) / a;
    return (uint8_t)(v > 255 ? 255 : v);
}

bool couch_gl_convert_rgba8(const uint8_t *src, size_t srcStride, int32_t width, int32_t rows, bool srcPremultiplied,
                            uint32_t format, uint32_t type, bool premultiply, bool flipY, int32_t alignment, uint8_t *dst) {
    size_t bpp = couch_gl_image_texel_size(format, type);
    Channels c;
    if (!bpp || !channels_for(format, &c) || width < 0 || rows < 0) return false;
    if (width == 0 || rows == 0) return true;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    size_t rowBytes = (size_t)width * bpp;
    size_t dstStride = (rowBytes + (size_t)alignment - 1) / (size_t)alignment * (size_t)alignment;
    bool copyRows = type == GL_UNSIGNED_BYTE_ && c.count == 4 && c.ch[3] == 3 && premultiply == srcPremultiplied;
    for (int32_t y = 0; y < rows; y++) {
        const uint8_t *s = src + (size_t)y * srcStride;
        uint8_t *d = dst + (size_t)(flipY ? rows - 1 - y : y) * dstStride;
        if (copyRows) {
            memcpy(d, s, rowBytes);
            continue;
        }
        for (int32_t x = 0; x < width; x++, s += 4) {
            uint8_t px[5] = { s[0], s[1], s[2], s[3], 0 };
            if (premultiply && !srcPremultiplied && px[3] != 255) {
                px[0] = premultiply8(px[0], px[3]); px[1] = premultiply8(px[1], px[3]); px[2] = premultiply8(px[2], px[3]);
            } else if (!premultiply && srcPremultiplied && px[3] != 255) {
                px[0] = unpremultiply8(px[0], px[3]); px[1] = unpremultiply8(px[1], px[3]); px[2] = unpremultiply8(px[2], px[3]);
            }
            switch (type) {
                case GL_UNSIGNED_BYTE_:
                    for (int k = 0; k < c.count; k++) *d++ = px[c.ch[k]];
                    break;
                case GL_HALF_FLOAT_:
                    for (int k = 0; k < c.count; k++) {
                        uint16_t h = half_from_unorm8(px[c.ch[k]]);
                        memcpy(d, &h, 2); d += 2;
                    }
                    break;
                case GL_FLOAT_:
                    for (int k = 0; k < c.count; k++) {
                        float f = (float)px[c.ch[k]] / 255.0f;
                        memcpy(d, &f, 4); d += 4;
                    }
                    break;
                case GL_UNSIGNED_SHORT_4_4_4_4_: {
                    uint16_t v = (uint16_t)(((px[0] >> 4) << 12) | ((px[1] >> 4) << 8) | ((px[2] >> 4) << 4) | (px[3] >> 4));
                    memcpy(d, &v, 2); d += 2;
                    break;
                }
                case GL_UNSIGNED_SHORT_5_5_5_1_: {
                    uint16_t v = (uint16_t)(((px[0] >> 3) << 11) | ((px[1] >> 3) << 6) | ((px[2] >> 3) << 1) | (px[3] >> 7));
                    memcpy(d, &v, 2); d += 2;
                    break;
                }
                case GL_UNSIGNED_SHORT_5_6_5_: {
                    uint16_t v = (uint16_t)(((px[0] >> 3) << 11) | ((px[1] >> 2) << 5) | (px[2] >> 3));
                    memcpy(d, &v, 2); d += 2;
                    break;
                }
                case GL_UNSIGNED_INT_2_10_10_10_REV_: {
                    uint32_t r = ((uint32_t)px[0] * 1023 + 127) / 255, g = ((uint32_t)px[1] * 1023 + 127) / 255,
                             b = ((uint32_t)px[2] * 1023 + 127) / 255, a = ((uint32_t)px[3] * 3 + 127) / 255;
                    uint32_t v = r | (g << 10) | (b << 20) | (a << 30);
                    memcpy(d, &v, 4); d += 4;
                    break;
                }
                default: return false;
            }
        }
    }
    return true;
}
