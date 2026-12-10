#include "CouchGLShim.h"
#include <math.h>
#include <string.h>

// Results must be bit-identical to the JavaScript loops these replace (games feed pose output into
// deterministic simulation, e.g. muzzle positions): double arithmetic in the same operation order, values
// rounded only where the JS stores them, no fused multiply-adds. -ffp-contract=fast and -ffast-math
// override the pragma; CouchKit3D builds with neither.
#pragma STDC FP_CONTRACT OFF
#if defined(__FAST_MATH__)
#error "CouchPoseKernels.c must not be built with -ffast-math (results must match JavaScript bit for bit)"
#endif

// A Float32Array or Float64Array view.
typedef struct {
    void *p;
    size_t n;
    bool f64;
} FView;

static inline size_t fbytes(FView v) { return v.n * (v.f64 ? sizeof(double) : sizeof(float)); }

typedef struct {
    const int32_t *p;
    size_t n;
} I32View;

typedef struct {
    int32_t *p;
    size_t n;
} I32MutView;

typedef struct {
    const uint8_t *p;
    size_t n;
} U8View;

static inline double ld(FView v, size_t i) {
    return v.f64 ? ((const double *)v.p)[i] : (double)((const float *)v.p)[i];
}

// JavaScriptCore stores every NaN into a typed array as the canonical quiet NaN, whatever its payload.
static inline void st(FView v, size_t i, double x) {
    if (v.f64) {
        ((double *)v.p)[i] = x != x ? __builtin_nan("") : x;
    } else {
        const float f = (float)x;
        ((float *)v.p)[i] = f != f ? __builtin_nanf("") : f;
    }
}

// The compose loop of a parent-first glTF node list: node TRS (stride 10: t3 q4 s3)
// under the parent world matrix at float offset pw[k]. A parent that is the node just computed is taken
// from locals rather than re-read, exactly as the JS does (it matters when W is a Float32Array).
static void compose(FView U, const int32_t *ord, const int32_t *pw, size_t count, FView W) {
    double a0 = 0, a1 = 0, a2 = 0, a4 = 0, a5 = 0, a6 = 0, a8 = 0, a9 = 0, a10 = 0, a12 = 0, a13 = 0, a14 = 0;
    int64_t last = -1;
    for (size_t k = 0; k < count; k++) {
        const size_t i = (size_t)ord[k], o = i * 10, q = i * 16;
        const double qx = ld(U, o + 3), qy = ld(U, o + 4), qz = ld(U, o + 5), qw = ld(U, o + 6), sx = ld(U, o + 7), sy = ld(U, o + 8),
                     sz = ld(U, o + 9);
        const double x2 = qx + qx, y2 = qy + qy, z2 = qz + qz, xx = qx * x2, xy = qx * y2, xz = qx * z2, yy = qy * y2,
                     yz = qy * z2, zz = qz * z2, wx = qw * x2, wy = qw * y2, wz = qw * z2;
        const double b0 = (1 - (yy + zz)) * sx, b1 = (xy + wz) * sx, b2 = (xz - wy) * sx;
        const double b4 = (xy - wz) * sy, b5 = (1 - (xx + zz)) * sy, b6 = (yz + wx) * sy;
        const double b8 = (xz + wy) * sz, b9 = (yz - wx) * sz, b10 = (1 - (xx + yy)) * sz;
        const double b12 = ld(U, o), b13 = ld(U, o + 1), b14 = ld(U, o + 2);
        const int64_t p = pw[k];
        if (p != last) {
            const size_t s = (size_t)p;
            a0 = ld(W, s); a1 = ld(W, s + 1); a2 = ld(W, s + 2); a4 = ld(W, s + 4); a5 = ld(W, s + 5); a6 = ld(W, s + 6);
            a8 = ld(W, s + 8); a9 = ld(W, s + 9); a10 = ld(W, s + 10); a12 = ld(W, s + 12); a13 = ld(W, s + 13); a14 = ld(W, s + 14);
        }
        const double w0 = b0 * a0 + b1 * a4 + b2 * a8, w1 = b0 * a1 + b1 * a5 + b2 * a9, w2 = b0 * a2 + b1 * a6 + b2 * a10;
        const double w4 = b4 * a0 + b5 * a4 + b6 * a8, w5 = b4 * a1 + b5 * a5 + b6 * a9, w6 = b4 * a2 + b5 * a6 + b6 * a10;
        const double w8 = b8 * a0 + b9 * a4 + b10 * a8, w9 = b8 * a1 + b9 * a5 + b10 * a9, w10 = b8 * a2 + b9 * a6 + b10 * a10;
        const double w12 = b12 * a0 + b13 * a4 + b14 * a8 + a12, w13 = b12 * a1 + b13 * a5 + b14 * a9 + a13,
                     w14 = b12 * a2 + b13 * a6 + b14 * a10 + a14;
        st(W, q, w0); st(W, q + 1, w1); st(W, q + 2, w2); st(W, q + 4, w4); st(W, q + 5, w5); st(W, q + 6, w6);
        st(W, q + 8, w8); st(W, q + 9, w9); st(W, q + 10, w10); st(W, q + 12, w12); st(W, q + 13, w13); st(W, q + 14, w14);
        a0 = w0; a1 = w1; a2 = w2; a4 = w4; a5 = w5; a6 = w6; a8 = w8; a9 = w9; a10 = w10; a12 = w12; a13 = w13; a14 = w14;
        last = (int64_t)q;
    }
}

// Per node, the 3x4 rows of W[nodes[i]] * ibm[i] (affine skin palette).
static void palette(FView W, const int32_t *nodes, size_t count, FView ibm, FView out) {
    for (size_t i = 0; i < count; i++) {
        const size_t a = (size_t)nodes[i] * 16, q = i * 16, o = i * 12;
        const double a0 = ld(W, a), a1 = ld(W, a + 1), a2 = ld(W, a + 2), a4 = ld(W, a + 4), a5 = ld(W, a + 5), a6 = ld(W, a + 6),
                     a8 = ld(W, a + 8), a9 = ld(W, a + 9), a10 = ld(W, a + 10), a12 = ld(W, a + 12), a13 = ld(W, a + 13), a14 = ld(W, a + 14);
        const double b0 = ld(ibm, q), b1 = ld(ibm, q + 1), b2 = ld(ibm, q + 2), b4 = ld(ibm, q + 4), b5 = ld(ibm, q + 5),
                     b6 = ld(ibm, q + 6), b8 = ld(ibm, q + 8), b9 = ld(ibm, q + 9), b10 = ld(ibm, q + 10), b12 = ld(ibm, q + 12),
                     b13 = ld(ibm, q + 13), b14 = ld(ibm, q + 14);
        st(out, o, b0 * a0 + b1 * a4 + b2 * a8);
        st(out, o + 1, b4 * a0 + b5 * a4 + b6 * a8);
        st(out, o + 2, b8 * a0 + b9 * a4 + b10 * a8);
        st(out, o + 3, b12 * a0 + b13 * a4 + b14 * a8 + a12);
        st(out, o + 4, b0 * a1 + b1 * a5 + b2 * a9);
        st(out, o + 5, b4 * a1 + b5 * a5 + b6 * a9);
        st(out, o + 6, b8 * a1 + b9 * a5 + b10 * a9);
        st(out, o + 7, b12 * a1 + b13 * a5 + b14 * a9 + a13);
        st(out, o + 8, b0 * a2 + b1 * a6 + b2 * a10);
        st(out, o + 9, b4 * a2 + b5 * a6 + b6 * a10);
        st(out, o + 10, b8 * a2 + b9 * a6 + b10 * a10);
        st(out, o + 11, b12 * a2 + b13 * a6 + b14 * a10 + a14);
    }
}

// Evaluates a flattened compiled clip at `time` into `dst`, advancing per-group cursors `cur`.
// `groups` is stride 5: [timeOff, timeLen, chanStart, chanEnd, step].
// `chans` is stride 4: [valOff, dstOff, width (3|4), node].
// `consts` (when non-NULL and !fresh) is stride 3: [dstOff, width (3|4), node], copied from `base`.
static void eval_clip(FView times, FView values, const int32_t *groups, size_t ng, const int32_t *chans,
                      double time, int32_t *cur, FView dst, const uint8_t *flags, FView base,
                      const int32_t *consts, size_t nk, bool fresh) {
    if (fresh) {
        // Matches JSC TypedArray.prototype.set(TypedArray): raw element copy/cast without JSValue NaN boxing.
        if (dst.f64 == base.f64) {
            if (base.n) memcpy(dst.p, base.p, fbytes(base));
        } else if (dst.f64) {
            double *d = (double *)dst.p;
            const float *s = (const float *)base.p;
            for (size_t i = 0; i < base.n; i++) d[i] = (double)s[i];
        } else {
            float *d = (float *)dst.p;
            const double *s = (const double *)base.p;
            for (size_t i = 0; i < base.n; i++) d[i] = (float)s[i];
        }
    }
    for (size_t g = 0; g < ng; g++) {
        const size_t tOff = (size_t)groups[g * 5 + 0];
        const size_t tLen = (size_t)groups[g * 5 + 1];
        const size_t c0   = (size_t)groups[g * 5 + 2];
        const size_t c1   = (size_t)groups[g * 5 + 3];
        const int32_t step = groups[g * 5 + 4];
        const size_t last = tLen - 1;
        const double t0 = ld(times, tOff);
        const double tLast = ld(times, tOff + last);
        if (last == 0 || time <= t0) {
            for (size_t c = c0; c < c1; c++) {
                const size_t node = (size_t)chans[c * 4 + 3];
                if (flags && !flags[node]) continue;
                const size_t vOff = (size_t)chans[c * 4 + 0];
                const size_t o    = (size_t)chans[c * 4 + 1];
                const int32_t w   = chans[c * 4 + 2];
                st(dst, o,     ld(values, vOff));
                st(dst, o + 1, ld(values, vOff + 1));
                st(dst, o + 2, ld(values, vOff + 2));
                if (w == 4) st(dst, o + 3, ld(values, vOff + 3));
            }
        } else if (time >= tLast) {
            for (size_t c = c0; c < c1; c++) {
                const size_t node = (size_t)chans[c * 4 + 3];
                if (flags && !flags[node]) continue;
                const size_t vOff = (size_t)chans[c * 4 + 0];
                const size_t o    = (size_t)chans[c * 4 + 1];
                const size_t w    = (size_t)chans[c * 4 + 2];
                const size_t a    = vOff + last * w;
                st(dst, o,     ld(values, a));
                st(dst, o + 1, ld(values, a + 1));
                st(dst, o + 2, ld(values, a + 2));
                if (w == 4) st(dst, o + 3, ld(values, a + 3));
            }
        } else {
            int32_t k = cur[g];
            const int32_t maxK = (int32_t)(last - 1);
            if (k > maxK) k = maxK;
            while (k < maxK && ld(times, tOff + (size_t)k + 1) <= time) k++;
            while (k > 0 && ld(times, tOff + (size_t)k) > time) k--;
            cur[g] = k;
            const double tk = ld(times, tOff + (size_t)k);
            const double tk1 = ld(times, tOff + (size_t)k + 1);
            const double t = step ? 0.0 : (time - tk) / (tk1 - tk);
            for (size_t c = c0; c < c1; c++) {
                const size_t node = (size_t)chans[c * 4 + 3];
                if (flags && !flags[node]) continue;
                const size_t vOff = (size_t)chans[c * 4 + 0];
                const size_t o    = (size_t)chans[c * 4 + 1];
                const int32_t w   = chans[c * 4 + 2];
                if (w == 3) {
                    const size_t a = vOff + (size_t)k * 3, b = a + 3;
                    const double x = ld(values, a), y = ld(values, a + 1), z = ld(values, a + 2);
                    st(dst, o,     x + (ld(values, b)     - x) * t);
                    st(dst, o + 1, y + (ld(values, b + 1) - y) * t);
                    st(dst, o + 2, z + (ld(values, b + 2) - z) * t);
                } else {
                    const size_t a = vOff + (size_t)k * 4, b = a + 4;
                    const double a0 = ld(values, a), a1 = ld(values, a + 1), a2 = ld(values, a + 2), a3 = ld(values, a + 3);
                    const double b0 = ld(values, b), b1 = ld(values, b + 1), b2 = ld(values, b + 2), b3 = ld(values, b + 3);
                    const double sg = a0 * b0 + a1 * b1 + a2 * b2 + a3 * b3 < 0.0 ? -1.0 : 1.0;
                    const double x0 = a0 + (b0 * sg - a0) * t;
                    const double x1 = a1 + (b1 * sg - a1) * t;
                    const double x2 = a2 + (b2 * sg - a2) * t;
                    const double x3 = a3 + (b3 * sg - a3) * t;
                    const double len = sqrt(x0 * x0 + x1 * x1 + x2 * x2 + x3 * x3);
                    const double il = 1.0 / (len > 0.0 ? len : 1.0);
                    st(dst, o,     x0 * il);
                    st(dst, o + 1, x1 * il);
                    st(dst, o + 2, x2 * il);
                    st(dst, o + 3, x3 * il);
                }
            }
        }
    }
    if (!fresh && nk > 0) {
        for (size_t c = 0; c < nk; c++) {
            const size_t node = (size_t)consts[c * 3 + 2];
            if (flags && !flags[node]) continue;
            const size_t o  = (size_t)consts[c * 3 + 0];
            const int32_t w = consts[c * 3 + 1];
            st(dst, o,     ld(base, o));
            st(dst, o + 1, ld(base, o + 1));
            st(dst, o + 2, ld(base, o + 2));
            if (w == 4) st(dst, o + 3, ld(base, o + 3));
        }
    }
}

// d[o..o+2] += (s[o..o+2] - d[o..o+2]) * w for each listed node (filtered by `flags` when non-NULL).
static void blend_vec(FView dst, FView src, double w, const int32_t *nodes, size_t count, size_t off, const uint8_t *flags) {
    for (size_t k = 0; k < count; k++) {
        const size_t i = (size_t)nodes[k];
        if (flags && !flags[i]) continue;
        const size_t o = i * 10 + off;
        const double d0 = ld(dst, o), d1 = ld(dst, o + 1), d2 = ld(dst, o + 2);
        st(dst, o,     d0 + (ld(src, o)     - d0) * w);
        st(dst, o + 1, d1 + (ld(src, o + 1) - d1) * w);
        st(dst, o + 2, d2 + (ld(src, o + 2) - d2) * w);
    }
}

// Shortest-arc normalized linear interpolation of quaternions at node * 10 + 3.
static void blend_rot(FView dst, FView src, double w, const int32_t *list, size_t count) {
    for (size_t k = 0; k < count; k++) {
        const size_t o = (size_t)list[k] * 10 + 3;
        const double d0 = ld(dst, o), d1 = ld(dst, o + 1), d2 = ld(dst, o + 2), d3 = ld(dst, o + 3);
        const double s0 = ld(src, o), s1 = ld(src, o + 1), s2 = ld(src, o + 2), s3 = ld(src, o + 3);
        const double sg = d0 * s0 + d1 * s1 + d2 * s2 + d3 * s3 < 0.0 ? -1.0 : 1.0;
        const double v0 = d0 + (s0 * sg - d0) * w;
        const double v1 = d1 + (s1 * sg - d1) * w;
        const double v2 = d2 + (s2 * sg - d2) * w;
        const double v3 = d3 + (s3 * sg - d3) * w;
        const double len = sqrt(v0 * v0 + v1 * v1 + v2 * v2 + v3 * v3);
        const double il = 1.0 / (len > 0.0 ? len : 1.0);
        st(dst, o,     v0 * il);
        st(dst, o + 1, v1 * il);
        st(dst, o + 2, v2 * il);
        st(dst, o + 3, v3 * il);
    }
}

// Renormalizes quaternions at node * 10 + 3 in place.
static void renorm_rot(FView dst, const int32_t *list, size_t count) {
    for (size_t k = 0; k < count; k++) {
        const size_t o = (size_t)list[k] * 10 + 3;
        const double x = ld(dst, o), y = ld(dst, o + 1), z = ld(dst, o + 2), w = ld(dst, o + 3);
        const double len = sqrt(x * x + y * y + z * z + w * w);
        const double il = 1.0 / (len > 0.0 ? len : 1.0);
        st(dst, o,     x * il);
        st(dst, o + 1, y * il);
        st(dst, o + 2, z * il);
        st(dst, o + 3, w * il);
    }
}

static JSValueRef throw_error(JSContextRef ctx, JSValueRef *exc, const char *message) {
    if (exc) {
        JSStringRef s = JSStringCreateWithUTF8CString(message);
        JSValueRef arg = JSValueMakeString(ctx, s);
        JSStringRelease(s);
        *exc = JSObjectMakeError(ctx, 1, &arg, NULL);
    }
    return JSValueMakeUndefined(ctx);
}

static bool is_nullish(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i) {
    return i >= argc || JSValueIsUndefined(ctx, argv[i]) || JSValueIsNull(ctx, argv[i]);
}

static bool is_int32(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    return i < argc && JSValueIsObject(ctx, argv[i]) && JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeInt32Array;
}

// 1 for a Float32Array, 2 for a Float64Array, 0 otherwise.
static int float_kind(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (i >= argc || !JSValueIsObject(ctx, argv[i])) return 0;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, argv[i], exc);
    return t == kJSTypedArrayTypeFloat32Array ? 1 : t == kJSTypedArrayTypeFloat64Array ? 2 : 0;
}

// Optional typed array: 1 valid, 0 null/undefined (absent), -1 wrong type.
static int opt_int32(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (is_nullish(ctx, argc, argv, i)) return 0;
    if (!JSValueIsObject(ctx, argv[i])) return -1;
    return JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeInt32Array ? 1 : -1;
}

static int opt_uint8(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (is_nullish(ctx, argc, argv, i)) return 0;
    if (!JSValueIsObject(ctx, argv[i])) return -1;
    return JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeUint8Array ? 1 : -1;
}

// Optional float typed array: 1 Float32Array, 2 Float64Array, 0 null/undefined, -1 wrong type.
static int opt_float_kind(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (is_nullish(ctx, argc, argv, i)) return 0;
    if (!JSValueIsObject(ctx, argv[i])) return -1;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, argv[i], exc);
    return t == kJSTypedArrayTypeFloat32Array ? 1 : t == kJSTypedArrayTypeFloat64Array ? 2 : -1;
}

// Types and count are checked before anything is borrowed, so the only JavaScriptCore calls between
// borrowing a view and using it are the remaining borrows. Those cannot run JS or collect the
// arguments (they are rooted by the call), and JSObjectGetTypedArrayBytesPtr moves a typed array onto
// a stable ArrayBuffer backing store, so earlier pointers stay valid; the GL bindings rely on the same.
// Callers have already verified `v` is the expected TypedArray kind, so we borrow directly via JSC
// instead of re-checking type through `couch_gl_borrow_bytes`.
static bool borrow(JSContextRef ctx, JSValueRef v, void **p, size_t *n, size_t elem, JSValueRef *exc) {
    JSObjectRef obj = (JSObjectRef)v;
    size_t byteLength = JSObjectGetTypedArrayByteLength(ctx, obj, exc);
    if (exc && *exc) return false;
    if (byteLength == 0) {
        *p = NULL;
        *n = 0;
        return true;
    }
    uint8_t *base = (uint8_t *)JSObjectGetTypedArrayBytesPtr(ctx, obj, exc);
    if ((exc && *exc) || !base) return false;
    size_t byteOffset = JSObjectGetTypedArrayByteOffset(ctx, obj, exc);
    if (exc && *exc) return false;
    *p = base + byteOffset;
    *n = byteLength / elem;
    return true;
}

static bool f_borrow(JSContextRef ctx, JSValueRef v, int kind, FView *out, JSValueRef *exc) {
    out->f64 = kind == 2;
    return borrow(ctx, v, &out->p, &out->n, out->f64 ? sizeof(double) : sizeof(float), exc);
}

static bool i32_borrow(JSContextRef ctx, JSValueRef v, I32View *out, JSValueRef *exc) {
    void *p; size_t n;
    if (!borrow(ctx, v, &p, &n, sizeof(int32_t), exc)) return false;
    out->p = p; out->n = n;
    return true;
}

static bool i32_mut_borrow(JSContextRef ctx, JSValueRef v, I32MutView *out, JSValueRef *exc) {
    void *p; size_t n;
    if (!borrow(ctx, v, &p, &n, sizeof(int32_t), exc)) return false;
    out->p = p; out->n = n;
    return true;
}

static bool u8_borrow(JSContextRef ctx, JSValueRef v, U8View *out, JSValueRef *exc) {
    void *p; size_t n;
    if (!borrow(ctx, v, &p, &n, sizeof(uint8_t), exc)) return false;
    out->p = p; out->n = n;
    return true;
}

// An output sharing bytes with an index or input view could corrupt indices or diverge from JS.
// The check covers the whole view, so it also rejects overlaps the kernel would never touch.
static bool overlaps(const void *a, size_t aBytes, const void *b, size_t bBytes) {
    if (!aBytes || !bBytes) return false;
    const uintptr_t a0 = (uintptr_t)a, b0 = (uintptr_t)b;
    return a0 < b0 + bBytes && b0 < a0 + aBytes;
}

static bool overlaps_any(const void *out, size_t outBytes, const void *const *ptrs, const size_t *sizes, size_t count) {
    for (size_t i = 0; i < count; i++) {
        if (overlaps(out, outBytes, ptrs[i], sizes[i])) return true;
    }
    return false;
}

// poseCompose(U, ord, pw, count, W). U and W are Float32Array or Float64Array. Every index is checked
// before anything is written.
static JSValueRef compose_fn(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, const JSValueRef argv[],
                             JSValueRef *exc) {
    (void)fn; (void)self;
    const int uk = float_kind(ctx, argc, argv, 0, exc), wk = float_kind(ctx, argc, argv, 4, exc);
    if (!uk || !wk || !is_int32(ctx, argc, argv, 1, exc) || !is_int32(ctx, argc, argv, 2, exc)) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "poseCompose(U: Float32Array|Float64Array, ord: Int32Array, pw: Int32Array, count, W: Float32Array|Float64Array)");
    }
    const double c = argc > 3 && JSValueIsNumber(ctx, argv[3]) ? JSValueToNumber(ctx, argv[3], exc) : -1;
    if (exc && *exc) return JSValueMakeUndefined(ctx);
    FView U, W;
    I32View ord, pw;
    if (!f_borrow(ctx, argv[0], uk, &U, exc) || !i32_borrow(ctx, argv[1], &ord, exc) || !i32_borrow(ctx, argv[2], &pw, exc) ||
        !f_borrow(ctx, argv[4], wk, &W, exc)) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "poseCompose: detached array");
    }
    if (!(c >= 0) || c != floor(c) || c > (double)ord.n || c > (double)pw.n)
        return throw_error(ctx, exc, "poseCompose: count must be an integer within ord and pw");
    const size_t count = (size_t)c;
    if (overlaps(W.p, fbytes(W), ord.p, count * sizeof(int32_t)) || overlaps(W.p, fbytes(W), pw.p, count * sizeof(int32_t)))
        return throw_error(ctx, exc, "poseCompose: W must not share memory with ord or pw");
    for (size_t k = 0; k < count; k++) {
        const int32_t i = ord.p[k], p = pw.p[k];
        if (i < 0 || ((size_t)i + 1) * 10 > U.n || ((size_t)i + 1) * 16 > W.n || p < 0 || (size_t)p + 15 > W.n)
            return throw_error(ctx, exc, "poseCompose: node or parent offset out of range");
    }
    compose(U, ord.p, pw.p, count, W);
    return JSValueMakeUndefined(ctx);
}

// posePalette(W, nodes, ibm, out): out holds 12 values (3 rows of a 3x4) per node. W, ibm and out are
// each a Float32Array or Float64Array.
static JSValueRef palette_fn(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, const JSValueRef argv[],
                             JSValueRef *exc) {
    (void)fn; (void)self;
    const int wk = float_kind(ctx, argc, argv, 0, exc), ik = float_kind(ctx, argc, argv, 2, exc), ok = float_kind(ctx, argc, argv, 3, exc);
    if (!wk || !ik || !ok || !is_int32(ctx, argc, argv, 1, exc)) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "posePalette(W, nodes: Int32Array, ibm, out), W/ibm/out Float32Array|Float64Array");
    }
    FView W, ibm, out;
    I32View nodes;
    if (!f_borrow(ctx, argv[0], wk, &W, exc) || !i32_borrow(ctx, argv[1], &nodes, exc) || !f_borrow(ctx, argv[2], ik, &ibm, exc) ||
        !f_borrow(ctx, argv[3], ok, &out, exc)) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "posePalette: detached array");
    }
    const size_t count = nodes.n;
    if (count * 16 > ibm.n || count * 12 > out.n) return throw_error(ctx, exc, "posePalette: ibm or out too short");
    if (overlaps(out.p, fbytes(out), nodes.p, count * sizeof(int32_t)))
        return throw_error(ctx, exc, "posePalette: out must not share memory with nodes");
    for (size_t i = 0; i < count; i++) {
        const int32_t j = nodes.p[i];
        if (j < 0 || (size_t)j * 16 + 15 > W.n) return throw_error(ctx, exc, "posePalette: node out of range");
    }
    palette(W, nodes.p, count, ibm, out);
    return JSValueMakeUndefined(ctx);
}

// poseEvalClip(times, values, groups, chans, time, cur, dst, flags?, base?, consts?, fresh?)
// Evaluates flattened compiled clip groups at `time` into `dst`, advancing `cur`.
static JSValueRef eval_clip_fn(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, const JSValueRef argv[],
                               JSValueRef *exc) {
    (void)fn; (void)self;
    const int tk = float_kind(ctx, argc, argv, 0, exc), vk = float_kind(ctx, argc, argv, 1, exc);
    const bool gOk = is_int32(ctx, argc, argv, 2, exc), chOk = is_int32(ctx, argc, argv, 3, exc);
    const bool tOk = argc > 4 && JSValueIsNumber(ctx, argv[4]);
    const bool curOk = is_int32(ctx, argc, argv, 5, exc);
    const int dk = float_kind(ctx, argc, argv, 6, exc);
    const int fk = opt_uint8(ctx, argc, argv, 7, exc);
    const int bk = opt_float_kind(ctx, argc, argv, 8, exc);
    const int ck = opt_int32(ctx, argc, argv, 9, exc);
    bool fresh = false;
    bool freshOk = true;
    if (argc > 10 && !JSValueIsUndefined(ctx, argv[10])) {
        if (JSValueIsBoolean(ctx, argv[10])) fresh = JSValueToBoolean(ctx, argv[10]);
        else freshOk = false;
    }
    if (exc && *exc) return JSValueMakeUndefined(ctx);
    if (!tk || !vk || !gOk || !chOk || !tOk || !curOk || !dk || fk < 0 || bk < 0 || ck < 0 || !freshOk) {
        return throw_error(ctx, exc,
            "poseEvalClip(times, values, groups, chans, time, cur, dst, flags?, base?, consts?, fresh?)");
    }
    if (fresh && bk == 0) return throw_error(ctx, exc, "poseEvalClip: fresh requires base");
    const double time = JSValueToNumber(ctx, argv[4], exc);
    if (exc && *exc) return JSValueMakeUndefined(ctx);

    FView times = {0}, values = {0}, dst = {0}, base = {0};
    I32View groups = {0}, chans = {0}, consts = {0};
    I32MutView cur = {0};
    U8View flags = {0};
    if (!f_borrow(ctx, argv[0], tk, &times, exc) || !f_borrow(ctx, argv[1], vk, &values, exc) ||
        !i32_borrow(ctx, argv[2], &groups, exc) || !i32_borrow(ctx, argv[3], &chans, exc) ||
        !i32_mut_borrow(ctx, argv[5], &cur, exc) || !f_borrow(ctx, argv[6], dk, &dst, exc) ||
        (fk == 1 && !u8_borrow(ctx, argv[7], &flags, exc)) ||
        (bk > 0 && !f_borrow(ctx, argv[8], bk, &base, exc)) ||
        (ck == 1 && !i32_borrow(ctx, argv[9], &consts, exc))) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "poseEvalClip: detached array");
    }
    if (groups.n % 5 != 0 || chans.n % 4 != 0 || (ck == 1 && consts.n % 3 != 0))
        return throw_error(ctx, exc, "poseEvalClip: groups (stride 5), chans (stride 4) or consts (stride 3) misaligned");
    const size_t ng = groups.n / 5, nc = chans.n / 4, nk = ck == 1 ? consts.n / 3 : 0;
    if (cur.n < ng) return throw_error(ctx, exc, "poseEvalClip: cur shorter than group count");
    if (fresh && base.n > dst.n) return throw_error(ctx, exc, "poseEvalClip: base longer than dst");
    if (!fresh && nk > 0 && bk == 0) return throw_error(ctx, exc, "poseEvalClip: consts requires base");

    const void *inPtrs[7] = {
        times.p, values.p, groups.p, chans.p,
        fk == 1 ? flags.p : NULL, bk > 0 ? base.p : NULL, ck == 1 ? consts.p : NULL
    };
    const size_t inBytes[7] = {
        fbytes(times), fbytes(values), groups.n * sizeof(int32_t), chans.n * sizeof(int32_t),
        fk == 1 ? flags.n : 0, bk > 0 ? fbytes(base) : 0, ck == 1 ? consts.n * sizeof(int32_t) : 0
    };
    const size_t dstBytes = fbytes(dst), curBytes = cur.n * sizeof(int32_t);
    if (overlaps(dst.p, dstBytes, cur.p, curBytes) ||
        overlaps_any(dst.p, dstBytes, inPtrs, inBytes, 7) ||
        overlaps_any(cur.p, curBytes, inPtrs, inBytes, 7)) {
        return throw_error(ctx, exc, "poseEvalClip: dst and cur must not overlap inputs or each other");
    }
    for (size_t g = 0; g < ng; g++) {
        const int32_t tOff = groups.p[g * 5 + 0];
        const int32_t tLen = groups.p[g * 5 + 1];
        const int32_t c0   = groups.p[g * 5 + 2];
        const int32_t c1   = groups.p[g * 5 + 3];
        if (tOff < 0 || tLen < 1 || (size_t)tOff + (size_t)tLen > times.n)
            return throw_error(ctx, exc, "poseEvalClip: group times out of range");
        if (c0 < 0 || c1 < c0 || (size_t)c1 > nc)
            return throw_error(ctx, exc, "poseEvalClip: group channel range out of range");
        if (cur.p[g] < 0)
            return throw_error(ctx, exc, "poseEvalClip: cursor out of range");
        for (size_t c = (size_t)c0; c < (size_t)c1; c++) {
            const int32_t vOff = chans.p[c * 4 + 0];
            const int32_t dOff = chans.p[c * 4 + 1];
            const int32_t w    = chans.p[c * 4 + 2];
            const int32_t node = chans.p[c * 4 + 3];
            if (w != 3 && w != 4)
                return throw_error(ctx, exc, "poseEvalClip: channel width must be 3 or 4");
            if (vOff < 0 || (size_t)vOff + (size_t)tLen * (size_t)w > values.n)
                return throw_error(ctx, exc, "poseEvalClip: channel values out of range");
            if (dOff < 0 || (size_t)dOff + (size_t)w > dst.n)
                return throw_error(ctx, exc, "poseEvalClip: channel dst offset out of range");
            if (fk == 1 && (node < 0 || (size_t)node >= flags.n))
                return throw_error(ctx, exc, "poseEvalClip: channel node out of range of flags");
        }
    }
    if (!fresh && nk > 0) {
        for (size_t c = 0; c < nk; c++) {
            const int32_t dOff = consts.p[c * 3 + 0];
            const int32_t w    = consts.p[c * 3 + 1];
            const int32_t node = consts.p[c * 3 + 2];
            if (w != 3 && w != 4)
                return throw_error(ctx, exc, "poseEvalClip: const width must be 3 or 4");
            if (dOff < 0 || (size_t)dOff + (size_t)w > dst.n || (size_t)dOff + (size_t)w > base.n)
                return throw_error(ctx, exc, "poseEvalClip: const offset out of range");
            if (fk == 1 && (node < 0 || (size_t)node >= flags.n))
                return throw_error(ctx, exc, "poseEvalClip: const node out of range of flags");
        }
    }
    eval_clip(times, values, groups.p, ng, chans.p, time, cur.p, dst,
              fk == 1 ? flags.p : NULL, base, consts.p, nk, fresh);
    return JSValueMakeUndefined(ctx);
}

// poseBlend(dst, src, weight, tNodes, sNodes, rNodes, rCount, flags?)
// Blends translation (off 0), scale (off 7) and shortest-arc rotation (off 3) from `src` into `dst`.
static JSValueRef blend_fn(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, const JSValueRef argv[],
                           JSValueRef *exc) {
    (void)fn; (void)self;
    const int dk = float_kind(ctx, argc, argv, 0, exc), sk = float_kind(ctx, argc, argv, 1, exc);
    const bool wOk = argc > 2 && JSValueIsNumber(ctx, argv[2]);
    const int tk = opt_int32(ctx, argc, argv, 3, exc);
    const int sck = opt_int32(ctx, argc, argv, 4, exc);
    const int rk = opt_int32(ctx, argc, argv, 5, exc);
    const int fk = opt_uint8(ctx, argc, argv, 7, exc);
    bool rcOk = true;
    double rc = 0.0;
    if (rk == 1) {
        if (argc > 6 && JSValueIsNumber(ctx, argv[6])) rc = JSValueToNumber(ctx, argv[6], exc);
        else rcOk = false;
    } else if (rk == 0 && !is_nullish(ctx, argc, argv, 6)) {
        if (JSValueIsNumber(ctx, argv[6])) rc = JSValueToNumber(ctx, argv[6], exc);
        else rcOk = false;
    }
    if (exc && *exc) return JSValueMakeUndefined(ctx);
    if (!dk || !sk || !wOk || tk < 0 || sck < 0 || rk < 0 || !rcOk || fk < 0) {
        return throw_error(ctx, exc,
            "poseBlend(dst, src, weight, tNodes?, sNodes?, rNodes?, rCount?, flags?)");
    }
    const double weight = JSValueToNumber(ctx, argv[2], exc);
    if (exc && *exc) return JSValueMakeUndefined(ctx);

    FView dst = {0}, src = {0};
    I32View tNodes = {0}, sNodes = {0}, rNodes = {0};
    U8View flags = {0};
    if (!f_borrow(ctx, argv[0], dk, &dst, exc) || !f_borrow(ctx, argv[1], sk, &src, exc) ||
        (tk == 1 && !i32_borrow(ctx, argv[3], &tNodes, exc)) ||
        (sck == 1 && !i32_borrow(ctx, argv[4], &sNodes, exc)) ||
        (rk == 1 && !i32_borrow(ctx, argv[5], &rNodes, exc)) ||
        (fk == 1 && !u8_borrow(ctx, argv[7], &flags, exc))) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "poseBlend: detached array");
    }
    size_t rCount = 0;
    if (rk == 1) {
        if (!(rc >= 0) || rc != floor(rc) || rc > (double)rNodes.n)
            return throw_error(ctx, exc, "poseBlend: rCount must be an integer within rNodes");
        rCount = (size_t)rc;
    } else if (rc != 0.0) {
        return throw_error(ctx, exc, "poseBlend: non-zero rCount requires rNodes");
    }
    const void *inPtrs[5] = {
        src.p, tk == 1 ? tNodes.p : NULL, sck == 1 ? sNodes.p : NULL,
        rk == 1 ? rNodes.p : NULL, fk == 1 ? flags.p : NULL
    };
    const size_t inBytes[5] = {
        fbytes(src), tk == 1 ? tNodes.n * sizeof(int32_t) : 0, sck == 1 ? sNodes.n * sizeof(int32_t) : 0,
        rk == 1 ? rNodes.n * sizeof(int32_t) : 0, fk == 1 ? flags.n : 0
    };
    if (overlaps_any(dst.p, fbytes(dst), inPtrs, inBytes, 5))
        return throw_error(ctx, exc, "poseBlend: dst must not overlap src, node arrays, or flags");
    for (size_t k = 0; k < tNodes.n; k++) {
        const int32_t i = tNodes.p[k];
        if (i < 0 || ((size_t)i + 1) * 10 > dst.n || ((size_t)i + 1) * 10 > src.n || (fk == 1 && (size_t)i >= flags.n))
            return throw_error(ctx, exc, "poseBlend: tNodes index out of range");
    }
    for (size_t k = 0; k < sNodes.n; k++) {
        const int32_t i = sNodes.p[k];
        if (i < 0 || ((size_t)i + 1) * 10 > dst.n || ((size_t)i + 1) * 10 > src.n || (fk == 1 && (size_t)i >= flags.n))
            return throw_error(ctx, exc, "poseBlend: sNodes index out of range");
    }
    for (size_t k = 0; k < rCount; k++) {
        const int32_t i = rNodes.p[k];
        if (i < 0 || ((size_t)i + 1) * 10 > dst.n || ((size_t)i + 1) * 10 > src.n)
            return throw_error(ctx, exc, "poseBlend: rNodes index out of range");
    }
    if (tNodes.n > 0) blend_vec(dst, src, weight, tNodes.p, tNodes.n, 0, fk == 1 ? flags.p : NULL);
    if (sNodes.n > 0) blend_vec(dst, src, weight, sNodes.p, sNodes.n, 7, fk == 1 ? flags.p : NULL);
    if (rCount > 0) blend_rot(dst, src, weight, rNodes.p, rCount);
    return JSValueMakeUndefined(ctx);
}

// poseRenormRot(dst, nodes, count): renormalizes quaternions at nodes[k] * 10 + 3 in place.
static JSValueRef renorm_rot_fn(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                JSValueRef *exc) {
    (void)fn; (void)self;
    const int dk = float_kind(ctx, argc, argv, 0, exc);
    const bool nOk = is_int32(ctx, argc, argv, 1, exc);
    const bool cOk = argc > 2 && JSValueIsNumber(ctx, argv[2]);
    if (exc && *exc) return JSValueMakeUndefined(ctx);
    if (!dk || !nOk || !cOk) {
        return throw_error(ctx, exc, "poseRenormRot(dst: Float32Array|Float64Array, nodes: Int32Array, count)");
    }
    const double c = JSValueToNumber(ctx, argv[2], exc);
    if (exc && *exc) return JSValueMakeUndefined(ctx);
    FView dst = {0};
    I32View nodes = {0};
    if (!f_borrow(ctx, argv[0], dk, &dst, exc) || !i32_borrow(ctx, argv[1], &nodes, exc)) {
        if (exc && *exc) return JSValueMakeUndefined(ctx);
        return throw_error(ctx, exc, "poseRenormRot: detached array");
    }
    if (!(c >= 0) || c != floor(c) || c > (double)nodes.n)
        return throw_error(ctx, exc, "poseRenormRot: count must be an integer within nodes");
    const size_t count = (size_t)c;
    if (overlaps(dst.p, fbytes(dst), nodes.p, nodes.n * sizeof(int32_t)))
        return throw_error(ctx, exc, "poseRenormRot: dst must not overlap nodes");
    for (size_t k = 0; k < count; k++) {
        const int32_t i = nodes.p[k];
        if (i < 0 || ((size_t)i + 1) * 10 > dst.n)
            return throw_error(ctx, exc, "poseRenormRot: node out of range");
    }
    renorm_rot(dst, nodes.p, count);
    return JSValueMakeUndefined(ctx);
}

static void define_fn(JSContextRef ctx, JSObjectRef target, const char *name, JSObjectCallAsFunctionCallback cb) {
    JSStringRef s = JSStringCreateWithUTF8CString(name);
    JSObjectRef f = JSObjectMakeFunctionWithCallback(ctx, s, cb);
    JSObjectSetProperty(ctx, target, s, f, kJSPropertyAttributeDontEnum, NULL);
    JSStringRelease(s);
}

void couch_pose_install(JSGlobalContextRef ctx, JSObjectRef target) {
    define_fn(ctx, target, "poseCompose", compose_fn);
    define_fn(ctx, target, "posePalette", palette_fn);
    define_fn(ctx, target, "poseEvalClip", eval_clip_fn);
    define_fn(ctx, target, "poseBlend", blend_fn);
    define_fn(ctx, target, "poseRenormRot", renorm_rot_fn);
}
