#include "CouchGLShim.h"
#include <math.h>
#include <pthread.h>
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

// IEEE binary16 from a value in [0, 1], rounded to nearest even (handles subnormals cleanly).
static uint16_t half_from_unit_float(float f) {
    if (!(f > 0.0f)) return 0;
    if (f >= 1.0f) return 0x3C00;
    uint32_t bits;
    memcpy(&bits, &f, sizeof(bits));
    int32_t exp = (int32_t)((bits >> 23) & 0xFF) - 127 + 15;
    uint32_t mant = bits & 0x7FFFFF;
    if (exp <= 0) {
        if (exp < -10) return 0;
        mant |= 0x800000;
        uint32_t shift = (uint32_t)(14 - exp);
        uint32_t half = mant >> shift;
        uint32_t roundBit = 1u << (shift - 1);
        uint32_t rest = mant & ((1u << shift) - 1u);
        if (rest > roundBit || (rest == roundBit && (half & 1))) half++;
        return (uint16_t)half;
    }
    uint32_t half = ((uint32_t)exp << 10) | (mant >> 13);
    uint32_t rest = mant & 0x1FFF;
    if (rest > 0x1000 || (rest == 0x1000 && (half & 1))) half++;  // carry into exponent stays valid
    return (uint16_t)half;
}

static uint16_t half_from_unorm8(uint8_t v) {
    return half_from_unit_float((float)v / 255.0f);
}

static pthread_once_t gTransferOnce = PTHREAD_ONCE_INIT;
static double gSrgbToLinear[256];

static void init_srgb_lut(void) {
    for (int i = 0; i < 256; i++) {
        double x = (double)i / 255.0;
        gSrgbToLinear[i] = x <= 0.04045 ? (x / 12.92) : pow((x + 0.055) / 1.055, 2.4);
    }
}

static inline float linear_to_srgb_unit(double c) {
    if (c <= 0.0) return 0.0f;
    if (c >= 1.0) return 1.0f;
    double enc = c <= 0.0031308 ? (12.92 * c) : (1.055 * pow(c, 1.0 / 2.4) - 0.055);
    if (enc < 0.0) enc = 0.0;
    if (enc > 1.0) enc = 1.0;
    return (float)enc;
}

// Converts straight encoded RGB8 between sRGB and Display P3 (both share the sRGB transfer function, D65 white).
static inline void convert_rgb_colorspace(uint8_t r, uint8_t g, uint8_t b, CouchGLColorSpace srcCS,
                                          CouchGLColorSpace dstCS, float out[3]) {
    double lr = gSrgbToLinear[r], lg = gSrgbToLinear[g], lb = gSrgbToLinear[b];
    double dr, dg, db;
    if (srcCS == COUCH_GL_COLORSPACE_SRGB && dstCS == COUCH_GL_COLORSPACE_DISPLAY_P3) {
        // Linear sRGB -> Linear Display P3 (CSS Color 4 / IEC 61966-2-1 / SMPTE EG 432-1, D65).
        dr = 0.8224619687 * lr + 0.1775380313 * lg;
        dg = 0.0331941989 * lr + 0.9668058011 * lg;
        db = 0.0170826307 * lr + 0.0723974407 * lg + 0.9105199286 * lb;
    } else {
        // Linear Display P3 -> Linear sRGB (exact inverse; out-of-gamut channels clamp to [0, 1]).
        dr =  1.2249401763 * lr - 0.2249401763 * lg;
        dg = -0.0420569547 * lr + 1.0420569547 * lg;
        db = -0.0196375546 * lr - 0.0786360456 * lg + 1.0982736002 * lb;
    }
    out[0] = linear_to_srgb_unit(dr);
    out[1] = linear_to_srgb_unit(dg);
    out[2] = linear_to_srgb_unit(db);
}

static inline uint8_t premultiply8(uint8_t c, uint8_t a) { return (uint8_t)(((unsigned)c * a + 127) / 255); }
static inline uint8_t unpremultiply8(uint8_t c, uint8_t a) {
    if (a == 0) return 0;
    unsigned v = ((unsigned)c * 255 + a / 2) / a;
    return (uint8_t)(v > 255 ? 255 : v);
}
static inline uint8_t round_unit_u8(float f) {
    int v = (int)(f * 255.0f + 0.5f);
    return (uint8_t)(v < 0 ? 0 : (v > 255 ? 255 : v));
}

bool couch_gl_convert_rgba8(const uint8_t *src, size_t srcStride, int32_t width, int32_t rows, bool srcPremultiplied,
                            uint32_t format, uint32_t type, bool premultiply, bool flipY, int32_t alignment, uint8_t *dst) {
    return couch_gl_convert_rgba8_colorspace(src, srcStride, width, rows, srcPremultiplied,
                                             COUCH_GL_COLORSPACE_SRGB, COUCH_GL_COLORSPACE_SRGB,
                                             format, type, premultiply, flipY, alignment, dst);
}

bool couch_gl_convert_rgba8_colorspace(const uint8_t *src, size_t srcStride, int32_t width, int32_t rows,
                                       bool srcPremultiplied, CouchGLColorSpace srcColorSpace,
                                       CouchGLColorSpace dstColorSpace, uint32_t format, uint32_t type,
                                       bool premultiply, bool flipY, int32_t alignment, uint8_t *dst) {
    size_t bpp = couch_gl_image_texel_size(format, type);
    Channels c;
    if (!bpp || !channels_for(format, &c) || width < 0 || rows < 0) return false;
    if (width == 0 || rows == 0) return true;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    size_t rowBytes = (size_t)width * bpp;
    size_t dstStride = (rowBytes + (size_t)alignment - 1) / (size_t)alignment * (size_t)alignment;
    bool convertCS = srcColorSpace != dstColorSpace;
    if (convertCS) pthread_once(&gTransferOnce, init_srgb_lut);
    bool copyRows = !convertCS && type == GL_UNSIGNED_BYTE_ && c.count == 4 && c.ch[3] == 3 &&
                    premultiply == srcPremultiplied;
    for (int32_t y = 0; y < rows; y++) {
        const uint8_t *s = src + (size_t)y * srcStride;
        uint8_t *d = dst + (size_t)(flipY ? rows - 1 - y : y) * dstStride;
        if (copyRows) {
            memcpy(d, s, rowBytes);
            continue;
        }
        for (int32_t x = 0; x < width; x++, s += 4) {
            uint8_t px[5] = { s[0], s[1], s[2], s[3], 0 };
            float fpx[5] = { 0, 0, 0, 0, 0 };
            bool haveFloat = false;
            if (convertCS) {
                if (srcPremultiplied && px[3] != 255) {
                    px[0] = unpremultiply8(px[0], px[3]);
                    px[1] = unpremultiply8(px[1], px[3]);
                    px[2] = unpremultiply8(px[2], px[3]);
                }
                convert_rgb_colorspace(px[0], px[1], px[2], srcColorSpace, dstColorSpace, fpx);
                fpx[3] = (float)px[3] / 255.0f;
                if (type == GL_FLOAT_ || type == GL_HALF_FLOAT_) {
                    if (premultiply && px[3] != 255) {
                        fpx[0] *= fpx[3]; fpx[1] *= fpx[3]; fpx[2] *= fpx[3];
                    }
                    haveFloat = true;
                } else {
                    px[0] = round_unit_u8(fpx[0]);
                    px[1] = round_unit_u8(fpx[1]);
                    px[2] = round_unit_u8(fpx[2]);
                    if (premultiply && px[3] != 255) {
                        px[0] = premultiply8(px[0], px[3]);
                        px[1] = premultiply8(px[1], px[3]);
                        px[2] = premultiply8(px[2], px[3]);
                    }
                }
            } else if (premultiply && !srcPremultiplied && px[3] != 255) {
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
                        uint16_t h = haveFloat ? half_from_unit_float(fpx[c.ch[k]]) : half_from_unorm8(px[c.ch[k]]);
                        memcpy(d, &h, 2); d += 2;
                    }
                    break;
                case GL_FLOAT_:
                    for (int k = 0; k < c.count; k++) {
                        float f = haveFloat ? fpx[c.ch[k]] : (float)px[c.ch[k]] / 255.0f;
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
