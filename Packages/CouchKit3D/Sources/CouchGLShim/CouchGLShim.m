#include "CouchGLShim.h"
#include "CouchGLConstants.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>

#if __has_include(<CanvasNative/canvas_native.h>)
#define COUCH_GL_HAS_CANVAS_NATIVE 1
#include <CanvasNative/canvas_native.h>
#include <TargetConditionals.h>
// The overlay compositor uses raw ES3 in CanvasNative's EAGL context (no OpenGLES on Catalyst / visionOS).
#if TARGET_OS_TV || (TARGET_OS_IOS && !TARGET_OS_MACCATALYST)
#define COUCH_GL_HAS_GLES 1
#include <OpenGLES/ES3/gl.h>
#include <OpenGLES/ES3/glext.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/EAGLIOSurface.h>
#include <IOSurface/IOSurfaceRef.h>
#include <mach/mach_time.h>
#else
#define COUCH_GL_HAS_GLES 0
#endif
#else
#define COUCH_GL_HAS_CANVAS_NATIVE 0
#endif

// MARK: - Method surface (single source of truth for both the bindings and couch_gl_method_names)

#define COUCH_GL1_METHODS(X) \
    X(activeTexture) X(attachShader) X(bindAttribLocation) X(bindBuffer) X(bindFramebuffer) \
    X(bindRenderbuffer) X(bindTexture) X(blendColor) X(blendEquation) X(blendEquationSeparate) \
    X(blendFunc) X(blendFuncSeparate) X(bufferData) X(bufferSubData) X(checkFramebufferStatus) \
    X(clear) X(clearColor) X(clearDepth) X(clearStencil) X(colorMask) X(compileShader) \
    X(createBuffer) X(createFramebuffer) X(createProgram) X(createRenderbuffer) X(createShader) \
    X(createTexture) X(cullFace) X(deleteBuffer) X(deleteFramebuffer) X(deleteProgram) \
    X(deleteRenderbuffer) X(deleteShader) X(deleteTexture) X(depthFunc) X(depthMask) X(depthRange) \
    X(detachShader) X(disable) X(disableVertexAttribArray) X(drawArrays) X(drawElements) X(enable) \
    X(enableVertexAttribArray) X(finish) X(flush) X(framebufferRenderbuffer) X(framebufferTexture2D) \
    X(frontFace) X(generateMipmap) X(getActiveAttrib) X(getActiveUniform) X(getAttribLocation) X(getError) \
    X(getExtension) X(getParameter) X(getProgramInfoLog) X(getProgramParameter) X(getShaderInfoLog) \
    X(getShaderParameter) X(getShaderPrecisionFormat) \
    X(getSupportedExtensions) X(getUniformLocation) X(hint) X(isContextLost) X(isEnabled) X(lineWidth) \
    X(linkProgram) X(pixelStorei) X(polygonOffset) X(readPixels) X(renderbufferStorage) X(scissor) \
    X(shaderSource) X(stencilFunc) X(stencilFuncSeparate) X(stencilMask) X(stencilMaskSeparate) \
    X(stencilOp) X(stencilOpSeparate) X(texImage2D) X(texParameterf) X(texParameteri) X(texSubImage2D) \
    X(uniform1f) X(uniform1fv) X(uniform1i) X(uniform1iv) X(uniform2f) X(uniform2fv) X(uniform2i) \
    X(uniform2iv) X(uniform3f) X(uniform3fv) X(uniform3i) X(uniform3iv) X(uniform4f) X(uniform4fv) \
    X(uniform4i) X(uniform4iv) X(uniformMatrix2fv) X(uniformMatrix3fv) X(uniformMatrix4fv) X(useProgram) \
    X(vertexAttrib1f) X(vertexAttrib2f) X(vertexAttrib3f) X(vertexAttrib4f) X(vertexAttrib4fv) \
    X(vertexAttribPointer) X(viewport)

#define COUCH_GL2_METHODS(X) \
    X(bindVertexArray) X(blitFramebuffer) X(clearBufferfv) X(createVertexArray) X(deleteVertexArray) \
    X(drawArraysInstanced) X(drawBuffers) X(drawElementsInstanced) X(readBuffer) \
    X(renderbufferStorageMultisample) X(texImage3D) X(texStorage2D) X(texStorage3D) X(texSubImage3D) \
    X(uniform1ui) X(vertexAttribDivisor) X(vertexAttribIPointer)

#define COUCH_GL_NAME(name) #name,
static const char *const kGL1MethodNames[] = { COUCH_GL1_METHODS(COUCH_GL_NAME) NULL };
static const char *const kGL12MethodNames[] = { COUCH_GL1_METHODS(COUCH_GL_NAME) COUCH_GL2_METHODS(COUCH_GL_NAME) NULL };

typedef struct { const char *name; double value; } CouchGLConstant;
#define COUCH_GL_CONST(name, value) { #name, (double)(value) },
static const CouchGLConstant kGL1Constants[] = { COUCH_GL1_CONSTANTS(COUCH_GL_CONST) };
static const CouchGLConstant kGL2Constants[] = { COUCH_GL2_CONSTANTS(COUCH_GL_CONST) };
#define COUNT_OF(a) (sizeof(a) / sizeof((a)[0]))

const char *const *couch_gl_method_names(int version) { return version >= 2 ? kGL12MethodNames : kGL1MethodNames; }
size_t couch_gl_constant_count(void) { return COUNT_OF(kGL1Constants) + COUNT_OF(kGL2Constants); }
bool couch_gl_is_available(void) { return COUCH_GL_HAS_CANVAS_NATIVE; }

static CouchGLStats gStats;
CouchGLStats couch_gl_stats(void) { return gStats; }
void couch_gl_reset_stats(void) { memset(&gStats, 0, sizeof(gStats)); }

// MARK: - Zero-copy byte borrowing (all platforms)

static JSValueRef get_prop(JSContextRef ctx, JSObjectRef obj, const char *name, JSValueRef *exc) {
    JSStringRef n = JSStringCreateWithUTF8CString(name);
    JSValueRef v = JSObjectGetProperty(ctx, obj, n, exc);
    JSStringRelease(n);
    return v;
}

static double get_number_prop(JSContextRef ctx, JSObjectRef obj, const char *name, JSValueRef *exc) {
    JSValueRef v = get_prop(ctx, obj, name, exc);
    if (!v || !JSValueIsNumber(ctx, v)) return NAN;
    return JSValueToNumber(ctx, v, exc);
}

static bool is_data_view(JSContextRef ctx, JSObjectRef obj, JSValueRef *exc) {
    JSValueRef ctor = get_prop(ctx, JSContextGetGlobalObject(ctx), "DataView", exc);
    if (!ctor || !JSValueIsObject(ctx, ctor)) return false;
    return JSValueIsInstanceOfConstructor(ctx, obj, (JSObjectRef)ctor, exc);
}

bool couch_gl_borrow_bytes(JSContextRef ctx, JSValueRef value, CouchGLBytes *out, JSValueRef *exc) {
    memset(out, 0, sizeof(*out));
    if (!value || !JSValueIsObject(ctx, value)) return false;
    JSObjectRef obj = (JSObjectRef)value;
    JSTypedArrayType type = JSValueGetTypedArrayType(ctx, value, exc);

    if (type == kJSTypedArrayTypeArrayBuffer) {
        out->bytes = JSObjectGetArrayBufferBytesPtr(ctx, obj, exc);
        out->byteLength = out->bytes ? JSObjectGetArrayBufferByteLength(ctx, obj, exc) : 0;
        out->type = type;
        gStats.typedArrayBorrows++;
        gStats.typedArrayBytes += out->byteLength;
        return true;
    }

    if (type != kJSTypedArrayTypeNone) {
        size_t byteLength = JSObjectGetTypedArrayByteLength(ctx, obj, exc);
        const uint8_t *base = JSObjectGetTypedArrayBytesPtr(ctx, obj, exc);
        if (!base && byteLength > 0) return false;
        // BytesPtr is the ArrayBuffer base, NOT the view start: subarray() / offset views need byteOffset.
        size_t byteOffset = base ? JSObjectGetTypedArrayByteOffset(ctx, obj, exc) : 0;
        out->bytes = base ? base + byteOffset : NULL;
        out->byteLength = byteLength;
        out->type = type;
        gStats.typedArrayBorrows++;
        gStats.typedArrayBytes += byteLength;
        return true;
    }

    if (is_data_view(ctx, obj, exc)) {
        JSValueRef buffer = get_prop(ctx, obj, "buffer", exc);
        if (!buffer || JSValueGetTypedArrayType(ctx, buffer, exc) != kJSTypedArrayTypeArrayBuffer) return false;
        if (exc && *exc) return false;
        double offset = get_number_prop(ctx, obj, "byteOffset", exc);
        if (exc && *exc) return false;
        double length = get_number_prop(ctx, obj, "byteLength", exc);
        if (exc && *exc) return false;
        if (!(offset >= 0) || !(length >= 0)) return false;
        JSObjectRef bufObj = (JSObjectRef)buffer;
        const uint8_t *base = JSObjectGetArrayBufferBytesPtr(ctx, bufObj, exc);
        size_t total = base ? JSObjectGetArrayBufferByteLength(ctx, bufObj, exc) : 0;
        // byteOffset / byteLength are ordinary properties a script can shadow: compare as doubles before casting.
        if (!(offset <= (double)total) || !(length <= (double)total - offset)) return false;
        out->bytes = base ? base + (size_t)offset : NULL;
        out->byteLength = (size_t)length;
        out->type = kJSTypedArrayTypeNone;
        out->isDataView = true;
        gStats.typedArrayBorrows++;
        gStats.typedArrayBytes += out->byteLength;
        return true;
    }
    return false;
}

// MARK: - Argument validation (all platforms)

enum {
    COUCH_GL_NO_ERROR = 0, COUCH_GL_INVALID_ENUM = 0x0500, COUCH_GL_INVALID_VALUE = 0x0501,
    COUCH_GL_INVALID_OPERATION = 0x0502, COUCH_GL_UNPACK_ALIGNMENT = 0x0CF5, COUCH_GL_FRAGMENT_SHADER = 0x8B30,
    COUCH_GL_VERTEX_SHADER = 0x8B31, COUCH_GL_LOW_FLOAT = 0x8DF0, COUCH_GL_HIGH_INT = 0x8DF5,
    COUCH_GL_PIXEL_UNPACK_BUFFER = 0x88EC, COUCH_GL_UNPACK_FLIP_Y_WEBGL = 0x9240,
    COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL = 0x9241, COUCH_GL_FLOAT_32_UNSIGNED_INT_24_8_REV = 0x8DAD,
};

bool couch_gl_is_valid_precision_query(uint32_t shaderType, uint32_t precisionType) {
    bool shader = shaderType == COUCH_GL_VERTEX_SHADER || shaderType == COUCH_GL_FRAGMENT_SHADER;
    return shader && precisionType >= COUCH_GL_LOW_FLOAT && precisionType <= COUCH_GL_HIGH_INT;
}

static size_t unpack_components(uint32_t format) {
    switch (format) {
        case 0x1903: case 0x1906: case 0x1909: case 0x8D94: case 0x1902: return 1;  // RED ALPHA LUMINANCE RED_INTEGER DEPTH_COMPONENT
        case 0x8227: case 0x190A: case 0x8228: case 0x84F9: return 2;               // RG LUMINANCE_ALPHA RG_INTEGER DEPTH_STENCIL
        case 0x1907: case 0x8D98: return 3;                                         // RGB RGB_INTEGER
        case 0x1908: case 0x8D99: return 4;                                         // RGBA RGBA_INTEGER
        default: return 0;
    }
}

// Bytes per pixel for a client-memory upload type, or 0 when WebGL 2 accepts no ArrayBufferView for it.
static size_t unpack_bytes_per_pixel(uint32_t type, size_t components) {
    switch (type) {
        case 0x1400: case 0x1401: return components;                                // BYTE UNSIGNED_BYTE
        case 0x1402: case 0x1403: case 0x140B: return components * 2;              // SHORT UNSIGNED_SHORT HALF_FLOAT
        case 0x1404: case 0x1405: case 0x1406: return components * 4;              // INT UNSIGNED_INT FLOAT
        case 0x8363: case 0x8033: case 0x8034: return 2;                           // packed 5_6_5 4_4_4_4 5_5_5_1
        case 0x8368: case 0x8C3B: case 0x8C3E: case 0x84FA: return 4;              // 2_10_10_10_REV 10F_11F_11F_REV 5_9_9_9_REV 24_8
        default: return 0;                                                         // incl. FLOAT_32_UNSIGNED_INT_24_8_REV
    }
}

uint32_t couch_gl_unpack_byte_length(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t depth,
                                     int32_t alignment, size_t *out) {
    size_t components = unpack_components(format);
    size_t bpp = components ? unpack_bytes_per_pixel(type, components) : 0;
    if (!bpp) return COUCH_GL_INVALID_ENUM;
    if (width < 0 || height < 0 || depth < 0) return COUCH_GL_INVALID_VALUE;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    if (width == 0 || height == 0 || depth == 0) { *out = 0; return COUCH_GL_NO_ERROR; }
    // Every row but the last is padded to the unpack alignment (GL ES 3.0 §3.8.3 / WebGL 2 §5.36).
    size_t row, padded, rows, body, total;
    if (__builtin_mul_overflow((size_t)width, bpp, &row) ||
        __builtin_add_overflow(row, (size_t)alignment - 1, &padded) ||
        __builtin_mul_overflow((size_t)height, (size_t)depth, &rows) ||
        __builtin_mul_overflow(padded / (size_t)alignment * (size_t)alignment, rows - 1, &body) ||
        __builtin_add_overflow(body, row, &total))
        return COUCH_GL_INVALID_OPERATION;
    *out = total;
    return COUCH_GL_NO_ERROR;
}

// Bytes from one row's start to the next's: width × pixel size, rounded up to the unpack alignment.
static bool unpack_row_stride(uint32_t format, uint32_t type, int32_t width, int32_t alignment, size_t *out) {
    size_t components = unpack_components(format);
    size_t bpp = components ? unpack_bytes_per_pixel(type, components) : 0;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    size_t row, padded;
    if (!bpp || width < 0 || __builtin_mul_overflow((size_t)width, bpp, &row) ||
        __builtin_add_overflow(row, (size_t)alignment - 1, &padded))
        return false;
    *out = padded / (size_t)alignment * (size_t)alignment;
    return true;
}

bool couch_gl_view_matches_type(JSTypedArrayType view, uint32_t type) {
    switch (type) {
        case 0x1400: return view == kJSTypedArrayTypeInt8Array;
        case 0x1401: return view == kJSTypedArrayTypeUint8Array || view == kJSTypedArrayTypeUint8ClampedArray;
        case 0x1402: return view == kJSTypedArrayTypeInt16Array;
        case 0x1403: case 0x8363: case 0x8033: case 0x8034: case 0x140B: return view == kJSTypedArrayTypeUint16Array;
        case 0x1404: return view == kJSTypedArrayTypeInt32Array;
        case 0x1405: case 0x8368: case 0x8C3B: case 0x8C3E: case 0x84FA: return view == kJSTypedArrayTypeUint32Array;
        case 0x1406: return view == kJSTypedArrayTypeFloat32Array;
        default: return false;
    }
}

#if COUCH_GL_HAS_CANVAS_NATIVE

// MARK: - Context + wrapper classes

// Vertex array state the draw calls check (WebGL 1 §6.6, WebGL 2 §5.18): an enabled attribute with no buffer
// would make GL read a client array at its offset, which WebGL forbids (INVALID_OPERATION).
#define COUCH_GL_MAX_ATTRIBS 32
typedef struct {
    uint32_t enabled;  // enableVertexAttribArray bits
    uint32_t backed;   // attributes whose vertexAttrib*Pointer captured a buffer
    uint32_t buffer[COUCH_GL_MAX_ATTRIBS];
    uint32_t elementBuffer;
    bool tracked;  // this slot has followed its VAO since creation; a slot that missed any of it fails draws closed
} CouchGLVertexState;

typedef struct CouchGLContext {
    struct WebGLState *state;
    int version;
    uint32_t serial;  // owner tag for the handles this context creates; never reused
    atomic_int refs;  // the JS object, plus one per native call in progress
    CouchGLQueue queue;
    // 2D overlay compositor (couch_gl_overlay_*): raw GL objects in CanvasNative's EAGL context.
    int overlayReady;  // 0 not prepared, 1 ready, -1 unsupported
    uint32_t overlayProgram, overlayVAO, overlayTextures[COUCH_GL_OVERLAY_TEXTURES];
    int overlayTextureWidth[COUCH_GL_OVERLAY_TEXTURES], overlayTextureHeight[COUCH_GL_OVERLAY_TEXTURES];
    int32_t overlayFramebuffer;
    int overlayMaxTextureSize, overlayMaxDrawBuffers;
    bool overlayBGRA;  // COUCHKIT_HUD_GL_FORMAT=bgra: upload as BGRA (the driver's native order) + texture swizzle
    // Zero-copy frames: one texture per canvas IOSurface (retained), and the surfaces the GPU may still read,
    // each holding an IOSurface use count until its fence signals.
    int overlaySurfaceSupport;  // 0 untried, 1 works, -1 failed
    uint32_t overlayFrameNo;
    struct { void *surface; uint32_t texture, lastUse; } overlaySurfaces[6];
    struct { void *surface; void *fence; } overlayInFlight[16];
    int overlayInFlightCount;
    // GL errors the game raised before the overlay checked its own, oldest first, each code once (as GL's
    // own flags behave); getError reports them before anything newer.
    uint32_t stashedErrors[8];  // more than the distinct codes GLES and WebGL define
    int stashedCount;
    // PIXEL_UNPACK_BUFFER binding (GL name). CanvasNative's getParameter cannot report it, so bindBuffer (direct
    // and batched) and deleteBuffer keep it.
    uint32_t unpackBuffer;
    // ARRAY_BUFFER binding (context state) and vertex arrays (VAO state, indexed by GL name; slot 0 is the
    // default VAO), kept by bindBuffer, vertexAttrib*Pointer, enable/disableVertexAttribArray, bindVertexArray and
    // the deletes, direct and batched. A VAO without a slot (allocation failed) fails every draw closed.
    uint32_t arrayBuffer;
    uint32_t attribLimit;  // min(MAX_VERTEX_ATTRIBS, COUCH_GL_MAX_ATTRIBS)
    uint32_t vertexArray;
    CouchGLVertexState *vertexStates;
    uint32_t vertexStateCount;
} CouchGLContext;

static void stash_error(CouchGLContext *c, uint32_t e) {
    if (!e) return;
    for (int i = 0; i < c->stashedCount; i++) if (c->stashedErrors[i] == e) return;
    if (c->stashedCount < (int)(sizeof(c->stashedErrors) / sizeof(c->stashedErrors[0])))
        c->stashedErrors[c->stashedCount++] = e;
}

// An error the shim raises itself. GL errors already pending were raised first, so they are stashed ahead of it.
static void raise_error(CouchGLContext *c, uint32_t e) {
    for (int i = 0; i < 8; i++) {
        uint32_t pending = (uint32_t)canvas_native_webgl_get_error(c->state);
        if (!pending) break;
        stash_error(c, pending);
    }
    stash_error(c, e);
}

enum {
    COUCH_GL_ARRAY_BUFFER = 0x8892, COUCH_GL_ELEMENT_ARRAY_BUFFER = 0x8893, COUCH_GL_MAX_VERTEX_ATTRIBS = 0x8869,
    COUCH_GL_VERTEX_ARRAY_SLOTS_MAX = 1 << 16,
};

static CouchGLVertexState *vertex_state(CouchGLContext *c) {
    if (c->vertexArray >= c->vertexStateCount) return NULL;
    CouchGLVertexState *v = &c->vertexStates[c->vertexArray];
    return v->tracked ? v : NULL;
}

// A fresh (or reused) VAO name starts with GL's initial state: every attribute disabled, no buffers.
static void vertex_state_reset(CouchGLContext *c, uint32_t vao) {
    if (vao == 0 || vao >= COUCH_GL_VERTEX_ARRAY_SLOTS_MAX) return;
    if (vao >= c->vertexStateCount) {
        uint32_t count = c->vertexStateCount ? c->vertexStateCount : 16;
        while (count <= vao) count *= 2;
        if (count > COUCH_GL_VERTEX_ARRAY_SLOTS_MAX) count = COUCH_GL_VERTEX_ARRAY_SLOTS_MAX;
        CouchGLVertexState *grown = realloc(c->vertexStates, sizeof(CouchGLVertexState) * count);
        if (!grown) return;
        memset(grown + c->vertexStateCount, 0, sizeof(CouchGLVertexState) * (count - c->vertexStateCount));
        c->vertexStates = grown;
        c->vertexStateCount = count;
    }
    memset(&c->vertexStates[vao], 0, sizeof(CouchGLVertexState));
    c->vertexStates[vao].tracked = true;
}

static void track_bind_buffer(CouchGLContext *c, uint32_t target, uint32_t buffer) {
    if (target == COUCH_GL_PIXEL_UNPACK_BUFFER) c->unpackBuffer = buffer;
    else if (target == COUCH_GL_ARRAY_BUFFER) c->arrayBuffer = buffer;
    else if (target == COUCH_GL_ELEMENT_ARRAY_BUFFER) {
        CouchGLVertexState *v = vertex_state(c);
        if (v) v->elementBuffer = buffer;
    }
}

// GL resets every binding of a deleted buffer in the current context, including the bound VAO's attributes;
// VAOs that are not bound keep their reference (ES 3.0 §2.9.1).
static void track_delete_buffer(CouchGLContext *c, uint32_t buffer) {
    if (!buffer) return;
    if (buffer == c->unpackBuffer) c->unpackBuffer = 0;
    if (buffer == c->arrayBuffer) c->arrayBuffer = 0;
    CouchGLVertexState *v = vertex_state(c);
    if (!v) return;
    if (v->elementBuffer == buffer) v->elementBuffer = 0;
    for (uint32_t bits = v->backed; bits; bits &= bits - 1) {
        uint32_t i = (uint32_t)__builtin_ctz(bits);
        if (v->buffer[i] == buffer) { v->buffer[i] = 0; v->backed &= ~(1u << i); }
    }
}

static void track_bind_vertex_array(CouchGLContext *c, uint32_t vao) { c->vertexArray = vao; }

// True when a draw may reach GL: every enabled attribute has a buffer and, for indexed draws, the bound VAO
// has an element buffer. Otherwise raises INVALID_OPERATION. O(1), no allocation: it runs on every draw.
static inline bool draw_ready(CouchGLContext *c, bool indexed) {
    const CouchGLVertexState *v = vertex_state(c);
    if (v && !(v->enabled & ~v->backed) && (!indexed || v->elementBuffer)) return true;
    raise_error(c, COUCH_GL_INVALID_OPERATION);
    return false;
}

static void overlay_release_surfaces(CouchGLContext *c);

static void context_release(CouchGLContext *c) {
    if (atomic_fetch_sub(&c->refs, 1) != 1) return;
    overlay_release_surfaces(c);
    couch_gl_queue_destroy(&c->queue);
    free(c->vertexStates);
    free(c);
}

static atomic_uint gNextSerial = 1;
// gGLContextClass is the empty parent of both context classes, so finding a context is one class check per
// prototype level, while neither context class inherits the other's prototype.
static JSClassRef gGLContextClass, gGL1Class, gGL2Class;
static JSClassRef gShaderClass, gProgramClass, gBufferClass, gTextureClass, gFramebufferClass,
    gRenderbufferClass, gVertexArrayClass, gUniformLocationClass, gActiveInfoClass, gPrecisionFormatClass;

// Rust's slice::from_raw_parts rejects NULL even for empty slices.
static const uint8_t kEmptyBytes[16] = {0};
#define NONNULL(p) ((p) ? (const void *)(p) : (const void *)kEmptyBytes)

// `self` must be a native context or an object whose prototype chain reaches one (the batch wrapper is
// `Object.create(gl)`). Anything else resolves to no context and the call is a no-op, so a native call
// can never land on a different context than the one its hot ops queue on.
static inline CouchGLContext *ctx_context(JSContextRef ctx, JSObjectRef self) {
    JSObjectRef o = self;
    for (int depth = 0; o && depth < 16; depth++) {
        if (JSValueIsObjectOfClass(ctx, o, gGLContextClass)) return JSObjectGetPrivate(o);
        JSValueRef proto = JSObjectGetPrototype(ctx, o);
        o = JSValueIsObject(ctx, proto) ? (JSObjectRef)proto : NULL;
    }
    return NULL;
}
static inline struct WebGLState *ctx_state(JSContextRef ctx, JSObjectRef self) {
    CouchGLContext *c = ctx_context(ctx, self);
    return c ? c->state : NULL;
}

// Every native entry point replays the JS queue first (so a call reached any way, including through the
// raw prototype, runs after everything queued before it) and marks itself as running, so hot ops reached
// re-entrantly during its argument conversion call through instead of queueing behind it.
static void exec_batch_op(const CouchGLBatchOp *r, void *user);
// The scope also holds a context reference, so a finalizer that runs while argument conversion executes
// JS (and drops the last JS reference to the context) cannot free it under the call.
typedef struct { CouchGLContext *context; int32_t *depth; } NativeScope;
static inline NativeScope native_enter(CouchGLContext *c) {
    atomic_fetch_add(&c->refs, 1);
    NativeScope scope = { c, NULL };
    if (couch_gl_queue_pending(&c->queue)) couch_gl_queue_drain(&c->queue, exec_batch_op, c);
    // This context's queue is empty, so none of its records can still name a collected handle.
    couch_gl_handle_reap(c->serial);
    if (c->queue.header) {
        scope.depth = &c->queue.header[COUCH_GL_QUEUE_DEPTH];
        (*scope.depth)++;
    }
    return scope;
}
static inline void native_exit(NativeScope *scope) {
    if (scope->depth) (*scope->depth)--;
    if (scope->context) context_release(scope->context);
}

static inline double arg_num(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (i >= argc) return 0.0;
    double d = JSValueToNumber(ctx, argv[i], exc);
    return isfinite(d) ? d : 0.0;
}
static inline int64_t arg_i64(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    double d = arg_num(ctx, argc, argv, i, exc);
    if (d >= 9.2e18 || d <= -9.2e18) return 0;
    return (int64_t)d;
}
// Omitted and explicit `undefined` floats both read as 0 (the batch cannot tell them apart); NaN stays NaN.
static inline float arg_f(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (i >= argc || JSValueIsUndefined(ctx, argv[i])) return 0.0f;
    return (float)JSValueToNumber(ctx, argv[i], exc);
}

// Argument conversion can run JS that throws; the GL call is then skipped (the exception propagates),
// matching the batch, which never records a call whose arguments threw. Only use these where an early
// return leaks nothing.
#define CHECKED(expr) ({ __typeof__(expr) v_ = (expr); if (exc && *exc) return JSValueMakeUndefined(ctx); v_; })
#define ARGF(i) CHECKED(arg_f(ctx, argc, argv, (i), exc))
#define ARGU(i) CHECKED((uint32_t)arg_i64(ctx, argc, argv, (i), exc))
#define ARGI(i) CHECKED((int32_t)arg_i64(ctx, argc, argv, (i), exc))
#define ARGP(i) CHECKED((intptr_t)arg_i64(ctx, argc, argv, (i), exc))
#define ARGB(i) ((i) < argc ? JSValueToBoolean(ctx, argv[(i)]) : false)
#define ARG_IS_NUMBER(i) ((i) < argc && JSValueIsNumber(ctx, argv[(i)]))
#define ARG_IS_NULLISH(i) ((i) >= argc || JSValueIsNull(ctx, argv[(i)]) || JSValueIsUndefined(ctx, argv[(i)]))

#define GLFN(name) \
    static JSValueRef gl_##name(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc, \
                                const JSValueRef argv[], JSValueRef *exc)
#define STATE() \
    CouchGLContext *C_ = ctx_context(ctx, self); \
    struct WebGLState *S = C_ ? C_->state : NULL; \
    if (!S) return JSValueMakeUndefined(ctx); \
    NativeScope scope_ __attribute__((cleanup(native_exit), unused)) = native_enter(C_); \
    gStats.calls++
#define UNDEF return JSValueMakeUndefined(ctx)
// WebGL 2 methods borrowed onto a WebGL 1 context (WebIDL's receiver check): GL ES 2 would ignore them while the
// shim's vertex state followed them.
#define WEBGL2_ONLY(fn) \
    if (C_->version < 2) { throw_type_error(ctx, fn ": Illegal invocation", exc); UNDEF; }

static char *arg_cstring(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSValueRef *exc) {
    if (i >= argc) return NULL;
    JSStringRef s = JSValueToStringCopy(ctx, argv[i], exc);
    if (!s) return NULL;
    size_t cap = JSStringGetMaximumUTF8CStringSize(s);
    char *buf = malloc(cap);
    JSStringGetUTF8CString(s, buf, cap);
    JSStringRelease(s);
    return buf;
}

static JSValueRef make_string(JSContextRef ctx, const char *utf8) {
    JSStringRef s = JSStringCreateWithUTF8CString(utf8 ? utf8 : "");
    JSValueRef v = JSValueMakeString(ctx, s);
    JSStringRelease(s);
    return v;
}

// Owned C strings from CanvasNative (CString::into_raw) are released with canvas_native_string_destroy.
static JSValueRef take_native_string(JSContextRef ctx, const char *s) {
    JSValueRef v = make_string(ctx, s);
    if (s) canvas_native_string_destroy((char *)s);
    return v;
}

// Wrapper private data is the handle's registry id (see couch_gl_handle_new), mirrored in a read-only
// `__id` property so the JS command batch can encode handles without a native call. Deleting a handle
// only marks the registry slot dead; the slot is freed when the wrapper is collected.
static JSStringRef id_key(void) {
    static JSStringRef key;
    if (!key) key = JSStringCreateWithUTF8CString("__id");
    return key;
}
static int handle_kind(JSClassRef cls) {
    if (cls == gBufferClass) return COUCH_GL_HANDLE_BUFFER;
    if (cls == gTextureClass) return COUCH_GL_HANDLE_TEXTURE;
    if (cls == gUniformLocationClass) return COUCH_GL_HANDLE_UNIFORM_LOCATION;
    if (cls == gProgramClass) return COUCH_GL_HANDLE_PROGRAM;
    if (cls == gVertexArrayClass) return COUCH_GL_HANDLE_VERTEX_ARRAY;
    if (cls == gFramebufferClass) return COUCH_GL_HANDLE_FRAMEBUFFER;
    if (cls == gRenderbufferClass) return COUCH_GL_HANDLE_RENDERBUFFER;
    return COUCH_GL_HANDLE_SHADER;
}
static void wrapper_finalize(JSObjectRef obj) {
    uintptr_t id = (uintptr_t)JSObjectGetPrivate(obj);
    if (id) couch_gl_handle_release((double)id);
}
static JSValueRef wrap_owned(JSContextRef ctx, JSClassRef cls, int64_t name, uint32_t owner) {
    double id = couch_gl_handle_new(handle_kind(cls), owner, name);
    if (id == 0) return JSValueMakeNull(ctx);
    JSObjectRef obj = JSObjectMake(ctx, cls, (void *)(uintptr_t)id);
    JSObjectSetProperty(ctx, obj, id_key(), JSValueMakeNumber(ctx, id),
                        kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
    return obj;
}
static JSValueRef wrap_object_owned(JSContextRef ctx, JSClassRef cls, uint32_t name, uint32_t owner) {
    return name == 0 ? JSValueMakeNull(ctx) : wrap_owned(ctx, cls, name, owner);
}
// null / undefined / omitted is an explicit "none" (`missing`). Anything else must be a live handle of this
// kind owned by this context; otherwise it is rejected and the call is skipped (WebGL's INVALID_OPERATION /
// TypeError), rather than silently unbinding.
#define HANDLE_REJECTED INT64_MIN
static int64_t unwrap_raw(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSClassRef cls,
                          uint32_t owner, int64_t missing) {
    if (i >= argc || JSValueIsNull(ctx, argv[i]) || JSValueIsUndefined(ctx, argv[i])) return missing;
    if (!JSValueIsObjectOfClass(ctx, argv[i], cls)) return HANDLE_REJECTED;
    uintptr_t id = (uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[i]);
    int64_t name;
    return couch_gl_handle_lookup((double)id, handle_kind(cls), owner, &name) ? name : HANDLE_REJECTED;
}
#define UNWRAP_AS(type, i, cls, missing) ({ \
    int64_t h_ = unwrap_raw(ctx, argc, argv, (i), (cls), C_->serial, (missing)); \
    if (h_ == HANDLE_REJECTED) return JSValueMakeUndefined(ctx); \
    (type)h_; })
// Inside a GLFN (after STATE()), handles are created for and resolved against the receiving context.
#define wrap(ctx, cls, name) wrap_owned((ctx), (cls), (name), C_->serial)
#define wrap_object(ctx, cls, name) wrap_object_owned((ctx), (cls), (name), C_->serial)
#define UNWRAP(i, cls) UNWRAP_AS(uint32_t, (i), (cls), 0)
#define UNWRAP_LOC(i) UNWRAP_AS(int32_t, (i), gUniformLocationClass, -1)

static void invalidate(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, JSClassRef cls) {
    if (i < argc && JSValueIsObjectOfClass(ctx, argv[i], cls))
        couch_gl_handle_invalidate((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[i]));
}

static size_t element_size(JSTypedArrayType t) {
    switch (t) {
        case kJSTypedArrayTypeInt16Array: case kJSTypedArrayTypeUint16Array: return 2;
        case kJSTypedArrayTypeInt32Array: case kJSTypedArrayTypeUint32Array: case kJSTypedArrayTypeFloat32Array: return 4;
        case kJSTypedArrayTypeFloat64Array: case kJSTypedArrayTypeBigInt64Array: case kJSTypedArrayTypeBigUint64Array: return 8;
        default: return 1;
    }
}

// Applies WebGL2's optional (srcOffset, length) element range to a borrowed view. False when out of range.
static bool apply_src_range(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t offIdx, CouchGLBytes *b, JSValueRef *exc) {
    if (offIdx >= argc) return true;
    size_t es = element_size(b->type);
    size_t count = b->byteLength / es;
    int64_t off = arg_i64(ctx, argc, argv, offIdx, exc);
    if (exc && *exc) return false;
    int64_t len = arg_i64(ctx, argc, argv, offIdx + 1, exc);
    if ((exc && *exc) || off < 0 || len < 0 || (size_t)off > count) return false;
    size_t avail = count - (size_t)off;
    size_t take = len == 0 ? avail : (size_t)len;
    if (take > avail) return false;
    b->bytes = b->bytes ? (const uint8_t *)b->bytes + (size_t)off * es : NULL;
    b->byteLength = take * es;
    return true;
}

// Float / int vector arguments: borrow a Float32Array / Int32Array directly, convert anything array-like.
#define VEC_STACK 64
typedef struct { const float *p; size_t n; float *heap; float stack[VEC_STACK]; } FloatArg;
typedef struct { const int32_t *p; size_t n; int32_t *heap; int32_t stack[VEC_STACK]; } IntArg;

static size_t array_like_length(JSContextRef ctx, JSObjectRef obj, JSValueRef *exc) {
    double len = get_number_prop(ctx, obj, "length", exc);
    if (!(len > 0) || len > (double)(1 << 24)) return 0;
    return (size_t)len;
}

static bool float_arg(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, FloatArg *fa, JSValueRef *exc) {
    fa->p = NULL; fa->n = 0; fa->heap = NULL;
    if (i >= argc || !JSValueIsObject(ctx, argv[i])) return false;
    if (JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeFloat32Array) {
        CouchGLBytes b;
        if (!couch_gl_borrow_bytes(ctx, argv[i], &b, exc) || !apply_src_range(ctx, argc, argv, offIdx, &b, exc)) return false;
        fa->p = b.bytes; fa->n = b.byteLength / sizeof(float);
        return true;
    }
    JSObjectRef obj = (JSObjectRef)argv[i];
    size_t n = array_like_length(ctx, obj, exc);
    if (exc && *exc) return false;
    float *dst = n <= VEC_STACK ? fa->stack : (fa->heap = malloc(n * sizeof(float)));
    for (size_t k = 0; k < n; k++) {
        dst[k] = (float)JSValueToNumber(ctx, JSObjectGetPropertyAtIndex(ctx, obj, (unsigned)k, exc), exc);
        if (exc && *exc) return false;  // stop at the first throw: no further getters or valueOfs run
    }
    int64_t off = offIdx < argc ? arg_i64(ctx, argc, argv, offIdx, exc) : 0;
    if (exc && *exc) return false;
    int64_t len = offIdx + 1 < argc ? arg_i64(ctx, argc, argv, offIdx + 1, exc) : 0;
    if ((exc && *exc) || off < 0 || len < 0 || (size_t)off > n || (len > 0 && (size_t)(off + len) > n)) return false;
    fa->p = dst + off; fa->n = len > 0 ? (size_t)len : n - (size_t)off;
    return true;
}

static bool int_arg(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, IntArg *ia, JSValueRef *exc) {
    ia->p = NULL; ia->n = 0; ia->heap = NULL;
    if (i >= argc || !JSValueIsObject(ctx, argv[i])) return false;
    if (JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeInt32Array) {
        CouchGLBytes b;
        if (!couch_gl_borrow_bytes(ctx, argv[i], &b, exc) || !apply_src_range(ctx, argc, argv, offIdx, &b, exc)) return false;
        ia->p = b.bytes; ia->n = b.byteLength / sizeof(int32_t);
        return true;
    }
    JSObjectRef obj = (JSObjectRef)argv[i];
    size_t n = array_like_length(ctx, obj, exc);
    if (exc && *exc) return false;
    int32_t *dst = n <= VEC_STACK ? ia->stack : (ia->heap = malloc(n * sizeof(int32_t)));
    for (size_t k = 0; k < n; k++) {
        dst[k] = (int32_t)JSValueToNumber(ctx, JSObjectGetPropertyAtIndex(ctx, obj, (unsigned)k, exc), exc);
        if (exc && *exc) return false;
    }
    int64_t off = offIdx < argc ? arg_i64(ctx, argc, argv, offIdx, exc) : 0;
    if (exc && *exc) return false;
    int64_t len = offIdx + 1 < argc ? arg_i64(ctx, argc, argv, offIdx + 1, exc) : 0;
    if ((exc && *exc) || off < 0 || len < 0 || (size_t)off > n || (len > 0 && (size_t)(off + len) > n)) return false;
    ia->p = dst + off; ia->n = len > 0 ? (size_t)len : n - (size_t)off;
    return true;
}

// MARK: - Result conversion

static JSValueRef typed_array_copy(JSContextRef ctx, JSTypedArrayType type, const void *src, size_t count, size_t es, JSValueRef *exc) {
    JSObjectRef arr = JSObjectMakeTypedArray(ctx, type, count, exc);
    if (!arr) return JSValueMakeNull(ctx);
    void *dst = JSObjectGetTypedArrayBytesPtr(ctx, arr, exc);
    if (dst && src && count) memcpy((uint8_t *)dst + JSObjectGetTypedArrayByteOffset(ctx, arr, exc), src, count * es);
    return arr;
}

static JSValueRef take_result(JSContextRef ctx, struct WebGLResult *r, JSValueRef *exc) {
    if (!r) return JSValueMakeNull(ctx);
    JSValueRef v;
    switch (canvas_native_webgl_result_get_type(r)) {
        case WebGLResultTypeBoolean: v = JSValueMakeBoolean(ctx, canvas_native_webgl_result_get_bool(r)); break;
        case WebGLResultTypeI32: v = JSValueMakeNumber(ctx, canvas_native_webgl_result_get_i32(r)); break;
        case WebGLResultTypeU32: v = JSValueMakeNumber(ctx, canvas_native_webgl_result_get_u32(r)); break;
        case WebGLResultTypeF32: v = JSValueMakeNumber(ctx, canvas_native_webgl_result_get_f32(r)); break;
        case WebGLResultTypeString: v = take_native_string(ctx, canvas_native_webgl_result_get_string(r)); break;
        case WebGLResultTypeI32Array: {
            struct I32Buffer *b = canvas_native_webgl_result_get_i32_array(r);
            v = typed_array_copy(ctx, kJSTypedArrayTypeInt32Array, canvas_native_i32_buffer_get_bytes(b), canvas_native_i32_buffer_get_length(b), 4, exc);
            canvas_native_i32_buffer_release(b);
            break;
        }
        case WebGLResultTypeU32Array: {
            struct U32Buffer *b = canvas_native_webgl_result_get_u32_array(r);
            v = typed_array_copy(ctx, kJSTypedArrayTypeUint32Array, canvas_native_u32_buffer_get_bytes(b), canvas_native_u32_buffer_get_length(b), 4, exc);
            canvas_native_u32_buffer_release(b);
            break;
        }
        case WebGLResultTypeF32Array: {
            struct F32Buffer *b = canvas_native_webgl_result_get_f32_array(r);
            v = typed_array_copy(ctx, kJSTypedArrayTypeFloat32Array, canvas_native_f32_buffer_get_bytes(b), canvas_native_f32_buffer_get_length(b), 4, exc);
            canvas_native_f32_buffer_release(b);
            break;
        }
        case WebGLResultTypeBooleanArray: {
            struct U8Buffer *b = canvas_native_webgl_result_get_bool_array(r);
            size_t n = canvas_native_u8_buffer_get_length(b);
            const uint8_t *bytes = canvas_native_u8_buffer_get_bytes(b);
            JSValueRef items[16];
            size_t take = n < 16 ? n : 16;
            for (size_t k = 0; k < take; k++) items[k] = JSValueMakeBoolean(ctx, bytes[k] != 0);
            v = JSObjectMakeArray(ctx, take, items, exc);
            canvas_native_u8_buffer_release(b);
            break;
        }
        default: v = JSValueMakeNull(ctx); break;
    }
    canvas_native_webgl_WebGLResult_destroy(r);
    return v;
}

static void throw_type_error(JSContextRef ctx, const char *msg, JSValueRef *exc) {
    if (!exc) return;
    JSValueRef ctor = get_prop(ctx, JSContextGetGlobalObject(ctx), "TypeError", NULL);
    JSValueRef arg = make_string(ctx, msg);
    *exc = (ctor && JSValueIsObject(ctx, ctor)) ? JSObjectCallAsConstructor(ctx, (JSObjectRef)ctor, 1, &arg, NULL)
                                                : JSObjectMakeError(ctx, 1, &arg, NULL);
}

static int32_t unpack_alignment(struct WebGLState *S) {
    struct WebGLResult *r = canvas_native_webgl_get_parameter(COUCH_GL_UNPACK_ALIGNMENT, S);
    if (!r) return 4;
    int32_t a = canvas_native_webgl_result_get_type(r) == WebGLResultTypeI32 ? canvas_native_webgl_result_get_i32(r) : 4;
    canvas_native_webgl_WebGLResult_destroy(r);
    return a;
}

// MARK: - Programs & shaders

GLFN(createShader) { STATE(); return wrap_object(ctx, gShaderClass, canvas_native_webgl_create_shader(ARGU(0), S)); }
GLFN(shaderSource) {
    STATE();
    uint32_t shader = UNWRAP(0, gShaderClass);
    char *src = arg_cstring(ctx, argc, argv, 1, exc);
    if (src) { canvas_native_webgl_shader_source(shader, src, S); free(src); }
    UNDEF;
}
GLFN(compileShader) { STATE(); canvas_native_webgl_compile_shader(UNWRAP(0, gShaderClass), S); UNDEF; }
GLFN(getShaderParameter) {
    STATE();
    return take_result(ctx, canvas_native_webgl_get_shader_parameter(UNWRAP(0, gShaderClass), ARGU(1), S), exc);
}
GLFN(getShaderInfoLog) { STATE(); return take_native_string(ctx, canvas_native_webgl_get_shader_info_log(UNWRAP(0, gShaderClass), S)); }
GLFN(deleteShader) { STATE(); canvas_native_webgl_delete_shader(UNWRAP(0, gShaderClass), S); invalidate(ctx, argc, argv, 0, gShaderClass); UNDEF; }
GLFN(createProgram) { STATE(); return wrap_object(ctx, gProgramClass, canvas_native_webgl_create_program(S)); }
GLFN(attachShader) { STATE(); canvas_native_webgl_attach_shader(UNWRAP(0, gProgramClass), UNWRAP(1, gShaderClass), S); UNDEF; }
GLFN(detachShader) { STATE(); canvas_native_webgl_detach_shader(UNWRAP(0, gProgramClass), UNWRAP(1, gShaderClass), S); UNDEF; }
GLFN(bindAttribLocation) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass), index = ARGU(1);
    char *name = arg_cstring(ctx, argc, argv, 2, exc);
    if (name) { canvas_native_webgl_bind_attrib_location(program, index, name, S); free(name); }
    UNDEF;
}
GLFN(linkProgram) { STATE(); canvas_native_webgl_link_program(UNWRAP(0, gProgramClass), S); UNDEF; }
GLFN(getProgramParameter) {
    STATE();
    return take_result(ctx, canvas_native_webgl_get_program_parameter(UNWRAP(0, gProgramClass), ARGU(1), S), exc);
}
GLFN(getProgramInfoLog) { STATE(); return take_native_string(ctx, canvas_native_webgl_get_program_info_log(UNWRAP(0, gProgramClass), S)); }
GLFN(useProgram) { STATE(); canvas_native_webgl_use_program(UNWRAP(0, gProgramClass), S); UNDEF; }
GLFN(deleteProgram) { STATE(); canvas_native_webgl_delete_program(UNWRAP(0, gProgramClass), S); invalidate(ctx, argc, argv, 0, gProgramClass); UNDEF; }

// MARK: - Buffers & attributes

GLFN(createBuffer) { STATE(); return wrap_object(ctx, gBufferClass, canvas_native_webgl_create_buffer(S)); }
GLFN(bindBuffer) {
    STATE();
    uint32_t target = ARGU(0), buffer = UNWRAP(1, gBufferClass);
    canvas_native_webgl_bind_buffer(target, buffer, S);
    track_bind_buffer(C_, target, buffer);
    UNDEF;
}
GLFN(deleteBuffer) {
    STATE();
    uint32_t buffer = UNWRAP(0, gBufferClass);
    canvas_native_webgl_delete_buffer(buffer, S);
    track_delete_buffer(C_, buffer);
    invalidate(ctx, argc, argv, 0, gBufferClass);
    UNDEF;
}
GLFN(bufferData) {
    STATE();
    uint32_t target = ARGU(0), usage = ARGU(2);
    if (ARG_IS_NUMBER(1)) {
        canvas_native_webgl_buffer_data_none(target, ARGP(1), usage, S);
        UNDEF;
    }
    CouchGLBytes b;
    if (argc < 2 || !couch_gl_borrow_bytes(ctx, argv[1], &b, exc) || !apply_src_range(ctx, argc, argv, 3, &b, exc)) UNDEF;
    canvas_native_webgl_buffer_data(target, NONNULL(b.bytes), b.byteLength, usage, S);
    UNDEF;
}
GLFN(bufferSubData) {
    STATE();
    CouchGLBytes b;
    if (argc < 3 || !couch_gl_borrow_bytes(ctx, argv[2], &b, exc) || !apply_src_range(ctx, argc, argv, 3, &b, exc)) UNDEF;
    canvas_native_webgl_buffer_sub_data(ARGU(0), ARGP(1), NONNULL(b.bytes), b.byteLength, S);
    UNDEF;
}
GLFN(getAttribLocation) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass);
    char *name = arg_cstring(ctx, argc, argv, 1, exc);
    int32_t loc = name ? canvas_native_webgl_get_attrib_location(program, name, S) : -1;
    free(name);
    return JSValueMakeNumber(ctx, loc);
}

// MARK: - WebIDL argument conversion (the new bindings follow WebIDL exactly; see #7)

// `unsigned long` / `GLenum` / `GLuint`: NaN and ±Infinity are 0, otherwise truncate and wrap modulo 2^32.
static uint32_t idl_u32(double d) {
    if (!isfinite(d)) return 0;
    double m = fmod(trunc(d), 4294967296.0);
    return (uint32_t)(m < 0 ? m + 4294967296.0 : m);
}
static int32_t idl_i32(double d) { return (int32_t)idl_u32(d); }
// `unsigned long long` as an element index: wrapped modulo 2^64, so a negative value becomes huge. The result
// is only compared against an array length (< 2^53), so anything at or past 2^53 saturates.
static uint64_t idl_u64(double d) {
    if (!isfinite(d)) return 0;
    double m = fmod(trunc(d), 18446744073709551616.0);
    if (m < 0) m += 18446744073709551616.0;
    return m >= 9007199254740992.0 ? UINT64_MAX : (uint64_t)m;
}
// `GLintptr` (long long): wrapped modulo 2^64 into the signed range.
static int64_t idl_i64(double d) {
    if (!isfinite(d)) return 0;
    double m = fmod(trunc(d), 18446744073709551616.0);
    if (m >= 9223372036854775808.0) m -= 18446744073709551616.0;
    if (m < -9223372036854775808.0) m += 18446744073709551616.0;
    return m >= 9223372036854775807.0 ? INT64_MAX : (int64_t)m;
}

static bool require_args(JSContextRef ctx, size_t argc, size_t n, const char *fn, JSValueRef *exc) {
    if (argc >= n) return true;
    char msg[128];
    snprintf(msg, sizeof(msg), "%s: %zu arguments required, but only %zu present.", fn, n, argc);
    throw_type_error(ctx, msg, exc);
    return false;
}
// Converts argv[i] with ToNumber (which can run script); false when that threw.
static bool idl_number(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, double *out, JSValueRef *exc) {
    *out = i < argc ? JSValueToNumber(ctx, argv[i], exc) : NAN;
    return !(exc && *exc);
}
#define IDL_NUM(var, i) double var; if (!idl_number(ctx, argc, argv, (i), &var, exc)) return JSValueMakeUndefined(ctx)

// WebGLActiveInfo / WebGLShaderPrecisionFormat: plain read-only records, published as globals for `instanceof`.
static void set_readonly(JSContextRef ctx, JSObjectRef obj, const char *name, JSValueRef value) {
    JSStringRef n = JSStringCreateWithUTF8CString(name);
    JSObjectSetProperty(ctx, obj, n, value, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete, NULL);
    JSStringRelease(n);
}

// An out-of-range index (or an unlinked program) comes back empty, with GL's own INVALID_VALUE raised.
static JSValueRef take_active_info(JSContextRef ctx, struct WebGLActiveInfo *info) {
    if (!info) return JSValueMakeNull(ctx);
    JSValueRef v = JSValueMakeNull(ctx);
    int32_t size = canvas_native_webgl_active_info_get_size(info);
    if (!canvas_native_webgl_active_info_get_is_empty(info) && size > 0) {
        JSObjectRef obj = JSObjectMake(ctx, gActiveInfoClass, NULL);
        set_readonly(ctx, obj, "size", JSValueMakeNumber(ctx, size));
        set_readonly(ctx, obj, "type", JSValueMakeNumber(ctx, canvas_native_webgl_active_info_get_type(info)));
        // The name is a fresh CString (into_raw) the caller owns.
        set_readonly(ctx, obj, "name", take_native_string(ctx, canvas_native_webgl_active_info_get_name(info)));
        v = obj;
    }
    canvas_native_webgl_active_info_destroy(info);
    return v;
}

// getActiveAttrib / getActiveUniform(WebGLProgram program, GLuint index): a non-program is a TypeError; a
// program from another context is INVALID_OPERATION and a deleted one INVALID_VALUE, both returning null.
static JSValueRef active_info_query(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                    JSValueRef *exc, bool uniform) {
    STATE();
    const char *fn = uniform ? "getActiveUniform" : "getActiveAttrib";
    if (!require_args(ctx, argc, 2, fn, exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gProgramClass)) {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s: parameter 1 is not of type 'WebGLProgram'.", fn);
        throw_type_error(ctx, msg, exc);
        return JSValueMakeNull(ctx);
    }
    IDL_NUM(indexArg, 1);
    uint32_t index = idl_u32(indexArg);
    int64_t program = 0;
    double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]);
    switch (couch_gl_handle_status(id, COUCH_GL_HANDLE_PROGRAM, C_->serial, &program)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); return JSValueMakeNull(ctx);
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); return JSValueMakeNull(ctx);
    }
    struct WebGLActiveInfo *info = uniform
        ? canvas_native_webgl_get_active_uniform((uint32_t)program, index, S)
        : canvas_native_webgl_get_active_attrib((uint32_t)program, index, S);
    return take_active_info(ctx, info);
}
GLFN(getActiveAttrib) { (void)fn; return active_info_query(ctx, self, argc, argv, exc, false); }
GLFN(getActiveUniform) { (void)fn; return active_info_query(ctx, self, argc, argv, exc, true); }

GLFN(getShaderPrecisionFormat) {
    STATE();
    if (!require_args(ctx, argc, 2, "getShaderPrecisionFormat", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(shaderArg, 0);
    IDL_NUM(precisionArg, 1);
    uint32_t shaderType = idl_u32(shaderArg), precisionType = idl_u32(precisionArg);
    if (!couch_gl_is_valid_precision_query(shaderType, precisionType)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    struct WebGLShaderPrecisionFormat *f = canvas_native_webgl_get_shader_precision_format(shaderType, precisionType, S);
    if (!f) return JSValueMakeNull(ctx);
    JSObjectRef obj = JSObjectMake(ctx, gPrecisionFormatClass, NULL);
    set_readonly(ctx, obj, "rangeMin", JSValueMakeNumber(ctx, canvas_native_webgl_shader_precision_format_get_range_min(f)));
    set_readonly(ctx, obj, "rangeMax", JSValueMakeNumber(ctx, canvas_native_webgl_shader_precision_format_get_range_max(f)));
    set_readonly(ctx, obj, "precision", JSValueMakeNumber(ctx, canvas_native_webgl_shader_precision_format_get_precision(f)));
    canvas_native_webgl_shader_precision_format_destroy(f);
    return obj;
}

// enable / disableVertexAttribArray: an index past the limit is INVALID_VALUE (GL's own check, made here so the
// tracked bits never name an attribute GL rejected).
static JSValueRef set_attrib_array(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                   JSValueRef *exc, bool enable) {
    STATE();
    const char *fn = enable ? "enableVertexAttribArray" : "disableVertexAttribArray";
    if (!require_args(ctx, argc, 1, fn, exc)) UNDEF;
    IDL_NUM(indexArg, 0);
    uint32_t index = idl_u32(indexArg);
    if (index >= C_->attribLimit) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    if (enable) canvas_native_webgl_enable_vertex_attrib_array(index, S);
    else canvas_native_webgl_disable_vertex_attrib_array(index, S);
    CouchGLVertexState *v = vertex_state(C_);
    if (v) v->enabled = enable ? v->enabled | (1u << index) : v->enabled & ~(1u << index);
    UNDEF;
}
GLFN(enableVertexAttribArray) { (void)fn; return set_attrib_array(ctx, self, argc, argv, exc, true); }
GLFN(disableVertexAttribArray) { (void)fn; return set_attrib_array(ctx, self, argc, argv, exc, false); }

// Bytes per component of a vertexAttrib*Pointer type, or 0 when the context does not accept it.
static uint32_t attrib_type_size(uint32_t type, int version, bool integer) {
    switch (type) {
        case 0x1400: case 0x1401: return 1;                                // BYTE UNSIGNED_BYTE
        case 0x1402: case 0x1403: return 2;                                // SHORT UNSIGNED_SHORT
        case 0x1404: case 0x1405: return version >= 2 ? 4 : 0;             // INT UNSIGNED_INT
        case 0x1406: return integer ? 0 : 4;                               // FLOAT
        case 0x140B: return version >= 2 && !integer ? 2 : 0;              // HALF_FLOAT
        case 0x8D9F: case 0x8368: return version >= 2 && !integer ? 4 : 0; // INT_2_10_10_10_REV UNSIGNED_INT_2_10_10_10_REV
        default: return 0;
    }
}

// vertexAttribPointer(index, size, type, normalized, stride, offset) and
// vertexAttribIPointer(index, size, type, stride, offset): every check GL ES and WebGL make, before GL, so the
// tracked buffer is exactly the one GL captured (or the call changed nothing).
static JSValueRef attrib_pointer(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                 JSValueRef *exc, bool integer) {
    STATE();
    const char *fn = integer ? "vertexAttribIPointer" : "vertexAttribPointer";
    if (integer) WEBGL2_ONLY("vertexAttribIPointer");
    size_t n = integer ? 5 : 6;
    if (!require_args(ctx, argc, n, fn, exc)) UNDEF;
    IDL_NUM(indexArg, 0); IDL_NUM(sizeArg, 1); IDL_NUM(typeArg, 2);
    bool normalized = integer ? false : JSValueToBoolean(ctx, argv[3]);
    IDL_NUM(strideArg, n - 2); IDL_NUM(offsetArg, n - 1);
    uint32_t index = idl_u32(indexArg), type = idl_u32(typeArg);
    int32_t size = idl_i32(sizeArg), stride = idl_i32(strideArg);
    int64_t offset = idl_i64(offsetArg);
    if (index >= C_->attribLimit || size < 1 || size > 4 || stride < 0 || stride > 255 || offset < 0) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    uint32_t typeSize = attrib_type_size(type, C_->version, integer);
    if (!typeSize) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    bool packed = type == 0x8D9F || type == 0x8368;
    if ((packed && size != 4) || offset % typeSize || stride % (int32_t)typeSize || (!C_->arrayBuffer && offset)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    if (integer) canvas_native_webgl2_vertex_attrib_i_pointer(index, size, type, stride, (intptr_t)offset, S);
    else canvas_native_webgl_vertex_attrib_pointer(index, size, type, normalized, stride, (intptr_t)offset, S);
    CouchGLVertexState *v = vertex_state(C_);
    if (v) {
        v->buffer[index] = C_->arrayBuffer;
        v->backed = C_->arrayBuffer ? v->backed | (1u << index) : v->backed & ~(1u << index);
    }
    UNDEF;
}
GLFN(vertexAttribPointer) { (void)fn; return attrib_pointer(ctx, self, argc, argv, exc, false); }
GLFN(vertexAttrib1f) { STATE(); canvas_native_webgl_vertex_attrib1f(ARGU(0), ARGF(1), S); UNDEF; }
GLFN(vertexAttrib2f) { STATE(); canvas_native_webgl_vertex_attrib2f(ARGU(0), ARGF(1), ARGF(2), S); UNDEF; }
GLFN(vertexAttrib3f) { STATE(); canvas_native_webgl_vertex_attrib3f(ARGU(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(vertexAttrib4f) { STATE(); canvas_native_webgl_vertex_attrib4f(ARGU(0), ARGF(1), ARGF(2), ARGF(3), ARGF(4), S); UNDEF; }
GLFN(vertexAttrib4fv) {
    STATE();
    uint32_t index = ARGU(0);
    FloatArg fa;
    if (float_arg(ctx, argc, argv, 1, argc, &fa, exc) && fa.n >= 4) canvas_native_webgl_vertex_attrib4fv(index, fa.p, 4, S);
    free(fa.heap);
    UNDEF;
}

// MARK: - Uniforms

GLFN(getUniformLocation) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass);
    char *name = arg_cstring(ctx, argc, argv, 1, exc);
    int32_t loc = name ? canvas_native_webgl_get_uniform_location(program, name, S) : -1;
    free(name);
    return loc < 0 ? JSValueMakeNull(ctx) : wrap(ctx, gUniformLocationClass, loc);
}
GLFN(uniform1f) { STATE(); canvas_native_webgl_uniform1f(UNWRAP_LOC(0), ARGF(1), S); UNDEF; }
GLFN(uniform2f) { STATE(); canvas_native_webgl_uniform2f(UNWRAP_LOC(0), ARGF(1), ARGF(2), S); UNDEF; }
GLFN(uniform3f) { STATE(); canvas_native_webgl_uniform3f(UNWRAP_LOC(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(uniform4f) { STATE(); canvas_native_webgl_uniform4f(UNWRAP_LOC(0), ARGF(1), ARGF(2), ARGF(3), ARGF(4), S); UNDEF; }
GLFN(uniform1i) { STATE(); canvas_native_webgl_uniform1i(UNWRAP_LOC(0), ARGI(1), S); UNDEF; }
GLFN(uniform2i) { STATE(); canvas_native_webgl_uniform2i(UNWRAP_LOC(0), ARGI(1), ARGI(2), S); UNDEF; }
GLFN(uniform3i) { STATE(); canvas_native_webgl_uniform3i(UNWRAP_LOC(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(uniform4i) { STATE(); canvas_native_webgl_uniform4i(UNWRAP_LOC(0), ARGI(1), ARGI(2), ARGI(3), ARGI(4), S); UNDEF; }

#define UNIFORM_FV(name, cfn, width) \
    GLFN(name) { \
        STATE(); \
        FloatArg fa; fa.heap = NULL; \
        int32_t loc = UNWRAP_LOC(0); \
        if (loc >= 0 && float_arg(ctx, argc, argv, 1, 2, &fa, exc) && fa.n >= (width)) cfn(loc, fa.p, fa.n - fa.n % (width), S); \
        free(fa.heap); \
        UNDEF; \
    }
#define UNIFORM_IV(name, cfn, width) \
    GLFN(name) { \
        STATE(); \
        IntArg ia; ia.heap = NULL; \
        int32_t loc = UNWRAP_LOC(0); \
        if (loc >= 0 && int_arg(ctx, argc, argv, 1, 2, &ia, exc) && ia.n >= (width)) cfn(loc, ia.p, ia.n - ia.n % (width), S); \
        free(ia.heap); \
        UNDEF; \
    }
#define UNIFORM_MATRIX(name, cfn, width) \
    GLFN(name) { \
        STATE(); \
        FloatArg fa; fa.heap = NULL; \
        int32_t loc = UNWRAP_LOC(0); \
        if (loc >= 0 && float_arg(ctx, argc, argv, 2, 3, &fa, exc) && fa.n >= (width)) cfn(loc, ARGB(1), fa.p, fa.n - fa.n % (width), S); \
        free(fa.heap); \
        UNDEF; \
    }

UNIFORM_FV(uniform1fv, canvas_native_webgl_uniform1fv, 1)
UNIFORM_FV(uniform2fv, canvas_native_webgl_uniform2fv, 2)
UNIFORM_FV(uniform3fv, canvas_native_webgl_uniform3fv, 3)
UNIFORM_FV(uniform4fv, canvas_native_webgl_uniform4fv, 4)
UNIFORM_IV(uniform1iv, canvas_native_webgl_uniform1iv, 1)
UNIFORM_IV(uniform2iv, canvas_native_webgl_uniform2iv, 2)
UNIFORM_IV(uniform3iv, canvas_native_webgl_uniform3iv, 3)
UNIFORM_IV(uniform4iv, canvas_native_webgl_uniform4iv, 4)
UNIFORM_MATRIX(uniformMatrix2fv, canvas_native_webgl_uniform_matrix2fv, 4)
UNIFORM_MATRIX(uniformMatrix3fv, canvas_native_webgl_uniform_matrix3fv, 9)
UNIFORM_MATRIX(uniformMatrix4fv, canvas_native_webgl_uniform_matrix4fv, 16)

// MARK: - Textures

GLFN(createTexture) { STATE(); return wrap_object(ctx, gTextureClass, canvas_native_webgl_create_texture(S)); }
GLFN(bindTexture) { STATE(); canvas_native_webgl_bind_texture(ARGU(0), UNWRAP(1, gTextureClass), S); UNDEF; }
GLFN(activeTexture) { STATE(); canvas_native_webgl_active_texture(ARGU(0), S); UNDEF; }
GLFN(deleteTexture) { STATE(); canvas_native_webgl_delete_texture(UNWRAP(0, gTextureClass), S); invalidate(ctx, argc, argv, 0, gTextureClass); UNDEF; }
GLFN(texParameteri) { STATE(); canvas_native_webgl_tex_parameteri(ARGU(0), ARGU(1), ARGI(2), S); UNDEF; }
GLFN(texParameterf) { STATE(); canvas_native_webgl_tex_parameterf(ARGU(0), ARGU(1), ARGF(2), S); UNDEF; }
GLFN(generateMipmap) { STATE(); canvas_native_webgl_generate_mipmap(ARGU(0), S); UNDEF; }
GLFN(pixelStorei) {
    STATE();
    uint32_t pname = ARGU(0);
    int32_t param = (argc > 1 && JSValueIsBoolean(ctx, argv[1])) ? (int32_t)JSValueToBoolean(ctx, argv[1]) : ARGI(1);
    // WebGL treats any non-zero GLint as true for the boolean flags; CanvasNative only stores `param == 1`.
    if (pname == COUCH_GL_UNPACK_FLIP_Y_WEBGL || pname == COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL) param = param != 0;
    canvas_native_webgl_pixel_storei(pname, param, S);
    UNDEF;
}

// ImageData-like source ({ width, height, data }) for the 6/7-argument texImage2D / texSubImage2D forms.
static bool image_source(JSContextRef ctx, JSValueRef v, int32_t *w, int32_t *h, CouchGLBytes *b, JSValueRef *exc) {
    if (!v || !JSValueIsObject(ctx, v)) return false;
    JSObjectRef obj = (JSObjectRef)v;
    double dw = get_number_prop(ctx, obj, "width", exc);
    if (exc && *exc) return false;
    double dh = get_number_prop(ctx, obj, "height", exc);
    if ((exc && *exc) || !(dw >= 1) || !(dh >= 1) || dw > INT32_MAX || dh > INT32_MAX) return false;
    JSValueRef data = get_prop(ctx, obj, "data", exc);
    if ((exc && *exc) || !couch_gl_borrow_bytes(ctx, data, b, exc)) return false;
    *w = (int32_t)dw; *h = (int32_t)dh;
    return true;
}

static bool unpack_flag(struct WebGLState *S, uint32_t pname);
static bool is_array_buffer_view(JSContextRef ctx, JSValueRef v, JSValueRef *exc);

typedef enum { PIXELS_NONE, PIXELS_PBO, PIXELS_CLIENT, PIXELS_IMAGE } PixelSourceKind;
typedef struct {
    PixelSourceKind kind;
    int64_t pboOffset;     // PIXELS_PBO
    const uint8_t *bytes;  // PIXELS_CLIENT: the bytes to hand CanvasNative (see flip_ready)
    size_t length;
    uint8_t *owned;        // a padded copy of the client bytes, freed with pixel_source_free
} PixelSource;

static void pixel_source_free(PixelSource *px) { free(px->owned); px->owned = NULL; }

enum { COUCH_GL_OUT_OF_MEMORY = 0x0505 };

// The client bytes GL reads, laid out for CanvasNative. Its UNPACK_FLIP_Y swaps rows of length / height bytes,
// so with flipping on it gets exactly height rows, each padded to the unpack alignment (the last one included, so
// the length divides evenly) and no trailing data. When the view ends at the last row's data, those rows go
// through a padded copy. `needed` <= `available` bytes start at `bytes`. False (error raised) when out of memory.
static bool flip_ready(CouchGLContext *C_, uint32_t format, uint32_t type, int32_t w, int32_t h, int32_t alignment,
                       const uint8_t *bytes, size_t needed, size_t available, PixelSource *out) {
    out->kind = PIXELS_CLIENT;
    out->bytes = bytes;
    out->length = needed;
    out->owned = NULL;
    if (h <= 1 || needed == 0 || !unpack_flag(C_->state, COUCH_GL_UNPACK_FLIP_Y_WEBGL)) return true;
    size_t stride, full;
    if (!unpack_row_stride(format, type, w, alignment, &stride) || __builtin_mul_overflow(stride, (size_t)h, &full)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    if (full <= available) { out->length = full; return true; }
    uint8_t *copy = calloc(full, 1);
    if (!copy) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); return false; }
    memcpy(copy, bytes, needed);
    out->bytes = copy;
    out->length = full;
    out->owned = copy;
    return true;
}

typedef struct {
    const char *fn;
    size_t index;          // argv index of the pixel source; srcOffset (WebGL2) follows it
    bool allowNull;        // texImage*: null allocates; texSubImage*: null is INVALID_VALUE
    bool is3D;             // 3D uploads reject image sources (TypeError) and UNPACK_FLIP_Y / PREMULTIPLY
    uint32_t format, type;
    int32_t width, height, depth;
} PixelUpload;

// Resolves the pixel argument of texImage2D / texSubImage2D / texImage3D the way WebIDL picks their overloads
// (WebGL 1 §5.14.8, WebGL 2 §3.7.6): null, a PIXEL_UNPACK_BUFFER offset (WebGL2), an ArrayBufferView with an
// optional srcOffset (WebGL2), or, for 2D, an image source left to the caller. CanvasNative hands client memory
// straight to GL, which reads the whole rectangle or box, so a view must cover it here; nothing that fails a check
// reaches GL. Every numeric argument has been converted before this runs, and the view is borrowed last.
// False when the call must stop: an error was raised or a TypeError thrown.
static bool resolve_pixels(JSContextRef ctx, CouchGLContext *C_, size_t argc, const JSValueRef argv[],
                           const PixelUpload *u, PixelSource *out, JSValueRef *exc) {
    struct WebGLState *S = C_->state;
    bool webgl2 = C_->version >= 2, hasOffset = webgl2 && argc > u->index + 1;
    char msg[160];
    memset(out, 0, sizeof(*out));
    JSValueRef src = argv[u->index];
    bool nullish = JSValueIsNull(ctx, src) || JSValueIsUndefined(ctx, src);
    bool view = !nullish && is_array_buffer_view(ctx, src, exc);
    if (exc && *exc) return false;
    if (!nullish && !view && JSValueIsObject(ctx, src)) {
        // WebGL 1 has no image-source overload here, image sources have no srcOffset overload, and 3D image
        // sources are not bridged.
        if (!webgl2 || u->is3D || hasOffset || JSValueGetTypedArrayType(ctx, src, exc) == kJSTypedArrayTypeArrayBuffer) {
            if (exc && *exc) return false;
            snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'ArrayBufferView'%s.", u->fn, u->index + 1,
                     u->is3D ? " (image sources are not supported)" : "");
            throw_type_error(ctx, msg, exc);
            return false;
        }
        if (C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
        out->kind = PIXELS_IMAGE;
        return true;
    }
    if ((!nullish && !view && !webgl2) || (nullish && hasOffset)) {
        snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'ArrayBufferView'.", u->fn, u->index + 1);
        throw_type_error(ctx, msg, exc);
        return false;
    }
    if (!nullish && !view) {
        if (hasOffset) {  // only the ArrayBufferView overload takes a srcOffset
            snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'ArrayBufferView'.", u->fn, u->index + 1);
            throw_type_error(ctx, msg, exc);
            return false;
        }
        double offsetArg;
        if (!idl_number(ctx, argc, argv, u->index, &offsetArg, exc)) return false;
        int64_t offset = idl_i64(offsetArg);
        if (!C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
        if (offset < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); return false; }
        if (unpack_flag(S, COUCH_GL_UNPACK_FLIP_Y_WEBGL) || unpack_flag(S, COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL)) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            return false;
        }
        out->kind = PIXELS_PBO;
        out->pboOffset = offset;
        return true;
    }
    double offsetArg = 0;
    if (hasOffset && !idl_number(ctx, argc, argv, u->index + 1, &offsetArg, exc)) return false;
    uint64_t srcOffset = idl_u64(offsetArg);
    if (webgl2 && C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    if (nullish) {
        if (!u->allowNull) { raise_error(C_, COUCH_GL_INVALID_VALUE); return false; }
        out->kind = PIXELS_NONE;
        return true;
    }
    // No view type matches FLOAT_32_UNSIGNED_INT_24_8_REV: texImage* reports the mismatch (INVALID_OPERATION),
    // texSubImage* the type (INVALID_ENUM), as texSubImage3D does; WebGL 1 has no such type.
    if (u->type == COUCH_GL_FLOAT_32_UNSIGNED_INT_24_8_REV && unpack_components(u->format)) {
        raise_error(C_, webgl2 && u->allowNull ? COUCH_GL_INVALID_OPERATION : COUCH_GL_INVALID_ENUM);
        return false;
    }
    size_t needed = 0;
    int32_t alignment = unpack_alignment(S);
    uint32_t err = couch_gl_unpack_byte_length(u->format, u->type, u->width, u->height, u->depth, alignment, &needed);
    if (err) { raise_error(C_, err); return false; }
    // A DataView (type None) never matches: rejected before its getters run.
    JSTypedArrayType viewType = JSValueGetTypedArrayType(ctx, src, exc);
    if (exc && *exc) return false;
    if (!couch_gl_view_matches_type(viewType, u->type)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, src, &b, exc)) {
        if (!(exc && *exc)) raise_error(C_, COUCH_GL_INVALID_OPERATION);  // detached
        return false;
    }
    if (u->is3D && (unpack_flag(S, COUCH_GL_UNPACK_FLIP_Y_WEBGL) || unpack_flag(S, COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL))) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    size_t es = element_size(b.type), count = b.byteLength / es, skip, available;
    if (srcOffset > count || __builtin_mul_overflow((size_t)srcOffset, es, &skip)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    available = b.byteLength - skip;
    if (needed > available) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    const uint8_t *bytes = b.bytes ? (const uint8_t *)b.bytes + skip : NULL;
    if (u->is3D) {  // no flipping (rejected above)
        out->kind = PIXELS_CLIENT;
        out->bytes = bytes;
        out->length = needed;
        return true;
    }
    return flip_ready(C_, u->format, u->type, u->width, u->height, alignment, bytes, needed, available, out);
}

// The 6 / 7-argument ImageData-like form: the source's bytes must cover width × height of format / type.
static bool image_source_covers(CouchGLContext *C_, uint32_t format, uint32_t type, int32_t w, int32_t h,
                                const CouchGLBytes *b, PixelSource *out) {
    if (C_->version >= 2 && C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    size_t needed;
    int32_t alignment = unpack_alignment(C_->state);
    uint32_t err = couch_gl_unpack_byte_length(format, type, w, h, 1, alignment, &needed);
    if (err) { raise_error(C_, err); return false; }
    if (needed > b->byteLength) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    return flip_ready(C_, format, type, w, h, alignment, b->bytes, needed, b->byteLength, out);
}

// CanvasNative's UNPACK_FLIP_Y path divides the data into `height` rows; with no data it would divide by zero.
static bool flip_would_split_nothing(struct WebGLState *S, size_t length) {
    return length == 0 && unpack_flag(S, COUCH_GL_UNPACK_FLIP_Y_WEBGL);
}

static void throw_arity(JSContextRef ctx, const char *fn, const char *arities, size_t argc, JSValueRef *exc) {
    char msg[160];
    snprintf(msg, sizeof(msg), "%s: valid arities are %s, but %zu arguments provided.", fn, arities, argc);
    throw_type_error(ctx, msg, exc);
}

// texImage2D(target, level, internalformat, format, type, source)
// texImage2D(target, level, internalformat, width, height, border, format, type, pixels | pboOffset, srcOffset?)
GLFN(texImage2D) {
    STATE();
    if (argc < 6 || argc == 7 || argc == 8) {
        throw_arity(ctx, "texImage2D", C_->version >= 2 ? "[6, 9, 10]" : "[6, 9]", argc, exc);
        UNDEF;
    }
    if (argc == 6) {
        double n[5];
        for (size_t i = 0; i < 5; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
        uint32_t format = idl_u32(n[3]), type = idl_u32(n[4]);
        int32_t w, h;
        CouchGLBytes b;
        PixelSource px;
        if (image_source(ctx, argv[5], &w, &h, &b, exc) && image_source_covers(C_, format, type, w, h, &b, &px)) {
            canvas_native_webgl_tex_image2d(idl_i32(n[0]), idl_i32(n[1]), idl_i32(n[2]), w, h, 0, (int32_t)format,
                                            (int32_t)type, NONNULL(px.bytes), px.length, S);
            pixel_source_free(&px);
        }
        UNDEF;
    }
    double n[8];
    for (size_t i = 0; i < 8; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    int32_t target = idl_i32(n[0]), level = idl_i32(n[1]), ifmt = idl_i32(n[2]), w = idl_i32(n[3]), h = idl_i32(n[4]),
            border = idl_i32(n[5]);
    uint32_t format = idl_u32(n[6]), type = idl_u32(n[7]);
    PixelUpload u = { "texImage2D", 8, true, false, format, type, w, h, 1 };
    PixelSource px;
    if (!resolve_pixels(ctx, C_, argc, argv, &u, &px, exc)) UNDEF;
    switch (px.kind) {
        case PIXELS_NONE:
            canvas_native_webgl_tex_image2d_none(target, level, ifmt, w, h, border, (int32_t)format, (int32_t)type, S);
            break;
        case PIXELS_CLIENT:
            if (flip_would_split_nothing(S, px.length))  // an empty image: nothing to read, so allocate it
                canvas_native_webgl_tex_image2d_none(target, level, ifmt, w, h, border, (int32_t)format, (int32_t)type, S);
            else
                canvas_native_webgl_tex_image2d(target, level, ifmt, w, h, border, (int32_t)format, (int32_t)type,
                                                NONNULL(px.bytes), px.length, S);
            pixel_source_free(&px);
            break;
        case PIXELS_PBO:
            canvas_native_webgl2_tex_image2d_offset(target, level, ifmt, (uint32_t)w, (uint32_t)h, border, (int32_t)format,
                                                    (int32_t)type, (uint64_t)px.pboOffset, S);
            break;
        case PIXELS_IMAGE: break;  // image sources in the 9-argument form are not bridged
    }
    UNDEF;
}

// texSubImage2D(target, level, xoffset, yoffset, format, type, source)
// texSubImage2D(target, level, xoffset, yoffset, width, height, format, type, pixels | pboOffset, srcOffset?)
GLFN(texSubImage2D) {
    STATE();
    if (argc < 7 || argc == 8) {
        throw_arity(ctx, "texSubImage2D", C_->version >= 2 ? "[7, 9, 10]" : "[7, 9]", argc, exc);
        UNDEF;
    }
    if (argc == 7) {
        double n[6];
        for (size_t i = 0; i < 6; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
        uint32_t format = idl_u32(n[4]), type = idl_u32(n[5]);
        int32_t w, h;
        CouchGLBytes b;
        PixelSource px;
        if (image_source(ctx, argv[6], &w, &h, &b, exc) && image_source_covers(C_, format, type, w, h, &b, &px)) {
            canvas_native_webgl_tex_sub_image2d(idl_u32(n[0]), idl_i32(n[1]), idl_i32(n[2]), idl_i32(n[3]), w, h, format,
                                                (int32_t)type, NONNULL(px.bytes), px.length, S);
            pixel_source_free(&px);
        }
        UNDEF;
    }
    double n[8];
    for (size_t i = 0; i < 8; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    uint32_t target = idl_u32(n[0]), format = idl_u32(n[6]), type = idl_u32(n[7]);
    int32_t level = idl_i32(n[1]), x = idl_i32(n[2]), y = idl_i32(n[3]), w = idl_i32(n[4]), h = idl_i32(n[5]);
    PixelUpload u = { "texSubImage2D", 8, false, false, format, type, w, h, 1 };
    PixelSource px;
    if (!resolve_pixels(ctx, C_, argc, argv, &u, &px, exc)) UNDEF;
    switch (px.kind) {
        case PIXELS_PBO:
            canvas_native_webgl_tex_sub_image2d_offset(target, level, x, y, w, h, format, (int32_t)type, px.pboOffset, S);
            break;
        case PIXELS_CLIENT:
            if (flip_would_split_nothing(S, px.length))  // an empty rectangle: no data, so pass GL a null pointer
                canvas_native_webgl_tex_sub_image2d_offset(target, level, x, y, w, h, format, (int32_t)type, 0, S);
            else
                canvas_native_webgl_tex_sub_image2d(target, level, x, y, w, h, format, (int32_t)type,
                                                    NONNULL(px.bytes), px.length, S);
            pixel_source_free(&px);
            break;
        case PIXELS_NONE: case PIXELS_IMAGE: break;
    }
    UNDEF;
}

// MARK: - Framebuffers & renderbuffers

GLFN(createFramebuffer) { STATE(); return wrap_object(ctx, gFramebufferClass, canvas_native_webgl_create_framebuffer(S)); }
GLFN(bindFramebuffer) { STATE(); canvas_native_webgl_bind_frame_buffer(ARGU(0), UNWRAP(1, gFramebufferClass), S); UNDEF; }
GLFN(deleteFramebuffer) { STATE(); canvas_native_webgl_delete_framebuffer(UNWRAP(0, gFramebufferClass), S); invalidate(ctx, argc, argv, 0, gFramebufferClass); UNDEF; }
GLFN(framebufferTexture2D) {
    STATE();
    canvas_native_webgl_framebuffer_texture2d(ARGU(0), ARGU(1), ARGU(2), UNWRAP(3, gTextureClass), ARGI(4), S);
    UNDEF;
}
GLFN(framebufferRenderbuffer) {
    STATE();
    canvas_native_webgl_framebuffer_renderbuffer(ARGU(0), ARGU(1), ARGU(2), UNWRAP(3, gRenderbufferClass), S);
    UNDEF;
}
GLFN(checkFramebufferStatus) { STATE(); return JSValueMakeNumber(ctx, canvas_native_webgl_check_frame_buffer_status(ARGU(0), S)); }
GLFN(createRenderbuffer) { STATE(); return wrap_object(ctx, gRenderbufferClass, canvas_native_webgl_create_renderbuffer(S)); }
GLFN(bindRenderbuffer) { STATE(); canvas_native_webgl_bind_render_buffer(ARGU(0), UNWRAP(1, gRenderbufferClass), S); UNDEF; }
GLFN(deleteRenderbuffer) { STATE(); canvas_native_webgl_delete_renderbuffer(UNWRAP(0, gRenderbufferClass), S); invalidate(ctx, argc, argv, 0, gRenderbufferClass); UNDEF; }
GLFN(renderbufferStorage) { STATE(); canvas_native_webgl_renderbuffer_storage(ARGU(0), ARGU(1), ARGI(2), ARGI(3), S); UNDEF; }

// MARK: - Frame state, split-screen, draw

GLFN(viewport) { STATE(); canvas_native_webgl_viewport(ARGI(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(scissor) { STATE(); canvas_native_webgl_scissor(ARGI(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(clearColor) { STATE(); canvas_native_webgl_clear_color(ARGF(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(clearDepth) { STATE(); canvas_native_webgl_clear_depth(ARGF(0), S); UNDEF; }
GLFN(clearStencil) { STATE(); canvas_native_webgl_clear_stencil(ARGI(0), S); UNDEF; }
GLFN(clear) { STATE(); canvas_native_webgl_clear(ARGU(0), S); UNDEF; }
GLFN(enable) { STATE(); canvas_native_webgl_enable(ARGU(0), S); UNDEF; }
GLFN(disable) { STATE(); canvas_native_webgl_disable(ARGU(0), S); UNDEF; }
GLFN(isEnabled) { STATE(); return JSValueMakeBoolean(ctx, canvas_native_webgl_is_enabled(ARGU(0), S)); }
GLFN(depthFunc) { STATE(); canvas_native_webgl_depth_func(ARGU(0), S); UNDEF; }
GLFN(depthMask) { STATE(); canvas_native_webgl_depth_mask(ARGB(0), S); UNDEF; }
GLFN(depthRange) { STATE(); canvas_native_webgl_depth_range(ARGF(0), ARGF(1), S); UNDEF; }
GLFN(cullFace) { STATE(); canvas_native_webgl_cull_face(ARGU(0), S); UNDEF; }
GLFN(frontFace) { STATE(); canvas_native_webgl_front_face(ARGU(0), S); UNDEF; }
GLFN(blendFunc) { STATE(); canvas_native_webgl_blend_func(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(blendFuncSeparate) { STATE(); canvas_native_webgl_blend_func_separate(ARGU(0), ARGU(1), ARGU(2), ARGU(3), S); UNDEF; }
GLFN(blendEquation) { STATE(); canvas_native_webgl_blend_equation(ARGU(0), S); UNDEF; }
GLFN(blendEquationSeparate) { STATE(); canvas_native_webgl_blend_equation_separate(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(blendColor) { STATE(); canvas_native_webgl_blend_color(ARGF(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(polygonOffset) { STATE(); canvas_native_webgl_polygon_offset(ARGF(0), ARGF(1), S); UNDEF; }
GLFN(colorMask) { STATE(); canvas_native_webgl_color_mask(ARGB(0), ARGB(1), ARGB(2), ARGB(3), S); UNDEF; }
GLFN(lineWidth) { STATE(); canvas_native_webgl_line_width(ARGF(0), S); UNDEF; }
GLFN(hint) { STATE(); canvas_native_webgl_hint(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(stencilFunc) { STATE(); canvas_native_webgl_stencil_func(ARGU(0), ARGI(1), ARGU(2), S); UNDEF; }
GLFN(stencilFuncSeparate) { STATE(); canvas_native_webgl_stencil_func_separate(ARGU(0), ARGU(1), ARGI(2), ARGU(3), S); UNDEF; }
GLFN(stencilMask) { STATE(); canvas_native_webgl_stencil_mask(ARGU(0), S); UNDEF; }
GLFN(stencilMaskSeparate) { STATE(); canvas_native_webgl_stencil_mask_separate(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(stencilOp) { STATE(); canvas_native_webgl_stencil_op(ARGU(0), ARGU(1), ARGU(2), S); UNDEF; }
GLFN(stencilOpSeparate) { STATE(); canvas_native_webgl_stencil_op_separate(ARGU(0), ARGU(1), ARGU(2), ARGU(3), S); UNDEF; }
GLFN(drawArrays) {
    STATE();
    uint32_t mode = ARGU(0);
    int32_t first = ARGI(1), count = ARGI(2);
    gStats.drawCalls++;
    if (draw_ready(C_, false)) canvas_native_webgl_draw_arrays(mode, first, count, S);
    UNDEF;
}
GLFN(drawElements) {
    STATE();
    uint32_t mode = ARGU(0);
    int32_t count = ARGI(1);
    uint32_t type = ARGU(2);
    intptr_t offset = ARGP(3);
    gStats.drawCalls++;
    if (draw_ready(C_, true)) canvas_native_webgl_draw_elements(mode, count, type, offset, S);
    UNDEF;
}
GLFN(finish) { STATE(); canvas_native_webgl_finish(S); UNDEF; }
GLFN(flush) { STATE(); canvas_native_webgl_flush(S); UNDEF; }
GLFN(getError) {
    STATE();
    if (C_->stashedCount == 0) return JSValueMakeNumber(ctx, canvas_native_webgl_get_error(S));
    // Merge errors raised since the stash (including the queue just replayed) so none is lost or doubled.
    for (int i = 0; i < 8; i++) {
        uint32_t e = (uint32_t)canvas_native_webgl_get_error(S);
        if (!e) break;
        stash_error(C_, e);
    }
    uint32_t e = C_->stashedErrors[0];
    C_->stashedCount--;
    memmove(C_->stashedErrors, C_->stashedErrors + 1, sizeof(uint32_t) * (size_t)C_->stashedCount);
    return JSValueMakeNumber(ctx, e);
}
// WebGL2's getter answers every WebGL1 pname too, plus the ES 3.0 ones (MAX_SAMPLES, MAX_3D_TEXTURE_SIZE, ...).
GLFN(getParameter) {
    STATE();
    if (!require_args(ctx, argc, 1, "getParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(pnameArg, 0);
    uint32_t pname = idl_u32(pnameArg);
    return take_result(ctx, C_->version >= 2 ? canvas_native_webgl2_get_parameter(pname, S)
                                             : canvas_native_webgl_get_parameter(pname, S), exc);
}
GLFN(isContextLost) { STATE(); return JSValueMakeBoolean(ctx, canvas_native_webgl_get_is_context_lost(S)); }
// Extensions are not bridged in Layer 0: WebGL2 core covers VAOs, instancing and MRT.
GLFN(getExtension) { STATE(); return JSValueMakeNull(ctx); }
GLFN(getSupportedExtensions) { STATE(); return JSObjectMakeArray(ctx, 0, NULL, exc); }

GLFN(readPixels) {
    STATE();
    if (argc < 7 || !JSValueIsObject(ctx, argv[6])) UNDEF;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, argv[6], exc);
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, argv[6], &b, exc) || !b.bytes) UNDEF;
    if (t == kJSTypedArrayTypeFloat32Array) {
        canvas_native_webgl_read_pixels_f32(ARGI(0), ARGI(1), ARGI(2), ARGI(3), ARGU(4), ARGU(5), (float *)b.bytes, b.byteLength / 4, S);
    } else if (t == kJSTypedArrayTypeUint16Array) {
        canvas_native_webgl_read_pixels_u16(ARGI(0), ARGI(1), ARGI(2), ARGI(3), ARGU(4), ARGU(5), (uint16_t *)b.bytes, b.byteLength / 2, S);
    } else {
        canvas_native_webgl_read_pixels_u8(ARGI(0), ARGI(1), ARGI(2), ARGI(3), ARGU(4), ARGU(5), (uint8_t *)b.bytes, b.byteLength, S);
    }
    UNDEF;
}

// MARK: - WebGL2

GLFN(createVertexArray) {
    STATE();
    WEBGL2_ONLY("createVertexArray");
    uint32_t vao = canvas_native_webgl2_create_vertex_array(S);
    vertex_state_reset(C_, vao);
    return wrap_object(ctx, gVertexArrayClass, vao);
}
GLFN(bindVertexArray) {
    STATE();
    WEBGL2_ONLY("bindVertexArray");
    uint32_t vao = UNWRAP(0, gVertexArrayClass);
    canvas_native_webgl2_bind_vertex_array(vao, S);
    track_bind_vertex_array(C_, vao);
    UNDEF;
}
GLFN(deleteVertexArray) {
    STATE();
    WEBGL2_ONLY("deleteVertexArray");
    uint32_t vao = UNWRAP(0, gVertexArrayClass);
    canvas_native_webgl2_delete_vertex_array_with_vertex_array(vao, S);
    invalidate(ctx, argc, argv, 0, gVertexArrayClass);
    if (vao && vao == C_->vertexArray) C_->vertexArray = 0;  // GL reverts to the default VAO
    if (vao && vao < C_->vertexStateCount) C_->vertexStates[vao].tracked = false;  // the name is free again
    UNDEF;
}
GLFN(drawArraysInstanced) {
    STATE();
    uint32_t mode = ARGU(0);
    int32_t first = ARGI(1), count = ARGI(2), instances = ARGI(3);
    gStats.drawCalls++;
    if (draw_ready(C_, false)) canvas_native_webgl2_draw_arrays_instanced(mode, first, count, instances, S);
    UNDEF;
}
GLFN(drawElementsInstanced) {
    STATE();
    uint32_t mode = ARGU(0);
    int32_t count = ARGI(1);
    uint32_t type = ARGU(2);
    intptr_t offset = ARGP(3);
    int32_t instances = ARGI(4);
    gStats.drawCalls++;
    if (draw_ready(C_, true)) canvas_native_webgl2_draw_elements_instanced(mode, count, type, offset, instances, S);
    UNDEF;
}
GLFN(vertexAttribDivisor) { STATE(); canvas_native_webgl2_vertex_attrib_divisor(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(vertexAttribIPointer) { (void)fn; return attrib_pointer(ctx, self, argc, argv, exc, true); }
GLFN(drawBuffers) {
    STATE();
    IntArg ia;
    if (int_arg(ctx, argc, argv, 0, argc, &ia, exc)) canvas_native_webgl2_draw_buffers((const uint32_t *)NONNULL(ia.p), ia.n, S);
    free(ia.heap);
    UNDEF;
}
GLFN(readBuffer) { STATE(); canvas_native_webgl2_read_buffer(ARGU(0), S); UNDEF; }
GLFN(texStorage2D) { STATE(); canvas_native_webgl2_tex_storage2d(ARGU(0), ARGI(1), ARGU(2), ARGI(3), ARGI(4), S); UNDEF; }
// texImage3D(target, level, internalformat, width, height, depth, border, format, type, srcData | pboOffset, srcOffset?)
GLFN(texImage3D) {
    STATE();
    if (!require_args(ctx, argc, 10, "texImage3D", exc)) UNDEF;
    double n[9];
    for (size_t i = 0; i < 9; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    uint32_t target = idl_u32(n[0]), format = idl_u32(n[7]), type = idl_u32(n[8]);
    int32_t level = idl_i32(n[1]), ifmt = idl_i32(n[2]), w = idl_i32(n[3]), h = idl_i32(n[4]), d = idl_i32(n[5]),
            border = idl_i32(n[6]);
    PixelUpload u = { "texImage3D", 9, true, true, format, type, w, h, d };
    PixelSource px;
    if (!resolve_pixels(ctx, C_, argc, argv, &u, &px, exc)) UNDEF;
    switch (px.kind) {
        case PIXELS_NONE: case PIXELS_PBO:  // a null pointer allocates; with a PBO bound it is the buffer offset
            canvas_native_webgl2_tex_image3d_none(target, level, ifmt, w, h, d, border, format, type, (uintptr_t)px.pboOffset, S);
            break;
        case PIXELS_CLIENT:
            canvas_native_webgl2_tex_image3d(target, level, ifmt, w, h, d, border, format, type, NONNULL(px.bytes), px.length, S);
            break;
        case PIXELS_IMAGE: break;
    }
    UNDEF;
}
GLFN(texStorage3D) {
    STATE();
    if (!require_args(ctx, argc, 6, "texStorage3D", exc)) UNDEF;
    IDL_NUM(target, 0); IDL_NUM(levels, 1); IDL_NUM(internalformat, 2);
    IDL_NUM(width, 3); IDL_NUM(height, 4); IDL_NUM(depth, 5);
    canvas_native_webgl2_tex_storage3d(idl_u32(target), idl_i32(levels), idl_u32(internalformat), idl_i32(width),
                                       idl_i32(height), idl_i32(depth), S);
    UNDEF;
}

static bool unpack_flag(struct WebGLState *S, uint32_t pname) {
    struct WebGLResult *r = canvas_native_webgl_get_parameter(pname, S);
    if (!r) return false;
    bool on = canvas_native_webgl_result_get_type(r) == WebGLResultTypeBoolean && canvas_native_webgl_result_get_bool(r);
    canvas_native_webgl_WebGLResult_destroy(r);
    return on;
}

static bool is_array_buffer_view(JSContextRef ctx, JSValueRef v, JSValueRef *exc) {
    if (!JSValueIsObject(ctx, v)) return false;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, v, exc);
    if (t != kJSTypedArrayTypeNone && t != kJSTypedArrayTypeArrayBuffer) return true;
    return t == kJSTypedArrayTypeNone && is_data_view(ctx, (JSObjectRef)v, exc);
}

// The three overloads, picked as WebIDL resolves them (WebGL 2 §3.7.6):
//   (..., format, type, GLintptr pboOffset)
//   (..., format, type, TexImageSource source)                    not supported: TypeError
//   (..., format, type, ArrayBufferView? srcData, optional unsigned long long srcOffset = 0)
// CanvasNative hands client memory straight to glTexSubImage3D, which reads the whole box, so every check that
// bounds that read happens here, and nothing that fails one reaches GL.
GLFN(texSubImage3D) {
    STATE();
    if (!require_args(ctx, argc, 11, "texSubImage3D", exc)) UNDEF;
    double n[10];
    for (size_t i = 0; i < 10; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    uint32_t target = idl_u32(n[0]), format = idl_u32(n[8]), type = idl_u32(n[9]);
    int32_t level = idl_i32(n[1]), x = idl_i32(n[2]), y = idl_i32(n[3]), z = idl_i32(n[4]);
    int32_t w = idl_i32(n[5]), h = idl_i32(n[6]), d = idl_i32(n[7]);
    JSValueRef src = argv[10];
    bool nullish = JSValueIsNull(ctx, src) || JSValueIsUndefined(ctx, src);
    bool view = !nullish && is_array_buffer_view(ctx, src, exc);
    if (exc && *exc) UNDEF;
    if (!nullish && !view && JSValueIsObject(ctx, src)) {
        throw_type_error(ctx, "texSubImage3D: srcData must be an ArrayBufferView, null, or a PIXEL_UNPACK_BUFFER offset "
                              "(ArrayBuffer and image sources are not supported).", exc);
        UNDEF;
    }
    if (!nullish && !view) {
        if (argc > 11) {  // only the ArrayBufferView? overload takes a 12th argument
            throw_type_error(ctx, "texSubImage3D: parameter 11 is not of type 'ArrayBufferView'.", exc);
            UNDEF;
        }
        IDL_NUM(offsetArg, 10);
        int64_t offset = idl_i64(offsetArg);
        if (!C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        if (offset < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
        if (unpack_flag(S, COUCH_GL_UNPACK_FLIP_Y_WEBGL) || unpack_flag(S, COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL)) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
        canvas_native_webgl2_tex_sub_image3d_none(target, level, x, y, z, w, h, d, format, type, (uintptr_t)offset, S);
        UNDEF;
    }
    double offsetArg = 0;
    if (argc > 11 && !idl_number(ctx, argc, argv, 11, &offsetArg, exc)) UNDEF;
    uint64_t srcOffset = idl_u64(offsetArg);
    if (C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (type == COUCH_GL_FLOAT_32_UNSIGNED_INT_24_8_REV) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (nullish) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    size_t needed = 0;
    uint32_t err = couch_gl_unpack_byte_length(format, type, w, h, d, unpack_alignment(S), &needed);
    if (err) { raise_error(C_, err); UNDEF; }
    // A DataView reports kJSTypedArrayTypeNone; it is rejected here without reading its (possibly throwing) getters.
    if (!couch_gl_view_matches_type(JSValueGetTypedArrayType(ctx, src, NULL), type)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (unpack_flag(S, COUCH_GL_UNPACK_FLIP_Y_WEBGL) || unpack_flag(S, COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    // Borrowed last: the conversions above can run script that detaches or resizes the buffer. A detached
    // typed array borrows as zero bytes and fails the length check below.
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, src, &b, exc)) {
        if (!(exc && *exc)) raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    size_t es = element_size(b.type), count = b.byteLength / es;
    if (srcOffset > count) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    size_t available = (count - (size_t)srcOffset) * es;
    if (needed > available) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    const uint8_t *bytes = b.bytes ? (const uint8_t *)b.bytes + (size_t)srcOffset * es : NULL;
    // `needed`, not `available`: CanvasNative copies the whole slice it is given.
    canvas_native_webgl2_tex_sub_image3d(target, level, x, y, z, w, h, d, format, type, NONNULL(bytes), needed, S);
    UNDEF;
}
GLFN(uniform1ui) { STATE(); canvas_native_webgl2_uniform1ui(UNWRAP_LOC(0), ARGU(1), S); UNDEF; }
GLFN(clearBufferfv) {
    STATE();
    uint32_t buffer = ARGU(0);
    int32_t drawBuffer = ARGI(1);
    FloatArg fa;
    if (float_arg(ctx, argc, argv, 2, 3, &fa, exc) && fa.n > 0) canvas_native_webgl2_clear_bufferfv(buffer, drawBuffer, fa.p, fa.n, S);
    free(fa.heap);
    UNDEF;
}
GLFN(blitFramebuffer) {
    STATE();
    canvas_native_webgl2_blit_framebuffer(ARGI(0), ARGI(1), ARGI(2), ARGI(3), ARGI(4), ARGI(5), ARGI(6), ARGI(7), ARGU(8), ARGU(9), S);
    UNDEF;
}
GLFN(renderbufferStorageMultisample) {
    STATE();
    canvas_native_webgl2_renderbuffer_storage_multisample(ARGU(0), ARGI(1), ARGU(2), ARGI(3), ARGI(4), S);
    UNDEF;
}

// MARK: - Context properties

static JSValueRef gl_drawing_buffer_width(JSContextRef ctx, JSObjectRef self, JSStringRef name, JSValueRef *exc) {
    struct WebGLState *S = ctx_state(ctx, self);
    return JSValueMakeNumber(ctx, S ? canvas_native_webgl_state_get_drawing_buffer_width(S) : 0);
}
static JSValueRef gl_drawing_buffer_height(JSContextRef ctx, JSObjectRef self, JSStringRef name, JSValueRef *exc) {
    struct WebGLState *S = ctx_state(ctx, self);
    return JSValueMakeNumber(ctx, S ? canvas_native_webgl_state_get_drawing_buffer_height(S) : 0);
}

// MARK: - Command batch executor

static inline int64_t b_i64(double d) {
    if (!isfinite(d) || d >= 9.2e18 || d <= -9.2e18) return 0;
    return (int64_t)d;
}
// A queued handle of 0 is an explicit null (unbind, or location -1); any other id that does not resolve for
// this context and kind was rejected, and the op is skipped exactly like the direct binding.
static inline bool b_resolve(double d, int kind, uint32_t owner, int64_t none, int64_t *name) {
    if (d == 0) { *name = none; return true; }
    return couch_gl_handle_lookup(d, kind, owner, name);
}
#define OBJ(var, k, kind) int64_t var##_; if (!b_resolve(a[(k)], (kind), owner, 0, &var##_)) break; uint32_t var = (uint32_t)var##_
#define LOC(var, k) int64_t var##_; if (!b_resolve(a[(k)], COUCH_GL_HANDLE_UNIFORM_LOCATION, owner, -1, &var##_)) break; int32_t var = (int32_t)var##_
#define BU(k) ((uint32_t)b_i64(a[(k)]))
#define BI(k) ((int32_t)b_i64(a[(k)]))
#define BP(k) ((intptr_t)b_i64(a[(k)]))
#define BF(k) ((float)a[(k)])
#define BB(k) (a[(k)] != 0)

static void exec_batch_op(const CouchGLBatchOp *r, void *user) {
    CouchGLContext *c = user;
    struct WebGLState *S = c->state;
    uint32_t owner = c->serial;
    const double *a = r->args;
    gStats.calls++;
    switch (r->op) {
        case COUCH_GL_OP_DRAW_ELEMENTS:
            gStats.drawCalls++;
            if (draw_ready(c, true)) canvas_native_webgl_draw_elements(BU(0), BI(1), BU(2), BP(3), S);
            break;
        case COUCH_GL_OP_DRAW_ARRAYS:
            gStats.drawCalls++;
            if (draw_ready(c, false)) canvas_native_webgl_draw_arrays(BU(0), BI(1), BI(2), S);
            break;
        case COUCH_GL_OP_DRAW_ELEMENTS_INSTANCED:
            gStats.drawCalls++;
            if (draw_ready(c, true)) canvas_native_webgl2_draw_elements_instanced(BU(0), BI(1), BU(2), BP(3), BI(4), S);
            break;
        case COUCH_GL_OP_DRAW_ARRAYS_INSTANCED:
            gStats.drawCalls++;
            if (draw_ready(c, false)) canvas_native_webgl2_draw_arrays_instanced(BU(0), BI(1), BI(2), BI(3), S);
            break;
        case COUCH_GL_OP_UNIFORM1F: { LOC(loc, 0); canvas_native_webgl_uniform1f(loc, BF(1), S); break; }
        case COUCH_GL_OP_UNIFORM2F: { LOC(loc, 0); canvas_native_webgl_uniform2f(loc, BF(1), BF(2), S); break; }
        case COUCH_GL_OP_UNIFORM3F: { LOC(loc, 0); canvas_native_webgl_uniform3f(loc, BF(1), BF(2), BF(3), S); break; }
        case COUCH_GL_OP_UNIFORM4F: { LOC(loc, 0); canvas_native_webgl_uniform4f(loc, BF(1), BF(2), BF(3), BF(4), S); break; }
        case COUCH_GL_OP_UNIFORM1I: { LOC(loc, 0); canvas_native_webgl_uniform1i(loc, BI(1), S); break; }
        case COUCH_GL_OP_UNIFORM2I: { LOC(loc, 0); canvas_native_webgl_uniform2i(loc, BI(1), BI(2), S); break; }
        case COUCH_GL_OP_UNIFORM3I: { LOC(loc, 0); canvas_native_webgl_uniform3i(loc, BI(1), BI(2), BI(3), S); break; }
        case COUCH_GL_OP_UNIFORM4I: { LOC(loc, 0); canvas_native_webgl_uniform4i(loc, BI(1), BI(2), BI(3), BI(4), S); break; }
        case COUCH_GL_OP_UNIFORM_FV: {
            LOC(loc, 0);
            size_t w = (size_t)b_i64(a[1]), n = r->valueCount;
            if (loc < 0 || w < 1 || w > 4 || n < w || !r->values) break;
            n -= n % w;
            if (w == 1) canvas_native_webgl_uniform1fv(loc, r->values, n, S);
            else if (w == 2) canvas_native_webgl_uniform2fv(loc, r->values, n, S);
            else if (w == 3) canvas_native_webgl_uniform3fv(loc, r->values, n, S);
            else canvas_native_webgl_uniform4fv(loc, r->values, n, S);
            break;
        }
        case COUCH_GL_OP_UNIFORM_MATRIX: {
            LOC(loc, 0);
            size_t w = (size_t)b_i64(a[1]), n = r->valueCount;
            if (loc < 0 || (w != 4 && w != 9 && w != 16) || n < w || !r->values) break;
            n -= n % w;
            if (w == 4) canvas_native_webgl_uniform_matrix2fv(loc, BB(2), r->values, n, S);
            else if (w == 9) canvas_native_webgl_uniform_matrix3fv(loc, BB(2), r->values, n, S);
            else canvas_native_webgl_uniform_matrix4fv(loc, BB(2), r->values, n, S);
            break;
        }
        case COUCH_GL_OP_USE_PROGRAM: { OBJ(program, 0, COUCH_GL_HANDLE_PROGRAM); canvas_native_webgl_use_program(program, S); break; }
        case COUCH_GL_OP_BIND_VERTEX_ARRAY: {
            if (c->version < 2) break;
            OBJ(vao, 0, COUCH_GL_HANDLE_VERTEX_ARRAY);
            canvas_native_webgl2_bind_vertex_array(vao, S);
            track_bind_vertex_array(c, vao);
            break;
        }
        case COUCH_GL_OP_BIND_TEXTURE: { OBJ(tex, 1, COUCH_GL_HANDLE_TEXTURE); canvas_native_webgl_bind_texture(BU(0), tex, S); break; }
        case COUCH_GL_OP_ACTIVE_TEXTURE: canvas_native_webgl_active_texture(BU(0), S); break;
        case COUCH_GL_OP_BIND_BUFFER: {
            OBJ(buf, 1, COUCH_GL_HANDLE_BUFFER);
            canvas_native_webgl_bind_buffer(BU(0), buf, S);
            track_bind_buffer(c, BU(0), buf);
            break;
        }
        case COUCH_GL_OP_BIND_FRAMEBUFFER: { OBJ(fb, 1, COUCH_GL_HANDLE_FRAMEBUFFER); canvas_native_webgl_bind_frame_buffer(BU(0), fb, S); break; }
        case COUCH_GL_OP_ENABLE: canvas_native_webgl_enable(BU(0), S); break;
        case COUCH_GL_OP_DISABLE: canvas_native_webgl_disable(BU(0), S); break;
        case COUCH_GL_OP_BLEND_FUNC: canvas_native_webgl_blend_func(BU(0), BU(1), S); break;
        case COUCH_GL_OP_BLEND_FUNC_SEPARATE: canvas_native_webgl_blend_func_separate(BU(0), BU(1), BU(2), BU(3), S); break;
        case COUCH_GL_OP_DEPTH_MASK: canvas_native_webgl_depth_mask(BB(0), S); break;
        case COUCH_GL_OP_DEPTH_FUNC: canvas_native_webgl_depth_func(BU(0), S); break;
        case COUCH_GL_OP_CULL_FACE: canvas_native_webgl_cull_face(BU(0), S); break;
        case COUCH_GL_OP_FRONT_FACE: canvas_native_webgl_front_face(BU(0), S); break;
        case COUCH_GL_OP_VIEWPORT: canvas_native_webgl_viewport(BI(0), BI(1), BI(2), BI(3), S); break;
        case COUCH_GL_OP_SCISSOR: canvas_native_webgl_scissor(BI(0), BI(1), BI(2), BI(3), S); break;
        case COUCH_GL_OP_CLEAR: canvas_native_webgl_clear(BU(0), S); break;
        case COUCH_GL_OP_CLEAR_COLOR: canvas_native_webgl_clear_color(BF(0), BF(1), BF(2), BF(3), S); break;
        case COUCH_GL_OP_POLYGON_OFFSET: canvas_native_webgl_polygon_offset(BF(0), BF(1), S); break;
        case COUCH_GL_OP_COLOR_MASK: canvas_native_webgl_color_mask(BB(0), BB(1), BB(2), BB(3), S); break;
        default: break;
    }
}

#define BATCH_RECORDS 16384
#define BATCH_PAYLOAD 32768

// __registerBatch() -> [records, payload, header] once per context, null afterwards (arrays already handed
// out stay valid until the context is finalized, so they are never replaced).
GLFN(__registerBatch) {
    STATE();
    if (C_->queue.header) return JSValueMakeNull(ctx);
    JSValueRef arrays[3];
    if (!couch_gl_queue_create(&C_->queue, ctx, BATCH_RECORDS, BATCH_PAYLOAD, arrays, exc)) return JSValueMakeNull(ctx);
    return JSObjectMakeArray(ctx, 3, arrays, exc);
}
// __flushBatch(): entering any native method drains the queue.
GLFN(__flushBatch) { STATE(); UNDEF; }

void couch_gl_flush(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c) return;
    if (couch_gl_queue_pending(&c->queue)) couch_gl_queue_drain(&c->queue, exec_batch_op, c);
    // This context's queue is empty, so none of its records can still name a collected handle.
    couch_gl_handle_reap(c->serial);
}

// MARK: - 2D overlay compositor
#if COUCH_GL_HAS_GLES
//
// Draws the 2D canvas into the WebGL default framebuffer as one textured triangle, so the HUD needs no
// CALayer of its own (every new CALayer IOSurface costs the render server ~2 vsyncs on A8). Works on raw
// ES3 in CanvasNative's context and puts back every piece of GL state it touches, so neither CanvasNative's
// bookkeeping nor the game's JS-side state cache goes stale.

typedef struct {
    GLint program, vao, activeTexture, texture0, sampler0, unpackBuffer, drawFramebuffer;
    GLint unpackAlignment, unpackRowLength, unpackSkipRows, unpackSkipPixels;
    GLint viewport[4];
    GLint blendSrcRGB, blendDstRGB, blendSrcAlpha, blendDstAlpha, blendEqRGB, blendEqAlpha;
    GLboolean colorMask[4];
    GLboolean blend, depthTest, cullFace, scissorTest, stencilTest, polygonOffsetFill, alphaToCoverage,
        sampleCoverage, rasterizerDiscard;
} OverlaySavedState;

static void overlay_save(OverlaySavedState *s) {
    glGetIntegerv(GL_CURRENT_PROGRAM, &s->program);
    glGetIntegerv(GL_VERTEX_ARRAY_BINDING, &s->vao);
    glGetIntegerv(GL_ACTIVE_TEXTURE, &s->activeTexture);
    glActiveTexture(GL_TEXTURE0);
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &s->texture0);
    glGetIntegerv(GL_SAMPLER_BINDING, &s->sampler0);
    glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &s->unpackBuffer);
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &s->drawFramebuffer);
    glGetIntegerv(GL_UNPACK_ALIGNMENT, &s->unpackAlignment);
    glGetIntegerv(GL_UNPACK_ROW_LENGTH, &s->unpackRowLength);
    glGetIntegerv(GL_UNPACK_SKIP_ROWS, &s->unpackSkipRows);
    glGetIntegerv(GL_UNPACK_SKIP_PIXELS, &s->unpackSkipPixels);
    glGetIntegerv(GL_VIEWPORT, s->viewport);
    glGetIntegerv(GL_BLEND_SRC_RGB, &s->blendSrcRGB);
    glGetIntegerv(GL_BLEND_DST_RGB, &s->blendDstRGB);
    glGetIntegerv(GL_BLEND_SRC_ALPHA, &s->blendSrcAlpha);
    glGetIntegerv(GL_BLEND_DST_ALPHA, &s->blendDstAlpha);
    glGetIntegerv(GL_BLEND_EQUATION_RGB, &s->blendEqRGB);
    glGetIntegerv(GL_BLEND_EQUATION_ALPHA, &s->blendEqAlpha);
    glGetBooleanv(GL_COLOR_WRITEMASK, s->colorMask);
    s->blend = glIsEnabled(GL_BLEND);
    s->depthTest = glIsEnabled(GL_DEPTH_TEST);
    s->cullFace = glIsEnabled(GL_CULL_FACE);
    s->scissorTest = glIsEnabled(GL_SCISSOR_TEST);
    s->stencilTest = glIsEnabled(GL_STENCIL_TEST);
    s->polygonOffsetFill = glIsEnabled(GL_POLYGON_OFFSET_FILL);
    s->alphaToCoverage = glIsEnabled(GL_SAMPLE_ALPHA_TO_COVERAGE);
    s->sampleCoverage = glIsEnabled(GL_SAMPLE_COVERAGE);
    s->rasterizerDiscard = glIsEnabled(GL_RASTERIZER_DISCARD);
}

static void set_enabled(GLenum cap, GLboolean on) { if (on) glEnable(cap); else glDisable(cap); }

static void overlay_restore(const OverlaySavedState *s) {
    set_enabled(GL_BLEND, s->blend);
    set_enabled(GL_DEPTH_TEST, s->depthTest);
    set_enabled(GL_CULL_FACE, s->cullFace);
    set_enabled(GL_SCISSOR_TEST, s->scissorTest);
    set_enabled(GL_STENCIL_TEST, s->stencilTest);
    set_enabled(GL_POLYGON_OFFSET_FILL, s->polygonOffsetFill);
    set_enabled(GL_SAMPLE_ALPHA_TO_COVERAGE, s->alphaToCoverage);
    set_enabled(GL_SAMPLE_COVERAGE, s->sampleCoverage);
    set_enabled(GL_RASTERIZER_DISCARD, s->rasterizerDiscard);
    glColorMask(s->colorMask[0], s->colorMask[1], s->colorMask[2], s->colorMask[3]);
    glBlendEquationSeparate((GLenum)s->blendEqRGB, (GLenum)s->blendEqAlpha);
    glBlendFuncSeparate((GLenum)s->blendSrcRGB, (GLenum)s->blendDstRGB, (GLenum)s->blendSrcAlpha, (GLenum)s->blendDstAlpha);
    glViewport(s->viewport[0], s->viewport[1], s->viewport[2], s->viewport[3]);
    glPixelStorei(GL_UNPACK_ALIGNMENT, s->unpackAlignment);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, s->unpackRowLength);
    glPixelStorei(GL_UNPACK_SKIP_ROWS, s->unpackSkipRows);
    glPixelStorei(GL_UNPACK_SKIP_PIXELS, s->unpackSkipPixels);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)s->drawFramebuffer);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, (GLuint)s->unpackBuffer);
    glBindSampler(0, (GLuint)s->sampler0);
    glBindTexture(GL_TEXTURE_2D, (GLuint)s->texture0);
    glActiveTexture((GLenum)s->activeTexture);
    glBindVertexArray((GLuint)s->vao);
    glUseProgram((GLuint)s->program);
}

static GLuint overlay_shader(GLenum type, const char *src) {
    GLuint sh = glCreateShader(type);
    glShaderSource(sh, 1, &src, NULL);
    glCompileShader(sh);
    GLint ok = 0;
    glGetShaderiv(sh, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[512] = {0};
        glGetShaderInfoLog(sh, sizeof(log) - 1, NULL, log);
        NSLog(@"[CouchKit3D] overlay shader failed: %s", log);
        glDeleteShader(sh);
        return 0;
    }
    return sh;
}

// One oversized triangle covering the viewport; t = 0 is the canvas's top row (uploaded first).
static const char *kOverlayVS =
    "#version 300 es\n"
    "out vec2 uv;\n"
    "void main() {\n"
    "  vec2 p = vec2(float((gl_VertexID << 1) & 2), float(gl_VertexID & 2));\n"
    "  uv = vec2(p.x, 1.0 - p.y);\n"
    "  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);\n"
    "}\n";
static const char *kOverlayFS =
    "#version 300 es\n"
    "precision mediump float;\n"
    "uniform sampler2D overlay;\n"
    "in vec2 uv;\n"
    "out vec4 color;\n"
    "void main() { color = texture(overlay, uv); }\n";

// The overlay checks its own GL errors, so it keeps the game's pending one for the game's next getError.
static void overlay_stash_errors(CouchGLContext *c) {
    for (GLenum e; (e = glGetError()) != GL_NO_ERROR;) stash_error(c, e);
}
static GLenum overlay_take_errors(void) {
    GLenum first = GL_NO_ERROR;
    for (GLenum e; (e = glGetError()) != GL_NO_ERROR;) if (first == GL_NO_ERROR) first = e;
    return first;
}

enum { kOverlayMaxDrawBuffers = 16 };

bool couch_gl_overlay_prepare(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c || !c->state) return false;
    if (c->overlayReady) return c->overlayReady > 0;
    c->overlayReady = -1;
    if (c->version < 2 || !canvas_native_webgl_make_current(c->state)) return false;
    overlay_stash_errors(c);
    OverlaySavedState saved;
    overlay_save(&saved);
    // Nothing has drawn yet, so whatever CanvasNative left bound is WebGL's default framebuffer.
    c->overlayFramebuffer = saved.drawFramebuffer;
    GLuint vs = overlay_shader(GL_VERTEX_SHADER, kOverlayVS), fs = overlay_shader(GL_FRAGMENT_SHADER, kOverlayFS);
    GLuint program = 0;
    if (vs && fs) {
        program = glCreateProgram();
        glAttachShader(program, vs);
        glAttachShader(program, fs);
        glLinkProgram(program);
        GLint linked = 0;
        glGetProgramiv(program, GL_LINK_STATUS, &linked);
        if (!linked) { NSLog(@"[CouchKit3D] overlay program failed to link"); glDeleteProgram(program); program = 0; }
    }
    if (vs) glDeleteShader(vs);
    if (fs) glDeleteShader(fs);
    GLenum err = GL_NO_ERROR;
    if (program) {
        glUseProgram(program);
        glUniform1i(glGetUniformLocation(program, "overlay"), 0);
        glGenVertexArrays(1, &c->overlayVAO);
        const char *format = getenv("COUCHKIT_HUD_GL_FORMAT");
        c->overlayBGRA = format && strcmp(format, "bgra") == 0;
        glGenTextures(COUCH_GL_OVERLAY_TEXTURES, c->overlayTextures);
        for (int t = 0; t < COUCH_GL_OVERLAY_TEXTURES; t++) {
            glBindTexture(GL_TEXTURE_2D, c->overlayTextures[t]);
            if (c->overlayBGRA) {  // the canvas bytes are RGBA; sampling swaps them back
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_SWIZZLE_R, GL_BLUE);
                glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_SWIZZLE_B, GL_RED);
            }
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
        }
        glGetIntegerv(GL_MAX_TEXTURE_SIZE, &c->overlayMaxTextureSize);
        glGetIntegerv(GL_MAX_DRAW_BUFFERS, &c->overlayMaxDrawBuffers);
        c->overlayProgram = program;
    }
    overlay_restore(&saved);
    err = overlay_take_errors();
    bool texturesMade = true;
    for (int t = 0; t < COUCH_GL_OVERLAY_TEXTURES; t++) texturesMade &= c->overlayTextures[t] != 0;
    if (program && c->overlayVAO && texturesMade && c->overlayMaxDrawBuffers >= 1 &&
        c->overlayMaxDrawBuffers <= kOverlayMaxDrawBuffers && err == GL_NO_ERROR)
        c->overlayReady = 1;
    if (c->overlayReady <= 0 && program) {
        glDeleteVertexArrays(1, &c->overlayVAO);
        glDeleteTextures(COUCH_GL_OVERLAY_TEXTURES, c->overlayTextures);
        glDeleteProgram(program);
        memset(c->overlayTextures, 0, sizeof(c->overlayTextures));
        c->overlayVAO = 0;
        c->overlayProgram = 0;
    }
    if (err != GL_NO_ERROR) NSLog(@"[CouchKit3D] overlay prepare GL error 0x%x", err);
    NSLog(@"[CouchKit3D] overlay compositor %s (default framebuffer %d, upload %s)",
          c->overlayReady > 0 ? "ready" : "unavailable", c->overlayFramebuffer, c->overlayBGRA ? "bgra" : "rgba");
    return c->overlayReady > 0;
}

// COUCHKIT_HUD_GL_STATS=1: CPU time per composite phase and upload volume, logged every 300 frames.
static struct {
    int enabled;  // 0 unread, 1 on, -1 off
    uint32_t frames, rejected, fullUploads, targetsSeen, surfaceFrames;
    uint64_t lapMark;
    uint64_t uploadBytes, maxUploadBytes, rects, damagePixels, damageTilePixels;
    uint64_t flushTicks, queryTicks, uploadTicks, drawTicks, totalTicks;
} gOverlayStats;

static bool overlay_stats_on(void) {
    if (!gOverlayStats.enabled) {
        const char *v = getenv("COUCHKIT_HUD_GL_STATS");
        gOverlayStats.enabled = v && strcmp(v, "0") != 0 && v[0] ? 1 : -1;
    }
    return gOverlayStats.enabled > 0;
}

static void overlay_stats_frame(void) {
    if (++gOverlayStats.frames < 300) return;
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    double n = gOverlayStats.frames, toMs = (double)tb.numer / tb.denom / 1e6 / n;
    NSLog(@"[CouchKit3D] HUD gl stats (%u frames, %u rejected, %u zero-copy): Kpx/frame damaged %.1f, in tiles %.1f, uploaded %.1f; "
          @"upload %.0f KB/frame (max %.0f KB, %.1f uploads, %u full); "
          @"ms/frame flush %.2f query %.2f upload %.2f draw %.2f total %.2f; ring textures used %d",
          gOverlayStats.frames, gOverlayStats.rejected, gOverlayStats.surfaceFrames, gOverlayStats.damagePixels / 1000.0 / n,
          gOverlayStats.damageTilePixels / 1000.0 / n, gOverlayStats.uploadBytes / 4000.0 / n,
          gOverlayStats.uploadBytes / 1024.0 / n, gOverlayStats.maxUploadBytes / 1024.0,
          gOverlayStats.rects / n, gOverlayStats.fullUploads, gOverlayStats.flushTicks * toMs,
          gOverlayStats.queryTicks * toMs, gOverlayStats.uploadTicks * toMs, gOverlayStats.drawTicks * toMs,
          gOverlayStats.totalTicks * toMs, __builtin_popcount(gOverlayStats.targetsSeen));
    int enabled = gOverlayStats.enabled;
    memset(&gOverlayStats, 0, sizeof(gOverlayStats));
    gOverlayStats.enabled = enabled;
}

typedef struct OverlayCall { uint64_t bytes; uint32_t uploads, full; bool surface; } OverlayCall;

// Drops the use count of every surface whose GPU work has finished.
static void overlay_poll_fences(CouchGLContext *c) {
    int kept = 0;
    for (int i = 0; i < c->overlayInFlightCount; i++) {
        GLsync fence = (GLsync)c->overlayInFlight[i].fence;
        GLenum r = glClientWaitSync(fence, 0, 0);
        if (r == GL_WAIT_FAILED) { glFinish(); r = GL_ALREADY_SIGNALED; }  // completion unknown: make it certain
        if (r == GL_ALREADY_SIGNALED || r == GL_CONDITION_SATISFIED) {
            glDeleteSync(fence);
            IOSurfaceDecrementUseCount((IOSurfaceRef)c->overlayInFlight[i].surface);
            CFRelease(c->overlayInFlight[i].surface);
        } else {
            c->overlayInFlight[kept++] = c->overlayInFlight[i];
        }
    }
    c->overlayInFlightCount = kept;
}

static bool overlay_surface_in_flight(CouchGLContext *c, void *surface) {
    for (int i = 0; i < c->overlayInFlightCount; i++) if (c->overlayInFlight[i].surface == surface) return true;
    return false;
}

// The texture sampling `surface` in place, created on first use (0 when EAGL cannot bind the format).
static GLuint overlay_surface_texture(CouchGLContext *c, IOSurfaceRef surface, int32_t width, int32_t height) {
    const int slots = (int)(sizeof(c->overlaySurfaces) / sizeof(c->overlaySurfaces[0]));
    for (int i = 0; i < slots; i++) {
        if (c->overlaySurfaces[i].surface == surface) {
            c->overlaySurfaces[i].lastUse = c->overlayFrameNo;
            return c->overlaySurfaces[i].texture;
        }
    }
    int slot = -1;
    for (int i = 0; i < slots; i++) {
        if (!c->overlaySurfaces[i].surface) { slot = i; break; }
        if (overlay_surface_in_flight(c, c->overlaySurfaces[i].surface)) continue;
        if (slot < 0 || c->overlaySurfaces[i].lastUse < c->overlaySurfaces[slot].lastUse) slot = i;
    }
    if (slot < 0) return 0;
    if (c->overlaySurfaces[slot].surface) {
        glDeleteTextures(1, &c->overlaySurfaces[slot].texture);
        CFRelease(c->overlaySurfaces[slot].surface);
        c->overlaySurfaces[slot].surface = NULL;
    }
#if TARGET_OS_SIMULATOR  // the Simulator SDKs omit EAGLIOSurface's binding; the overlay uploads tiles instead
    (void)surface; (void)width; (void)height;
    c->overlaySurfaceSupport = -1;
    return 0;
#else
    EAGLContext *eagl = [EAGLContext currentContext];
    if (![eagl respondsToSelector:@selector(texImageIOSurface:target:internalFormat:width:height:format:type:plane:)]) {
        c->overlaySurfaceSupport = -1;
        return 0;
    }
    GLuint texture = 0;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    const char *how = "rgba";
    BOOL ok = [eagl texImageIOSurface:surface target:GL_TEXTURE_2D internalFormat:GL_RGBA width:(uint32_t)width
                               height:(uint32_t)height format:GL_RGBA type:GL_UNSIGNED_BYTE plane:0];
    if (!ok) {  // the driver may only bind BGRA layouts; the bytes are RGBA, so swap red and blue when sampling
        how = "bgra+swizzle";
        ok = [eagl texImageIOSurface:surface target:GL_TEXTURE_2D internalFormat:GL_RGBA width:(uint32_t)width
                              height:(uint32_t)height format:GL_BGRA_EXT type:GL_UNSIGNED_BYTE plane:0];
        if (ok) {
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_SWIZZLE_R, GL_BLUE);
            glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_SWIZZLE_B, GL_RED);
        }
    }
    if (!ok) {
        glDeleteTextures(1, &texture);
        c->overlaySurfaceSupport = -1;
        NSLog(@"[CouchKit3D] HUD zero-copy unavailable: texImageIOSurface refused the canvas surface");
        return 0;
    }
    if (c->overlaySurfaceSupport == 0) NSLog(@"[CouchKit3D] HUD zero-copy on (IOSurface textures, %s)", how);
    c->overlaySurfaceSupport = 1;
    c->overlaySurfaces[slot].surface = (void *)CFRetain(surface);
    c->overlaySurfaces[slot].texture = texture;
    c->overlaySurfaces[slot].lastUse = c->overlayFrameNo;
    return texture;
#endif
}

// Renderer teardown with the context current: wait for the GPU, then free the GL objects and the surfaces.
void couch_gl_overlay_shutdown(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c || !c->state || !canvas_native_webgl_make_current(c->state)) return;
    overlay_stash_errors(c);
    if (c->overlayInFlightCount) glFinish();
    overlay_poll_fences(c);
    for (int i = 0; i < (int)(sizeof(c->overlaySurfaces) / sizeof(c->overlaySurfaces[0])); i++) {
        if (!c->overlaySurfaces[i].surface) continue;
        glDeleteTextures(1, &c->overlaySurfaces[i].texture);
        CFRelease(c->overlaySurfaces[i].surface);
        c->overlaySurfaces[i].surface = NULL;
    }
}

// Lets completed surface reads go even on frames that do not composite (layer fallback, no main canvas).
void couch_gl_overlay_poll(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c || !c->overlayInFlightCount || !canvas_native_webgl_make_current(c->state)) return;
    overlay_stash_errors(c);
    overlay_poll_fences(c);
    overlay_take_errors();
}

static void overlay_release_surfaces(CouchGLContext *c) {
    // Last resort when the wrapper is collected without couch_gl_overlay_shutdown: the GL objects go with the
    // context, and the surfaces' use counts and retains must not outlive it.
    for (int i = 0; i < c->overlayInFlightCount; i++) {
        IOSurfaceDecrementUseCount((IOSurfaceRef)c->overlayInFlight[i].surface);
        CFRelease(c->overlayInFlight[i].surface);
    }
    c->overlayInFlightCount = 0;
    for (int i = 0; i < (int)(sizeof(c->overlaySurfaces) / sizeof(c->overlaySurfaces[0])); i++) {
        if (c->overlaySurfaces[i].surface) CFRelease(c->overlaySurfaces[i].surface);
        c->overlaySurfaces[i].surface = NULL;
    }
}

bool couch_gl_overlay_surface_usable(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    return c && c->overlayReady > 0 && c->overlaySurfaceSupport >= 0;
}

static bool overlay_composite(JSObjectRef gl, const CouchGLOverlay *o, bool stats, OverlayCall *call) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c || c->overlayReady <= 0 || !o || !o->bytes || o->width <= 0 || o->height <= 0) return false;
    if ((size_t)o->rowBytes < (size_t)o->width * 4) return false;
    if (o->width > c->overlayMaxTextureSize || o->height > c->overlayMaxTextureSize) return false;
    if (o->target < 0 || o->target >= COUCH_GL_OVERLAY_TEXTURES) return false;
    const int t = o->target;
#define OVERLAY_LAP(field) do { if (stats) { uint64_t now_ = mach_absolute_time(); \
    gOverlayStats.field += now_ - gOverlayStats.lapMark; gOverlayStats.lapMark = now_; } } while (0)
    couch_gl_flush(gl);
    if (!canvas_native_webgl_make_current(c->state)) return false;
    OVERLAY_LAP(flushTicks);
    overlay_stash_errors(c);  // before polling, whose own errors are then drained, not handed to the game
    overlay_poll_fences(c);
    overlay_take_errors();
    OverlaySavedState saved;
    overlay_save(&saved);  // leaves GL_TEXTURE0 active
    if (o->draw && saved.program) {
        // Switching away from a program the game deleted while bound finishes deleting it, and away from one
        // whose relink failed drops its last good executable; either way the restore could not bring it back.
        // Let the layer show the HUD this frame instead.
        GLint deletePending = GL_FALSE, linked = GL_TRUE;
        glGetProgramiv((GLuint)saved.program, GL_DELETE_STATUS, &deletePending);
        glGetProgramiv((GLuint)saved.program, GL_LINK_STATUS, &linked);
        if (deletePending || !linked) { overlay_restore(&saved); overlay_take_errors(); return false; }
    }
    OVERLAY_LAP(queryTicks);
    c->overlayFrameNo++;
    uint64_t uploaded = 0;
    glBindSampler(0, 0);
    if (o->surface) {
        call->surface = true;
        const int capacity = (int)(sizeof(c->overlayInFlight) / sizeof(c->overlayInFlight[0]));
        if (o->draw && c->overlayInFlightCount >= capacity) { glFinish(); overlay_poll_fences(c); }
        GLuint texture = overlay_surface_texture(c, (IOSurfaceRef)o->surface, o->width, o->height);
        if (!texture) {
            overlay_restore(&saved);
            overlay_take_errors();
            return false;
        }
        glBindTexture(GL_TEXTURE_2D, texture);
        goto uploaded;
    }
    glBindTexture(GL_TEXTURE_2D, c->overlayTextures[t]);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    glPixelStorei(GL_UNPACK_ROW_LENGTH, (GLint)(o->rowBytes / 4));
    glPixelStorei(GL_UNPACK_SKIP_ROWS, 0);
    glPixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
    if (o->reallocate || c->overlayTextureWidth[t] != o->width || c->overlayTextureHeight[t] != o->height) {
        if (c->overlayBGRA)
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, o->width, o->height, 0, GL_BGRA_EXT, GL_UNSIGNED_BYTE, o->bytes);
        else
            glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA8, o->width, o->height, 0, GL_RGBA, GL_UNSIGNED_BYTE, o->bytes);
        c->overlayTextureWidth[t] = o->width;
        c->overlayTextureHeight[t] = o->height;
        uploaded = (uint64_t)o->width * (uint64_t)o->height * 4;
        call->full++;
        call->uploads++;
    } else {
        for (size_t k = 0; k < o->rectCount; k++) {
            CouchGLRect r = o->rects[k];
            int32_t x0 = r.x < 0 ? 0 : r.x, y0 = r.y < 0 ? 0 : r.y;
            int32_t x1 = r.x + r.width > o->width ? o->width : r.x + r.width;
            int32_t y1 = r.y + r.height > o->height ? o->height : r.y + r.height;
            if (x0 >= x1 || y0 >= y1) continue;
            glTexSubImage2D(GL_TEXTURE_2D, 0, x0, y0, x1 - x0, y1 - y0, c->overlayBGRA ? GL_BGRA_EXT : GL_RGBA, GL_UNSIGNED_BYTE,
                            o->bytes + (size_t)y0 * o->rowBytes + (size_t)x0 * 4);
            uploaded += (uint64_t)(x1 - x0) * (uint64_t)(y1 - y0) * 4;
            call->uploads++;
        }
    }
uploaded:
    call->bytes = uploaded;
    OVERLAY_LAP(uploadTicks);
    if (overlay_take_errors() != GL_NO_ERROR) {
        // Never draw a texture the upload failed to update; the layer shows this frame.
        overlay_restore(&saved);
        overlay_take_errors();
        if (!o->surface) c->overlayTextureWidth[t] = c->overlayTextureHeight[t] = 0;
        return false;
    }
    OVERLAY_LAP(queryTicks);
    if (o->draw) {
        // Aspect-fit inside the drawing buffer, like the 2D layer's .resizeAspect gravity.
        double dw = canvas_native_webgl_state_get_drawing_buffer_width(c->state);
        double dh = canvas_native_webgl_state_get_drawing_buffer_height(c->state);
        double scale = fmin(dw / o->width, dh / o->height);
        GLint vw = (GLint)lround(o->width * scale), vh = (GLint)lround(o->height * scale);
        glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)c->overlayFramebuffer);
        // The game may have routed the drawable's output elsewhere (drawBuffers([NONE, ...])).
        GLsizei routes = c->overlayFramebuffer ? c->overlayMaxDrawBuffers : 1;
        GLenum previousRouting[kOverlayMaxDrawBuffers], hudRouting[kOverlayMaxDrawBuffers];
        bool reroute = false;
        for (GLsizei i = 0; i < routes; i++) {
            GLint value = GL_NONE;
            glGetIntegerv(GL_DRAW_BUFFER0 + i, &value);
            previousRouting[i] = (GLenum)value;
            hudRouting[i] = i ? GL_NONE : (c->overlayFramebuffer ? GL_COLOR_ATTACHMENT0 : GL_BACK);
            reroute |= previousRouting[i] != hudRouting[i];
        }
        if (reroute) glDrawBuffers(routes, hudRouting);
        glViewport((GLint)((dw - vw) / 2), (GLint)((dh - vh) / 2), vw, vh);
        glDisable(GL_DEPTH_TEST);
        glDisable(GL_CULL_FACE);
        glDisable(GL_SCISSOR_TEST);
        glDisable(GL_STENCIL_TEST);
        glDisable(GL_POLYGON_OFFSET_FILL);
        glDisable(GL_SAMPLE_ALPHA_TO_COVERAGE);
        glDisable(GL_SAMPLE_COVERAGE);
        glDisable(GL_RASTERIZER_DISCARD);
        glEnable(GL_BLEND);
        glBlendEquation(GL_FUNC_ADD);
        glBlendFuncSeparate(GL_ONE, GL_ONE_MINUS_SRC_ALPHA, GL_ONE, GL_ONE_MINUS_SRC_ALPHA);
        glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
        glUseProgram(c->overlayProgram);
        glBindVertexArray(c->overlayVAO);
        glDrawArrays(GL_TRIANGLES, 0, 3);
        gStats.drawCalls++;
        if (reroute) glDrawBuffers(routes, previousRouting);
        // The canvas must not write this surface again until the GPU has read it (capacity was reserved above).
        if (o->surface) {
            GLsync fence = glFenceSync(GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
            if (fence) {
                IOSurfaceIncrementUseCount((IOSurfaceRef)o->surface);
                c->overlayInFlight[c->overlayInFlightCount].surface = (void *)CFRetain(o->surface);
                c->overlayInFlight[c->overlayInFlightCount].fence = fence;
                c->overlayInFlightCount++;
            } else {
                glFinish();  // no fence to wait on: finish the read now
            }
        }
    }
    OVERLAY_LAP(drawTicks);
    overlay_restore(&saved);
    GLenum err = overlay_take_errors();
    OVERLAY_LAP(queryTicks);
    if (stats && !o->surface) gOverlayStats.targetsSeen |= 1u << t;
#undef OVERLAY_LAP
    if (err != GL_NO_ERROR) {
        c->overlayTextureWidth[t] = c->overlayTextureHeight[t] = 0;  // reallocate on the next use
        return false;
    }
    return true;
}

bool couch_gl_overlay_composite(JSObjectRef gl, const CouchGLOverlay *o) {
    OverlayCall call = {0};
    if (!overlay_stats_on()) return overlay_composite(gl, o, false, &call);
    // Every attempt counts the same way, completed or rejected; time after the last lap shows only in total.
    uint64_t start = mach_absolute_time();
    gOverlayStats.lapMark = start;
    if (o) { gOverlayStats.damagePixels += (uint64_t)o->damagePixels; gOverlayStats.damageTilePixels += (uint64_t)o->damageTilePixels; }
    bool ok = overlay_composite(gl, o, true, &call);
    gOverlayStats.totalTicks += mach_absolute_time() - start;
    gOverlayStats.uploadBytes += call.bytes;
    if (call.bytes > gOverlayStats.maxUploadBytes) gOverlayStats.maxUploadBytes = call.bytes;
    gOverlayStats.rects += call.uploads;
    gOverlayStats.fullUploads += call.full;
    if (!ok) gOverlayStats.rejected++;
    if (call.surface) gOverlayStats.surfaceFrames++;
    overlay_stats_frame();
    return ok;
}
#else
static void overlay_release_surfaces(CouchGLContext *c) { (void)c; }
bool couch_gl_overlay_prepare(JSObjectRef gl) { (void)gl; return false; }
bool couch_gl_overlay_composite(JSObjectRef gl, const CouchGLOverlay *o) { (void)gl; (void)o; return false; }
bool couch_gl_overlay_surface_usable(JSObjectRef gl) { (void)gl; return false; }
void couch_gl_overlay_poll(JSObjectRef gl) { (void)gl; }
void couch_gl_overlay_shutdown(JSObjectRef gl) { (void)gl; }
#endif

static void gl_finalize(JSObjectRef obj) {
    CouchGLContext *c = JSObjectGetPrivate(obj);
    if (!c) return;
    couch_gl_handle_retire(c->serial);
    context_release(c);
}

#define COUCH_GL_STATIC_FN(name) { #name, gl_##name, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete },
#define COUCH_GL_INTERNAL_FNS \
    { "__registerBatch", gl___registerBatch, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete | kJSPropertyAttributeDontEnum }, \
    { "__flushBatch", gl___flushBatch, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete | kJSPropertyAttributeDontEnum },
static const JSStaticFunction kGL1Functions[] = {
    COUCH_GL1_METHODS(COUCH_GL_STATIC_FN) COUCH_GL_INTERNAL_FNS { NULL, NULL, 0 }
};
static const JSStaticFunction kGL2Functions[] = {
    COUCH_GL1_METHODS(COUCH_GL_STATIC_FN) COUCH_GL2_METHODS(COUCH_GL_STATIC_FN) COUCH_GL_INTERNAL_FNS { NULL, NULL, 0 }
};
static const JSStaticValue kGLValues[] = {
    { "drawingBufferWidth", gl_drawing_buffer_width, NULL, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete },
    { "drawingBufferHeight", gl_drawing_buffer_height, NULL, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete },
    { NULL, NULL, NULL, 0 },
};

static JSClassRef make_wrapper_class(const char *name) {
    JSClassDefinition def = kJSClassDefinitionEmpty;
    def.className = name;
    def.finalize = wrapper_finalize;
    return JSClassCreate(&def);
}

static void create_classes(void) {
    static bool created = false;
    if (created) return;
    created = true;
    JSClassDefinition base = kJSClassDefinitionEmpty;
    base.className = "CouchGLContext";
    // No prototype object of its own, so both context prototypes still inherit straight from Object.prototype.
    base.attributes = kJSClassAttributeNoAutomaticPrototype;
    gGLContextClass = JSClassCreate(&base);

    JSClassDefinition gl1 = kJSClassDefinitionEmpty;
    gl1.className = "WebGLRenderingContext";
    gl1.parentClass = gGLContextClass;
    gl1.staticFunctions = kGL1Functions;
    gl1.staticValues = kGLValues;
    gl1.finalize = gl_finalize;
    gGL1Class = JSClassCreate(&gl1);

    JSClassDefinition gl2 = kJSClassDefinitionEmpty;
    gl2.className = "WebGL2RenderingContext";
    // Not a subclass of gl1: in browsers a WebGL2 context is not `instanceof WebGLRenderingContext`, and
    // Three.js (r163+) rejects one that is as WebGL 1.
    gl2.parentClass = gGLContextClass;
    gl2.staticFunctions = kGL2Functions;
    gl2.staticValues = kGLValues;
    gl2.finalize = gl_finalize;
    gGL2Class = JSClassCreate(&gl2);

    gShaderClass = make_wrapper_class("WebGLShader");
    gProgramClass = make_wrapper_class("WebGLProgram");
    gBufferClass = make_wrapper_class("WebGLBuffer");
    gTextureClass = make_wrapper_class("WebGLTexture");
    gFramebufferClass = make_wrapper_class("WebGLFramebuffer");
    gRenderbufferClass = make_wrapper_class("WebGLRenderbuffer");
    gVertexArrayClass = make_wrapper_class("WebGLVertexArrayObject");
    gUniformLocationClass = make_wrapper_class("WebGLUniformLocation");
    JSClassDefinition info = kJSClassDefinitionEmpty;
    info.className = "WebGLActiveInfo";
    gActiveInfoClass = JSClassCreate(&info);
    JSClassDefinition precision = kJSClassDefinitionEmpty;
    precision.className = "WebGLShaderPrecisionFormat";
    gPrecisionFormatClass = JSClassCreate(&precision);
}

static void set_constants(JSContextRef ctx, JSObjectRef target, int version) {
    for (size_t i = 0; i < COUNT_OF(kGL1Constants); i++) {
        JSStringRef n = JSStringCreateWithUTF8CString(kGL1Constants[i].name);
        JSObjectSetProperty(ctx, target, n, JSValueMakeNumber(ctx, kGL1Constants[i].value),
                            kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete, NULL);
        JSStringRelease(n);
    }
    if (version < 2) return;
    for (size_t i = 0; i < COUNT_OF(kGL2Constants); i++) {
        JSStringRef n = JSStringCreateWithUTF8CString(kGL2Constants[i].name);
        JSObjectSetProperty(ctx, target, n, JSValueMakeNumber(ctx, kGL2Constants[i].value),
                            kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete, NULL);
        JSStringRelease(n);
    }
}

static void publish_constructor(JSContextRef ctx, const char *name, JSClassRef cls, int constantsVersion) {
    JSObjectRef global = JSContextGetGlobalObject(ctx);
    JSStringRef n = JSStringCreateWithUTF8CString(name);
    if (!JSObjectHasProperty(ctx, global, n)) {
        JSObjectRef ctor = JSObjectMakeConstructor(ctx, cls, NULL);
        if (constantsVersion > 0) set_constants(ctx, ctor, constantsVersion);
        JSObjectSetProperty(ctx, global, n, ctor, kJSPropertyAttributeDontEnum, NULL);
    }
    JSStringRelease(n);
}

JSObjectRef couch_gl_install(JSGlobalContextRef ctx, void *webglState, int version, const char *globalName) {
    if (!webglState) return NULL;
    create_classes();
    int v = version >= 2 ? 2 : 1;
    CouchGLContext *c = calloc(1, sizeof(CouchGLContext));
    c->state = (struct WebGLState *)webglState;
    c->version = v;
    c->serial = atomic_fetch_add(&gNextSerial, 1);
    atomic_init(&c->refs, 1);
    c->vertexStates = calloc(16, sizeof(CouchGLVertexState));
    c->vertexStateCount = c->vertexStates ? 16 : 0;
    if (c->vertexStates) c->vertexStates[0].tracked = true;
    c->attribLimit = v >= 2 ? 16 : 8;  // the ES 3.0 / 2.0 minimum, if GL cannot say
    struct WebGLResult *maxAttribs = canvas_native_webgl_get_parameter(COUCH_GL_MAX_VERTEX_ATTRIBS, c->state);
    if (maxAttribs) {
        if (canvas_native_webgl_result_get_type(maxAttribs) == WebGLResultTypeI32) {
            int32_t m = canvas_native_webgl_result_get_i32(maxAttribs);
            if (m > 0) c->attribLimit = m < COUCH_GL_MAX_ATTRIBS ? (uint32_t)m : COUCH_GL_MAX_ATTRIBS;
        }
        canvas_native_webgl_WebGLResult_destroy(maxAttribs);
    }

    JSObjectRef gl = JSObjectMake(ctx, v == 2 ? gGL2Class : gGL1Class, c);
    set_constants(ctx, gl, v);

    publish_constructor(ctx, "WebGLRenderingContext", gGL1Class, 1);
    publish_constructor(ctx, "WebGL2RenderingContext", gGL2Class, 2);
    publish_constructor(ctx, "WebGLShader", gShaderClass, 0);
    publish_constructor(ctx, "WebGLProgram", gProgramClass, 0);
    publish_constructor(ctx, "WebGLBuffer", gBufferClass, 0);
    publish_constructor(ctx, "WebGLTexture", gTextureClass, 0);
    publish_constructor(ctx, "WebGLFramebuffer", gFramebufferClass, 0);
    publish_constructor(ctx, "WebGLRenderbuffer", gRenderbufferClass, 0);
    publish_constructor(ctx, "WebGLVertexArrayObject", gVertexArrayClass, 0);
    publish_constructor(ctx, "WebGLUniformLocation", gUniformLocationClass, 0);
    publish_constructor(ctx, "WebGLActiveInfo", gActiveInfoClass, 0);
    publish_constructor(ctx, "WebGLShaderPrecisionFormat", gPrecisionFormatClass, 0);

    if (globalName && globalName[0]) {
        JSStringRef g = JSStringCreateWithUTF8CString(globalName);
        JSObjectSetProperty(ctx, JSContextGetGlobalObject(ctx), g, gl, kJSPropertyAttributeNone, NULL);
        JSStringRelease(g);
    }
    return gl;
}

#else

JSObjectRef couch_gl_install(JSGlobalContextRef ctx, void *webglState, int version, const char *globalName) {
    (void)ctx; (void)webglState; (void)version; (void)globalName;
    return NULL;
}

void couch_gl_flush(JSObjectRef gl) { (void)gl; }
bool couch_gl_overlay_prepare(JSObjectRef gl) { (void)gl; return false; }
bool couch_gl_overlay_composite(JSObjectRef gl, const CouchGLOverlay *o) { (void)gl; (void)o; return false; }
bool couch_gl_overlay_surface_usable(JSObjectRef gl) { (void)gl; return false; }
void couch_gl_overlay_poll(JSObjectRef gl) { (void)gl; }
void couch_gl_overlay_shutdown(JSObjectRef gl) { (void)gl; }

#endif
