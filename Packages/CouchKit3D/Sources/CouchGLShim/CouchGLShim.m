#include "CouchGLShim.h"
#include "CouchGLConstants.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>
#include <stdatomic.h>
#include <dispatch/dispatch.h>
#include <TargetConditionals.h>
#if TARGET_OS_TV && !TARGET_OS_SIMULATOR
#import <Metal/Metal.h>
#endif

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

static atomic_int gMaskRightShiftOverride = -1;

void couch_gl_set_mask_right_shift_override(int mode) {
    atomic_store(&gMaskRightShiftOverride, mode < 0 ? -1 : (mode ? 1 : 0));
}

bool couch_gl_mask_right_shift_active(void) {
    int ov = atomic_load(&gMaskRightShiftOverride);
    if (ov >= 0) return ov != 0;
    const char *env = getenv("COUCHKIT_GL_MASK_RIGHT_SHIFT");
    if (env && env[0]) {
        if (env[0] == '1' && env[1] == '\0') return true;
        if (env[0] == '0' && env[1] == '\0') return false;
    }
    static dispatch_once_t once;
    static bool isA8 = false;
    dispatch_once(&once, ^{
#if TARGET_OS_TV && !TARGET_OS_SIMULATOR
        id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
        if (dev) isA8 = ![dev supportsFamily:MTLGPUFamilyApple3];
#endif
    });
    return isA8;
}

// MARK: - Method surface (single source of truth for both the bindings and couch_gl_method_names)

#define COUCH_GL1_METHODS(X) \
    X(activeTexture) X(attachShader) X(bindAttribLocation) X(bindBuffer) X(bindFramebuffer) \
    X(bindRenderbuffer) X(bindTexture) X(blendColor) X(blendEquation) X(blendEquationSeparate) \
    X(blendFunc) X(blendFuncSeparate) X(bufferData) X(bufferSubData) X(checkFramebufferStatus) \
    X(clear) X(clearColor) X(clearDepth) X(clearStencil) X(colorMask) X(compileShader) \
    X(compressedTexImage2D) X(compressedTexSubImage2D) \
    X(copyTexImage2D) X(copyTexSubImage2D) X(createBuffer) X(createFramebuffer) X(createProgram) X(createRenderbuffer) X(createShader) \
    X(createTexture) X(cullFace) X(deleteBuffer) X(deleteFramebuffer) X(deleteProgram) \
    X(deleteRenderbuffer) X(deleteShader) X(deleteTexture) X(depthFunc) X(depthMask) X(depthRange) \
    X(detachShader) X(disable) X(disableVertexAttribArray) X(drawArrays) X(drawElements) X(enable) \
    X(enableVertexAttribArray) X(finish) X(flush) X(framebufferRenderbuffer) X(framebufferTexture2D) \
    X(frontFace) X(generateMipmap) X(getActiveAttrib) X(getActiveUniform) X(getAttachedShaders) X(getAttribLocation) \
    X(getBufferParameter) X(getError) X(getExtension) X(getFramebufferAttachmentParameter) X(getParameter) \
    X(getProgramInfoLog) X(getProgramParameter) X(getRenderbufferParameter) X(getShaderInfoLog) \
    X(getShaderParameter) X(getShaderPrecisionFormat) X(getShaderSource) \
    X(getSupportedExtensions) X(getTexParameter) X(getUniform) X(getUniformLocation) \
    X(getVertexAttrib) X(getVertexAttribOffset) X(hint) X(isBuffer) X(isContextLost) X(isEnabled) \
    X(isFramebuffer) X(isProgram) X(isRenderbuffer) X(isShader) X(isTexture) X(lineWidth) \
    X(linkProgram) X(pixelStorei) X(polygonOffset) X(readPixels) X(renderbufferStorage) X(sampleCoverage) X(scissor) \
    X(shaderSource) X(stencilFunc) X(stencilFuncSeparate) X(stencilMask) X(stencilMaskSeparate) \
    X(stencilOp) X(stencilOpSeparate) X(texImage2D) X(texParameterf) X(texParameteri) X(texSubImage2D) \
    X(uniform1f) X(uniform1fv) X(uniform1i) X(uniform1iv) X(uniform2f) X(uniform2fv) X(uniform2i) \
    X(uniform2iv) X(uniform3f) X(uniform3fv) X(uniform3i) X(uniform3iv) X(uniform4f) X(uniform4fv) \
    X(uniform4i) X(uniform4iv) X(uniformMatrix2fv) X(uniformMatrix3fv) X(uniformMatrix4fv) X(useProgram) \
    X(validateProgram) X(vertexAttrib1f) X(vertexAttrib2f) X(vertexAttrib3f) X(vertexAttrib4f) \
    X(vertexAttrib1fv) X(vertexAttrib2fv) X(vertexAttrib3fv) X(vertexAttrib4fv) \
    X(vertexAttribPointer) X(viewport)

#define COUCH_GL2_METHODS(X) \
    X(bindVertexArray) X(blitFramebuffer) X(clearBufferfi) X(clearBufferfv) X(clearBufferiv) X(clearBufferuiv) \
    X(compressedTexImage3D) X(compressedTexSubImage3D) \
    X(copyTexSubImage3D) X(framebufferTextureLayer) X(invalidateFramebuffer) X(invalidateSubFramebuffer) X(createVertexArray) X(deleteVertexArray) X(isVertexArray) \
    X(drawArraysInstanced) X(drawBuffers) X(drawElementsInstanced) X(drawRangeElements) X(readBuffer) \
    X(renderbufferStorageMultisample) X(texImage3D) X(texStorage2D) X(texStorage3D) X(texSubImage3D) \
    X(uniform1ui) X(uniform2ui) X(uniform3ui) X(uniform4ui) \
    X(uniform1uiv) X(uniform2uiv) X(uniform3uiv) X(uniform4uiv) \
    X(uniformMatrix2x3fv) X(uniformMatrix3x2fv) X(uniformMatrix2x4fv) \
    X(uniformMatrix4x2fv) X(uniformMatrix3x4fv) X(uniformMatrix4x3fv) \
    X(vertexAttribDivisor) X(vertexAttribIPointer) \
    X(vertexAttribI4i) X(vertexAttribI4ui) X(vertexAttribI4iv) X(vertexAttribI4uiv) \
    X(copyBufferSubData) X(getIndexedParameter) X(getInternalformatParameter) X(getFragDataLocation) \
    X(bindBufferBase) X(bindBufferRange) X(getUniformBlockIndex) X(uniformBlockBinding) \
    X(getActiveUniformBlockParameter) X(getActiveUniformBlockName) X(getUniformIndices) X(getActiveUniforms) \
    X(fenceSync) X(clientWaitSync) X(waitSync) X(deleteSync) X(isSync) X(getSyncParameter) X(getBufferSubData) \
    X(createSampler) X(deleteSampler) X(isSampler) X(bindSampler) X(samplerParameteri) X(samplerParameterf) X(getSamplerParameter) \
    X(createQuery) X(deleteQuery) X(isQuery) X(beginQuery) X(endQuery) X(getQuery) X(getQueryParameter) \
    X(createTransformFeedback) X(deleteTransformFeedback) X(isTransformFeedback) X(bindTransformFeedback) \
    X(beginTransformFeedback) X(endTransformFeedback) X(pauseTransformFeedback) X(resumeTransformFeedback) \
    X(transformFeedbackVaryings) X(getTransformFeedbackVarying)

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

static double get_length_prop(JSContextRef ctx, JSObjectRef obj, JSValueRef *exc) {
    JSValueRef v = get_prop(ctx, obj, "length", exc);
    if ((exc && *exc) || !v) return NAN;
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
        size_t byteLength = JSObjectGetArrayBufferByteLength(ctx, obj, exc);
        if (exc && *exc) return false;
        const void *base = JSObjectGetArrayBufferBytesPtr(ctx, obj, exc);
        if (exc && *exc) return false;
        if (!base && byteLength > 0) return false;
        out->bytes = base;
        out->byteLength = base ? byteLength : 0;
        out->type = type;
        gStats.typedArrayBorrows++;
        gStats.typedArrayBytes += out->byteLength;
        return true;
    }

    if (type != kJSTypedArrayTypeNone) {
        // Read length and offset before BytesPtr: JSC's temporary bytes pointer is only valid until the next API call.
        size_t byteLength = JSObjectGetTypedArrayByteLength(ctx, obj, exc);
        if (exc && *exc) return false;
        size_t byteOffset = JSObjectGetTypedArrayByteOffset(ctx, obj, exc);
        if (exc && *exc) return false;
        const uint8_t *base = JSObjectGetTypedArrayBytesPtr(ctx, obj, exc);
        if (exc && *exc) return false;
        if (!base && byteLength > 0) return false;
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
        size_t total = JSObjectGetArrayBufferByteLength(ctx, bufObj, exc);
        if (exc && *exc) return false;
        // byteOffset / byteLength are ordinary properties a script can shadow: compare as doubles before casting.
        if (!(offset <= (double)total) || !(length <= (double)total - offset)) return false;
        const uint8_t *base = JSObjectGetArrayBufferBytesPtr(ctx, bufObj, exc);
        if (exc && *exc) return false;
        if (!base && (offset > 0 || length > 0)) return false;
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
    COUCH_GL_PACK_ALIGNMENT = 0x0D05, COUCH_GL_PACK_ROW_LENGTH = 0x0D02,
    COUCH_GL_PACK_SKIP_PIXELS = 0x0D04, COUCH_GL_PACK_SKIP_ROWS = 0x0D03, COUCH_GL_MAX_UNIFORM_BUFFER_BINDINGS = 0x8A2F,
    COUCH_GL_COMPRESSED_TEXTURE_FORMATS = 0x86A3,
    COUCH_GL_TEXTURE_3D = 0x806F,
    COUCH_GL_TEXTURE_2D = 0x0DE1, COUCH_GL_TEXTURE_CUBE_MAP = 0x8513, COUCH_GL_TEXTURE_2D_ARRAY = 0x8C1A,
    COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT = 0x84FE, COUCH_GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT = 0x84FF,
    COUCH_GL_CONTEXT_LOST_WEBGL = 0x9242,
    COUCH_GL_UNMASKED_VENDOR_WEBGL = 0x9245, COUCH_GL_UNMASKED_RENDERER_WEBGL = 0x9246,
    COUCH_GL_MAX_CLIENT_WAIT_TIMEOUT_WEBGL = 0x9247,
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

// Color formats readPixels can return (WebGL 1 §5.14.12, ES 3.0 §4.3.2); depth and stencil are not readable.
static bool pack_format(uint32_t format) {
    switch (format) {
        case 0x1906: case 0x1907: case 0x1908: case 0x1909: case 0x190A:  // ALPHA RGB RGBA LUMINANCE LUMINANCE_ALPHA
        case 0x1903: case 0x8227:                                          // RED RG
        case 0x8D94: case 0x8228: case 0x8D98: case 0x8D99: return true;   // RED / RG / RGB / RGBA _INTEGER
        default: return false;
    }
}

uint32_t couch_gl_pack_byte_length(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t alignment,
                                   int32_t rowLength, int32_t skipPixels, int32_t skipRows, size_t *out) {
    size_t components = pack_format(format) ? unpack_components(format) : 0;
    size_t bpp = components && type != 0x84FA ? unpack_bytes_per_pixel(type, components) : 0;  // not UNSIGNED_INT_24_8
    if (!bpp) return COUCH_GL_INVALID_ENUM;
    if (width < 0 || height < 0) return COUCH_GL_INVALID_VALUE;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    if (rowLength < 0) rowLength = 0;
    if (skipPixels < 0) skipPixels = 0;
    if (skipRows < 0) skipRows = 0;
    if ((int64_t)skipPixels + width > (rowLength > 0 ? rowLength : width)) return COUCH_GL_INVALID_OPERATION;  // WebGL 2 §5.14
    if (width == 0 || height == 0) { *out = 0; return COUCH_GL_NO_ERROR; }
    // Rows are PACK_ROW_LENGTH (or width) pixels padded to PACK_ALIGNMENT; the skips offset the first pixel, and
    // the last row is not padded (ES 3.0 §4.3.2).
    size_t rowPixels = rowLength > 0 ? (size_t)rowLength : (size_t)width;
    size_t row, padded, stride, body, lead, last, total;
    if (__builtin_mul_overflow(rowPixels, bpp, &row) ||
        __builtin_add_overflow(row, (size_t)alignment - 1, &padded))
        return COUCH_GL_INVALID_OPERATION;
    stride = padded / (size_t)alignment * (size_t)alignment;
    if (__builtin_mul_overflow((size_t)skipRows + (size_t)height - 1, stride, &body) ||
        __builtin_mul_overflow((size_t)skipPixels, bpp, &lead) ||
        __builtin_mul_overflow((size_t)width, bpp, &last) ||
        __builtin_add_overflow(body, lead, &total) ||
        __builtin_add_overflow(total, last, &total))
        return COUCH_GL_INVALID_OPERATION;
    *out = total;
    return COUCH_GL_NO_ERROR;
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

static bool checked_mul(uint64_t a, uint64_t b, uint64_t *out) { return !__builtin_mul_overflow(a, b, out); }
static bool checked_add(uint64_t a, uint64_t b, uint64_t *out) { return !__builtin_add_overflow(a, b, out); }

bool couch_gl_unpack_layout(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t depth,
                            const CouchGLUnpackParams *p, bool threeD, CouchGLUnpackLayout *out) {
    memset(out, 0, sizeof(*out));
    size_t components = unpack_components(format);
    size_t bpp = components ? unpack_bytes_per_pixel(type, components) : 0;
    if (!bpp || width < 0 || height < 0 || depth < 0) return false;
    if (p->rowLength < 0 || p->imageHeight < 0 || p->skipPixels < 0 || p->skipRows < 0 || p->skipImages < 0) return false;
    int32_t alignment = p->alignment;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    uint64_t rowPixels = p->rowLength > 0 ? (uint64_t)p->rowLength : (uint64_t)width;
    uint64_t imageRows = threeD && p->imageHeight > 0 ? (uint64_t)p->imageHeight : (uint64_t)height;
    uint64_t skipImages = threeD ? (uint64_t)p->skipImages : 0;
    uint64_t rowBytes, rowSpan, stride, imageStride, skipped, t;
    if (!checked_mul((uint64_t)width, bpp, &rowBytes) || !checked_mul(rowPixels, bpp, &rowSpan)) return false;
    // Rows are padded to the alignment (GL ES 3.0 §3.8.3: for power-of-two element sizes this is the spec's k).
    if (!checked_add(rowSpan, (uint64_t)alignment - 1, &t)) return false;
    stride = t / (uint64_t)alignment * (uint64_t)alignment;
    if (!checked_mul(stride, imageRows, &imageStride)) return false;
    uint64_t skipBytes, skipRowBytes, skipPixelBytes;
    if (!checked_mul(skipImages, imageStride, &skipBytes) || !checked_mul((uint64_t)p->skipRows, stride, &skipRowBytes) ||
        !checked_mul((uint64_t)p->skipPixels, bpp, &skipPixelBytes) || !checked_add(skipBytes, skipRowBytes, &t) ||
        !checked_add(t, skipPixelBytes, &skipped)) return false;
    uint64_t total = 0;
    if (width && height && depth) {
        uint64_t images, rows;
        if (!checked_mul((uint64_t)depth - 1, imageStride, &images) || !checked_mul((uint64_t)height - 1, stride, &rows) ||
            !checked_add(skipped, images, &t) || !checked_add(t, rows, &t) || !checked_add(t, rowBytes, &total)) return false;
    }
    if (total > SIZE_MAX || skipped > SIZE_MAX || imageStride > SIZE_MAX) return false;
    *out = (CouchGLUnpackLayout){ bpp, (size_t)rowBytes, (size_t)stride, (size_t)imageStride, (size_t)skipped, (size_t)total };
    return true;
}

void couch_gl_unpack_repack(const uint8_t *src, const CouchGLUnpackLayout *l, int32_t width, int32_t height,
                            int32_t depth, int32_t alignment, bool flipY, uint8_t *dst) {
    if (width <= 0 || height <= 0 || depth <= 0) return;
    if (alignment != 1 && alignment != 2 && alignment != 4 && alignment != 8) alignment = 4;
    size_t dstStride = (l->rowBytes + (size_t)alignment - 1) / (size_t)alignment * (size_t)alignment;
    size_t rows = (size_t)height * (size_t)depth;
    for (int32_t z = 0; z < depth; z++) {
        for (int32_t y = 0; y < height; y++) {
            size_t i = (size_t)z * (size_t)height + (size_t)y;
            const uint8_t *s = src + l->firstByte + (size_t)z * l->imageStride + (size_t)y * l->rowStride;
            memcpy(dst + (flipY ? rows - 1 - i : i) * dstStride, s, l->rowBytes);
        }
    }
}

// MARK: - Compressed texture formats & validation (all platforms)

typedef struct {
    uint32_t format;
    uint32_t ext;
    uint8_t blockW, blockH, blockBytes;
    bool isPVRTC, supportsSub, supports3D;
    const char *name;
} CompressedFormatInfo;

static const CompressedFormatInfo kCompressedFormats[] = {
    // WEBGL_compressed_texture_etc (ETC2 / EAC)
    { 0x9270, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_R11_EAC" },
    { 0x9271, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_SIGNED_R11_EAC" },
    { 0x9272, COUCH_GL_EXT_ETC, 4, 4, 16, false, true,  true,  "COMPRESSED_RG11_EAC" },
    { 0x9273, COUCH_GL_EXT_ETC, 4, 4, 16, false, true,  true,  "COMPRESSED_SIGNED_RG11_EAC" },
    { 0x9274, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_RGB8_ETC2" },
    { 0x9275, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_SRGB8_ETC2" },
    { 0x9276, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_RGB8_PUNCHTHROUGH_ALPHA1_ETC2" },
    { 0x9277, COUCH_GL_EXT_ETC, 4, 4,  8, false, true,  true,  "COMPRESSED_SRGB8_PUNCHTHROUGH_ALPHA1_ETC2" },
    { 0x9278, COUCH_GL_EXT_ETC, 4, 4, 16, false, true,  true,  "COMPRESSED_RGBA8_ETC2_EAC" },
    { 0x9279, COUCH_GL_EXT_ETC, 4, 4, 16, false, true,  true,  "COMPRESSED_SRGB8_ALPHA8_ETC2_EAC" },
    // WEBGL_compressed_texture_etc1
    { 0x8D64, COUCH_GL_EXT_ETC1, 4, 4, 8, false, false, false, "COMPRESSED_RGB_ETC1_WEBGL" },
    // WEBGL_compressed_texture_astc (LDR RGBA + SRGB8_ALPHA8)
    { 0x93B0, COUCH_GL_EXT_ASTC,  4,  4, 16, false, true, true, "COMPRESSED_RGBA_ASTC_4x4_KHR" },
    { 0x93B1, COUCH_GL_EXT_ASTC,  5,  4, 16, false, true, true, "COMPRESSED_RGBA_ASTC_5x4_KHR" },
    { 0x93B2, COUCH_GL_EXT_ASTC,  5,  5, 16, false, true, true, "COMPRESSED_RGBA_ASTC_5x5_KHR" },
    { 0x93B3, COUCH_GL_EXT_ASTC,  6,  5, 16, false, true, true, "COMPRESSED_RGBA_ASTC_6x5_KHR" },
    { 0x93B4, COUCH_GL_EXT_ASTC,  6,  6, 16, false, true, true, "COMPRESSED_RGBA_ASTC_6x6_KHR" },
    { 0x93B5, COUCH_GL_EXT_ASTC,  8,  5, 16, false, true, true, "COMPRESSED_RGBA_ASTC_8x5_KHR" },
    { 0x93B6, COUCH_GL_EXT_ASTC,  8,  6, 16, false, true, true, "COMPRESSED_RGBA_ASTC_8x6_KHR" },
    { 0x93B7, COUCH_GL_EXT_ASTC,  8,  8, 16, false, true, true, "COMPRESSED_RGBA_ASTC_8x8_KHR" },
    { 0x93B8, COUCH_GL_EXT_ASTC, 10,  5, 16, false, true, true, "COMPRESSED_RGBA_ASTC_10x5_KHR" },
    { 0x93B9, COUCH_GL_EXT_ASTC, 10,  6, 16, false, true, true, "COMPRESSED_RGBA_ASTC_10x6_KHR" },
    { 0x93BA, COUCH_GL_EXT_ASTC, 10,  8, 16, false, true, true, "COMPRESSED_RGBA_ASTC_10x8_KHR" },
    { 0x93BB, COUCH_GL_EXT_ASTC, 10, 10, 16, false, true, true, "COMPRESSED_RGBA_ASTC_10x10_KHR" },
    { 0x93BC, COUCH_GL_EXT_ASTC, 12, 10, 16, false, true, true, "COMPRESSED_RGBA_ASTC_12x10_KHR" },
    { 0x93BD, COUCH_GL_EXT_ASTC, 12, 12, 16, false, true, true, "COMPRESSED_RGBA_ASTC_12x12_KHR" },
    { 0x93D0, COUCH_GL_EXT_ASTC,  4,  4, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_4x4_KHR" },
    { 0x93D1, COUCH_GL_EXT_ASTC,  5,  4, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_5x4_KHR" },
    { 0x93D2, COUCH_GL_EXT_ASTC,  5,  5, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_5x5_KHR" },
    { 0x93D3, COUCH_GL_EXT_ASTC,  6,  5, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_6x5_KHR" },
    { 0x93D4, COUCH_GL_EXT_ASTC,  6,  6, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_6x6_KHR" },
    { 0x93D5, COUCH_GL_EXT_ASTC,  8,  5, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_8x5_KHR" },
    { 0x93D6, COUCH_GL_EXT_ASTC,  8,  6, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_8x6_KHR" },
    { 0x93D7, COUCH_GL_EXT_ASTC,  8,  8, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_8x8_KHR" },
    { 0x93D8, COUCH_GL_EXT_ASTC, 10,  5, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_10x5_KHR" },
    { 0x93D9, COUCH_GL_EXT_ASTC, 10,  6, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_10x6_KHR" },
    { 0x93DA, COUCH_GL_EXT_ASTC, 10,  8, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_10x8_KHR" },
    { 0x93DB, COUCH_GL_EXT_ASTC, 10, 10, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_10x10_KHR" },
    { 0x93DC, COUCH_GL_EXT_ASTC, 12, 10, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_12x10_KHR" },
    { 0x93DD, COUCH_GL_EXT_ASTC, 12, 12, 16, false, true, true, "COMPRESSED_SRGB8_ALPHA8_ASTC_12x12_KHR" },
    // WEBGL_compressed_texture_pvrtc
    { 0x8C00, COUCH_GL_EXT_PVRTC, 4, 4, 8, true, true, false, "COMPRESSED_RGB_PVRTC_4BPPV1_IMG" },
    { 0x8C01, COUCH_GL_EXT_PVRTC, 8, 4, 8, true, true, false, "COMPRESSED_RGB_PVRTC_2BPPV1_IMG" },
    { 0x8C02, COUCH_GL_EXT_PVRTC, 4, 4, 8, true, true, false, "COMPRESSED_RGBA_PVRTC_4BPPV1_IMG" },
    { 0x8C03, COUCH_GL_EXT_PVRTC, 8, 4, 8, true, true, false, "COMPRESSED_RGBA_PVRTC_2BPPV1_IMG" },
};

static const CompressedFormatInfo *find_compressed_format(uint32_t format) {
    for (size_t i = 0; i < COUNT_OF(kCompressedFormats); i++) {
        if (kCompressedFormats[i].format == format) return &kCompressedFormats[i];
    }
    return NULL;
}

uint32_t couch_gl_compressed_byte_length(uint32_t format, uint32_t enabledExts, bool is3D, bool isSub,
                                         int32_t xoffset, int32_t yoffset, int32_t zoffset,
                                         int32_t width, int32_t height, int32_t depth,
                                         size_t *out) {
    if (out) *out = 0;
    const CompressedFormatInfo *info = find_compressed_format(format);
    if (!info || !(enabledExts & info->ext)) return COUCH_GL_INVALID_ENUM;
    if (width < 0 || height < 0 || depth < 0) return COUCH_GL_INVALID_VALUE;
    if (isSub && (xoffset < 0 || yoffset < 0 || zoffset < 0)) return COUCH_GL_INVALID_VALUE;
    if (is3D && !info->supports3D) return COUCH_GL_INVALID_OPERATION;
    if (isSub && !info->supportsSub) return COUCH_GL_INVALID_OPERATION;
    if (info->isPVRTC) {
        if (isSub && (xoffset != 0 || yoffset != 0)) return COUCH_GL_INVALID_VALUE;
        if (width == 0 || height == 0 || (width & (width - 1)) != 0 || (height & (height - 1)) != 0)
            return COUCH_GL_INVALID_VALUE;
        uint64_t minW = info->blockW == 8 ? 16 : 8;
        uint64_t w = (uint64_t)width < minW ? minW : (uint64_t)width;
        uint64_t h = (uint64_t)height < 8 ? 8 : (uint64_t)height;
        uint64_t pixels, sliceBytes, total;
        if (!checked_mul(w, h, &pixels)) return COUCH_GL_INVALID_VALUE;
        sliceBytes = info->blockW == 8 ? (pixels / 4) : (pixels / 2);
        if (!checked_mul(sliceBytes, (uint64_t)depth, &total) || total > SIZE_MAX) return COUCH_GL_INVALID_VALUE;
        if (out) *out = (size_t)total;
        return 0;
    }
    if (isSub && ((xoffset % info->blockW) != 0 || (yoffset % info->blockH) != 0))
        return COUCH_GL_INVALID_OPERATION;
    if (width == 0 || height == 0 || depth == 0) return 0;
    uint64_t bx = ((uint64_t)width + (uint64_t)info->blockW - 1) / (uint64_t)info->blockW;
    uint64_t by = ((uint64_t)height + (uint64_t)info->blockH - 1) / (uint64_t)info->blockH;
    uint64_t blocks, sliceBytes, total;
    if (!checked_mul(bx, by, &blocks) || !checked_mul(blocks, (uint64_t)info->blockBytes, &sliceBytes) ||
        !checked_mul(sliceBytes, (uint64_t)depth, &total) || total > SIZE_MAX)
        return COUCH_GL_INVALID_VALUE;
    if (out) *out = (size_t)total;
    return 0;
}

size_t couch_gl_enabled_compressed_formats(uint32_t enabledExts, uint32_t *out, size_t cap) {
    size_t n = 0;
    for (size_t i = 0; i < COUNT_OF(kCompressedFormats); i++) {
        if (enabledExts & kCompressedFormats[i].ext) {
            if (out && n < cap) out[n] = kCompressedFormats[i].format;
            n++;
        }
    }
    return n;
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

// Refcounted scratch buffer shared with the per-context JS sequence converter (zero JSLock round-trips per element).
#define SEQ_SCRATCH 256
typedef struct SeqStorage {
    atomic_int refs;
    double buf[SEQ_SCRATCH];
} SeqStorage;
static void seq_storage_release(SeqStorage *st) {
    if (!st || atomic_fetch_sub(&st->refs, 1) != 1) return;
    free(st);
}
static void seq_storage_deallocate(void *bytes, void *context) {
    (void)bytes;
    seq_storage_release((SeqStorage *)context);
}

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
    // Unpack state as the game set it (pixelStorei); the shim applies it to every texture upload.
    CouchGLUnpackParams unpack;
    bool unpackFlipY, unpackPremultiply;
    uint32_t unpackColorspace;
    // PIXEL_UNPACK_BUFFER binding (GL name). CanvasNative's getParameter cannot report it, so bindBuffer (direct
    // and batched) and deleteBuffer keep it.
    uint32_t unpackBuffer;
    // WebGL-level framebuffer bindings (0 = the default framebuffer, which CanvasNative backs with an FBO of its
    // own, so GL's binding is not 0 then). Kept by bindFramebuffer (direct and batched) and deleteFramebuffer.
    int32_t defaultFramebuffer;
    uint32_t drawFramebuffer, readFramebuffer;
    uint32_t packBuffer;  // PIXEL_PACK_BUFFER, kept the same way
    uint32_t copyReadBuffer, copyWriteBuffer;
    uint8_t copyReadKind, copyWriteKind;  // preserved across wrapper GC for copyBufferSubData kind validation
    uint32_t maxUniformBufferBindings, maxTransformFeedbackSeparateAttribs;
    uint32_t maxDrawBuffers, maxColorAttachments, maxCombinedTextureUnits;
    // ARRAY_BUFFER binding (context state) and vertex arrays (VAO state, indexed by GL name; slot 0 is the
    // default VAO), kept by bindBuffer, vertexAttrib*Pointer, enable/disableVertexAttribArray, bindVertexArray and
    // the deletes, direct and batched. A VAO without a slot (allocation failed) fails every draw closed.
    uint32_t arrayBuffer;
    uint32_t attribLimit;  // min(MAX_VERTEX_ATTRIBS, COUCH_GL_MAX_ATTRIBS)
    uint32_t vertexArray;
    CouchGLVertexState *vertexStates;
    uint32_t vertexStateCount;
    // The string last passed to shaderSource, per shader (GL name), for getShaderSource: CanvasNative returns its
    // own rewrite of the source (with a trailing newline) and fails on a shader that never had one.
    struct { uint32_t shader; JSStringRef source; } *shaderSources;
    size_t shaderSourceCount, shaderSourceCap;
    // Per-program monotonic link serial bumped on every linkProgram(), so getUniform / uniform* reject stale
    // locations even when a newly created program reuses a deleted program's GL name. `deleted` marks a program
    // deleted while still bound as GL_CURRENT_PROGRAM so its generation stays valid until useProgram switches away.
    struct { uint32_t program; uint32_t linkGen; bool deleted; } *programLinkGens;
    size_t programLinkGenCount, programLinkGenCap;
    uint32_t nextLinkSerial;
    bool hasDeletedProgramLinkGen;
    // Last generic vertex attribute type written per index (0 = float, 1 = int, 2 = uint) for getVertexAttrib(CURRENT_VERTEX_ATTRIB).
    uint8_t currentAttribType[COUCH_GL_MAX_ATTRIBS];
    // Upload scratch: image pixels read from the canvas engine, and repacked / converted texels.
    uint8_t *srcScratch, *outScratch;
    size_t srcScratchCap, outScratchCap;
    // JS-side WebIDL sequence converter (one JSLock round-trip per call into seqStorage->buf)
    // and weak/bound WebGLFramebuffer object registry (both unprotected in couch_gl_overlay_shutdown).
    SeqStorage *seqStorage;
    JSGlobalContextRef seqCtx;
    JSObjectRef seqFn;
    JSObjectRef fbTrackFn;
    bool hadBatchedFbBind;
    // WebGL extensions probed from GLES at install time and enabled via getExtension.
    uint32_t supportedExtensions, enabledExtensions;
    bool astcHdr;
    bool contextLost, contextLostErrorPending, contextRestorable;
    uint32_t contextLostGen;
    // Active WebGL 2 queries (occlusion targets are mutually exclusive; TF target is independent).
    uint32_t activeOcclusionQuery, activeOcclusionTarget, activeTFQuery;
    double activeOcclusionHandleId, activeTFHandleId;
    // WebGL 2 §3.7.12: query availability stays false until control returns to the event loop and stays stable
    // within a task. `queryTaskEpoch` advances via a coalesced main-queue async task.
    atomic_uint queryTaskEpoch;
    atomic_bool queryEpochScheduled;
    struct { double handleId; uint32_t result; } *resolvedQueries;
    size_t resolvedQueryCount, resolvedQueryCap;
    // Active WebGL 2 transform feedback state (default TF 0 + named TF objects, including paused ones).
    uint32_t boundTransformFeedback;
    double boundTransformFeedbackHandleId;
    bool anyTFBufferEverBound;
    bool defaultTFActive, defaultTFPaused;
    uint32_t defaultTFBufs[64];
    uint8_t defaultTFBufCount;
    struct { uint32_t name; double handleId; bool paused; bool orphaned; uint32_t bufs[64]; uint8_t bufCount; } *activeTFs;
    size_t activeTFCount, activeTFCap;
    // Live GL objects whose JS wrappers were GC'd without gl.delete*, kept only so loseContext can delete them.
    struct { uint8_t kind; uint32_t name; } *unownedLive;
    size_t unownedLiveCount, unownedLiveCap;
} CouchGLContext;

static inline bool is_context_lost(const CouchGLContext *c) {
    return c->contextLost || canvas_native_webgl_get_is_context_lost(c->state);
}

static void stash_error(CouchGLContext *c, uint32_t e) {
    if (!e) return;
    for (int i = 0; i < c->stashedCount; i++) if (c->stashedErrors[i] == e) return;
    if (c->stashedCount < (int)(sizeof(c->stashedErrors) / sizeof(c->stashedErrors[0])))
        c->stashedErrors[c->stashedCount++] = e;
}

// An error the shim raises itself. GL errors already pending were raised first, so they are stashed ahead of it.
static void raise_error(CouchGLContext *c, uint32_t e) {
    // A lost context ignores commands and reports only CONTEXT_LOST_WEBGL (WebGL §5.15.2).
    if (is_context_lost(c)) return;
    for (int i = 0; i < 8; i++) {
        uint32_t pending = (uint32_t)canvas_native_webgl_get_error(c->state);
        if (!pending) break;
        stash_error(c, pending);
    }
    stash_error(c, e);
}

enum {
    COUCH_GL_ARRAY_BUFFER = 0x8892, COUCH_GL_ELEMENT_ARRAY_BUFFER = 0x8893, COUCH_GL_MAX_VERTEX_ATTRIBS = 0x8869,
    COUCH_GL_PIXEL_PACK_BUFFER = 0x88EB,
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

enum {
    COUCH_GL_BACK = 0x0405, COUCH_GL_READ_BUFFER = 0x0C02,
    COUCH_GL_COLOR = 0x1800, COUCH_GL_DEPTH = 0x1801, COUCH_GL_STENCIL = 0x1802, COUCH_GL_DEPTH_STENCIL_BUF = 0x84F9,
    COUCH_GL_DRAW_BUFFER0 = 0x8825, COUCH_GL_MAX_DRAW_BUFFERS = 0x8824, COUCH_GL_MAX_COLOR_ATTACHMENTS = 0x8CDF,
    COUCH_GL_FRAMEBUFFER_BINDING = 0x8CA6, COUCH_GL_READ_FRAMEBUFFER_BINDING = 0x8CAA,
    COUCH_GL_COLOR_ATTACHMENT0 = 0x8CE0, COUCH_GL_DEPTH_ATTACHMENT = 0x8D00, COUCH_GL_STENCIL_ATTACHMENT = 0x8D20,
    COUCH_GL_DEPTH_STENCIL_ATTACHMENT = 0x821A, COUCH_GL_FRAMEBUFFER = 0x8D40, COUCH_GL_READ_FRAMEBUFFER = 0x8CA8,
    COUCH_GL_DRAW_FRAMEBUFFER = 0x8CA9,
};

static JSValueRef obj_track_invoke(JSContextRef ctx, CouchGLContext *c, int op, uint32_t a, uint32_t b,
                                   JSValueRef argC, double d) {
    JSContextRef callCtx = ctx ? ctx : (c ? c->seqCtx : NULL);
    if (!c || !c->fbTrackFn || !c->seqCtx || !callCtx) return callCtx ? JSValueMakeNull(callCtx) : NULL;
    if (ctx && c->seqCtx != JSContextGetGlobalContext(ctx)) return JSValueMakeNull(ctx);
    JSValueRef args[5] = {
        JSValueMakeNumber(callCtx, op),
        JSValueMakeNumber(callCtx, a),
        JSValueMakeNumber(callCtx, b),
        argC ? argC : JSValueMakeNull(callCtx),
        JSValueMakeNumber(callCtx, d),
    };
    JSValueRef exc = NULL;
    JSValueRef res = JSObjectCallAsFunction(callCtx, c->fbTrackFn, NULL, 5, args, &exc);
    return (!exc && res) ? res : JSValueMakeNull(callCtx);
}

static void obj_track_call_d(CouchGLContext *c, int op, uint32_t a, uint32_t b, JSValueRef argC, double d) {
    if (!c || !c->fbTrackFn || !c->seqCtx) return;
    (void)obj_track_invoke(NULL, c, op, a, b, argC, d);
}

static void obj_track_call(CouchGLContext *c, int op, uint32_t a, uint32_t b, JSValueRef argC) {
    obj_track_call_d(c, op, a, b, argC, 0);
}

static JSValueRef obj_track_lookup(JSContextRef ctx, CouchGLContext *c, int kind, uint32_t name) {
    if (!name) return JSValueMakeNull(ctx);
    return obj_track_invoke(ctx, c, 1, (uint32_t)kind, name, NULL, 0);
}

static JSValueRef fb_track_lookup(JSContextRef ctx, CouchGLContext *c, uint32_t name) {
    return obj_track_lookup(ctx, c, COUCH_GL_HANDLE_FRAMEBUFFER, name);
}

static JSValueRef fb_track_retainer(JSContextRef ctx, CouchGLContext *c) {
    return obj_track_invoke(ctx, c, 5, 0, 0, NULL, 0);
}

static bool is_valid_framebuffer_target(const CouchGLContext *c, uint32_t target) {
    if (target == COUCH_GL_FRAMEBUFFER) return true;
    return c->version >= 2 && (target == COUCH_GL_DRAW_FRAMEBUFFER || target == COUCH_GL_READ_FRAMEBUFFER);
}

static bool is_valid_user_fbo_attachment(const CouchGLContext *c, uint32_t attachment) {
    if (attachment == COUCH_GL_DEPTH_ATTACHMENT || attachment == COUCH_GL_STENCIL_ATTACHMENT ||
        attachment == COUCH_GL_DEPTH_STENCIL_ATTACHMENT)
        return true;
    uint32_t maxColor = c->version >= 2 ? (c->maxColorAttachments ? c->maxColorAttachments : 1) : 1;
    return attachment >= COUCH_GL_COLOR_ATTACHMENT0 && attachment < COUCH_GL_COLOR_ATTACHMENT0 + maxColor;
}

static void track_bind_framebuffer(CouchGLContext *c, uint32_t target, uint32_t fb) {
    int mask = 0;
    if (target == COUCH_GL_FRAMEBUFFER) { c->drawFramebuffer = c->readFramebuffer = fb; mask = 3; }
    else if (c->version < 2) return;  // bindFramebuffer rejects the other targets on WebGL 1
    else if (target == COUCH_GL_DRAW_FRAMEBUFFER) { c->drawFramebuffer = fb; mask = 1; }
    else if (target == COUCH_GL_READ_FRAMEBUFFER) { c->readFramebuffer = fb; mask = 2; }
    if (mask) obj_track_call(c, 2, fb, (uint32_t)mask, NULL);
}
static void track_delete_framebuffer(CouchGLContext *c, uint32_t fb) {
    if (!fb) return;
    if (c->drawFramebuffer == fb) c->drawFramebuffer = 0;
    if (c->readFramebuffer == fb) c->readFramebuffer = 0;
    obj_track_call(c, 3, COUCH_GL_HANDLE_FRAMEBUFFER, fb, NULL);
}
// Binds `fb` to `target` (0 = WebGL default framebuffer). CanvasNative 3.0.23 ignores `target` on Apple
// when binding framebuffer 0 (always binding GL_FRAMEBUFFER to its default FBO), which would clobber the
// opposite draw/read binding on split WebGL 2 targets.
static void bind_framebuffer_native(CouchGLContext *c, uint32_t target, uint32_t fb) {
#if COUCH_GL_HAS_GLES
    if (fb == 0 && c->version >= 2 &&
        (target == COUCH_GL_DRAW_FRAMEBUFFER || target == COUCH_GL_READ_FRAMEBUFFER) &&
        canvas_native_webgl_make_current(c->state)) {
        glBindFramebuffer(target, (GLuint)c->defaultFramebuffer);
        return;
    }
#endif
    canvas_native_webgl_bind_frame_buffer(target, fb, c->state);
}

static void track_bind_buffer(CouchGLContext *c, uint32_t target, uint32_t buffer) {
    // CanvasNative 3.0.23 passes binds straight to GLES (no WebGL target check), so WebGL 1 must not track one.
    if (target == COUCH_GL_PIXEL_UNPACK_BUFFER) { if (c->version >= 2) c->unpackBuffer = buffer; }
    else if (target == COUCH_GL_PIXEL_PACK_BUFFER) { if (c->version >= 2) c->packBuffer = buffer; }
    else if (target == COUCH_GL_ARRAY_BUFFER) {
        c->arrayBuffer = buffer;
        obj_track_call(c, 7, buffer, 0, NULL);
    }
    else if (target == 0x8C8E /* TRANSFORM_FEEDBACK_BUFFER */) {
        if (c->version >= 2) obj_track_call(c, 24, buffer, 0, NULL);
    }
    else if (target == 0x8F36 /* COPY_READ_BUFFER */) {
        if (c->version >= 2) {
            uint32_t k = 0;
            if (buffer) {
                couch_gl_handle_get_meta_by_name(COUCH_GL_HANDLE_BUFFER, c->serial, (int64_t)buffer, &k, NULL);
                if (!k) k = 2;
            }
            c->copyReadBuffer = buffer;
            c->copyReadKind = (uint8_t)k;
        }
    }
    else if (target == 0x8F37 /* COPY_WRITE_BUFFER */) {
        if (c->version >= 2) {
            uint32_t k = 0;
            if (buffer) {
                couch_gl_handle_get_meta_by_name(COUCH_GL_HANDLE_BUFFER, c->serial, (int64_t)buffer, &k, NULL);
                if (!k) k = 2;
            }
            c->copyWriteBuffer = buffer;
            c->copyWriteKind = (uint8_t)k;
        }
    }
    else if (target == COUCH_GL_ELEMENT_ARRAY_BUFFER) {
        CouchGLVertexState *v = vertex_state(c);
        if (v) v->elementBuffer = buffer;
    }
}

// GL resets every binding of a deleted buffer in the current context, including the bound VAO's attributes;
// VAOs that are not bound keep their reference (ES 3.0 §2.9.1).
static void track_delete_buffer(JSContextRef ctx, CouchGLContext *c, uint32_t buffer, JSValueRef bufObj) {
    if (!buffer) return;
    if (buffer == c->unpackBuffer) c->unpackBuffer = 0;
    if (buffer == c->packBuffer) c->packBuffer = 0;
    if (buffer == c->copyReadBuffer) { c->copyReadBuffer = 0; c->copyReadKind = 0; }
    if (buffer == c->copyWriteBuffer) { c->copyWriteBuffer = 0; c->copyWriteKind = 0; }
    if (buffer == c->arrayBuffer) c->arrayBuffer = 0;
    obj_track_call(c, 3, COUCH_GL_HANDLE_BUFFER, buffer, bufObj);
    CouchGLVertexState *v = vertex_state(c);
    if (!v) return;
    if (v->elementBuffer == buffer) v->elementBuffer = 0;
    for (uint32_t bits = v->backed; bits; bits &= bits - 1) {
        uint32_t i = (uint32_t)__builtin_ctz(bits);
        if (v->buffer[i] == buffer) {
            bool glDetached = true;
#if COUCH_GL_HAS_GLES
            if (canvas_native_webgl_make_current(c->state)) {
                GLint curBuf = 0;
                glGetVertexAttribiv(i, GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING, &curBuf);
                glDetached = (curBuf == 0);
            }
#endif
            JSValueRef cleared = obj_track_invoke(ctx, c, 15, c->vertexArray, i, glDetached ? NULL : bufObj, 0);
            // Fail closed: clear whenever GL actually detached the slot, or unless op 15 explicitly reported a
            // distinct retained wrapper while GL kept the binding.
            bool preserve = !glDetached && bufObj && c->fbTrackFn && cleared &&
                            JSValueIsBoolean(ctx, cleared) && !JSValueToBoolean(ctx, cleared);
            if (!preserve) {
                v->buffer[i] = 0;
                v->backed &= ~(1u << i);
            }
        }
    }
}

static void track_bind_vertex_array(CouchGLContext *c, uint32_t vao) {
    c->vertexArray = vao;
    obj_track_call(c, 16, vao, 0, NULL);
}

static bool tf_matches_any(const CouchGLContext *c, const uint32_t *boundSlots, size_t boundCount, uint32_t buf) {
    if (!buf) return false;
    for (size_t j = 0; j < boundCount; j++) if (boundSlots[j] == buf) return true;
    if (c->defaultTFActive) {
        for (uint8_t j = 0; j < c->defaultTFBufCount; j++) if (c->defaultTFBufs[j] == buf) return true;
    }
    for (size_t t = 0; t < c->activeTFCount; t++) {
        for (uint8_t j = 0; j < c->activeTFs[t].bufCount; j++) if (c->activeTFs[t].bufs[j] == buf) return true;
    }
    return false;
}

static uint32_t buffer_binding_pname(uint32_t target) {
    switch (target) {
        case 0x8892: return 0x8894;  // ARRAY_BUFFER
        case 0x8893: return 0x8895;  // ELEMENT_ARRAY_BUFFER
        case 0x8F36: case 0x8F37: return target;  // COPY_READ / COPY_WRITE (binding pname == target)
        case 0x88EB: return 0x88ED;  // PIXEL_PACK_BUFFER
        case 0x88EC: return 0x88EF;  // PIXEL_UNPACK_BUFFER
        case 0x8A11: return 0x8A28;  // UNIFORM_BUFFER
        case 0x8C8E: return 0x8C8F;  // TRANSFORM_FEEDBACK_BUFFER
        default: return 0;
    }
}

// WebGL 1 §5.14.5 / WebGL 2 §5.14: a buffer's binding kind is permanently either ELEMENT_ARRAY_BUFFER (1)
// or other-data (2). COPY_READ_BUFFER / COPY_WRITE_BUFFER accept and preserve any existing kind, and assign
// other-data (2) on a fresh unclassified buffer.
static bool is_copy_buffer_target(const CouchGLContext *c, uint32_t target) {
    return c->version >= 2 && (target == 0x8F36 || target == 0x8F37);
}

static uint32_t buffer_target_kind_for(const CouchGLContext *c, uint32_t target) {
    if (target == COUCH_GL_ELEMENT_ARRAY_BUFFER) return 1;
    if (target == COUCH_GL_ARRAY_BUFFER ||
        (c->version >= 2 && (target == 0x88EB || target == 0x88EC ||
                             target == 0x8A11 || target == 0x8C8E))) {
        return 2;
    }
    return 0;
}

static bool buffer_target_kind_compatible(CouchGLContext *c, double handleId, uint32_t target) {
    if (handleId == 0 || is_copy_buffer_target(c, target)) return true;
    uint32_t wantKind = buffer_target_kind_for(c, target);
    if (!wantKind) return true;
    int64_t dummy = 0;
    uint32_t curKind = 0, meta1 = 0;
    if (!couch_gl_handle_get_meta(handleId, COUCH_GL_HANDLE_BUFFER, c->serial, &dummy, &curKind, &meta1)) return true;
    if (curKind != 0 && curKind != wantKind) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    return true;
}

static void latch_buffer_target_kind(const CouchGLContext *c, double handleId, uint32_t target) {
    if (handleId == 0) return;
    uint32_t wantKind = is_copy_buffer_target(c, target) ? 2 : buffer_target_kind_for(c, target);
    if (!wantKind) return;
    int64_t dummy = 0;
    uint32_t curKind = 0, meta1 = 0;
    if (couch_gl_handle_get_meta(handleId, COUCH_GL_HANDLE_BUFFER, c->serial, &dummy, &curKind, &meta1) && curKind == 0) {
        couch_gl_handle_set_meta(handleId, wantKind, 0);
    }
}

static bool check_buffer_target_kind(CouchGLContext *c, double handleId, uint32_t target) {
    if (!buffer_target_kind_compatible(c, handleId, target)) return false;
    latch_buffer_target_kind(c, handleId, target);
    return true;
}

static bool tf_buffer_is_bound_indexed(CouchGLContext *c, uint32_t buf) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || !c->anyTFBufferEverBound || !buf) return false;
    if (tf_matches_any(c, NULL, 0, buf)) return true;
    if (!canvas_native_webgl_make_current(c->state)) return false;
    GLint maxTf = 0;
    glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxTf);
    if (maxTf > 64) maxTf = 64;
    for (GLint i = 0; i < maxTf; i++) {
        GLint b = 0;
        glGetIntegeri_v(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, (GLuint)i, &b);
        if ((uint32_t)b == buf) return true;
    }
#else
    (void)c; (void)buf;
#endif
    return false;
}

static bool tf_buffer_is_double_bound(CouchGLContext *c, uint32_t buf) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || !c->anyTFBufferEverBound || !buf) return false;
    if (!tf_buffer_is_bound_indexed(c, buf)) return false;
    if (!canvas_native_webgl_make_current(c->state)) return false;
    static const GLenum kNonTFBindings[] = {
        GL_ARRAY_BUFFER_BINDING, GL_ELEMENT_ARRAY_BUFFER_BINDING,
        GL_COPY_READ_BUFFER_BINDING, GL_COPY_WRITE_BUFFER_BINDING,
        GL_PIXEL_PACK_BUFFER_BINDING, GL_PIXEL_UNPACK_BUFFER_BINDING,
        GL_UNIFORM_BUFFER_BINDING,
    };
    for (size_t i = 0; i < COUNT_OF(kNonTFBindings); i++) {
        GLint b = 0;
        glGetIntegerv(kNonTFBindings[i], &b);
        if ((uint32_t)b == buf) return true;
    }
    uint32_t maxUbo = c->maxUniformBufferBindings;
    if (maxUbo > 256) maxUbo = 256;
    for (uint32_t u = 0; u < maxUbo; u++) {
        GLint ub = 0;
        glGetIntegeri_v(GL_UNIFORM_BUFFER_BINDING, u, &ub);
        if ((uint32_t)ub == buf) return true;
    }
    for (uint32_t i = 0; i < c->attribLimit; i++) {
        GLint en = 0;
        glGetVertexAttribiv(i, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &en);
        if (!en) continue;
        GLint vb = 0;
        glGetVertexAttribiv(i, GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING, &vb);
        if ((uint32_t)vb == buf) return true;
    }
#else
    (void)c; (void)buf;
#endif
    return false;
}

static bool tf_target_write_conflicts(CouchGLContext *c, uint32_t target) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || !c->anyTFBufferEverBound) return false;
    uint32_t binding = buffer_binding_pname(target);
    if (!binding) return false;
    if (!canvas_native_webgl_make_current(c->state)) return false;
    GLint bound = 0;
    glGetIntegerv(binding, &bound);
    if (target == 0x8C8E /* TRANSFORM_FEEDBACK_BUFFER */) {
        return c->defaultTFActive || c->activeTFCount > 0 || (bound > 0 && tf_buffer_is_double_bound(c, (uint32_t)bound));
    }
    return bound > 0 && tf_buffer_is_bound_indexed(c, (uint32_t)bound);
#else
    (void)c; (void)target;
    return false;
#endif
}

static bool tf_draw_has_conflict(CouchGLContext *c, bool indexed) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || !c->anyTFBufferEverBound) return false;
    if (!canvas_native_webgl_make_current(c->state)) return false;
    GLint maxTf = 0;
    glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxTf);
    if (maxTf > 64) maxTf = 64;
    uint32_t boundSlots[64];
    size_t boundCount = 0;
    for (GLint i = 0; i < maxTf; i++) {
        GLint b = 0;
        glGetIntegeri_v(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, (GLuint)i, &b);
        if (b > 0) boundSlots[boundCount++] = (uint32_t)b;
    }
    bool anyActive = (c->defaultTFActive && c->defaultTFBufCount > 0) || c->activeTFCount > 0;
    if (boundCount == 0 && !anyActive) return false;
    for (uint32_t i = 0; i < c->attribLimit; i++) {
        GLint en = 0;
        glGetVertexAttribiv(i, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &en);
        if (!en) continue;
        GLint vb = 0;
        glGetVertexAttribiv(i, GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING, &vb);
        if (vb > 0 && tf_matches_any(c, boundSlots, boundCount, (uint32_t)vb)) return true;
    }
    if (indexed) {
        GLint eab = 0;
        glGetIntegerv(GL_ELEMENT_ARRAY_BUFFER_BINDING, &eab);
        if (eab > 0 && tf_matches_any(c, boundSlots, boundCount, (uint32_t)eab)) return true;
    }
    uint32_t maxUbo = c->maxUniformBufferBindings;
    if (maxUbo > 256) maxUbo = 256;
    for (uint32_t u = 0; u < maxUbo; u++) {
        GLint ub = 0;
        glGetIntegeri_v(GL_UNIFORM_BUFFER_BINDING, u, &ub);
        if (ub > 0 && tf_matches_any(c, boundSlots, boundCount, (uint32_t)ub)) return true;
    }
#else
    (void)c; (void)indexed;
#endif
    return false;
}

// True when a draw may reach GL: every enabled attribute has a buffer, indexed draws have an element buffer,
// and no buffer bound to an indexed TRANSFORM_FEEDBACK_BUFFER slot is simultaneously read as an input.
static inline bool draw_ready(CouchGLContext *c, bool indexed) {
    const CouchGLVertexState *v = vertex_state(c);
    if (v && !(v->enabled & ~v->backed) && (!indexed || v->elementBuffer) && !tf_draw_has_conflict(c, indexed))
        return true;
    raise_error(c, COUCH_GL_INVALID_OPERATION);
    return false;
}

static void overlay_release_surfaces(CouchGLContext *c);

static void release_seq_helper(CouchGLContext *c) {
    if (!c) return;
    if (c->seqCtx) {
        if (c->seqFn) JSValueUnprotect(c->seqCtx, c->seqFn);
        if (c->fbTrackFn) JSValueUnprotect(c->seqCtx, c->fbTrackFn);
    }
    c->seqFn = NULL;
    c->fbTrackFn = NULL;
    c->seqCtx = NULL;
}

static void context_release(CouchGLContext *c) {
    if (atomic_fetch_sub(&c->refs, 1) != 1) return;
    overlay_release_surfaces(c);
    couch_gl_queue_destroy(&c->queue);
    seq_storage_release(c->seqStorage);
    c->seqStorage = NULL;
    free(c->vertexStates);
    for (size_t i = 0; i < c->shaderSourceCount; i++) JSStringRelease(c->shaderSources[i].source);
    free(c->shaderSources);
    free(c->programLinkGens);
    free(c->srcScratch);
    free(c->outScratch);
    free(c->resolvedQueries);
    free(c->activeTFs);
    free(c->unownedLive);
    free(c);
}

static atomic_uint gNextSerial = 1;
// gGLContextClass is the empty parent of both context classes, so finding a context is one class check per
// prototype level, while neither context class inherits the other's prototype.
static JSClassRef gGLContextClass, gGL1Class, gGL2Class;
static JSClassRef gShaderClass, gProgramClass, gBufferClass, gTextureClass, gFramebufferClass,
    gRenderbufferClass, gVertexArrayClass, gUniformLocationClass, gSamplerClass, gQueryClass, gTransformFeedbackClass,
    gActiveInfoClass, gPrecisionFormatClass, gSyncClass, gLoseContextExtClass, gContextTaskClass;

// Rust's slice::from_raw_parts rejects NULL even for empty slices.
_Alignas(16) static const uint8_t kEmptyBytes[16] = {0};
_Alignas(16) static uint8_t kEmptyPixels[16];  // a zero-size read's destination, aligned for any pixel type
#define NONNULL(p) ((p) ? (const void *)(p) : (const void *)kEmptyBytes)

// `self` must be a native context or an object whose prototype chain reaches one (the batch wrapper is
// `Object.create(gl)`). Anything else resolves to no context and the call is a no-op, so a native call
// can never land on a different context than the one its hot ops queue on.
static inline JSObjectRef ctx_object(JSContextRef ctx, JSObjectRef self) {
    JSObjectRef o = self;
    for (int depth = 0; o && depth < 16; depth++) {
        if (JSValueIsObjectOfClass(ctx, o, gGLContextClass)) return o;
        JSValueRef proto = JSObjectGetPrototype(ctx, o);
        o = JSValueIsObject(ctx, proto) ? (JSObjectRef)proto : NULL;
    }
    return NULL;
}
static inline CouchGLContext *ctx_context(JSContextRef ctx, JSObjectRef self) {
    JSObjectRef o = ctx_object(ctx, self);
    return o ? JSObjectGetPrivate(o) : NULL;
}
static inline struct WebGLState *ctx_state(JSContextRef ctx, JSObjectRef self) {
    CouchGLContext *c = ctx_context(ctx, self);
    return c ? c->state : NULL;
}

// Every native entry point replays the JS queue first (so a call reached any way, including through the
// raw prototype, runs after everything queued before it) and marks itself as running, so hot ops reached
// re-entrantly during its argument conversion call through instead of queueing behind it.
static void exec_batch_op(const CouchGLBatchOp *r, void *user);
static inline void drain_batch(CouchGLContext *c) {
    if (!couch_gl_queue_pending(&c->queue)) return;
    couch_gl_queue_drain(&c->queue, exec_batch_op, c);
    if (c->hadBatchedFbBind) {
        c->hadBatchedFbBind = false;
        obj_track_call(c, 4, 0, 0, NULL);
    }
}
// The scope also holds a context reference, so a finalizer that runs while argument conversion executes
// JS (and drops the last JS reference to the context) cannot free it under the call.
static bool is_tf_active(const CouchGLContext *c, uint32_t name) {
    if (!c) return false;
    if (name == 0) return c->defaultTFActive;
    for (size_t i = 0; i < c->activeTFCount; i++) {
        if (c->activeTFs[i].name == name) return true;
    }
    return false;
}

static bool bound_tf_is_active(const CouchGLContext *c) {
    return c && is_tf_active(c, c->boundTransformFeedback);
}

static void capture_bound_tf_buffers(uint32_t outBufs[64], uint8_t *outCount) {
    *outCount = 0;
#if COUCH_GL_HAS_GLES
    GLint maxTf = 0;
    glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxTf);
    if (maxTf > 64) maxTf = 64;
    for (GLint i = 0; i < maxTf; i++) {
        GLint b = 0;
        glGetIntegeri_v(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, (GLuint)i, &b);
        if (b > 0) outBufs[(*outCount)++] = (uint32_t)b;
    }
#else
    (void)outBufs;
#endif
}

static void set_tf_state(CouchGLContext *c, uint32_t name, bool active, bool paused) {
    if (!c) return;
    if (name == 0) {
        bool wasActive = c->defaultTFActive;
        c->defaultTFActive = active;
        c->defaultTFPaused = active && paused;
        if (active && !wasActive) capture_bound_tf_buffers(c->defaultTFBufs, &c->defaultTFBufCount);
        else if (!active) c->defaultTFBufCount = 0;
        return;
    }
    for (size_t i = 0; i < c->activeTFCount; i++) {
        if (c->activeTFs[i].name != name) continue;
        if (!active) {
            c->activeTFs[i] = c->activeTFs[--c->activeTFCount];
        } else {
            c->activeTFs[i].paused = paused;
        }
        return;
    }
    if (!active) return;
    if (c->activeTFCount == c->activeTFCap) {
        size_t cap = c->activeTFCap ? c->activeTFCap * 2 : 4;
        void *grown = realloc(c->activeTFs, cap * sizeof(*c->activeTFs));
        if (!grown) return;
        c->activeTFs = grown;
        c->activeTFCap = cap;
    }
    size_t idx = c->activeTFCount++;
    c->activeTFs[idx].name = name;
    c->activeTFs[idx].handleId = (name == c->boundTransformFeedback) ? c->boundTransformFeedbackHandleId : 0;
    c->activeTFs[idx].paused = paused;
    c->activeTFs[idx].orphaned = false;
    capture_bound_tf_buffers(c->activeTFs[idx].bufs, &c->activeTFs[idx].bufCount);
}

static void sync_bound_tf_state(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || !canvas_native_webgl_make_current(c->state)) return;
    GLint active = 0, paused = 0;
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_PAUSED, &paused);
    set_tf_state(c, c->boundTransformFeedback, active != 0, paused != 0);
#else
    (void)c;
#endif
}

static void reap_orphaned_tfs(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2 || c->activeTFCount == 0 || is_context_lost(c)) return;
    bool any = false;
    for (size_t i = 0; i < c->activeTFCount; i++) {
        // Detect collected unbound paused TFs even before JSC's lazy sweeper invokes wrapper_finalize.
        if (!c->activeTFs[i].orphaned && c->activeTFs[i].name != c->boundTransformFeedback &&
            c->seqCtx && c->fbTrackFn) {
            JSValueRef cur = obj_track_lookup(c->seqCtx, c, COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, c->activeTFs[i].name);
            if (!cur || JSValueIsNull(c->seqCtx, cur)) c->activeTFs[i].orphaned = true;
        }
        if (c->activeTFs[i].orphaned) any = true;
    }
    if (!any || !canvas_native_webgl_make_current(c->state)) return;
    GLint curActive = 0, curPaused = 0;
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &curActive);
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_PAUSED, &curPaused);
    if (curActive && !curPaused) return;
    for (size_t i = 0; i < c->activeTFCount; ) {
        if (!c->activeTFs[i].orphaned) { i++; continue; }
        GLuint id = c->activeTFs[i].name;
        double hid = c->activeTFs[i].handleId;
        if (id && glIsTransformFeedback(id)) {
            glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, id);
            GLint a = 0;
            glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &a);
            if (a) glEndTransformFeedback();
            glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, c->boundTransformFeedback);
            glDeleteTransformFeedbacks(1, &id);
        }
        if (hid) couch_gl_handle_invalidate(hid);
        c->activeTFs[i] = c->activeTFs[--c->activeTFCount];
    }
#else
    (void)c;
#endif
}

static bool record_unowned_live(int kind, int64_t name, void *user) {
    CouchGLContext *c = user;
    if (!c || name <= 0 || kind == COUCH_GL_HANDLE_UNIFORM_LOCATION) return true;
#if COUCH_GL_HAS_GLES
    // Bound samplers (SU), active queries (AQ), and bound transform feedbacks (tfO) stay strongly retained
    // while bound/active. Inactive unbound samplers, queries, and transform feedbacks can be deleted
    // immediately on the live context (WebGL 2 §3.7.12 / §3.7.14 / §3.7.15). An unbound paused transform
    // feedback whose wrapper is collected is marked orphaned and ended+deleted as soon as rebinding is legal.
    if (kind == COUCH_GL_HANDLE_TRANSFORM_FEEDBACK) {
        for (size_t i = 0; i < c->activeTFCount; i++) {
            if (c->activeTFs[i].name == (uint32_t)name) {
                c->activeTFs[i].orphaned = true;
                return true;
            }
        }
    }
    if ((kind == COUCH_GL_HANDLE_SAMPLER || kind == COUCH_GL_HANDLE_QUERY ||
         kind == COUCH_GL_HANDLE_TRANSFORM_FEEDBACK) &&
        c->version >= 2 && !is_context_lost(c) && canvas_native_webgl_make_current(c->state)) {
        GLuint id = (GLuint)name;
        if (kind == COUCH_GL_HANDLE_SAMPLER) glDeleteSamplers(1, &id);
        else if (kind == COUCH_GL_HANDLE_QUERY) glDeleteQueries(1, &id);
        else glDeleteTransformFeedbacks(1, &id);
        return true;
    }
#endif
    if (c->unownedLiveCount == c->unownedLiveCap) {
        size_t nextCap = c->unownedLiveCap ? c->unownedLiveCap * 2 : 16;
        void *grown = realloc(c->unownedLive, nextCap * sizeof(*c->unownedLive));
        if (!grown) return false;
        c->unownedLive = grown;
        c->unownedLiveCap = nextCap;
    }
    c->unownedLive[c->unownedLiveCount].kind = (uint8_t)kind;
    c->unownedLive[c->unownedLiveCount++].name = (uint32_t)name;
    return true;
}

typedef struct { CouchGLContext *context; int32_t *depth; } NativeScope;
static inline NativeScope native_enter(CouchGLContext *c) {
    atomic_fetch_add(&c->refs, 1);
    NativeScope scope = { c, NULL };
    drain_batch(c);
    // This context's queue is empty, so none of its records can still name a collected handle.
    couch_gl_handle_reap_with(c->serial, record_unowned_live, c);
    reap_orphaned_tfs(c);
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
#define STATE_RAW() \
    CouchGLContext *C_ = ctx_context(ctx, self); \
    struct WebGLState *S = C_ ? C_->state : NULL; \
    if (!S) return JSValueMakeUndefined(ctx); \
    NativeScope scope_ __attribute__((cleanup(native_exit), unused)) = native_enter(C_); \
    gStats.calls++
#define STATE() \
    STATE_RAW(); \
    if (is_context_lost(C_)) return JSValueMakeUndefined(ctx)
#define STATE_NULL() \
    STATE_RAW(); \
    if (is_context_lost(C_)) return JSValueMakeNull(ctx)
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
    if (cls == gSamplerClass) return COUCH_GL_HANDLE_SAMPLER;
    if (cls == gQueryClass) return COUCH_GL_HANDLE_QUERY;
    if (cls == gTransformFeedbackClass) return COUCH_GL_HANDLE_TRANSFORM_FEEDBACK;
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
static JSValueRef wrap_object_tracked(JSContextRef ctx, CouchGLContext *c, JSClassRef cls, uint32_t name) {
    if (name == 0) return JSValueMakeNull(ctx);
    JSValueRef obj = wrap_owned(ctx, cls, name, c->serial);
    if (obj && JSValueIsObject(ctx, obj)) {
        int kind = handle_kind(cls);
        if ((kind >= COUCH_GL_HANDLE_SHADER && kind <= COUCH_GL_HANDLE_VERTEX_ARRAY) ||
            kind == COUCH_GL_HANDLE_SAMPLER || kind == COUCH_GL_HANDLE_QUERY ||
            kind == COUCH_GL_HANDLE_TRANSFORM_FEEDBACK) {
            double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)obj);
            obj_track_call_d(c, 0, (uint32_t)kind, name, obj, id);
        }
    }
    return obj;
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
#define wrap_object(ctx, cls, name) wrap_object_tracked((ctx), C_, (cls), (name))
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

static bool idl_number(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, double *out, JSValueRef *exc);
static uint64_t idl_u64(double d);
static uint32_t idl_u32(double d);
static int32_t idl_i32(double d);
static bool require_args(JSContextRef ctx, size_t argc, size_t n, const char *fn, JSValueRef *exc);
static void throw_type_error(JSContextRef ctx, const char *msg, JSValueRef *exc);

// WebGL2's optional (unsigned long long srcOffset, GLuint srcLength) element range. Convert it before borrowing a view:
// a valueOf on either can detach or shrink the view's buffer.
typedef struct { bool given; uint64_t offset; uint32_t length; } SrcRange;
static bool src_range_arg(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t offIdx, SrcRange *r, JSValueRef *exc) {
    r->given = offIdx < argc; r->offset = 0; r->length = 0;
    if (!r->given) return true;
    double off, len;
    if (!idl_number(ctx, argc, argv, offIdx, &off, exc) || !idl_number(ctx, argc, argv, offIdx + 1, &len, exc)) return false;
    r->offset = idl_u64(off);
    r->length = idl_u32(len);
    return true;
}
// The [start, start + *count) elements a range selects from `total`; false when it runs past the end.
static bool src_range_select(const SrcRange *r, size_t total, size_t *start, size_t *count) {
    *start = 0; *count = total;
    if (!r->given) return true;
    if (r->offset > total) return false;
    size_t avail = total - (size_t)r->offset;
    size_t take = r->length == 0 ? avail : (size_t)r->length;
    if (take > avail) return false;
    *start = (size_t)r->offset; *count = take;
    return true;
}
// Narrows a borrowed view to the range. False when out of range.
static bool apply_src_range(const SrcRange *r, CouchGLBytes *b) {
    size_t es = element_size(b->type), start, count;
    if (!src_range_select(r, b->byteLength / es, &start, &count)) return false;
    b->bytes = b->bytes ? (const uint8_t *)b->bytes + start * es : NULL;
    b->byteLength = count * es;
    return true;
}
// Converts the range at argv[offIdx], then borrows argv[i].
static bool borrow_with_range(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, CouchGLBytes *b, JSValueRef *exc) {
    SrcRange r;
    if (!src_range_arg(ctx, argc, argv, offIdx, &r, exc)) return false;
    return i < argc && couch_gl_borrow_bytes(ctx, argv[i], b, exc) && apply_src_range(&r, b);
}

// Float / int vector arguments: borrow a Float32Array / Int32Array directly, convert anything array-like.
#define VEC_STACK 64
typedef struct { const float *p; size_t n; float *heap; float stack[VEC_STACK]; } FloatArg;
typedef struct { const int32_t *p; size_t n; int32_t *heap; int32_t stack[VEC_STACK]; } IntArg;


// A WebIDL sequence argument converted to numbers, element by element: Symbol.iterator is read once and `next` is
// stepped, converting each value as it is yielded (so Arrays, typed arrays and other iterables behave as in browsers,
// length changes and patched iterators included). A non-iterable (an ArrayBuffer included) is a TypeError. False when
// it threw, or with no exception when it is too long to hold (callers report INVALID_VALUE). The typed arrays a
// binding reads directly never get here.
#define SEQ_MAX ((size_t)1 << 24)
typedef struct { double *p; size_t n, cap; double stack[VEC_STACK]; } NumberSeq;
static void seq_free(NumberSeq *q) { if (q->p != q->stack) free(q->p); q->p = q->stack; q->n = 0; q->cap = VEC_STACK; }
static bool seq_push(NumberSeq *q, double d) {
    if (q->n == q->cap) {
        if (q->cap >= SEQ_MAX) return false;
        size_t cap = q->cap * 2;
        bool wasStack = q->p == q->stack;
        double *grown = wasStack ? malloc(cap * sizeof(double)) : realloc(q->p, cap * sizeof(double));
        if (!grown) return false;
        if (wasStack) memcpy(grown, q->stack, q->n * sizeof(double));
        q->p = grown; q->cap = cap;
    }
    q->p[q->n++] = d;
    return true;
}
static bool sequence_type_error(JSContextRef ctx, JSValueRef *exc) {
    throw_type_error(ctx, "The provided value cannot be converted to a sequence.", exc);
    return false;
}
static bool seq_copy_doubles(NumberSeq *q, const double *src, size_t n) {
    if (n > SEQ_MAX) return false;
    double *dst = n <= VEC_STACK ? q->stack : malloc(n * sizeof(double));
    if (!dst) return false;
    if (n) memcpy(dst, src, n * sizeof(double));
    q->p = dst; q->n = n; q->cap = n <= VEC_STACK ? VEC_STACK : n;
    return true;
}
static bool sequence_numbers(JSContextRef ctx, CouchGLContext *c, JSValueRef v, NumberSeq *q, JSValueRef *exc) {
    q->p = q->stack; q->n = 0; q->cap = VEC_STACK;
    if (!JSValueIsObject(ctx, v)) return sequence_type_error(ctx, exc);
    // Fast path: run WebIDL sequence conversion inside JSC (one JSLock round-trip per call into seqStorage->buf).
    if (c && c->seqFn && c->seqStorage && c->seqCtx == JSContextGetGlobalContext(ctx)) {
        JSObjectRef fn = c->seqFn;
        JSValueRef res = JSObjectCallAsFunction(ctx, fn, NULL, 1, &v, exc);
        if ((exc && *exc) || !res) return false;
        if (JSValueIsNumber(ctx, res)) {
            double dn = JSValueToNumber(ctx, res, exc);
            if ((exc && *exc) || !(dn >= 0.0) || dn > (double)SEQ_SCRATCH) return false;
            return seq_copy_doubles(q, c->seqStorage->buf, (size_t)dn);
        }
        if (JSValueIsNull(ctx, res)) return false;  // exceeded SEQ_MAX
        CouchGLBytes b;
        if (!couch_gl_borrow_bytes(ctx, res, &b, exc) || b.type != kJSTypedArrayTypeFloat64Array) return false;
        size_t n = b.byteLength / sizeof(double);
        return seq_copy_doubles(q, (const double *)(b.bytes ? b.bytes : kEmptyBytes), n);
    }
    JSObjectRef obj = (JSObjectRef)v;
    JSValueRef symbol = get_prop(ctx, JSContextGetGlobalObject(ctx), "Symbol", exc);
    if (exc && *exc) return false;
    JSValueRef key = JSValueIsObject(ctx, symbol) ? get_prop(ctx, (JSObjectRef)symbol, "iterator", exc) : NULL;
    if ((exc && *exc) || !key) return false;
    JSValueRef method = JSObjectGetPropertyForKey(ctx, obj, key, exc);
    if (exc && *exc) return false;
    if (!method || !JSValueIsObject(ctx, method) || !JSObjectIsFunction(ctx, (JSObjectRef)method)) return sequence_type_error(ctx, exc);
    JSValueRef iterator = JSObjectCallAsFunction(ctx, (JSObjectRef)method, obj, 0, NULL, exc);
    if (exc && *exc) return false;
    if (!iterator || !JSValueIsObject(ctx, iterator)) return sequence_type_error(ctx, exc);
    JSValueRef next = get_prop(ctx, (JSObjectRef)iterator, "next", exc);
    if (exc && *exc) return false;
    if (!next || !JSValueIsObject(ctx, next) || !JSObjectIsFunction(ctx, (JSObjectRef)next)) return sequence_type_error(ctx, exc);
    for (;;) {
        JSValueRef result = JSObjectCallAsFunction(ctx, (JSObjectRef)next, (JSObjectRef)iterator, 0, NULL, exc);
        if (exc && *exc) return false;
        if (!result || !JSValueIsObject(ctx, result)) return sequence_type_error(ctx, exc);
        JSValueRef done = get_prop(ctx, (JSObjectRef)result, "done", exc);
        if (exc && *exc) return false;
        if (done && JSValueToBoolean(ctx, done)) return true;
        JSValueRef value = get_prop(ctx, (JSObjectRef)result, "value", exc);
        if (exc && *exc) return false;
        double d = JSValueToNumber(ctx, value ? value : JSValueMakeUndefined(ctx), exc);
        if (exc && *exc) return false;
        if (!seq_push(q, d)) return false;
    }
}

// False with no exception: out of range (or out of memory), which callers report as INVALID_VALUE.
static bool float_arg(JSContextRef ctx, CouchGLContext *c, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, FloatArg *fa, JSValueRef *exc) {
    fa->p = NULL; fa->n = 0; fa->heap = NULL;
    if (i >= argc) return false;
    if (JSValueIsObject(ctx, argv[i]) && JSValueGetTypedArrayType(ctx, argv[i], exc) == kJSTypedArrayTypeFloat32Array) {
        CouchGLBytes b;
        if (!borrow_with_range(ctx, argc, argv, i, offIdx, &b, exc)) return false;
        fa->p = b.bytes; fa->n = b.byteLength / sizeof(float);
        return true;
    }
    if (exc && *exc) return false;
    NumberSeq q;
    bool ok = sequence_numbers(ctx, c, argv[i], &q, exc);
    size_t n = q.n;
    float *dst = !ok ? NULL : n <= VEC_STACK ? fa->stack : (fa->heap = malloc(n * sizeof(float)));
    if (dst) for (size_t k = 0; k < n; k++) dst[k] = (float)q.p[k];
    seq_free(&q);
    if (!dst) return false;
    SrcRange r;
    size_t start, count;
    if (!src_range_arg(ctx, argc, argv, offIdx, &r, exc) || !src_range_select(&r, n, &start, &count)) return false;
    fa->p = dst + start; fa->n = count;
    return true;
}

// Int32List / Uint32List: `view` is the typed array borrowed as is (Int32Array or Uint32Array); other values convert
// as a sequence of 32-bit integers, wrapped modulo 2^32 (WebIDL long and unsigned long share the bit pattern).
static bool int32_arg(JSContextRef ctx, CouchGLContext *c, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, JSTypedArrayType view,
                      IntArg *ia, JSValueRef *exc) {
    ia->p = NULL; ia->n = 0; ia->heap = NULL;
    if (i >= argc) return false;
    if (JSValueIsObject(ctx, argv[i]) && JSValueGetTypedArrayType(ctx, argv[i], exc) == view) {
        CouchGLBytes b;
        if (!borrow_with_range(ctx, argc, argv, i, offIdx, &b, exc)) return false;
        ia->p = b.bytes; ia->n = b.byteLength / sizeof(int32_t);
        return true;
    }
    if (exc && *exc) return false;
    NumberSeq q;
    bool ok = sequence_numbers(ctx, c, argv[i], &q, exc);
    size_t n = q.n;
    int32_t *dst = !ok ? NULL : n <= VEC_STACK ? ia->stack : (ia->heap = malloc(n * sizeof(int32_t)));
    if (dst) for (size_t k = 0; k < n; k++) dst[k] = idl_i32(q.p[k]);
    seq_free(&q);
    if (!dst) return false;
    SrcRange r;
    size_t start, count;
    if (!src_range_arg(ctx, argc, argv, offIdx, &r, exc) || !src_range_select(&r, n, &start, &count)) return false;
    ia->p = dst + start; ia->n = count;
    return true;
}
static bool int_arg(JSContextRef ctx, CouchGLContext *c, size_t argc, const JSValueRef argv[], size_t i, size_t offIdx, IntArg *ia, JSValueRef *exc) {
    return int32_arg(ctx, c, argc, argv, i, offIdx, kJSTypedArrayTypeInt32Array, ia, exc);
}

// MARK: - Result conversion

static JSValueRef typed_array_copy(JSContextRef ctx, JSTypedArrayType type, const void *src, size_t count, size_t es, JSValueRef *exc) {
    JSObjectRef arr = JSObjectMakeTypedArray(ctx, type, count, exc);
    if (!arr) return JSValueMakeNull(ctx);
    size_t byteOffset = JSObjectGetTypedArrayByteOffset(ctx, arr, exc);
    if (exc && *exc) return JSValueMakeNull(ctx);
    void *dst = JSObjectGetTypedArrayBytesPtr(ctx, arr, exc);
    if (dst && src && count) memcpy((uint8_t *)dst + byteOffset, src, count * es);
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

// An integer getParameter value from the context's own getter, or `fallback`.
static int32_t int_parameter(CouchGLContext *C_, uint32_t pname, int32_t fallback) {
    struct WebGLResult *r = C_->version >= 2 ? canvas_native_webgl2_get_parameter(pname, C_->state)
                                             : canvas_native_webgl_get_parameter(pname, C_->state);
    if (!r) return fallback;
    int32_t v = canvas_native_webgl_result_get_type(r) == WebGLResultTypeI32 ? canvas_native_webgl_result_get_i32(r) : fallback;
    canvas_native_webgl_WebGLResult_destroy(r);
    return v;
}

// MARK: - Programs & shaders

static void forget_shader_source(CouchGLContext *c, uint32_t shader);
GLFN(createShader) {
    STATE_NULL();
    uint32_t shader = canvas_native_webgl_create_shader(ARGU(0), S);
    if (shader) forget_shader_source(C_, shader);  // a reused GL name starts with no source
    return wrap_object(ctx, gShaderClass, shader);
}
static JSStringRef *shader_source_slot(CouchGLContext *c, uint32_t shader) {
    for (size_t i = 0; i < c->shaderSourceCount; i++) if (c->shaderSources[i].shader == shader) return &c->shaderSources[i].source;
    return NULL;
}
static void forget_shader_source(CouchGLContext *c, uint32_t shader) {
    for (size_t i = 0; i < c->shaderSourceCount; i++) {
        if (c->shaderSources[i].shader != shader) continue;
        JSStringRelease(c->shaderSources[i].source);
        c->shaderSources[i] = c->shaderSources[--c->shaderSourceCount];
        return;
    }
}
// Keeps `source` (retained) as the shader's; false when there is no room.
static bool remember_shader_source(CouchGLContext *c, uint32_t shader, JSStringRef source) {
    JSStringRef *slot = shader_source_slot(c, shader);
    if (slot) { JSStringRelease(*slot); *slot = JSStringRetain(source); return true; }
    if (c->shaderSourceCount == c->shaderSourceCap) {
        size_t cap = c->shaderSourceCap ? c->shaderSourceCap * 2 : 16;
        void *grown = realloc(c->shaderSources, cap * sizeof(*c->shaderSources));
        if (!grown) return false;
        c->shaderSources = grown;
        c->shaderSourceCap = cap;
    }
    c->shaderSources[c->shaderSourceCount].shader = shader;
    c->shaderSources[c->shaderSourceCount++].source = JSStringRetain(source);
    return true;
}

GLFN(shaderSource) {
    STATE();
    if (!require_args(ctx, argc, 2, "shaderSource", exc)) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gShaderClass)) {
        throw_type_error(ctx, "shaderSource: parameter 1 is not of type 'WebGLShader'.", exc);
        UNDEF;
    }
    // The source converts next: its toString can delete the shader, whose GL name GL may then reuse.
    JSStringRef js = JSValueToStringCopy(ctx, argv[1], exc);
    if (!js) UNDEF;
    if (is_context_lost(C_)) { JSStringRelease(js); UNDEF; }
    int64_t handle = unwrap_raw(ctx, argc, argv, 0, gShaderClass, C_->serial, 0);
    if (handle == HANDLE_REJECTED) { JSStringRelease(js); UNDEF; }
    uint32_t shader = (uint32_t)handle;
    size_t cap = JSStringGetMaximumUTF8CStringSize(js);
    char *src = malloc(cap);
    if (src) {
        JSStringGetUTF8CString(js, src, cap);
        char *rewritten = couch_gl_mask_right_shift_active() ? couch_gl_rewrite_a8_shifts(src) : NULL;
        canvas_native_webgl_shader_source(shader, rewritten ? rewritten : src, S);
        free(rewritten);
        free(src);
        if (shader && !remember_shader_source(C_, shader, js)) forget_shader_source(C_, shader);
    }
    JSStringRelease(js);
    UNDEF;
}
GLFN(compileShader) { STATE(); canvas_native_webgl_compile_shader(UNWRAP(0, gShaderClass), S); UNDEF; }
GLFN(getShaderParameter) {
    STATE_NULL();
    return take_result(ctx, canvas_native_webgl_get_shader_parameter(UNWRAP(0, gShaderClass), ARGU(1), S), exc);
}
GLFN(getShaderInfoLog) { STATE_NULL(); return take_native_string(ctx, canvas_native_webgl_get_shader_info_log(UNWRAP(0, gShaderClass), S)); }
// getShaderSource(WebGLShader shader): the string last given to shaderSource, "" before any. A non-shader is a
// TypeError; another context's shader raises INVALID_OPERATION and a deleted one INVALID_VALUE, both returning null.
GLFN(getShaderSource) {
    STATE_RAW();
    if (!require_args(ctx, argc, 1, "getShaderSource", exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gShaderClass)) {
        throw_type_error(ctx, "getShaderSource: parameter 1 is not of type 'WebGLShader'.", exc);
        return JSValueMakeNull(ctx);
    }
    int64_t shader = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]), COUCH_GL_HANDLE_SHADER,
                                   C_->serial, &shader)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); return JSValueMakeNull(ctx);
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); return JSValueMakeNull(ctx);
    }
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    JSStringRef *source = shader_source_slot(C_, (uint32_t)shader);
    if (source) return JSValueMakeString(ctx, *source);
    return make_string(ctx, "");
}
static uint32_t program_link_gen(const CouchGLContext *c, uint32_t program) {
    for (size_t i = 0; i < c->programLinkGenCount; i++)
        if (c->programLinkGens[i].program == program) return c->programLinkGens[i].linkGen;
    return 0;
}
static void bump_program_link_gen(CouchGLContext *c, uint32_t program) {
    if (!program) return;
    uint32_t next = ++c->nextLinkSerial;
    if (next == 0) next = ++c->nextLinkSerial;
    for (size_t i = 0; i < c->programLinkGenCount; i++) {
        if (c->programLinkGens[i].program == program) {
            c->programLinkGens[i].linkGen = next;
            c->programLinkGens[i].deleted = false;
            return;
        }
    }
    if (c->programLinkGenCount == c->programLinkGenCap) {
        size_t cap = c->programLinkGenCap ? c->programLinkGenCap * 2 : 16;
        void *grown = realloc(c->programLinkGens, cap * sizeof(*c->programLinkGens));
        if (!grown) return;
        c->programLinkGens = grown;
        c->programLinkGenCap = cap;
    }
    c->programLinkGens[c->programLinkGenCount].program = program;
    c->programLinkGens[c->programLinkGenCount].linkGen = next;
    c->programLinkGens[c->programLinkGenCount++].deleted = false;
}
static void forget_program_link_gen(CouchGLContext *c, uint32_t program) {
    for (size_t i = 0; i < c->programLinkGenCount; i++) {
        if (c->programLinkGens[i].program != program) continue;
        c->programLinkGens[i] = c->programLinkGens[--c->programLinkGenCount];
        return;
    }
}
static bool is_current_program(CouchGLContext *c, uint32_t program) {
#if COUCH_GL_HAS_GLES
    if (!program || !canvas_native_webgl_make_current(c->state)) return false;
    GLint curProg = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &curProg);
    return curProg > 0 && (uint32_t)curProg == program;
#else
    (void)c; (void)program;
    return false;
#endif
}
static void mark_program_deleted(CouchGLContext *c, uint32_t program) {
    for (size_t i = 0; i < c->programLinkGenCount; i++) {
        if (c->programLinkGens[i].program == program) {
            c->programLinkGens[i].deleted = true;
            c->hasDeletedProgramLinkGen = true;
            return;
        }
    }
}
static void purge_deleted_program_link_gens(CouchGLContext *c) {
    if (!c->hasDeletedProgramLinkGen) return;
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(c->state)) return;
    GLint curProg = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &curProg);
    uint32_t cur = curProg > 0 ? (uint32_t)curProg : 0;
#else
    uint32_t cur = 0;
#endif
    bool anyLeft = false;
    for (size_t i = 0; i < c->programLinkGenCount; ) {
        if (c->programLinkGens[i].deleted && c->programLinkGens[i].program != cur) {
            c->programLinkGens[i] = c->programLinkGens[--c->programLinkGenCount];
            continue;
        }
        if (c->programLinkGens[i].deleted) anyLeft = true;
        i++;
    }
    c->hasDeletedProgramLinkGen = anyLeft;
}

GLFN(deleteShader) {
    STATE();
    uint32_t shader = UNWRAP(0, gShaderClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_delete_shader(shader, S);
    if (shader) {
        forget_shader_source(C_, shader);
        obj_track_call(C_, 3, COUCH_GL_HANDLE_SHADER, shader, NULL);
    }
    invalidate(ctx, argc, argv, 0, gShaderClass);
    UNDEF;
}
GLFN(createProgram) {
    STATE_NULL();
    uint32_t program = canvas_native_webgl_create_program(S);
    if (program) forget_program_link_gen(C_, program);
    return wrap_object(ctx, gProgramClass, program);
}
GLFN(attachShader) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass), shader = UNWRAP(1, gShaderClass);
    if (is_context_lost(C_)) UNDEF;
#if COUCH_GL_HAS_GLES
    GLint before = -1, after = -1;
    bool haveGL = program && shader && canvas_native_webgl_make_current(C_->state);
    if (haveGL) glGetProgramiv(program, GL_ATTACHED_SHADERS, &before);
#endif
    canvas_native_webgl_attach_shader(program, shader, S);
#if COUCH_GL_HAS_GLES
    if (haveGL) {
        glGetProgramiv(program, GL_ATTACHED_SHADERS, &after);
        if (after > before && argc > 1) obj_track_call(C_, 8, program, shader, argv[1]);
    }
#else
    if (program && shader && argc > 1) obj_track_call(C_, 8, program, shader, argv[1]);
#endif
    UNDEF;
}
GLFN(detachShader) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass);
    if (is_context_lost(C_)) UNDEF;
    if (argc < 2 || JSValueIsNull(ctx, argv[1]) || JSValueIsUndefined(ctx, argv[1])) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[1], gShaderClass)) UNDEF;
    int64_t shaderName = 0;
    CouchGLHandleStatus st = couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]),
                                                    COUCH_GL_HANDLE_SHADER, C_->serial, &shaderName);
    if (st == COUCH_GL_HANDLE_LIVE) {
        canvas_native_webgl_detach_shader(program, (uint32_t)shaderName, S);
        if (program && shaderName) obj_track_call(C_, 9, program, (uint32_t)shaderName, NULL);
    } else if (st == COUCH_GL_HANDLE_DELETED && program && shaderName > 0) {
        // A shader flagged for deletion by deleteShader() while still attached remains detachable until detached.
        JSValueRef attached = obj_track_invoke(ctx, C_, 17, program, (uint32_t)shaderName, argv[1], 0);
        if (attached && JSValueToBoolean(ctx, attached)) {
            canvas_native_webgl_detach_shader(program, (uint32_t)shaderName, S);
            obj_track_call(C_, 9, program, (uint32_t)shaderName, NULL);
        } else {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
        }
    } else if (st == COUCH_GL_HANDLE_FOREIGN) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
    }
    UNDEF;
}
GLFN(bindAttribLocation) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass), index = ARGU(1);
    char *name = arg_cstring(ctx, argc, argv, 2, exc);
    if (name) { canvas_native_webgl_bind_attrib_location(program, index, name, S); free(name); }
    UNDEF;
}
GLFN(linkProgram) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_link_program(program, S);
    if (program) bump_program_link_gen(C_, program);
    UNDEF;
}
GLFN(getProgramParameter) {
    STATE_NULL();
    return take_result(ctx, canvas_native_webgl_get_program_parameter(UNWRAP(0, gProgramClass), ARGU(1), S), exc);
}
GLFN(getProgramInfoLog) { STATE_NULL(); return take_native_string(ctx, canvas_native_webgl_get_program_info_log(UNWRAP(0, gProgramClass), S)); }
GLFN(useProgram) {
    STATE();
    canvas_native_webgl_use_program(UNWRAP(0, gProgramClass), S);
    purge_deleted_program_link_gens(C_);
    UNDEF;
}
GLFN(deleteProgram) {
    STATE();
    uint32_t program = UNWRAP(0, gProgramClass);
    if (is_context_lost(C_)) UNDEF;
    bool stillCurrent = is_current_program(C_, program);
    canvas_native_webgl_delete_program(program, S);
    if (program) {
        if (stillCurrent) mark_program_deleted(C_, program);
        else forget_program_link_gen(C_, program);
        obj_track_call(C_, 3, COUCH_GL_HANDLE_PROGRAM, program, NULL);
    }
    invalidate(ctx, argc, argv, 0, gProgramClass);
    UNDEF;
}

// MARK: - Buffers & attributes

GLFN(createBuffer) {
    STATE_NULL();
    return wrap_object(ctx, gBufferClass, canvas_native_webgl_create_buffer(S));
}
GLFN(bindBuffer) {
    STATE();
    uint32_t target = ARGU(0), buffer = UNWRAP(1, gBufferClass);
    if (is_context_lost(C_)) UNDEF;
    if (buffer && argc > 1 && !check_buffer_target_kind(C_, (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]), target)) UNDEF;
    canvas_native_webgl_bind_buffer(target, buffer, S);
    track_bind_buffer(C_, target, buffer);
    UNDEF;
}
GLFN(deleteBuffer) {
    STATE();
    uint32_t buffer = UNWRAP(0, gBufferClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_delete_buffer(buffer, S);
    track_delete_buffer(ctx, C_, buffer, argc > 0 ? argv[0] : NULL);
    invalidate(ctx, argc, argv, 0, gBufferClass);
    UNDEF;
}
GLFN(bufferData) {
    STATE();
    uint32_t target = ARGU(0), usage = ARGU(2);
    if (ARG_IS_NUMBER(1)) {
        intptr_t size = ARGP(1);
        if (tf_target_write_conflicts(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        canvas_native_webgl_buffer_data_none(target, size, usage, S);
        UNDEF;
    }
    CouchGLBytes b;
    if (argc < 2 || !borrow_with_range(ctx, argc, argv, 1, 3, &b, exc)) UNDEF;
    if (tf_target_write_conflicts(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    canvas_native_webgl_buffer_data(target, NONNULL(b.bytes), b.byteLength, usage, S);
    UNDEF;
}
GLFN(bufferSubData) {
    STATE();
    uint32_t target = ARGU(0);
    intptr_t dstOffset = ARGP(1);
    CouchGLBytes b;
    if (argc < 3 || !borrow_with_range(ctx, argc, argv, 2, 3, &b, exc)) UNDEF;
    if (tf_target_write_conflicts(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    canvas_native_webgl_buffer_sub_data(target, dstOffset, NONNULL(b.bytes), b.byteLength, S);
    UNDEF;
}
GLFN(getAttribLocation) {
    STATE_RAW();
    if (is_context_lost(C_)) return JSValueMakeNumber(ctx, -1);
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
    STATE_NULL();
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
    STATE_NULL();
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
    if (is_context_lost(C_)) UNDEF;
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
    if (is_context_lost(C_)) UNDEF;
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
        obj_track_invoke(ctx, C_, 13, C_->vertexArray, index, NULL, C_->arrayBuffer);
    }
    UNDEF;
}
GLFN(vertexAttribPointer) { (void)fn; return attrib_pointer(ctx, self, argc, argv, exc, false); }
GLFN(vertexAttrib1f) { STATE(); uint32_t idx = ARGU(0); canvas_native_webgl_vertex_attrib1f(idx, ARGF(1), S); if (idx < C_->attribLimit) C_->currentAttribType[idx] = 0; UNDEF; }
GLFN(vertexAttrib2f) { STATE(); uint32_t idx = ARGU(0); canvas_native_webgl_vertex_attrib2f(idx, ARGF(1), ARGF(2), S); if (idx < C_->attribLimit) C_->currentAttribType[idx] = 0; UNDEF; }
GLFN(vertexAttrib3f) { STATE(); uint32_t idx = ARGU(0); canvas_native_webgl_vertex_attrib3f(idx, ARGF(1), ARGF(2), ARGF(3), S); if (idx < C_->attribLimit) C_->currentAttribType[idx] = 0; UNDEF; }
GLFN(vertexAttrib4f) { STATE(); uint32_t idx = ARGU(0); canvas_native_webgl_vertex_attrib4f(idx, ARGF(1), ARGF(2), ARGF(3), ARGF(4), S); if (idx < C_->attribLimit) C_->currentAttribType[idx] = 0; UNDEF; }
// vertexAttrib{1,2,3,4}fv(GLuint index, Float32List values): a non-sequence is a TypeError, fewer than `width` values
// INVALID_VALUE (WebGL 1 §5.14.10), and an index past the limit GL's own INVALID_VALUE. Extra values are ignored.
static JSValueRef attrib_fv(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                            size_t width, const char *fn) {
    STATE();
    if (!require_args(ctx, argc, 2, fn, exc)) UNDEF;
    IDL_NUM(indexArg, 0);
    uint32_t index = idl_u32(indexArg);
    FloatArg fa;
    bool ok = float_arg(ctx, C_, argc, argv, 1, argc, &fa, exc);
    if (exc && *exc) { free(fa.heap); UNDEF; }
    if (!ok || fa.n < width) raise_error(C_, COUCH_GL_INVALID_VALUE);
    else if (index >= C_->attribLimit) raise_error(C_, COUCH_GL_INVALID_VALUE);
    else {
        switch (width) {
            case 1: canvas_native_webgl_vertex_attrib1fv(index, fa.p, 1, S); break;
            case 2: canvas_native_webgl_vertex_attrib2fv(index, fa.p, 2, S); break;
            case 3: canvas_native_webgl_vertex_attrib3fv(index, fa.p, 3, S); break;
            default: canvas_native_webgl_vertex_attrib4fv(index, fa.p, 4, S); break;
        }
        C_->currentAttribType[index] = 0;
    }
    free(fa.heap);
    UNDEF;
}
GLFN(vertexAttrib1fv) { (void)fn; return attrib_fv(ctx, self, argc, argv, exc, 1, "vertexAttrib1fv"); }
GLFN(vertexAttrib2fv) { (void)fn; return attrib_fv(ctx, self, argc, argv, exc, 2, "vertexAttrib2fv"); }
GLFN(vertexAttrib3fv) { (void)fn; return attrib_fv(ctx, self, argc, argv, exc, 3, "vertexAttrib3fv"); }
GLFN(vertexAttrib4fv) { (void)fn; return attrib_fv(ctx, self, argc, argv, exc, 4, "vertexAttrib4fv"); }

// MARK: - Uniforms

GLFN(getUniformLocation) {
    STATE_NULL();
    uint32_t program = UNWRAP(0, gProgramClass);
    char *name = arg_cstring(ctx, argc, argv, 1, exc);
    if (is_context_lost(C_)) { free(name); return JSValueMakeNull(ctx); }
    int32_t loc = name ? canvas_native_webgl_get_uniform_location(program, name, S) : -1;
    free(name);
    if (loc < 0) return JSValueMakeNull(ctx);
    JSValueRef obj = wrap(ctx, gUniformLocationClass, loc);
    if (obj && JSValueIsObject(ctx, obj)) {
        double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)obj);
        couch_gl_handle_set_meta(id, program, program_link_gen(C_, program));
        obj_track_call_d(C_, 27, 0, 0, obj, id);
    }
    return obj;
}
GLFN(uniform1f) { STATE(); canvas_native_webgl_uniform1f(UNWRAP_LOC(0), ARGF(1), S); UNDEF; }
GLFN(uniform2f) { STATE(); canvas_native_webgl_uniform2f(UNWRAP_LOC(0), ARGF(1), ARGF(2), S); UNDEF; }
GLFN(uniform3f) { STATE(); canvas_native_webgl_uniform3f(UNWRAP_LOC(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(uniform4f) { STATE(); canvas_native_webgl_uniform4f(UNWRAP_LOC(0), ARGF(1), ARGF(2), ARGF(3), ARGF(4), S); UNDEF; }
GLFN(uniform1i) { STATE(); canvas_native_webgl_uniform1i(UNWRAP_LOC(0), ARGI(1), S); UNDEF; }
GLFN(uniform2i) { STATE(); canvas_native_webgl_uniform2i(UNWRAP_LOC(0), ARGI(1), ARGI(2), S); UNDEF; }
GLFN(uniform3i) { STATE(); canvas_native_webgl_uniform3i(UNWRAP_LOC(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(uniform4i) { STATE(); canvas_native_webgl_uniform4i(UNWRAP_LOC(0), ARGI(1), ARGI(2), ARGI(3), ARGI(4), S); UNDEF; }

// A `WebGLUniformLocation?` argument (WebIDL): null or undefined is -1, anything that is not a location a TypeError.
// One from another context (or otherwise no longer live) is reported by the caller as INVALID_OPERATION, after the
// remaining arguments convert.
typedef enum { LOC_OK, LOC_THREW, LOC_FOREIGN } LocationStatus;
static LocationStatus location_arg(JSContextRef ctx, CouchGLContext *C_, size_t argc, const JSValueRef argv[], size_t i,
                                   const char *fn, int32_t *loc, double *outLocId, JSValueRef *exc) {
    *loc = -1;
    if (outLocId) *outLocId = 0;
    if (i >= argc || JSValueIsNull(ctx, argv[i]) || JSValueIsUndefined(ctx, argv[i])) return LOC_OK;
    if (!JSValueIsObjectOfClass(ctx, argv[i], gUniformLocationClass)) {
        char msg[128];
        snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'WebGLUniformLocation'.", fn, i + 1);
        throw_type_error(ctx, msg, exc);
        return LOC_THREW;
    }
    double locId = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[i]);
    if (outLocId) *outLocId = locId;
    int64_t name = 0;
    if (couch_gl_handle_status(locId, COUCH_GL_HANDLE_UNIFORM_LOCATION, C_->serial, &name) != COUCH_GL_HANDLE_LIVE)
        return LOC_FOREIGN;
    *loc = (int32_t)name;
    return LOC_OK;
}

static bool uniform_location_matches_current_program(CouchGLContext *c, uint32_t locProg, uint32_t locGen) {
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(c->state)) return false;
    GLint curProg = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &curProg);
    return curProg > 0 && (uint32_t)curProg == locProg && locGen != 0 && locGen == program_link_gen(c, (uint32_t)curProg);
#else
    (void)c; (void)locProg; (void)locGen;
    return true;
#endif
}

static bool uniform_location_valid_for_current_program(CouchGLContext *c, double locId, int32_t *outLoc) {
    int64_t locName = -1;
    uint32_t locProg = 0, locGen = 0;
    if (!couch_gl_handle_get_meta(locId, COUCH_GL_HANDLE_UNIFORM_LOCATION, c->serial, &locName, &locProg, &locGen) ||
        locName < 0)
        return false;
    if (!uniform_location_matches_current_program(c, locProg, locGen)) return false;
    if (outLoc) *outLoc = (int32_t)locName;
    return true;
}

// uniform{1,2,3,4}fv / uniform{1,2,3,4}iv(location, data, optional srcOffset = 0, optional srcLength = 0)
// and uniformMatrix{2,3,4}fv(location, transpose, data, optional srcOffset = 0, optional srcLength = 0)
// (WebGL 1 §5.14.10 / WebGL 2 §3.7.8): a null location is a no-op; another context's, another program's, or
// a relink-stale location raises INVALID_OPERATION; a WebGL 2 range past the data or an effective count of 0
// or not a multiple of `width` raises INVALID_VALUE without mutating the uniform. On WebGL 1, extra range
// arguments are ignored and `transpose = true` raises INVALID_VALUE.
static JSValueRef uniform_fv(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                             size_t width, const char *fn) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, fn, exc)) UNDEF;
    int32_t loc;
    double locId = 0;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, &locId, exc);
    if (status == LOC_THREW) UNDEF;
    FloatArg fa;
    size_t offIdx = C_->version >= 2 ? 2 : argc;
    bool ok = float_arg(ctx, C_, argc, argv, 1, offIdx, &fa, exc);
    if ((exc && *exc) || is_context_lost(C_)) { free(fa.heap); UNDEF; }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); free(fa.heap); UNDEF; }
    if (loc < 0) { free(fa.heap); UNDEF; }
    if (!ok || fa.n == 0 || (fa.n % width) != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(fa.heap); UNDEF; }
    if (!uniform_location_valid_for_current_program(C_, locId, &loc)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        free(fa.heap);
        UNDEF;
    }
    switch (width) {
        case 1: canvas_native_webgl_uniform1fv(loc, fa.p, fa.n, S); break;
        case 2: canvas_native_webgl_uniform2fv(loc, fa.p, fa.n, S); break;
        case 3: canvas_native_webgl_uniform3fv(loc, fa.p, fa.n, S); break;
        default: canvas_native_webgl_uniform4fv(loc, fa.p, fa.n, S); break;
    }
    free(fa.heap);
    UNDEF;
}
static JSValueRef uniform_iv(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                             size_t width, const char *fn) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, fn, exc)) UNDEF;
    int32_t loc;
    double locId = 0;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, &locId, exc);
    if (status == LOC_THREW) UNDEF;
    IntArg ia;
    size_t offIdx = C_->version >= 2 ? 2 : argc;
    bool ok = int_arg(ctx, C_, argc, argv, 1, offIdx, &ia, exc);
    if ((exc && *exc) || is_context_lost(C_)) { free(ia.heap); UNDEF; }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); free(ia.heap); UNDEF; }
    if (loc < 0) { free(ia.heap); UNDEF; }
    if (!ok || ia.n == 0 || (ia.n % width) != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(ia.heap); UNDEF; }
    if (!uniform_location_valid_for_current_program(C_, locId, &loc)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        free(ia.heap);
        UNDEF;
    }
    switch (width) {
        case 1: canvas_native_webgl_uniform1iv(loc, ia.p, ia.n, S); break;
        case 2: canvas_native_webgl_uniform2iv(loc, ia.p, ia.n, S); break;
        case 3: canvas_native_webgl_uniform3iv(loc, ia.p, ia.n, S); break;
        default: canvas_native_webgl_uniform4iv(loc, ia.p, ia.n, S); break;
    }
    free(ia.heap);
    UNDEF;
}
static JSValueRef uniform_matrix(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                                 size_t width, const char *fn) {
    STATE_RAW();
    if (!require_args(ctx, argc, 3, fn, exc)) UNDEF;
    int32_t loc;
    double locId = 0;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, &locId, exc);
    if (status == LOC_THREW) UNDEF;
    bool transpose = ARGB(1);
    FloatArg fa;
    size_t offIdx = C_->version >= 2 ? 3 : argc;
    bool ok = float_arg(ctx, C_, argc, argv, 2, offIdx, &fa, exc);
    if ((exc && *exc) || is_context_lost(C_)) { free(fa.heap); UNDEF; }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); free(fa.heap); UNDEF; }
    if (C_->version < 2 && transpose) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(fa.heap); UNDEF; }
    if (loc < 0) { free(fa.heap); UNDEF; }
    if (!ok || fa.n == 0 || (fa.n % width) != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(fa.heap); UNDEF; }
    if (!uniform_location_valid_for_current_program(C_, locId, &loc)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        free(fa.heap);
        UNDEF;
    }
    switch (width) {
        case 4: canvas_native_webgl_uniform_matrix2fv(loc, transpose, fa.p, fa.n, S); break;
        case 9: canvas_native_webgl_uniform_matrix3fv(loc, transpose, fa.p, fa.n, S); break;
        default: canvas_native_webgl_uniform_matrix4fv(loc, transpose, fa.p, fa.n, S); break;
    }
    free(fa.heap);
    UNDEF;
}

GLFN(uniform1fv) { (void)fn; return uniform_fv(ctx, self, argc, argv, exc, 1, "uniform1fv"); }
GLFN(uniform2fv) { (void)fn; return uniform_fv(ctx, self, argc, argv, exc, 2, "uniform2fv"); }
GLFN(uniform3fv) { (void)fn; return uniform_fv(ctx, self, argc, argv, exc, 3, "uniform3fv"); }
GLFN(uniform4fv) { (void)fn; return uniform_fv(ctx, self, argc, argv, exc, 4, "uniform4fv"); }
GLFN(uniform1iv) { (void)fn; return uniform_iv(ctx, self, argc, argv, exc, 1, "uniform1iv"); }
GLFN(uniform2iv) { (void)fn; return uniform_iv(ctx, self, argc, argv, exc, 2, "uniform2iv"); }
GLFN(uniform3iv) { (void)fn; return uniform_iv(ctx, self, argc, argv, exc, 3, "uniform3iv"); }
GLFN(uniform4iv) { (void)fn; return uniform_iv(ctx, self, argc, argv, exc, 4, "uniform4iv"); }
GLFN(uniformMatrix2fv) { (void)fn; return uniform_matrix(ctx, self, argc, argv, exc, 4, "uniformMatrix2fv"); }
GLFN(uniformMatrix3fv) { (void)fn; return uniform_matrix(ctx, self, argc, argv, exc, 9, "uniformMatrix3fv"); }
GLFN(uniformMatrix4fv) { (void)fn; return uniform_matrix(ctx, self, argc, argv, exc, 16, "uniformMatrix4fv"); }

// MARK: - Textures

GLFN(createTexture) {
    STATE_NULL();
    return wrap_object(ctx, gTextureClass, canvas_native_webgl_create_texture(S));
}
GLFN(bindTexture) { STATE(); canvas_native_webgl_bind_texture(ARGU(0), UNWRAP(1, gTextureClass), S); UNDEF; }
GLFN(activeTexture) { STATE(); canvas_native_webgl_active_texture(ARGU(0), S); UNDEF; }
GLFN(deleteTexture) {
    STATE();
    uint32_t tex = UNWRAP(0, gTextureClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_delete_texture(tex, S);
    if (tex) obj_track_call(C_, 3, COUCH_GL_HANDLE_TEXTURE, tex, NULL);
    invalidate(ctx, argc, argv, 0, gTextureClass);
    UNDEF;
}
static bool is_valid_tex_param_target(const CouchGLContext *c, uint32_t target) {
    if (target == COUCH_GL_TEXTURE_2D || target == COUCH_GL_TEXTURE_CUBE_MAP) return true;
    return c->version >= 2 && (target == COUCH_GL_TEXTURE_3D || target == COUCH_GL_TEXTURE_2D_ARRAY);
}
static bool has_bound_tex_param_target(CouchGLContext *c, uint32_t target) {
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(c->state)) return false;
    GLenum binding = 0;
    switch (target) {
        case COUCH_GL_TEXTURE_2D: binding = GL_TEXTURE_BINDING_2D; break;
        case COUCH_GL_TEXTURE_CUBE_MAP: binding = GL_TEXTURE_BINDING_CUBE_MAP; break;
        case COUCH_GL_TEXTURE_3D: binding = GL_TEXTURE_BINDING_3D; break;
        case COUCH_GL_TEXTURE_2D_ARRAY: binding = GL_TEXTURE_BINDING_2D_ARRAY; break;
        default: return false;
    }
    GLint bound = 0;
    glGetIntegerv(binding, &bound);
    return bound != 0;
#else
    (void)c; (void)target; return false;
#endif
}
GLFN(texParameteri) {
    STATE();
    uint32_t target = ARGU(0), pname = ARGU(1);
    int32_t param = ARGI(2);
    if (is_context_lost(C_)) UNDEF;
    if (pname == COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC) || !is_valid_tex_param_target(C_, target)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF;
        }
        if (!has_bound_tex_param_target(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        if (param < 1) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
#if COUCH_GL_HAS_GLES
        if (canvas_native_webgl_make_current(C_->state)) glTexParameteri((GLenum)target, (GLenum)pname, (GLint)param);
#endif
        UNDEF;
    }
    canvas_native_webgl_tex_parameteri(target, pname, param, S);
    UNDEF;
}
GLFN(texParameterf) {
    STATE();
    uint32_t target = ARGU(0), pname = ARGU(1);
    float param = ARGF(2);
    if (is_context_lost(C_)) UNDEF;
    if (pname == COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC) || !is_valid_tex_param_target(C_, target)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF;
        }
        if (!has_bound_tex_param_target(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        if (isnan(param) || param < 1.0f) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
#if COUCH_GL_HAS_GLES
        if (canvas_native_webgl_make_current(C_->state)) glTexParameterf((GLenum)target, (GLenum)pname, (GLfloat)param);
#endif
        UNDEF;
    }
    canvas_native_webgl_tex_parameterf(target, pname, param, S);
    UNDEF;
}
GLFN(getTexParameter) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getTexParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0); IDL_NUM(pnameArg, 1);
    uint32_t target = idl_u32(targetArg), pname = idl_u32(pnameArg);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    if (!is_valid_tex_param_target(C_, target)) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
    if (!has_bound_tex_param_target(C_, target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return JSValueMakeNull(ctx); }
#if COUCH_GL_HAS_GLES
    if (pname == COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx);
        }
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLfloat val = 1.0f;
        glGetTexParameterfv((GLenum)target, (GLenum)pname, &val);
        return JSValueMakeNumber(ctx, (double)val);
    }
    bool isFloat = false, isBool = false, valid = false;
    switch (pname) {
        case GL_TEXTURE_MAG_FILTER: case GL_TEXTURE_MIN_FILTER:
        case GL_TEXTURE_WRAP_S: case GL_TEXTURE_WRAP_T:
            valid = true; break;
        case GL_TEXTURE_WRAP_R: case GL_TEXTURE_BASE_LEVEL: case GL_TEXTURE_MAX_LEVEL:
        case GL_TEXTURE_COMPARE_MODE: case GL_TEXTURE_COMPARE_FUNC: case GL_TEXTURE_IMMUTABLE_LEVELS:
            valid = C_->version >= 2; break;
        case GL_TEXTURE_MIN_LOD: case GL_TEXTURE_MAX_LOD:
            valid = C_->version >= 2; isFloat = true; break;
        case GL_TEXTURE_IMMUTABLE_FORMAT:
            valid = C_->version >= 2; isBool = true; break;
        default: break;
    }
    if (!valid) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    if (isFloat) {
        GLfloat val = 0.0f;
        glGetTexParameterfv((GLenum)target, (GLenum)pname, &val);
        return JSValueMakeNumber(ctx, (double)val);
    }
    GLint val = 0;
    glGetTexParameteriv((GLenum)target, (GLenum)pname, &val);
    return isBool ? JSValueMakeBoolean(ctx, val != 0) : JSValueMakeNumber(ctx, (double)val);
#else
    (void)pname;
    return JSValueMakeNull(ctx);
#endif
}
GLFN(generateMipmap) { STATE(); canvas_native_webgl_generate_mipmap(ARGU(0), S); UNDEF; }
// MARK: - Pixel store and texture uploads
//
// CanvasNative 3.0.23 forwards only UNPACK_ALIGNMENT to GL, applies UNPACK_FLIP_Y to typed arrays with an unpadded
// row size, and has no path for CouchKit's images and canvases. So the shim tracks the whole unpack state itself and
// always hands CanvasNative tightly described client memory: typed arrays are repacked (row length, skips, flip)
// when the state needs it, and image sources are read out of the CouchKit canvas engine, converted to the upload's
// format / type with the WebGL unpack transforms, and uploaded as bytes. CanvasNative's own flip stays off.

enum {
    COUCH_GL_OUT_OF_MEMORY = 0x0505, COUCH_GL_NONE = 0,
    COUCH_GL_UNPACK_ROW_LENGTH = 0x0CF2, COUCH_GL_UNPACK_SKIP_ROWS = 0x0CF3, COUCH_GL_UNPACK_SKIP_PIXELS = 0x0CF4,
    COUCH_GL_UNPACK_SKIP_IMAGES = 0x806D, COUCH_GL_UNPACK_IMAGE_HEIGHT = 0x806E,
    COUCH_GL_UNPACK_COLORSPACE_CONVERSION_WEBGL = 0x9243, COUCH_GL_BROWSER_DEFAULT_WEBGL = 0x9244,
    COUCH_GL_RGBA = 0x1908, COUCH_GL_UNSIGNED_BYTE = 0x1401,
};

GLFN(pixelStorei) {
    STATE();
    uint32_t pname = ARGU(0);
    int32_t param = (argc > 1 && JSValueIsBoolean(ctx, argv[1])) ? (int32_t)JSValueToBoolean(ctx, argv[1]) : ARGI(1);
    if (is_context_lost(C_)) UNDEF;
    CouchGLUnpackParams *u = &C_->unpack;
    int32_t *field = NULL;
    switch (pname) {
        case COUCH_GL_UNPACK_FLIP_Y_WEBGL: C_->unpackFlipY = param != 0; UNDEF;  // applied by the shim
        case COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL: C_->unpackPremultiply = param != 0; param = param != 0; break;
        case COUCH_GL_UNPACK_COLORSPACE_CONVERSION_WEBGL:
            if (param != COUCH_GL_BROWSER_DEFAULT_WEBGL && param != COUCH_GL_NONE) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
            C_->unpackColorspace = (uint32_t)param;
            break;
        case COUCH_GL_UNPACK_ALIGNMENT:
            if (param == 1 || param == 2 || param == 4 || param == 8) u->alignment = param;
            break;  // GL raises INVALID_VALUE for anything else
        case COUCH_GL_UNPACK_ROW_LENGTH: field = &u->rowLength; break;
        case COUCH_GL_UNPACK_IMAGE_HEIGHT: field = &u->imageHeight; break;
        case COUCH_GL_UNPACK_SKIP_PIXELS: field = &u->skipPixels; break;
        case COUCH_GL_UNPACK_SKIP_ROWS: field = &u->skipRows; break;
        case COUCH_GL_UNPACK_SKIP_IMAGES: field = &u->skipImages; break;
        default: break;
    }
    if (field) {  // WebGL2 parameters CanvasNative drops; the shim applies them to client-memory uploads
        if (C_->version < 2) raise_error(C_, COUCH_GL_INVALID_ENUM);
        else if (param < 0) raise_error(C_, COUCH_GL_INVALID_VALUE);
        else *field = param;
        UNDEF;
    }
    canvas_native_webgl_pixel_storei(pname, param, S);
    UNDEF;
}

typedef enum { TEX_IMAGE_2D, TEX_SUB_IMAGE_2D, TEX_IMAGE_3D, TEX_SUB_IMAGE_3D } TexOp;
typedef struct {
    TexOp op;
    const char *name;
    uint32_t target, format, type;
    int32_t level, internalformat, border, x, y, z, w, h, d;
} TexUpload;

static inline bool tex_is_3d(const TexUpload *u) { return u->op == TEX_IMAGE_3D || u->op == TEX_SUB_IMAGE_3D; }
static inline bool tex_is_sub(const TexUpload *u) { return u->op == TEX_SUB_IMAGE_2D || u->op == TEX_SUB_IMAGE_3D; }
static inline bool unpack_moves_rows(const CouchGLUnpackParams *p, bool threeD) {
    return p->rowLength || p->skipPixels || p->skipRows || (threeD && (p->imageHeight || p->skipImages));
}
static bool known_pixel_pair(uint32_t format, uint32_t type) {
    size_t n;
    return couch_gl_unpack_byte_length(format, type, 1, 1, 1, 4, &n) == COUCH_GL_NO_ERROR;
}
static bool webgl1_format(uint32_t f) { return f == 0x1908 || f == 0x1907 || f == 0x190A || f == 0x1909 || f == 0x1906; }
// FLOAT and HALF_FLOAT_OES need OES_texture_(half_)float, which getExtension never enables.
static bool webgl1_type(uint32_t t) { return t == 0x1401 || t == 0x8033 || t == 0x8034 || t == 0x8363; }
// WebGL 1 core format / type pairs.
static bool webgl1_pixel_pair(uint32_t format, uint32_t type) {
    bool base = format == 0x1908 || format == 0x1907 || format == 0x190A || format == 0x1909 || format == 0x1906;
    switch (type) {
        case 0x1401: return base;                            // UNSIGNED_BYTE
        case 0x8033: case 0x8034: return format == 0x1908;   // 4_4_4_4, 5_5_5_1
        case 0x8363: return format == 0x1907;                // 5_6_5
        default: return false;
    }
}

// Client memory GL reads for the box at default unpack parameters (rows padded to `alignment`).
static bool packed_size(size_t bpp, int32_t w, int32_t h, int32_t d, int32_t alignment, size_t *out) {
    uint64_t row, stride, rows, total;
    if (w <= 0 || h <= 0 || d <= 0) { *out = 0; return true; }
    if (!checked_mul((uint64_t)w, bpp, &row) || !checked_add(row, (uint64_t)alignment - 1, &stride)) return false;
    stride = stride / (uint64_t)alignment * (uint64_t)alignment;
    if (!checked_mul((uint64_t)h, (uint64_t)d, &rows) || !checked_mul(stride, rows, &total) || total > SIZE_MAX) return false;
    *out = (size_t)total;  // padding after the last row included: callers allocate this much
    return true;
}

// Per-context scratch for repacked and converted uploads. Kept between uploads up to 16 MB.
#define SCRATCH_MAX ((size_t)1 << 30)
#define SCRATCH_KEEP ((size_t)16 << 20)
static uint8_t *scratch(uint8_t **buf, size_t *cap, size_t need) {
    if (need == 0) need = 1;
    if (need <= *cap) return *buf;
    if (need > SCRATCH_MAX) return NULL;
    free(*buf);
    *buf = malloc(need);
    *cap = *buf ? need : 0;
    return *buf;
}
static void scratch_trim(uint8_t **buf, size_t *cap) {
    if (*cap <= SCRATCH_KEEP) return;
    free(*buf);
    *buf = NULL;
    *cap = 0;
}

static void tex_upload_bytes(CouchGLContext *c, const TexUpload *u, const uint8_t *bytes, size_t len) {
    struct WebGLState *S = c->state;
    const uint8_t *p = NONNULL(bytes);
    switch (u->op) {
        case TEX_IMAGE_2D:
            canvas_native_webgl_tex_image2d((int32_t)u->target, u->level, u->internalformat, u->w, u->h, u->border,
                                            (int32_t)u->format, (int32_t)u->type, p, len, S);
            break;
        case TEX_SUB_IMAGE_2D:
            canvas_native_webgl_tex_sub_image2d(u->target, u->level, u->x, u->y, u->w, u->h, u->format, (int32_t)u->type, p, len, S);
            break;
        case TEX_IMAGE_3D:
            canvas_native_webgl2_tex_image3d(u->target, u->level, u->internalformat, u->w, u->h, u->d, u->border,
                                             u->format, u->type, p, len, S);
            break;
        case TEX_SUB_IMAGE_3D:
            canvas_native_webgl2_tex_sub_image3d(u->target, u->level, u->x, u->y, u->z, u->w, u->h, u->d, u->format,
                                                 u->type, p, len, S);
            break;
    }
}

static bool gLoggedPBOUnpack;

// WebGL2 PIXEL_UNPACK_BUFFER uploads: GL reads the bound buffer and checks its bounds itself.
static void tex_upload_offset(CouchGLContext *c, const TexUpload *u, int64_t offset) {
    struct WebGLState *S = c->state;
    // WebGL 2 §5.35: an offset needs a bound PIXEL_UNPACK_BUFFER (without one GL would read client address `offset`).
    if (is_context_lost(c)) return;  // a lost context ignores commands
    if (!c->unpackBuffer) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    if (tf_buffer_is_bound_indexed(c, c->unpackBuffer)) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    if (offset < 0 || u->w < 0 || u->h < 0 || u->d < 0) { raise_error(c, COUCH_GL_INVALID_VALUE); return; }
    if (c->unpackFlipY || c->unpackPremultiply) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    if (unpack_moves_rows(&c->unpack, tex_is_3d(u))) {
        // CanvasNative cannot pass row length or skips to GL, and the shim cannot repack a buffer GL owns.
        if (!gLoggedPBOUnpack) {
            gLoggedPBOUnpack = true;
            NSLog(@"[CouchKit3D] %s: UNPACK_ROW_LENGTH / IMAGE_HEIGHT / SKIP_* are not supported with a PIXEL_UNPACK_BUFFER; "
                  @"the upload raises INVALID_OPERATION", u->name);
        }
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    switch (u->op) {
        case TEX_IMAGE_2D:
            canvas_native_webgl2_tex_image2d_offset((int32_t)u->target, u->level, u->internalformat, (uint32_t)u->w,
                                                    (uint32_t)u->h, u->border, (int32_t)u->format, (int32_t)u->type,
                                                    (uint64_t)offset, S);
            break;
        case TEX_SUB_IMAGE_2D:
            canvas_native_webgl_tex_sub_image2d_offset(u->target, u->level, u->x, u->y, u->w, u->h, u->format,
                                                       (int32_t)u->type, offset, S);
            break;
        case TEX_IMAGE_3D:
            canvas_native_webgl2_tex_image3d_none(u->target, u->level, u->internalformat, u->w, u->h, u->d, u->border,
                                                  u->format, u->type, (uintptr_t)offset, S);
            break;
        case TEX_SUB_IMAGE_3D:
            canvas_native_webgl2_tex_sub_image3d_none(u->target, u->level, u->x, u->y, u->z, u->w, u->h, u->d, u->format,
                                                      u->type, (uintptr_t)offset, S);
            break;
    }
}

static bool is_array_buffer_view(JSContextRef ctx, JSValueRef v, JSValueRef *exc) {
    if (!JSValueIsObject(ctx, v)) return false;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, v, exc);
    if (t != kJSTypedArrayTypeNone && t != kJSTypedArrayTypeArrayBuffer) return true;
    return t == kJSTypedArrayTypeNone && is_data_view(ctx, (JSObjectRef)v, exc);
}

// ArrayBufferView uploads, checked in WebGL 2's order. `srcOffset` (in elements) was converted first, and the view
// is borrowed last, after the checks that cannot run script.
static void tex_from_view(JSContextRef ctx, CouchGLContext *c, const TexUpload *u, JSValueRef v, uint64_t srcOffset,
                          JSValueRef *exc) {
    bool threeD = tex_is_3d(u);
    if (c->unpackBuffer) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }  // WebGL 2 §5.35
    // No view type matches FLOAT_32_UNSIGNED_INT_24_8_REV: texImage* reports the mismatch, texSubImage* the type.
    if (u->type == COUCH_GL_FLOAT_32_UNSIGNED_INT_24_8_REV && unpack_components(u->format)) {
        raise_error(c, c->version >= 2 && !tex_is_sub(u) ? COUCH_GL_INVALID_OPERATION : COUCH_GL_INVALID_ENUM);
        return;
    }
    size_t packed = 0;
    uint32_t err = couch_gl_unpack_byte_length(u->format, u->type, u->w, u->h, u->d, c->unpack.alignment, &packed);
    if (err) { raise_error(c, err); return; }
    // A DataView reports kJSTypedArrayTypeNone; it is rejected here without reading its (possibly throwing) getters.
    if (!couch_gl_view_matches_type(JSValueGetTypedArrayType(ctx, v, NULL), u->type)) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    // WebGL 2 §5.36: flip / premultiply apply to 2D ArrayBufferView uploads only.
    if (threeD && (c->unpackFlipY || c->unpackPremultiply)) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, v, &b, exc)) {
        if (!(exc && *exc)) raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    size_t es = element_size(b.type), count = b.byteLength / es;
    if (srcOffset > count) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    const uint8_t *bytes = b.bytes ? (const uint8_t *)b.bytes + (size_t)srcOffset * es : NULL;
    size_t available = (count - (size_t)srcOffset) * es;
    const CouchGLUnpackParams *p = &c->unpack;
    if ((p->rowLength > 0 && (int64_t)p->skipPixels + u->w > p->rowLength) ||
        (threeD && p->imageHeight > 0 && (int64_t)p->skipRows + u->h > p->imageHeight)) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    CouchGLUnpackLayout layout;
    if (!couch_gl_unpack_layout(u->format, u->type, u->w, u->h, u->d, p, threeD, &layout)) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);  // the pair is known (checked above), so the box overflows
        return;
    }
    if (layout.byteLength > available) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    if (layout.byteLength == 0) { tex_upload_bytes(c, u, NULL, 0); return; }  // an empty box reads nothing
    bool flip = !threeD && c->unpackFlipY;
    if (!flip && !unpack_moves_rows(p, threeD)) { tex_upload_bytes(c, u, bytes, available); return; }
    size_t alloc;
    uint8_t *dst = packed_size(layout.bytesPerPixel, u->w, u->h, u->d, p->alignment, &alloc)
        ? scratch(&c->outScratch, &c->outScratchCap, alloc) : NULL;
    if (!dst) { raise_error(c, COUCH_GL_OUT_OF_MEMORY); return; }
    couch_gl_unpack_repack(bytes, &layout, u->w, u->h, u->d, p->alignment, flip, dst);
    tex_upload_bytes(c, u, dst, alloc);
    scratch_trim(&c->outScratch, &c->outScratchCap);
}

// TexImageSource: everything CouchKit can upload that is not client memory.
typedef struct {
    int32_t width, height;
    double canvasId;       // > 0: pixels live in a CouchKit canvas (image element, canvas element, ImageBitmap)
    JSValueRef data;       // ImageData: straight RGBA8, borrowed last
    bool bitmap;           // ImageBitmap: its own orientation and alpha; the unpack flags do not apply
    bool bitmapPremultiplied;
} TexSource;
typedef enum { SOURCE_OK, SOURCE_NOT_A_SOURCE, SOURCE_UNAVAILABLE, SOURCE_WEBGL_CANVAS, SOURCE_THREW } SourceResult;

static bool instance_of_global(JSContextRef ctx, JSValueRef v, const char *ctorName, JSValueRef *exc) {
    JSValueRef ctor = get_prop(ctx, JSContextGetGlobalObject(ctx), ctorName, exc);
    if (!ctor || !JSValueIsObject(ctx, ctor) || !JSObjectIsConstructor(ctx, (JSObjectRef)ctor)) return false;
    return JSValueIsInstanceOfConstructor(ctx, v, (JSObjectRef)ctor, exc);
}
static bool source_dimension(double v, int32_t *out) {
    if (!(v >= 0) || v > INT32_MAX || v != floor(v)) return false;
    *out = (int32_t)v;
    return true;
}

// Reads the source's identity and size. Getters may run JS here; nothing is borrowed yet.
static SourceResult resolve_source(JSContextRef ctx, JSValueRef v, bool rawColors, TexSource *s, JSValueRef *exc) {
    memset(s, 0, sizeof(*s));
    if (!JSValueIsObject(ctx, v)) return SOURCE_NOT_A_SOURCE;
    JSObjectRef o = (JSObjectRef)v;
    double id = 0, w = NAN, h = NAN;
#define THREW_ (exc && *exc)
    bool isBitmap = instance_of_global(ctx, v, "ImageBitmap", exc);
    if (THREW_) return SOURCE_THREW;
    bool isImage = !isBitmap && instance_of_global(ctx, v, "HTMLImageElement", exc);
    if (THREW_) return SOURCE_THREW;
    if (isBitmap) {
        id = get_number_prop(ctx, o, "_id", exc);
        if (THREW_) return SOURCE_THREW;
        w = get_number_prop(ctx, o, "width", exc);
        if (THREW_) return SOURCE_THREW;
        h = get_number_prop(ctx, o, "height", exc);
        if (THREW_) return SOURCE_THREW;
        JSValueRef premultiplied = get_prop(ctx, o, "__premultiplied", exc);
        if (THREW_) return SOURCE_THREW;
        if (!(id > 0)) return SOURCE_UNAVAILABLE;  // closed
        s->bitmap = true;
        s->bitmapPremultiplied = premultiplied && JSValueToBoolean(ctx, premultiplied);
    } else if (isImage) {
        id = get_number_prop(ctx, o, "__imgId", exc);
        if (THREW_) return SOURCE_THREW;
        if (!(id > 0)) return SOURCE_UNAVAILABLE;  // not loaded, or broken
        if (rawColors) {
            JSValueRef raw = get_prop(ctx, o, "__rawImgId", exc);
            if (THREW_) return SOURCE_THREW;
            if (raw && JSValueIsObject(ctx, raw) && JSObjectIsFunction(ctx, (JSObjectRef)raw)) {
                JSValueRef rid = JSObjectCallAsFunction(ctx, (JSObjectRef)raw, o, 0, NULL, exc);
                if (THREW_) return SOURCE_THREW;
                if (rid && JSValueIsNumber(ctx, rid) && JSValueToNumber(ctx, rid, NULL) > 0) id = JSValueToNumber(ctx, rid, NULL);
            }
        }
        w = get_number_prop(ctx, o, "naturalWidth", exc);
        if (THREW_) return SOURCE_THREW;
        h = get_number_prop(ctx, o, "naturalHeight", exc);
    } else {
        JSValueRef getContext = get_prop(ctx, o, "getContext", exc);
        if (THREW_) return SOURCE_THREW;
        bool isCanvas = getContext && JSValueIsObject(ctx, getContext) && JSObjectIsFunction(ctx, (JSObjectRef)getContext);
        id = get_number_prop(ctx, o, "_id", exc);
        if (THREW_) return SOURCE_THREW;
        if (isCanvas) {
            if (!(id > 0)) return SOURCE_WEBGL_CANVAS;  // CouchKit.canvas3d: not a CouchKit 2D canvas
        } else {
            JSValueRef data = get_prop(ctx, o, "data", exc);
            if (THREW_) return SOURCE_THREW;
            JSTypedArrayType t = data ? JSValueGetTypedArrayType(ctx, data, exc) : kJSTypedArrayTypeNone;
            if (THREW_) return SOURCE_THREW;
            if (t == kJSTypedArrayTypeUint8ClampedArray || t == kJSTypedArrayTypeUint8Array) {
                s->data = data;  // ImageData (or CouchKit.decodeImage's { width, height, data })
                id = 0;
            } else {
                // CouchKit.loadImage's { _id, width, height, complete } handle.
                JSValueRef complete = get_prop(ctx, o, "complete", exc);
                if (THREW_) return SOURCE_THREW;
                if (!(id > 0) || !complete || !JSValueIsBoolean(ctx, complete) || !JSValueToBoolean(ctx, complete))
                    return SOURCE_NOT_A_SOURCE;
            }
        }
        w = get_number_prop(ctx, o, "width", exc);
        if (THREW_) return SOURCE_THREW;
        h = get_number_prop(ctx, o, "height", exc);
    }
    if (THREW_) return SOURCE_THREW;
#undef THREW_
    if (!source_dimension(w, &s->width) || !source_dimension(h, &s->height)) return SOURCE_NOT_A_SOURCE;
    s->canvasId = id;
    return SOURCE_OK;
}

static void noop_deallocator(void *bytes, void *context) { (void)bytes; (void)context; }

// The innermost native object of `self` (the context the call resolved to): it holds the captured canvas reader.
static JSObjectRef native_gl_object(JSContextRef ctx, JSObjectRef self) {
    JSObjectRef o = self;
    for (int depth = 0; o && depth < 16; depth++) {
        if (JSValueIsObjectOfClass(ctx, o, gGLContextClass)) return o;  // either version
        JSValueRef proto = JSObjectGetPrototype(ctx, o);
        o = JSValueIsObject(ctx, proto) ? (JSObjectRef)proto : NULL;
    }
    return NULL;
}
#define CANVAS_READER_KEY "__ckReadCanvasPixels"

// Copies the `w × rows` box at (x, y) of a CouchKit canvas into scratch as RGBA8 through the canvas engine's own
// reader (captured at install, so game code cannot swap it or keep the scratch-backed array).
// 1: read, 0: the canvas no longer holds that box, -1: out of memory or no reader, -2: threw.
static int read_canvas(JSContextRef ctx, CouchGLContext *c, JSObjectRef gl, double id, int32_t x, int32_t y, int32_t w,
                       int32_t rows, bool premultiplied, const uint8_t **out, JSValueRef *exc) {
    uint64_t need;
    if (!checked_mul((uint64_t)w * 4, (uint64_t)rows, &need) || need > SIZE_MAX) return -1;
    JSValueRef reader = gl ? get_prop(ctx, gl, CANVAS_READER_KEY, NULL) : NULL;
    if (!reader || !JSValueIsObject(ctx, reader) || !JSObjectIsFunction(ctx, (JSObjectRef)reader)) return -1;
    uint8_t *buf = scratch(&c->srcScratch, &c->srcScratchCap, (size_t)need);
    if (!buf) return -1;
    JSObjectRef array = JSObjectMakeTypedArrayWithBytesNoCopy(ctx, kJSTypedArrayTypeUint8Array, buf, (size_t)need,
                                                              noop_deallocator, NULL, exc);
    if (!array) return (exc && *exc) ? -2 : -1;
    JSValueRef args[7] = {
        JSValueMakeNumber(ctx, id), array, JSValueMakeNumber(ctx, x), JSValueMakeNumber(ctx, y),
        JSValueMakeNumber(ctx, w), JSValueMakeNumber(ctx, rows), JSValueMakeBoolean(ctx, premultiplied),
    };
    JSValueRef ok = JSObjectCallAsFunction(ctx, (JSObjectRef)reader, NULL, 7, args, exc);
    if (exc && *exc) return -2;
    *out = buf;
    return ok && JSValueToBoolean(ctx, ok) ? 1 : 0;
}

static void throw_source_type_error(JSContextRef ctx, const char *fn, SourceResult r, JSValueRef *exc) {
    char msg[192];
    if (r == SOURCE_WEBGL_CANVAS)
        snprintf(msg, sizeof(msg), "%s: uploading the WebGL canvas itself is not supported; draw into a 2D canvas", fn);
    else
        snprintf(msg, sizeof(msg), "%s: the source is not an ArrayBufferView, ImageData, HTMLImageElement, "
                 "HTMLCanvasElement or ImageBitmap", fn);
    throw_type_error(ctx, msg, exc);
}

// TexImageSource uploads. `sized` is false for the forms that take their size from the source.
static void tex_from_source(JSContextRef ctx, CouchGLContext *c, JSObjectRef gl, TexUpload *u, bool sized,
                            JSValueRef value, JSValueRef *exc) {
    TexSource src;
    SourceResult r = resolve_source(ctx, value, c->unpackColorspace == COUCH_GL_NONE, &src, exc);
    if (r == SOURCE_THREW) return;
    if (r == SOURCE_NOT_A_SOURCE || r == SOURCE_WEBGL_CANVAS) { throw_source_type_error(ctx, u->name, r, exc); return; }
    if (c->unpackBuffer) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }  // WebGL 2 §5.35
    if (r == SOURCE_UNAVAILABLE) { raise_error(c, COUCH_GL_INVALID_VALUE); return; }
    bool threeD = tex_is_3d(u);
    if (c->version < 2) {
        // GL ES 2.0 §3.7.1: an unknown enum is INVALID_ENUM, two known ones that do not combine INVALID_OPERATION.
        if (!webgl1_format(u->format) || !webgl1_type(u->type)) { raise_error(c, COUCH_GL_INVALID_ENUM); return; }
        if (!webgl1_pixel_pair(u->format, u->type)) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }
    }
    if (!sized) { u->w = src.width; u->h = src.height; u->d = 1; }
    if (u->w < 0 || u->h < 0 || u->d < 0) { raise_error(c, COUCH_GL_INVALID_VALUE); return; }
    size_t bpp = couch_gl_image_texel_size(u->format, u->type);
    if (!bpp) {
        // Depth, packed-float and other pairs CouchKit does not convert image pixels to.
        raise_error(c, c->version < 2 || known_pixel_pair(u->format, u->type) ? COUCH_GL_INVALID_OPERATION
                                                                              : COUCH_GL_INVALID_ENUM);
        return;
    }
    // WebGL 2 §5.35: SKIP_PIXELS / SKIP_ROWS pick the box's origin in the source; 3D uploads slice it into images
    // IMAGE_HEIGHT rows apart, SKIP_IMAGES of them skipped. The box must lie inside the source.
    const CouchGLUnpackParams *p = &c->unpack;
    uint64_t imageRows = threeD && p->imageHeight > 0 ? (uint64_t)p->imageHeight : (uint64_t)u->h;
    if (threeD && p->imageHeight > 0 && (uint64_t)p->skipRows + (uint64_t)u->h > imageRows) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    uint64_t skipImageRows = threeD ? (uint64_t)p->skipImages * imageRows : 0;  // < 2^62
    uint64_t span = u->w && u->h && u->d ? ((uint64_t)u->d - 1) * imageRows + (uint64_t)u->h : 0;
    uint64_t y0 = (uint64_t)p->skipRows + skipImageRows;
    if ((uint64_t)p->skipPixels + (uint64_t)u->w > (uint64_t)src.width || y0 > (uint64_t)src.height ||
        span > (uint64_t)src.height - y0) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
        return;
    }
    // UNPACK_FLIP_Y flips the whole source first, then the skips pick the box (as Chromium does): the box's rows
    // sit `y0` rows above the source's bottom edge, read bottom-up.
    bool flip = src.bitmap ? false : c->unpackFlipY;
    uint64_t top = flip ? (uint64_t)src.height - y0 - span : y0;
    size_t alloc;
    if (!packed_size(bpp, u->w, u->h, u->d, p->alignment, &alloc)) { raise_error(c, COUCH_GL_OUT_OF_MEMORY); return; }
    if (span == 0) { tex_upload_bytes(c, u, NULL, 0); return; }

    bool premultiply = src.bitmap ? src.bitmapPremultiplied : c->unpackPremultiply;
    const uint8_t *pixels = NULL;
    size_t srcStride = (size_t)u->w * 4;
    bool srcPremultiplied = premultiply;
    int32_t x0 = p->skipPixels;
    if (src.canvasId > 0) {
        int got = read_canvas(ctx, c, gl, src.canvasId, x0, (int32_t)top, u->w, (int32_t)span, premultiply, &pixels, exc);
        if (got == -2) return;
        if (got < 0) { raise_error(c, COUCH_GL_OUT_OF_MEMORY); return; }
        if (got == 0) { raise_error(c, COUCH_GL_INVALID_VALUE); return; }  // the backing canvas was released
    } else {
        // Borrowed last: nothing runs JS from here to the upload.
        CouchGLBytes b;
        uint64_t need;
        if (!couch_gl_borrow_bytes(ctx, src.data, &b, exc) || !b.bytes ||
            !checked_mul((uint64_t)src.width * 4, (uint64_t)src.height, &need) || b.byteLength < need) {
            if (!(exc && *exc)) raise_error(c, COUCH_GL_INVALID_OPERATION);  // short or detached data
            return;
        }
        srcStride = (size_t)src.width * 4;
        pixels = (const uint8_t *)b.bytes + (size_t)top * srcStride + (size_t)x0 * 4;
        srcPremultiplied = false;
    }
    int32_t alignment = p->alignment;
    bool tight = srcStride == (size_t)u->w * 4 && ((size_t)u->w * 4) % (size_t)alignment == 0;
    if (u->format == COUCH_GL_RGBA && u->type == COUCH_GL_UNSIGNED_BYTE && !flip && srcPremultiplied == premultiply &&
        tight && imageRows == (uint64_t)u->h) {
        tex_upload_bytes(c, u, pixels, alloc);  // the pixels already are the upload
    } else {
        uint8_t *dst = scratch(&c->outScratch, &c->outScratchCap, alloc);
        if (!dst) { raise_error(c, COUCH_GL_OUT_OF_MEMORY); return; }
        size_t imageBytes = alloc / (size_t)u->d;  // h padded rows
        for (int32_t z = 0; z < u->d; z++) {
            // Image z starts z * imageRows rows into the (flipped) source; unflipped, that is below `top` in the
            // read rows; flipped, it ends that far above the read rows' bottom edge.
            uint64_t first = flip ? span - (uint64_t)z * imageRows - (uint64_t)u->h : (uint64_t)z * imageRows;
            couch_gl_convert_rgba8(pixels + (size_t)first * srcStride, srcStride, u->w, u->h,
                                   srcPremultiplied, u->format, u->type, premultiply, flip, alignment,
                                   dst + (size_t)z * imageBytes);
        }
        tex_upload_bytes(c, u, dst, alloc);
        scratch_trim(&c->outScratch, &c->outScratchCap);
    }
    scratch_trim(&c->srcScratch, &c->srcScratchCap);
}

// The sized overloads: (…, pixels | null | pboOffset | source[, srcOffset]) with the source at `idx`.
static void tex_sized(JSContextRef ctx, CouchGLContext *c, JSObjectRef gl, TexUpload *u, size_t argc,
                      const JSValueRef argv[], size_t idx, JSValueRef *exc) {
    JSValueRef v = argv[idx];
    bool webgl2 = c->version >= 2;
    if (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v)) {
        struct WebGLState *S = c->state;
        if (webgl2 && argc > idx + 1) {  // only a non-null ArrayBufferView takes a srcOffset
            char msg[128];
            snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'ArrayBufferView'.", u->name, idx + 1);
            throw_type_error(ctx, msg, exc);
            return;
        }
        if (c->unpackBuffer) { raise_error(c, COUCH_GL_INVALID_OPERATION); return; }  // WebGL 2 §5.35
        if (tex_is_sub(u)) { raise_error(c, COUCH_GL_INVALID_VALUE); return; }  // WebGL: null pixels
        if (u->op == TEX_IMAGE_2D)
            canvas_native_webgl_tex_image2d_none((int32_t)u->target, u->level, u->internalformat, u->w, u->h, u->border,
                                                 (int32_t)u->format, (int32_t)u->type, S);
        else
            canvas_native_webgl2_tex_image3d_none(u->target, u->level, u->internalformat, u->w, u->h, u->d, u->border,
                                                  u->format, u->type, 0, S);
        return;
    }
    if (JSValueIsNumber(ctx, v)) {
        if (!webgl2 || argc > idx + 1) {  // only the ArrayBufferView? overload takes a srcOffset
            char msg[128];
            snprintf(msg, sizeof(msg), "%s: pixels must be an ArrayBufferView%s", u->name, webgl2 ? "" : " or null");
            throw_type_error(ctx, msg, exc);
            return;
        }
        double offset;
        if (!idl_number(ctx, argc, argv, idx, &offset, exc)) return;
        tex_upload_offset(c, u, idl_i64(offset));
        return;
    }
    bool view = is_array_buffer_view(ctx, v, exc);
    if (exc && *exc) return;
    if (view) {
        // Converted before the borrow: its valueOf could run JS that detaches the buffer.
        double srcOffset = 0;
        if (webgl2 && argc > idx + 1 && !idl_number(ctx, argc, argv, idx + 1, &srcOffset, exc)) return;
        tex_from_view(ctx, c, u, v, idl_u64(srcOffset), exc);
        return;
    }
    // A bare ArrayBuffer is not an ArrayBufferView, and no overload takes a TexImageSource and a srcOffset.
    if (JSValueGetTypedArrayType(ctx, v, NULL) == kJSTypedArrayTypeArrayBuffer || (webgl2 && argc > idx + 1)) {
        char msg[160];
        snprintf(msg, sizeof(msg), "%s: pixels must be an ArrayBufferView (with an optional srcOffset), null, a "
                 "PIXEL_UNPACK_BUFFER offset or a TexImageSource without srcOffset", u->name);
        throw_type_error(ctx, msg, exc);
        return;
    }
    if (!webgl2) {
        char msg[128];
        snprintf(msg, sizeof(msg), "%s: pixels must be an ArrayBufferView or null", u->name);
        throw_type_error(ctx, msg, exc);
        return;
    }
    tex_from_source(ctx, c, gl, u, true, v, exc);
}

static void throw_arity(JSContextRef ctx, const char *fn, size_t argc, const char *expected, JSValueRef *exc) {
    char msg[160];
    snprintf(msg, sizeof(msg), "%s: no overload takes %zu arguments (expected %s)", fn, argc, expected);
    throw_type_error(ctx, msg, exc);
}

// texImage2D(target, level, internalformat, format, type, source)
// texImage2D(target, level, internalformat, width, height, border, format, type, pixels | pboOffset | source[, srcOffset])
GLFN(texImage2D) {
    STATE();
    TexUpload u = { .op = TEX_IMAGE_2D, .name = "texImage2D", .d = 1 };
    if (argc == 6) {
        u.target = ARGU(0); u.level = ARGI(1); u.internalformat = ARGI(2); u.format = ARGU(3); u.type = ARGU(4);
        tex_from_source(ctx, C_, native_gl_object(ctx, self), &u, false, argv[5], exc);
        UNDEF;
    }
    if (argc < 9) { throw_arity(ctx, u.name, argc, "6 or 9", exc); UNDEF; }
    u.target = ARGU(0); u.level = ARGI(1); u.internalformat = ARGI(2); u.w = ARGI(3); u.h = ARGI(4); u.border = ARGI(5);
    u.format = ARGU(6); u.type = ARGU(7);
    tex_sized(ctx, C_, native_gl_object(ctx, self), &u, argc, argv, 8, exc);
    UNDEF;
}

// texSubImage2D(target, level, x, y, format, type, source)
// texSubImage2D(target, level, x, y, width, height, format, type, pixels | pboOffset | source[, srcOffset])
GLFN(texSubImage2D) {
    STATE();
    TexUpload u = { .op = TEX_SUB_IMAGE_2D, .name = "texSubImage2D", .d = 1 };
    if (argc == 7) {
        u.target = ARGU(0); u.level = ARGI(1); u.x = ARGI(2); u.y = ARGI(3); u.format = ARGU(4); u.type = ARGU(5);
        tex_from_source(ctx, C_, native_gl_object(ctx, self), &u, false, argv[6], exc);
        UNDEF;
    }
    if (argc < 9) { throw_arity(ctx, u.name, argc, "7 or 9", exc); UNDEF; }
    u.target = ARGU(0); u.level = ARGI(1); u.x = ARGI(2); u.y = ARGI(3); u.w = ARGI(4); u.h = ARGI(5);
    u.format = ARGU(6); u.type = ARGU(7);
    tex_sized(ctx, C_, native_gl_object(ctx, self), &u, argc, argv, 8, exc);
    UNDEF;
}

// MARK: - Framebuffers & renderbuffers

static void track_fbo_attachment(CouchGLContext *c, uint32_t target, uint32_t attachment,
                                 uint32_t expectedType, uint32_t objName, JSValueRef objArg) {
    if (!is_valid_framebuffer_target(c, target) || !is_valid_user_fbo_attachment(c, attachment)) return;
    uint32_t boundFb = (target == COUCH_GL_READ_FRAMEBUFFER) ? c->readFramebuffer : c->drawFramebuffer;
    if (!boundFb) return;
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(c->state)) return;
    GLenum queryAtt = (attachment == COUCH_GL_DEPTH_STENCIL_ATTACHMENT) ? GL_DEPTH_ATTACHMENT : (GLenum)attachment;
    GLint actualType = GL_NONE, actualName = 0;
    glGetFramebufferAttachmentParameteriv(target, queryAtt, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &actualType);
    if (objName == 0) {
        if (actualType != GL_NONE) return;
    } else {
        if ((uint32_t)actualType != expectedType) return;
        glGetFramebufferAttachmentParameteriv(target, queryAtt, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &actualName);
        if ((uint32_t)actualName != objName) return;
    }
#else
    (void)expectedType;
#endif
    JSValueRef ref = objName ? objArg : NULL;
    if (attachment == COUCH_GL_DEPTH_STENCIL_ATTACHMENT) {
        obj_track_call(c, 11, boundFb, COUCH_GL_DEPTH_ATTACHMENT, ref);
        obj_track_call(c, 11, boundFb, COUCH_GL_STENCIL_ATTACHMENT, ref);
    } else {
        obj_track_call(c, 11, boundFb, attachment, ref);
    }
}

GLFN(createFramebuffer) {
    STATE_NULL();
    return wrap_object(ctx, gFramebufferClass, canvas_native_webgl_create_framebuffer(S));
}
GLFN(bindFramebuffer) {
    STATE();
    uint32_t target = ARGU(0), fb = UNWRAP(1, gFramebufferClass);
    if (is_context_lost(C_)) UNDEF;
    // Reject invalid targets before calling CanvasNative: on Apple, bind_frame_buffer(target, 0) ignores
    // target and binds GL_FRAMEBUFFER to the default FBO, which would clobber split bindings on an invalid target.
    if (!is_valid_framebuffer_target(C_, target)) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    bind_framebuffer_native(C_, target, fb);
    track_bind_framebuffer(C_, target, fb);
    UNDEF;
}
GLFN(deleteFramebuffer) {
    STATE();
    uint32_t fb = UNWRAP(0, gFramebufferClass);
    if (is_context_lost(C_)) UNDEF;
    bool wasDraw = fb && C_->drawFramebuffer == fb, wasRead = fb && C_->readFramebuffer == fb;
    canvas_native_webgl_delete_framebuffer(fb, S);
    track_delete_framebuffer(C_, fb);
    // GL falls back to framebuffer 0, which is not the canvas here: rebind CanvasNative's default framebuffer
    // on only the target(s) that held `fb`, preserving the opposite split binding.
    if (wasDraw || wasRead)
        bind_framebuffer_native(C_, wasDraw && wasRead ? COUCH_GL_FRAMEBUFFER
                                    : wasDraw ? COUCH_GL_DRAW_FRAMEBUFFER : COUCH_GL_READ_FRAMEBUFFER, 0);
    invalidate(ctx, argc, argv, 0, gFramebufferClass);
    UNDEF;
}
GLFN(framebufferTexture2D) {
    STATE();
    uint32_t target = ARGU(0), attachment = ARGU(1), textarget = ARGU(2), tex = UNWRAP(3, gTextureClass);
    int32_t level = ARGI(4);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_framebuffer_texture2d(target, attachment, textarget, tex, level, S);
    track_fbo_attachment(C_, target, attachment, 0x1702 /* GL_TEXTURE */, tex, argc > 3 ? argv[3] : NULL);
    UNDEF;
}
GLFN(framebufferRenderbuffer) {
    STATE();
    uint32_t target = ARGU(0), attachment = ARGU(1), rbtarget = ARGU(2), rb = UNWRAP(3, gRenderbufferClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_framebuffer_renderbuffer(target, attachment, rbtarget, rb, S);
    track_fbo_attachment(C_, target, attachment, 0x8D41 /* GL_RENDERBUFFER */, rb, argc > 3 ? argv[3] : NULL);
    UNDEF;
}
GLFN(checkFramebufferStatus) {
    STATE_RAW();
    if (is_context_lost(C_)) return JSValueMakeNumber(ctx, 0);
    return JSValueMakeNumber(ctx, canvas_native_webgl_check_frame_buffer_status(ARGU(0), S));
}
GLFN(createRenderbuffer) {
    STATE_NULL();
    return wrap_object(ctx, gRenderbufferClass, canvas_native_webgl_create_renderbuffer(S));
}
GLFN(bindRenderbuffer) { STATE(); canvas_native_webgl_bind_render_buffer(ARGU(0), UNWRAP(1, gRenderbufferClass), S); UNDEF; }
GLFN(deleteRenderbuffer) {
    STATE();
    uint32_t rb = UNWRAP(0, gRenderbufferClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_delete_renderbuffer(rb, S);
    if (rb) obj_track_call(C_, 3, COUCH_GL_HANDLE_RENDERBUFFER, rb, NULL);
    invalidate(ctx, argc, argv, 0, gRenderbufferClass);
    UNDEF;
}
GLFN(renderbufferStorage) { STATE(); canvas_native_webgl_renderbuffer_storage(ARGU(0), ARGU(1), ARGI(2), ARGI(3), S); UNDEF; }

// MARK: - Inspection getters, is*, validateProgram

GLFN(validateProgram) {
    STATE();
    if (!require_args(ctx, argc, 1, "validateProgram", exc)) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gProgramClass)) {
        throw_type_error(ctx, "validateProgram: parameter 1 is not of type 'WebGLProgram'.", exc);
        UNDEF;
    }
    int64_t program = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]), COUCH_GL_HANDLE_PROGRAM,
                                   C_->serial, &program)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF;
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF;
    }
    canvas_native_webgl_validate_program((uint32_t)program, S);
    UNDEF;
}

GLFN(getAttachedShaders) {
    STATE_RAW();
    if (!require_args(ctx, argc, 1, "getAttachedShaders", exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gProgramClass)) {
        throw_type_error(ctx, "getAttachedShaders: parameter 1 is not of type 'WebGLProgram'.", exc);
        return JSValueMakeNull(ctx);
    }
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    int64_t program = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]), COUCH_GL_HANDLE_PROGRAM,
                                   C_->serial, &program)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); return JSValueMakeNull(ctx);
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    GLint count = 0;
    glGetProgramiv((GLuint)program, GL_ATTACHED_SHADERS, &count);
    if (count <= 0) return JSObjectMakeArray(ctx, 0, NULL, exc);
    GLuint stackIds[16];
    GLuint *ids = count <= 16 ? stackIds : malloc((size_t)count * sizeof(GLuint));
    if (!ids) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); return JSValueMakeNull(ctx); }
    GLsizei actual = 0;
    glGetAttachedShaders((GLuint)program, count, &actual, ids);
    JSValueRef stackVals[16];
    JSValueRef *vals = actual <= 16 ? stackVals : malloc((size_t)actual * sizeof(JSValueRef));
    if (!vals) {
        if (ids != stackIds) free(ids);
        raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
        return JSValueMakeNull(ctx);
    }
    size_t outCount = 0;
    for (GLsizei i = 0; i < actual; i++) {
        JSValueRef sh = obj_track_invoke(ctx, C_, 10, (uint32_t)program, ids[i], NULL, 0);
        if (sh && !JSValueIsNull(ctx, sh)) vals[outCount++] = sh;
    }
    JSValueRef arr = JSObjectMakeArray(ctx, outCount, vals, exc);
    if (vals != stackVals) free(vals);
    if (ids != stackIds) free(ids);
    return arr;
#else
    struct U32Buffer *buf = canvas_native_webgl_get_attached_shaders((uint32_t)program, S);
    if (!buf) return JSValueMakeNull(ctx);
    size_t len = canvas_native_u32_buffer_get_length(buf);
    const uint32_t *names = canvas_native_u32_buffer_get_bytes(buf);
    JSValueRef stackVals[16];
    JSValueRef *vals = len <= 16 ? stackVals : malloc(len * sizeof(JSValueRef));
    if (!vals) {
        canvas_native_u32_buffer_release(buf);
        raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
        return JSValueMakeNull(ctx);
    }
    size_t outCount = 0;
    for (size_t i = 0; i < len; i++) {
        JSValueRef sh = obj_track_invoke(ctx, C_, 10, (uint32_t)program, names[i], NULL, 0);
        if (sh && !JSValueIsNull(ctx, sh)) vals[outCount++] = sh;
    }
    JSValueRef arr = JSObjectMakeArray(ctx, outCount, vals, exc);
    if (vals != stackVals) free(vals);
    canvas_native_u32_buffer_release(buf);
    return arr;
#endif
}

GLFN(getUniform) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getUniform", exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gProgramClass)) {
        throw_type_error(ctx, "getUniform: parameter 1 is not of type 'WebGLProgram'.", exc);
        return JSValueMakeNull(ctx);
    }
    if (!JSValueIsObjectOfClass(ctx, argv[1], gUniformLocationClass)) {
        throw_type_error(ctx, "getUniform: parameter 2 is not of type 'WebGLUniformLocation'.", exc);
        return JSValueMakeNull(ctx);
    }
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    int64_t program = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]), COUCH_GL_HANDLE_PROGRAM,
                                   C_->serial, &program)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); return JSValueMakeNull(ctx);
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); return JSValueMakeNull(ctx);
    }
    double locId = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]);
    int64_t loc = -1;
    uint32_t locProg = 0, locGen = 0;
    if (!couch_gl_handle_get_meta(locId, COUCH_GL_HANDLE_UNIFORM_LOCATION, C_->serial, &loc, &locProg, &locGen) ||
        loc < 0 || locProg != (uint32_t)program || locGen != program_link_gen(C_, (uint32_t)program)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    GLint linked = GL_FALSE;
    glGetProgramiv((GLuint)program, GL_LINK_STATUS, &linked);
    if (!linked) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    GLint activeCount = 0, maxLen = 0;
    glGetProgramiv((GLuint)program, GL_ACTIVE_UNIFORMS, &activeCount);
    glGetProgramiv((GLuint)program, GL_ACTIVE_UNIFORM_MAX_LENGTH, &maxLen);
    if (activeCount <= 0 || maxLen <= 0) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    size_t nameCap = (size_t)maxLen + 1;
    size_t idxCap = nameCap + 24;
    char nameStack[256], idxStack[288];
    char *nameBuf = nameCap <= sizeof(nameStack) ? nameStack : malloc(nameCap);
    char *idxBuf = idxCap <= sizeof(idxStack) ? idxStack : malloc(idxCap);
    if (!nameBuf || !idxBuf) {
        if (nameBuf && nameBuf != nameStack) free(nameBuf);
        if (idxBuf && idxBuf != idxStack) free(idxBuf);
        raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
        return JSValueMakeNull(ctx);
    }
    GLenum foundType = 0;
    bool found = false;
    for (GLint i = 0; i < activeCount && !found; i++) {
        GLsizei nameLen = 0;
        GLint size = 0;
        GLenum type = 0;
        nameBuf[0] = '\0';
        glGetActiveUniform((GLuint)program, (GLuint)i, (GLsizei)nameCap, &nameLen, &size, &type, nameBuf);
        if (nameLen <= 0) continue;
        if (glGetUniformLocation((GLuint)program, nameBuf) == (GLint)loc) {
            foundType = type;
            found = true;
            break;
        }
        if (size > 1) {
            size_t baseLen = (size_t)nameLen;
            if (baseLen >= 3 && memcmp(nameBuf + baseLen - 3, "[0]", 3) == 0) baseLen -= 3;
            for (GLint k = 1; k < size; k++) {
                int w = snprintf(idxBuf, idxCap, "%.*s[%d]", (int)baseLen, nameBuf, k);
                if (w > 0 && (size_t)w < idxCap && glGetUniformLocation((GLuint)program, idxBuf) == (GLint)loc) {
                    foundType = type;
                    found = true;
                    break;
                }
            }
        }
    }
    if (nameBuf != nameStack) free(nameBuf);
    if (idxBuf != idxStack) free(idxBuf);
    if (!found) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    switch (foundType) {
        case GL_FLOAT: {
            GLfloat v = 0;
            glGetUniformfv((GLuint)program, (GLint)loc, &v);
            return JSValueMakeNumber(ctx, (double)v);
        }
        case GL_FLOAT_VEC2: case GL_FLOAT_VEC3: case GL_FLOAT_VEC4:
        case GL_FLOAT_MAT2: case GL_FLOAT_MAT3: case GL_FLOAT_MAT4:
        case GL_FLOAT_MAT2x3: case GL_FLOAT_MAT2x4: case GL_FLOAT_MAT3x2:
        case GL_FLOAT_MAT3x4: case GL_FLOAT_MAT4x2: case GL_FLOAT_MAT4x3: {
            size_t n = 4;
            switch (foundType) {
                case GL_FLOAT_VEC2: n = 2; break;
                case GL_FLOAT_VEC3: n = 3; break;
                case GL_FLOAT_VEC4: case GL_FLOAT_MAT2: n = 4; break;
                case GL_FLOAT_MAT2x3: case GL_FLOAT_MAT3x2: n = 6; break;
                case GL_FLOAT_MAT2x4: case GL_FLOAT_MAT4x2: n = 8; break;
                case GL_FLOAT_MAT3: n = 9; break;
                case GL_FLOAT_MAT3x4: case GL_FLOAT_MAT4x3: n = 12; break;
                case GL_FLOAT_MAT4: n = 16; break;
                default: break;
            }
            GLfloat v[16] = {0};
            glGetUniformfv((GLuint)program, (GLint)loc, v);
            return typed_array_copy(ctx, kJSTypedArrayTypeFloat32Array, v, n, sizeof(float), exc);
        }
        case GL_INT:
        case GL_SAMPLER_2D: case GL_SAMPLER_CUBE:
        case GL_SAMPLER_3D: case GL_SAMPLER_2D_ARRAY:
        case GL_SAMPLER_2D_SHADOW: case GL_SAMPLER_2D_ARRAY_SHADOW: case GL_SAMPLER_CUBE_SHADOW:
        case GL_INT_SAMPLER_2D: case GL_INT_SAMPLER_3D: case GL_INT_SAMPLER_CUBE: case GL_INT_SAMPLER_2D_ARRAY:
        case GL_UNSIGNED_INT_SAMPLER_2D: case GL_UNSIGNED_INT_SAMPLER_3D:
        case GL_UNSIGNED_INT_SAMPLER_CUBE: case GL_UNSIGNED_INT_SAMPLER_2D_ARRAY: {
            GLint v = 0;
            glGetUniformiv((GLuint)program, (GLint)loc, &v);
            return JSValueMakeNumber(ctx, (double)v);
        }
        case GL_INT_VEC2: case GL_INT_VEC3: case GL_INT_VEC4: {
            size_t n = foundType == GL_INT_VEC2 ? 2 : (foundType == GL_INT_VEC3 ? 3 : 4);
            GLint v[4] = {0};
            glGetUniformiv((GLuint)program, (GLint)loc, v);
            return typed_array_copy(ctx, kJSTypedArrayTypeInt32Array, v, n, sizeof(int32_t), exc);
        }
        case GL_UNSIGNED_INT: {
            if (C_->version >= 2) {
                GLuint v = 0;
                glGetUniformuiv((GLuint)program, (GLint)loc, &v);
                return JSValueMakeNumber(ctx, (double)v);
            }
            GLint v = 0;
            glGetUniformiv((GLuint)program, (GLint)loc, &v);
            return JSValueMakeNumber(ctx, (double)(uint32_t)v);
        }
        case GL_UNSIGNED_INT_VEC2: case GL_UNSIGNED_INT_VEC3: case GL_UNSIGNED_INT_VEC4: {
            size_t n = foundType == GL_UNSIGNED_INT_VEC2 ? 2 : (foundType == GL_UNSIGNED_INT_VEC3 ? 3 : 4);
            GLuint v[4] = {0};
            if (C_->version >= 2) glGetUniformuiv((GLuint)program, (GLint)loc, v);
            return typed_array_copy(ctx, kJSTypedArrayTypeUint32Array, v, n, sizeof(uint32_t), exc);
        }
        case GL_BOOL: {
            GLint v = 0;
            glGetUniformiv((GLuint)program, (GLint)loc, &v);
            return JSValueMakeBoolean(ctx, v != 0);
        }
        case GL_BOOL_VEC2: case GL_BOOL_VEC3: case GL_BOOL_VEC4: {
            size_t n = foundType == GL_BOOL_VEC2 ? 2 : (foundType == GL_BOOL_VEC3 ? 3 : 4);
            GLint v[4] = {0};
            glGetUniformiv((GLuint)program, (GLint)loc, v);
            JSValueRef items[4];
            for (size_t k = 0; k < n; k++) items[k] = JSValueMakeBoolean(ctx, v[k] != 0);
            return JSObjectMakeArray(ctx, n, items, exc);
        }
        default:
            return JSValueMakeNull(ctx);
    }
#else
    return take_result(ctx, canvas_native_webgl_get_uniform((uint32_t)program, (int32_t)loc, S), exc);
#endif
}

GLFN(getVertexAttrib) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getVertexAttrib", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(indexArg, 0);
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t index = idl_u32(indexArg), pname = idl_u32(pnameArg);
    if (index >= C_->attribLimit) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    switch (pname) {
        case 0x889F: { // VERTEX_ATTRIB_ARRAY_BUFFER_BINDING
            GLint buf = 0;
            glGetVertexAttribiv(index, GL_VERTEX_ATTRIB_ARRAY_BUFFER_BINDING, &buf);
            if (!buf) return JSValueMakeNull(ctx);
            return obj_track_invoke(ctx, C_, 14, C_->vertexArray, index, NULL, (uint32_t)buf);
        }
        case 0x8622: // VERTEX_ATTRIB_ARRAY_ENABLED
        case 0x886A: { // VERTEX_ATTRIB_ARRAY_NORMALIZED
            GLint val = 0;
            glGetVertexAttribiv(index, (GLenum)pname, &val);
            return JSValueMakeBoolean(ctx, val != 0);
        }
        case 0x8623: // VERTEX_ATTRIB_ARRAY_SIZE
        case 0x8624: { // VERTEX_ATTRIB_ARRAY_STRIDE
            GLint val = 0;
            glGetVertexAttribiv(index, (GLenum)pname, &val);
            return JSValueMakeNumber(ctx, (double)val);
        }
        case 0x8625: { // VERTEX_ATTRIB_ARRAY_TYPE
            GLint val = 0;
            glGetVertexAttribiv(index, GL_VERTEX_ATTRIB_ARRAY_TYPE, &val);
            return JSValueMakeNumber(ctx, (double)(uint32_t)val);
        }
        case 0x88FD: { // VERTEX_ATTRIB_ARRAY_INTEGER (WebGL 2)
            if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
            GLint val = 0;
            glGetVertexAttribiv(index, GL_VERTEX_ATTRIB_ARRAY_INTEGER, &val);
            return JSValueMakeBoolean(ctx, val != 0);
        }
        case 0x88FE: { // VERTEX_ATTRIB_ARRAY_DIVISOR (WebGL 2)
            if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
            GLint val = 0;
            glGetVertexAttribiv(index, GL_VERTEX_ATTRIB_ARRAY_DIVISOR, &val);
            return JSValueMakeNumber(ctx, (double)(uint32_t)val);
        }
        case 0x8626: { // CURRENT_VERTEX_ATTRIB
            uint8_t kind = C_->version >= 2 ? C_->currentAttribType[index] : 0;
            if (kind == 1) {
                GLint v[4] = {0, 0, 0, 1};
                glGetVertexAttribIiv(index, GL_CURRENT_VERTEX_ATTRIB, v);
                return typed_array_copy(ctx, kJSTypedArrayTypeInt32Array, v, 4, sizeof(int32_t), exc);
            }
            if (kind == 2) {
                GLuint v[4] = {0, 0, 0, 1};
                glGetVertexAttribIuiv(index, GL_CURRENT_VERTEX_ATTRIB, v);
                return typed_array_copy(ctx, kJSTypedArrayTypeUint32Array, v, 4, sizeof(uint32_t), exc);
            }
            GLfloat v[4] = {0.0f, 0.0f, 0.0f, 1.0f};
            glGetVertexAttribfv(index, GL_CURRENT_VERTEX_ATTRIB, v);
            return typed_array_copy(ctx, kJSTypedArrayTypeFloat32Array, v, 4, sizeof(float), exc);
        }
        default:
            raise_error(C_, COUCH_GL_INVALID_ENUM);
            return JSValueMakeNull(ctx);
    }
#else
    return take_result(ctx, canvas_native_webgl_get_vertex_attrib(index, pname, S), exc);
#endif
}

GLFN(getVertexAttribOffset) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getVertexAttribOffset", exc)) return JSValueMakeNumber(ctx, 0);
    IDL_NUM(indexArg, 0);
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNumber(ctx, 0);
    uint32_t index = idl_u32(indexArg), pname = idl_u32(pnameArg);
    if (index >= C_->attribLimit) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNumber(ctx, 0);
    }
    if (pname != 0x8645 /* VERTEX_ATTRIB_ARRAY_POINTER */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNumber(ctx, 0);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNumber(ctx, 0);
    void *ptr = NULL;
    glGetVertexAttribPointerv(index, GL_VERTEX_ATTRIB_ARRAY_POINTER, &ptr);
    return JSValueMakeNumber(ctx, (double)(uintptr_t)ptr);
#else
    return JSValueMakeNumber(ctx, (double)canvas_native_webgl_get_vertex_attrib_offset(index, pname, S));
#endif
}

static uint32_t buffer_target_binding_pname(const CouchGLContext *c, uint32_t target) {
    switch (target) {
        case 0x8892: return 0x8894; // ARRAY_BUFFER
        case 0x8893: return 0x8895; // ELEMENT_ARRAY_BUFFER
        case 0x8F36: case 0x8F37: return c->version >= 2 ? target : 0; // COPY_READ / COPY_WRITE
        case 0x88EB: return c->version >= 2 ? 0x88ED : 0; // PIXEL_PACK_BUFFER
        case 0x88EC: return c->version >= 2 ? 0x88EF : 0; // PIXEL_UNPACK_BUFFER
        case 0x8A11: return c->version >= 2 ? 0x8A28 : 0; // UNIFORM_BUFFER
        case 0x8C8E: return c->version >= 2 ? 0x8C8F : 0; // TRANSFORM_FEEDBACK_BUFFER
        default: return 0;
    }
}

GLFN(getBufferParameter) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getBufferParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0);
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), pname = idl_u32(pnameArg);
    uint32_t bindingPname = buffer_target_binding_pname(C_, target);
    if (!bindingPname || (pname != 0x8764 /* BUFFER_SIZE */ && pname != 0x8765 /* BUFFER_USAGE */)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    GLint bound = 0;
    glGetIntegerv((GLenum)bindingPname, &bound);
    if (!bound) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    if (pname == GL_BUFFER_SIZE && C_->version >= 2) {
        GLint64 size64 = 0;
        glGetBufferParameteri64v((GLenum)target, GL_BUFFER_SIZE, &size64);
        return JSValueMakeNumber(ctx, (double)size64);
    }
    GLint val = 0;
    glGetBufferParameteriv((GLenum)target, (GLenum)pname, &val);
    return JSValueMakeNumber(ctx, pname == GL_BUFFER_USAGE ? (double)(uint32_t)val : (double)val);
#else
    return JSValueMakeNumber(ctx, (double)canvas_native_webgl_get_buffer_parameter(target, pname, S));
#endif
}

GLFN(getRenderbufferParameter) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "getRenderbufferParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0);
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), pname = idl_u32(pnameArg);
    bool validPname = false;
    switch (pname) {
        case 0x8D42: case 0x8D43: case 0x8D44: // WIDTH, HEIGHT, INTERNAL_FORMAT
        case 0x8D50: case 0x8D51: case 0x8D52: // RED/GREEN/BLUE_SIZE
        case 0x8D53: case 0x8D54: case 0x8D55: // ALPHA/DEPTH/STENCIL_SIZE
            validPname = true;
            break;
        case 0x8CAB: // RENDERBUFFER_SAMPLES (WebGL 2)
            validPname = C_->version >= 2;
            break;
        default: break;
    }
    if (target != 0x8D41 /* RENDERBUFFER */ || !validPname) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    GLint bound = 0;
    glGetIntegerv(GL_RENDERBUFFER_BINDING, &bound);
    if (!bound) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    GLint val = 0;
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, (GLenum)pname, &val);
    return JSValueMakeNumber(ctx, pname == GL_RENDERBUFFER_INTERNAL_FORMAT ? (double)(uint32_t)val : (double)val);
#else
    return JSValueMakeNumber(ctx, (double)canvas_native_webgl_get_renderbuffer_parameter(target, pname, S));
#endif
}

GLFN(getFramebufferAttachmentParameter) {
    STATE_RAW();
    if (!require_args(ctx, argc, 3, "getFramebufferAttachmentParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0);
    IDL_NUM(attachArg, 1);
    IDL_NUM(pnameArg, 2);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), attachment = idl_u32(attachArg), pname = idl_u32(pnameArg);
    if (!is_valid_framebuffer_target(C_, target)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    uint32_t boundFb = (target == COUCH_GL_READ_FRAMEBUFFER) ? C_->readFramebuffer : C_->drawFramebuffer;
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    if (boundFb == 0) {
        if (C_->version < 2) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            return JSValueMakeNull(ctx);
        }
        GLenum nativeAtt = 0;
        switch (attachment) {
            case COUCH_GL_BACK: nativeAtt = C_->defaultFramebuffer ? GL_COLOR_ATTACHMENT0 : GL_BACK; break;
            case COUCH_GL_DEPTH: nativeAtt = C_->defaultFramebuffer ? GL_DEPTH_ATTACHMENT : GL_DEPTH; break;
            case COUCH_GL_STENCIL: nativeAtt = C_->defaultFramebuffer ? GL_STENCIL_ATTACHMENT : GL_STENCIL; break;
            default: {
                // ES 3.0.6 §6.1.13: FBO attachment tokens on the default framebuffer are INVALID_OPERATION;
                // unrecognized tokens are INVALID_ENUM.
                bool isFboToken = attachment == COUCH_GL_DEPTH_ATTACHMENT ||
                                  attachment == COUCH_GL_STENCIL_ATTACHMENT ||
                                  attachment == COUCH_GL_DEPTH_STENCIL_ATTACHMENT ||
                                  (attachment >= COUCH_GL_COLOR_ATTACHMENT0 && attachment <= 0x8CFF);
                raise_error(C_, isFboToken ? COUCH_GL_INVALID_OPERATION : COUCH_GL_INVALID_ENUM);
                return JSValueMakeNull(ctx);
            }
        }
        GLint objType = GL_NONE;
        glGetFramebufferAttachmentParameteriv((GLenum)target, nativeAtt, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &objType);
        switch (pname) {
            case GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE:
                return JSValueMakeNumber(ctx, (double)(objType == GL_NONE ? GL_NONE : GL_FRAMEBUFFER_DEFAULT));
            case GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME:
                if (objType != GL_NONE) raise_error(C_, COUCH_GL_INVALID_ENUM);
                return JSValueMakeNull(ctx);
            case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL:
            case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE:
            case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER:
                raise_error(C_, objType == GL_NONE ? COUCH_GL_INVALID_OPERATION : COUCH_GL_INVALID_ENUM);
                return JSValueMakeNull(ctx);
            case GL_FRAMEBUFFER_ATTACHMENT_COLOR_ENCODING:
            case GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE:
            case GL_FRAMEBUFFER_ATTACHMENT_RED_SIZE:
            case GL_FRAMEBUFFER_ATTACHMENT_GREEN_SIZE:
            case GL_FRAMEBUFFER_ATTACHMENT_BLUE_SIZE:
            case GL_FRAMEBUFFER_ATTACHMENT_ALPHA_SIZE:
            case GL_FRAMEBUFFER_ATTACHMENT_DEPTH_SIZE:
            case GL_FRAMEBUFFER_ATTACHMENT_STENCIL_SIZE: {
                if (objType == GL_NONE) {
                    raise_error(C_, COUCH_GL_INVALID_OPERATION);
                    return JSValueMakeNull(ctx);
                }
                GLint val = 0;
                glGetFramebufferAttachmentParameteriv((GLenum)target, nativeAtt, (GLenum)pname, &val);
                bool isEnum = pname == GL_FRAMEBUFFER_ATTACHMENT_COLOR_ENCODING ||
                              pname == GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE;
                return JSValueMakeNumber(ctx, isEnum ? (double)(uint32_t)val : (double)val);
            }
            default:
                raise_error(C_, COUCH_GL_INVALID_ENUM);
                return JSValueMakeNull(ctx);
        }
    }
    if (!is_valid_user_fbo_attachment(C_, attachment)) {
        // ES 3.0.6 §6.1.13: on WebGL 2, BACK/DEPTH/STENCIL or COLOR_ATTACHMENTi >= MAX_COLOR_ATTACHMENTS is INVALID_OPERATION.
        bool isWebGL2Op = C_->version >= 2 && (attachment == COUCH_GL_BACK || attachment == COUCH_GL_DEPTH ||
                                               attachment == COUCH_GL_STENCIL ||
                                               (attachment >= COUCH_GL_COLOR_ATTACHMENT0 && attachment <= 0x8CFF));
        raise_error(C_, isWebGL2Op ? COUCH_GL_INVALID_OPERATION : COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    bool validPname = false;
    switch (pname) {
        case GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE:
        case GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME:
        case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL:
        case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE:
            validPname = true;
            break;
        case GL_FRAMEBUFFER_ATTACHMENT_COLOR_ENCODING:
        case GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE:
        case GL_FRAMEBUFFER_ATTACHMENT_RED_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_GREEN_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_BLUE_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_ALPHA_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_DEPTH_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_STENCIL_SIZE:
        case GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER:
            validPname = C_->version >= 2;
            break;
        default: break;
    }
    if (!validPname) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    GLenum queryAtt = (GLenum)attachment;
    if (attachment == COUCH_GL_DEPTH_STENCIL_ATTACHMENT) {
        GLint dType = GL_NONE, sType = GL_NONE, dName = 0, sName = 0;
        glGetFramebufferAttachmentParameteriv((GLenum)target, GL_DEPTH_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &dType);
        glGetFramebufferAttachmentParameteriv((GLenum)target, GL_STENCIL_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &sType);
        if (dType != GL_NONE)
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_DEPTH_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &dName);
        if (sType != GL_NONE)
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_STENCIL_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &sName);
        bool sameImage = (dType == sType) && (dType == GL_NONE || dName == sName);
        if (sameImage && dType == GL_TEXTURE) {
            GLint dLevel = 0, sLevel = 0, dFace = 0, sFace = 0;
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_DEPTH_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL, &dLevel);
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_STENCIL_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL, &sLevel);
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_DEPTH_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE, &dFace);
            glGetFramebufferAttachmentParameteriv((GLenum)target, GL_STENCIL_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE, &sFace);
            if (dLevel != sLevel || dFace != sFace) sameImage = false;
            if (sameImage && C_->version >= 2) {
                GLint dLayer = 0, sLayer = 0;
                glGetFramebufferAttachmentParameteriv((GLenum)target, GL_DEPTH_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER, &dLayer);
                glGetFramebufferAttachmentParameteriv((GLenum)target, GL_STENCIL_ATTACHMENT, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER, &sLayer);
                if (dLayer != sLayer) sameImage = false;
            }
        }
        if (!sameImage) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            return JSValueMakeNull(ctx);
        }
        if (pname == GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            return JSValueMakeNull(ctx);
        }
        // ES 2.0 does not accept GL_DEPTH_STENCIL_ATTACHMENT directly; depth & stencil are identical here.
        if (C_->version < 2) queryAtt = GL_DEPTH_ATTACHMENT;
    }
    GLint objType = GL_NONE;
    glGetFramebufferAttachmentParameteriv((GLenum)target, queryAtt, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &objType);
    if (pname == GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE) {
        return JSValueMakeNumber(ctx, (double)(uint32_t)objType);
    }
    if (pname == GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME) {
        if (objType == GL_NONE) {
            if (C_->version < 2) raise_error(C_, COUCH_GL_INVALID_ENUM);
            return JSValueMakeNull(ctx);
        }
        GLint objName = 0;
        glGetFramebufferAttachmentParameteriv((GLenum)target, queryAtt, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &objName);
        if (!objName) return JSValueMakeNull(ctx);
        int kind = objType == GL_TEXTURE ? COUCH_GL_HANDLE_TEXTURE : COUCH_GL_HANDLE_RENDERBUFFER;
        return obj_track_invoke(ctx, C_, 12, (uint32_t)kind, (uint32_t)objName, JSValueMakeNumber(ctx, boundFb), attachment);
    }
    if (pname == GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL ||
        pname == GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE ||
        pname == GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER) {
        if (objType != GL_TEXTURE) {
            raise_error(C_, C_->version < 2 ? COUCH_GL_INVALID_ENUM : COUCH_GL_INVALID_OPERATION);
            return JSValueMakeNull(ctx);
        }
        GLint val = 0;
        glGetFramebufferAttachmentParameteriv((GLenum)target, queryAtt, (GLenum)pname, &val);
        return JSValueMakeNumber(ctx, pname == GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE
                                           ? (double)(uint32_t)val : (double)val);
    }
    if (objType == GL_NONE) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    GLint val = 0;
    glGetFramebufferAttachmentParameteriv((GLenum)target, queryAtt, (GLenum)pname, &val);
    bool isEnum = pname == GL_FRAMEBUFFER_ATTACHMENT_COLOR_ENCODING ||
                  pname == GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE;
    return JSValueMakeNumber(ctx, isEnum ? (double)(uint32_t)val : (double)val);
#else
    struct WebGLFramebufferAttachmentParameter *p =
        canvas_native_webgl_get_framebuffer_attachment_parameter(target, attachment, pname, S);
    if (!p) return JSValueMakeNull(ctx);
    JSValueRef out;
    int32_t val = canvas_native_webgl_framebuffer_attachment_parameter_get_value(p);
    if (canvas_native_webgl_framebuffer_attachment_parameter_get_is_texture(p))
        out = obj_track_invoke(ctx, C_, 12, COUCH_GL_HANDLE_TEXTURE, (uint32_t)val, JSValueMakeNumber(ctx, boundFb), attachment);
    else if (canvas_native_webgl_framebuffer_attachment_parameter_get_is_renderbuffer(p))
        out = obj_track_invoke(ctx, C_, 12, COUCH_GL_HANDLE_RENDERBUFFER, (uint32_t)val, JSValueMakeNumber(ctx, boundFb), attachment);
    else
        out = JSValueMakeNumber(ctx, (double)val);
    canvas_native_webgl_framebuffer_attachment_parameter_destroy(p);
    return out;
#endif
}

static JSValueRef is_object_query(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                  JSValueRef *exc, const char *fn, JSClassRef cls, const char *typeName,
                                  int kind, bool webgl2) {
    STATE_RAW();
    if (webgl2 && C_->version < 2) {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s: Illegal invocation", fn);
        throw_type_error(ctx, msg, exc);
        return JSValueMakeBoolean(ctx, false);
    }
    if (!require_args(ctx, argc, 1, fn, exc)) return JSValueMakeBoolean(ctx, false);
    if (JSValueIsNull(ctx, argv[0]) || JSValueIsUndefined(ctx, argv[0])) return JSValueMakeBoolean(ctx, false);
    if (!JSValueIsObjectOfClass(ctx, argv[0], cls)) {
        char msg[128];
        snprintf(msg, sizeof(msg), "%s: parameter 1 is not of type '%s'.", fn, typeName);
        throw_type_error(ctx, msg, exc);
        return JSValueMakeBoolean(ctx, false);
    }
    if (is_context_lost(C_)) return JSValueMakeBoolean(ctx, false);
    int64_t name = 0;
    if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]), kind, C_->serial, &name) !=
        COUCH_GL_HANDLE_LIVE) {
        return JSValueMakeBoolean(ctx, false);
    }
    bool ok = false;
    switch (kind) {
        case COUCH_GL_HANDLE_BUFFER:       ok = canvas_native_webgl_is_buffer((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_FRAMEBUFFER:  ok = canvas_native_webgl_is_framebuffer((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_PROGRAM:      ok = canvas_native_webgl_is_program((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_RENDERBUFFER: ok = canvas_native_webgl_is_renderbuffer((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_SHADER:       ok = canvas_native_webgl_is_shader((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_TEXTURE:      ok = canvas_native_webgl_is_texture((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_VERTEX_ARRAY: ok = canvas_native_webgl2_is_vertex_array((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_SAMPLER:      ok = canvas_native_webgl2_is_sampler((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_QUERY:        ok = canvas_native_webgl2_is_query((uint32_t)name, S); break;
        case COUCH_GL_HANDLE_TRANSFORM_FEEDBACK: ok = canvas_native_webgl2_is_transform_feedback((uint32_t)name, S); break;
        default: break;
    }
    return JSValueMakeBoolean(ctx, ok);
}
GLFN(isBuffer)       { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isBuffer", gBufferClass, "WebGLBuffer", COUCH_GL_HANDLE_BUFFER, false); }
GLFN(isFramebuffer)  { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isFramebuffer", gFramebufferClass, "WebGLFramebuffer", COUCH_GL_HANDLE_FRAMEBUFFER, false); }
GLFN(isProgram)      { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isProgram", gProgramClass, "WebGLProgram", COUCH_GL_HANDLE_PROGRAM, false); }
GLFN(isRenderbuffer) { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isRenderbuffer", gRenderbufferClass, "WebGLRenderbuffer", COUCH_GL_HANDLE_RENDERBUFFER, false); }
GLFN(isShader)       { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isShader", gShaderClass, "WebGLShader", COUCH_GL_HANDLE_SHADER, false); }
GLFN(isTexture)      { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isTexture", gTextureClass, "WebGLTexture", COUCH_GL_HANDLE_TEXTURE, false); }
GLFN(isVertexArray)  { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isVertexArray", gVertexArrayClass, "WebGLVertexArrayObject", COUCH_GL_HANDLE_VERTEX_ARRAY, true); }
GLFN(isSampler)      { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isSampler", gSamplerClass, "WebGLSampler", COUCH_GL_HANDLE_SAMPLER, true); }
GLFN(isQuery)        { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isQuery", gQueryClass, "WebGLQuery", COUCH_GL_HANDLE_QUERY, true); }
GLFN(isTransformFeedback) { (void)fn; return is_object_query(ctx, self, argc, argv, exc, "isTransformFeedback", gTransformFeedbackClass, "WebGLTransformFeedback", COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, true); }

// MARK: - WebGL 2 Samplers

static bool is_core_sampler_pname(uint32_t pname) {
    switch (pname) {
        case 0x2800: case 0x2801: // TEXTURE_MAG_FILTER, TEXTURE_MIN_FILTER
        case 0x2802: case 0x2803: case 0x8072: // TEXTURE_WRAP_S, T, R
        case 0x813A: case 0x813B: // TEXTURE_MIN_LOD, TEXTURE_MAX_LOD
        case 0x884C: case 0x884D: // TEXTURE_COMPARE_MODE, TEXTURE_COMPARE_FUNC
            return true;
        default:
            return false;
    }
}

GLFN(createSampler) {
    STATE_RAW();
    WEBGL2_ONLY("createSampler");
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t name = canvas_native_webgl2_create_sampler(S);
    if (!name) return JSValueMakeNull(ctx);
    JSValueRef obj = wrap_object(ctx, gSamplerClass, name);
    if (!obj || JSValueIsNull(ctx, obj)) {
        canvas_native_webgl2_delete_sampler_with_sampler(name, S);
        return JSValueMakeNull(ctx);
    }
    return obj;
}

GLFN(deleteSampler) {
    STATE_RAW();
    WEBGL2_ONLY("deleteSampler");
    if (!require_args(ctx, argc, 1, "deleteSampler", exc)) UNDEF;
    if (JSValueIsNull(ctx, argv[0]) || JSValueIsUndefined(ctx, argv[0])) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gSamplerClass)) {
        throw_type_error(ctx, "deleteSampler: parameter 1 is not of type 'WebGLSampler'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    int64_t name = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]),
                                   COUCH_GL_HANDLE_SAMPLER, C_->serial, &name)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF;
        default: UNDEF; // deleting an already-deleted sampler is a no-op
    }
    canvas_native_webgl2_delete_sampler_with_sampler((uint32_t)name, S);
    if (name > 0) obj_track_call(C_, 3, COUCH_GL_HANDLE_SAMPLER, (uint32_t)name, argv[0]);
    invalidate(ctx, argc, argv, 0, gSamplerClass);
    UNDEF;
}

GLFN(bindSampler) {
    STATE_RAW();
    WEBGL2_ONLY("bindSampler");
    if (!require_args(ctx, argc, 2, "bindSampler", exc)) UNDEF;
    IDL_NUM(unitArg, 0);
    bool isNullish = JSValueIsNull(ctx, argv[1]) || JSValueIsUndefined(ctx, argv[1]);
    if (!isNullish && !JSValueIsObjectOfClass(ctx, argv[1], gSamplerClass)) {
        throw_type_error(ctx, "bindSampler: parameter 2 is not of type 'WebGLSampler'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    uint32_t unit = idl_u32(unitArg);
    if (unit >= C_->maxCombinedTextureUnits) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    int64_t sampler = 0;
    if (!isNullish) {
        if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]),
                                   COUCH_GL_HANDLE_SAMPLER, C_->serial, &sampler) != COUCH_GL_HANDLE_LIVE) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
    }
    canvas_native_webgl2_bind_sampler(unit, (uint32_t)sampler, S);
    obj_track_call(C_, 18, unit, (uint32_t)sampler, isNullish ? NULL : argv[1]);
    UNDEF;
}

static JSValueRef set_sampler_param(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                    JSValueRef *exc, bool isFloat) {
    STATE_RAW();
    const char *fn = isFloat ? "samplerParameterf" : "samplerParameteri";
    if (C_->version < 2) {
        char msg[96];
        snprintf(msg, sizeof(msg), "%s: Illegal invocation", fn);
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    if (!require_args(ctx, argc, 3, fn, exc)) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gSamplerClass)) {
        char msg[128];
        snprintf(msg, sizeof(msg), "%s: parameter 1 is not of type 'WebGLSampler'.", fn);
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    IDL_NUM(pnameArg, 1);
    double paramArg;
    if (!idl_number(ctx, argc, argv, 2, &paramArg, exc)) UNDEF;
    if (is_context_lost(C_)) UNDEF;
    int64_t sampler = 0;
    if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]),
                               COUCH_GL_HANDLE_SAMPLER, C_->serial, &sampler) != COUCH_GL_HANDLE_LIVE) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    uint32_t pname = idl_u32(pnameArg);
    if (pname == COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM);
            UNDEF;
        }
        float fp = isFloat ? (float)paramArg : (float)idl_i32(paramArg);
        if (!(fp >= 1.0f)) {
            raise_error(C_, COUCH_GL_INVALID_VALUE);
            UNDEF;
        }
#if COUCH_GL_HAS_GLES
        if (canvas_native_webgl_make_current(C_->state)) {
            GLfloat maxAniso = 1.0f;
            glGetFloatv((GLenum)COUCH_GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT, &maxAniso);
            if (fp > maxAniso) fp = maxAniso;
            glSamplerParameterf((GLuint)sampler, (GLenum)COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT, fp);
        }
#endif
        UNDEF;
    }
    if (!is_core_sampler_pname(pname)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    if (isFloat) canvas_native_webgl2_sampler_parameterf((uint32_t)sampler, pname, (float)paramArg, S);
    else canvas_native_webgl2_sampler_parameteri((uint32_t)sampler, pname, idl_i32(paramArg), S);
    UNDEF;
}
GLFN(samplerParameteri) { (void)fn; return set_sampler_param(ctx, self, argc, argv, exc, false); }
GLFN(samplerParameterf) { (void)fn; return set_sampler_param(ctx, self, argc, argv, exc, true); }

GLFN(getSamplerParameter) {
    STATE_RAW();
    WEBGL2_ONLY("getSamplerParameter");
    if (!require_args(ctx, argc, 2, "getSamplerParameter", exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gSamplerClass)) {
        throw_type_error(ctx, "getSamplerParameter: parameter 1 is not of type 'WebGLSampler'.", exc);
        return JSValueMakeNull(ctx);
    }
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    int64_t sampler = 0;
    if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]),
                               COUCH_GL_HANDLE_SAMPLER, C_->serial, &sampler) != COUCH_GL_HANDLE_LIVE) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    uint32_t pname = idl_u32(pnameArg);
    if (pname == COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM);
            return JSValueMakeNull(ctx);
        }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLfloat v = 1.0f;
        glGetSamplerParameterfv((GLuint)sampler, (GLenum)COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT, &v);
        return JSValueMakeNumber(ctx, (double)v);
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (!is_core_sampler_pname(pname)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    if (pname == GL_TEXTURE_MIN_LOD || pname == GL_TEXTURE_MAX_LOD) {
        GLfloat v = 0.0f;
        glGetSamplerParameterfv((GLuint)sampler, (GLenum)pname, &v);
        return JSValueMakeNumber(ctx, (double)v);
    }
    GLint v = 0;
    glGetSamplerParameteriv((GLuint)sampler, (GLenum)pname, &v);
    return JSValueMakeNumber(ctx, (double)(uint32_t)v);
#else
    return take_result(ctx, canvas_native_webgl2_get_sampler_parameter((uint32_t)sampler, pname, S), exc);
#endif
}

// MARK: - WebGL 2 Queries

static bool is_valid_query_target(uint32_t target) {
    return target == 0x8C2F /* ANY_SAMPLES_PASSED */ ||
           target == 0x8D6A /* ANY_SAMPLES_PASSED_CONSERVATIVE */ ||
           target == 0x8C88 /* TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN */;
}

static void schedule_query_epoch_advance(CouchGLContext *c) {
    bool expected = false;
    if (!atomic_compare_exchange_strong(&c->queryEpochScheduled, &expected, true)) return;
    atomic_fetch_add(&c->refs, 1);
    dispatch_async(dispatch_get_main_queue(), ^{
        uint32_t next = atomic_load(&c->queryTaskEpoch) + 1;
        if (next == 0) next = 1;
        atomic_store(&c->queryTaskEpoch, next);
        atomic_store(&c->queryEpochScheduled, false);
        context_release(c);
    });
}

static bool find_resolved_query(const CouchGLContext *c, double handleId, uint32_t *outResult) {
    for (size_t i = 0; i < c->resolvedQueryCount; i++) {
        if (c->resolvedQueries[i].handleId == handleId) {
            if (outResult) *outResult = c->resolvedQueries[i].result;
            return true;
        }
    }
    return false;
}

static void forget_resolved_query(CouchGLContext *c, double handleId) {
    for (size_t i = 0; i < c->resolvedQueryCount; i++) {
        if (c->resolvedQueries[i].handleId != handleId) continue;
        c->resolvedQueries[i] = c->resolvedQueries[--c->resolvedQueryCount];
        return;
    }
}

static void store_resolved_query(CouchGLContext *c, double handleId, uint32_t result) {
    for (size_t i = 0; i < c->resolvedQueryCount; i++) {
        if (c->resolvedQueries[i].handleId == handleId) {
            c->resolvedQueries[i].result = result;
            return;
        }
    }
    if (c->resolvedQueryCount >= 64) {
        size_t kept = 0;
        for (size_t i = 0; i < c->resolvedQueryCount; i++) {
            int64_t dummy = 0;
            if (couch_gl_handle_lookup(c->resolvedQueries[i].handleId, COUCH_GL_HANDLE_QUERY, c->serial, &dummy))
                c->resolvedQueries[kept++] = c->resolvedQueries[i];
        }
        c->resolvedQueryCount = kept;
    }
    if (c->resolvedQueryCount == c->resolvedQueryCap) {
        size_t cap = c->resolvedQueryCap ? c->resolvedQueryCap * 2 : 16;
        void *grown = realloc(c->resolvedQueries, cap * sizeof(*c->resolvedQueries));
        if (!grown) return;
        c->resolvedQueries = grown;
        c->resolvedQueryCap = cap;
    }
    c->resolvedQueries[c->resolvedQueryCount].handleId = handleId;
    c->resolvedQueries[c->resolvedQueryCount++].result = result;
}

GLFN(createQuery) {
    STATE_RAW();
    WEBGL2_ONLY("createQuery");
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t name = canvas_native_webgl2_create_query(S);
    if (!name) return JSValueMakeNull(ctx);
    JSValueRef obj = wrap_object(ctx, gQueryClass, name);
    if (!obj || JSValueIsNull(ctx, obj)) {
        canvas_native_webgl2_delete_query_with_query(name, S);
        return JSValueMakeNull(ctx);
    }
    return obj;
}

GLFN(deleteQuery) {
    STATE_RAW();
    WEBGL2_ONLY("deleteQuery");
    if (!require_args(ctx, argc, 1, "deleteQuery", exc)) UNDEF;
    if (JSValueIsNull(ctx, argv[0]) || JSValueIsUndefined(ctx, argv[0])) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gQueryClass)) {
        throw_type_error(ctx, "deleteQuery: parameter 1 is not of type 'WebGLQuery'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]);
    int64_t name = 0;
    switch (couch_gl_handle_status(id, COUCH_GL_HANDLE_QUERY, C_->serial, &name)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF;
        default: UNDEF; // deleting an already-deleted query is a no-op
    }
    forget_resolved_query(C_, id);
    if (name > 0) {
        if ((uint32_t)name == C_->activeOcclusionQuery) {
            uint32_t target = C_->activeOcclusionTarget;
            C_->activeOcclusionQuery = 0;
            C_->activeOcclusionTarget = 0;
            C_->activeOcclusionHandleId = 0;
            if (target) canvas_native_webgl2_end_query(target, S);
        }
        if ((uint32_t)name == C_->activeTFQuery) {
            C_->activeTFQuery = 0;
            C_->activeTFHandleId = 0;
            canvas_native_webgl2_end_query(0x8C88 /* TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN */, S);
        }
    }
    canvas_native_webgl2_delete_query_with_query((uint32_t)name, S);
    if (name > 0) obj_track_call(C_, 3, COUCH_GL_HANDLE_QUERY, (uint32_t)name, argv[0]);
    invalidate(ctx, argc, argv, 0, gQueryClass);
    UNDEF;
}

GLFN(beginQuery) {
    STATE_RAW();
    WEBGL2_ONLY("beginQuery");
    if (!require_args(ctx, argc, 2, "beginQuery", exc)) UNDEF;
    IDL_NUM(targetArg, 0);
    if (!JSValueIsObjectOfClass(ctx, argv[1], gQueryClass)) {
        throw_type_error(ctx, "beginQuery: parameter 2 is not of type 'WebGLQuery'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    uint32_t target = idl_u32(targetArg);
    if (!is_valid_query_target(target)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]);
    int64_t name = 0;
    uint32_t prevTarget = 0, ended = 0;
    if (!couch_gl_handle_get_meta(id, COUCH_GL_HANDLE_QUERY, C_->serial, &name, &prevTarget, &ended) || name <= 0) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    bool isTF = (target == 0x8C88);
    // Occlusion targets are mutually exclusive; a query cannot be active or rebound to a different target.
    if ((isTF ? C_->activeTFQuery : C_->activeOcclusionQuery) != 0 ||
        (uint32_t)name == C_->activeOcclusionQuery || (uint32_t)name == C_->activeTFQuery ||
        (prevTarget != 0 && prevTarget != target)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    forget_resolved_query(C_, id);
    canvas_native_webgl2_begin_query(target, (uint32_t)name, S);
    couch_gl_handle_set_meta(id, target, 0);
    if (isTF) {
        C_->activeTFQuery = (uint32_t)name;
        C_->activeTFHandleId = id;
    } else {
        C_->activeOcclusionQuery = (uint32_t)name;
        C_->activeOcclusionTarget = target;
        C_->activeOcclusionHandleId = id;
    }
    obj_track_call(C_, 20, target, (uint32_t)name, argv[1]);
    UNDEF;
}

GLFN(endQuery) {
    STATE_RAW();
    WEBGL2_ONLY("endQuery");
    if (!require_args(ctx, argc, 1, "endQuery", exc)) UNDEF;
    IDL_NUM(targetArg, 0);
    if (is_context_lost(C_)) UNDEF;
    uint32_t target = idl_u32(targetArg);
    if (!is_valid_query_target(target)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    uint32_t epoch = atomic_load(&C_->queryTaskEpoch);
    if (epoch == 0) epoch = 1;
    bool isTF = (target == 0x8C88);
    if (isTF) {
        if (!C_->activeTFQuery) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        canvas_native_webgl2_end_query(target, S);
        couch_gl_handle_set_meta(C_->activeTFHandleId, target, epoch);
        C_->activeTFQuery = 0;
        C_->activeTFHandleId = 0;
    } else {
        if (!C_->activeOcclusionQuery || C_->activeOcclusionTarget != target) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
        canvas_native_webgl2_end_query(target, S);
        couch_gl_handle_set_meta(C_->activeOcclusionHandleId, target, epoch);
        C_->activeOcclusionQuery = 0;
        C_->activeOcclusionTarget = 0;
        C_->activeOcclusionHandleId = 0;
    }
    schedule_query_epoch_advance(C_);
    obj_track_call(C_, 20, target, 0, NULL);
    UNDEF;
}

GLFN(getQuery) {
    STATE_RAW();
    WEBGL2_ONLY("getQuery");
    if (!require_args(ctx, argc, 2, "getQuery", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0);
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), pname = idl_u32(pnameArg);
    if (!is_valid_query_target(target) || pname != 0x8865 /* CURRENT_QUERY */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    uint32_t active = (target == 0x8C88) ? C_->activeTFQuery
                                         : (C_->activeOcclusionTarget == target ? C_->activeOcclusionQuery : 0);
    if (!active) return JSValueMakeNull(ctx);
    return obj_track_invoke(ctx, C_, 21, target, active, NULL, 0);
}

GLFN(getQueryParameter) {
    STATE_RAW();
    WEBGL2_ONLY("getQueryParameter");
    if (!require_args(ctx, argc, 2, "getQueryParameter", exc)) return JSValueMakeNull(ctx);
    if (!JSValueIsObjectOfClass(ctx, argv[0], gQueryClass)) {
        throw_type_error(ctx, "getQueryParameter: parameter 1 is not of type 'WebGLQuery'.", exc);
        return JSValueMakeNull(ctx);
    }
    IDL_NUM(pnameArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t pname = idl_u32(pnameArg);
    if (pname != 0x8866 /* QUERY_RESULT */ && pname != 0x8867 /* QUERY_RESULT_AVAILABLE */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
    double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]);
    int64_t name = 0;
    uint32_t qTarget = 0, endedEpoch = 0;
    if (!couch_gl_handle_get_meta(id, COUCH_GL_HANDLE_QUERY, C_->serial, &name, &qTarget, &endedEpoch) ||
        name <= 0 || qTarget == 0 || endedEpoch == 0) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return JSValueMakeNull(ctx);
    }
    uint32_t cached = 0;
    if (find_resolved_query(C_, id, &cached)) {
        if (pname == 0x8867) return JSValueMakeBoolean(ctx, true);
        return JSValueMakeNumber(ctx, (double)cached);
    }
    uint32_t curEpoch = atomic_load(&C_->queryTaskEpoch);
    if (curEpoch == endedEpoch) {
        // WebGL 2 §3.7.12: results remain unavailable until control returns to the event loop and stay stable within a task.
        if (pname == 0x8867) return JSValueMakeBoolean(ctx, false);
        return JSValueMakeNumber(ctx, 0);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
    GLuint avail = 0;
    glGetQueryObjectuiv((GLuint)name, GL_QUERY_RESULT_AVAILABLE, &avail);
    if (!avail) {
        couch_gl_handle_set_meta(id, qTarget, curEpoch);
        schedule_query_epoch_advance(C_);
        if (pname == GL_QUERY_RESULT_AVAILABLE) return JSValueMakeBoolean(ctx, false);
        return JSValueMakeNumber(ctx, 0);
    }
    GLuint res = 0;
    glGetQueryObjectuiv((GLuint)name, GL_QUERY_RESULT, &res);
    store_resolved_query(C_, id, res);
    if (pname == GL_QUERY_RESULT_AVAILABLE) return JSValueMakeBoolean(ctx, true);
    return JSValueMakeNumber(ctx, (double)res);
#else
    return take_result(ctx, canvas_native_webgl2_get_query_parameter((uint32_t)name, pname, S), exc);
#endif
}

// MARK: - Frame state, split-screen, draw

GLFN(viewport) { STATE(); canvas_native_webgl_viewport(ARGI(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(scissor) { STATE(); canvas_native_webgl_scissor(ARGI(0), ARGI(1), ARGI(2), ARGI(3), S); UNDEF; }
GLFN(clearColor) { STATE(); canvas_native_webgl_clear_color(ARGF(0), ARGF(1), ARGF(2), ARGF(3), S); UNDEF; }
GLFN(clearDepth) { STATE(); canvas_native_webgl_clear_depth(ARGF(0), S); UNDEF; }
GLFN(clearStencil) { STATE(); canvas_native_webgl_clear_stencil(ARGI(0), S); UNDEF; }
GLFN(clear) { STATE(); canvas_native_webgl_clear(ARGU(0), S); UNDEF; }
GLFN(enable) { STATE(); canvas_native_webgl_enable(ARGU(0), S); UNDEF; }
GLFN(disable) { STATE(); canvas_native_webgl_disable(ARGU(0), S); UNDEF; }
GLFN(isEnabled) {
    STATE_RAW();
    if (is_context_lost(C_)) return JSValueMakeBoolean(ctx, false);
    return JSValueMakeBoolean(ctx, canvas_native_webgl_is_enabled(ARGU(0), S));
}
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
GLFN(sampleCoverage) {
    STATE_RAW();
    if (!require_args(ctx, argc, 2, "sampleCoverage", exc)) UNDEF;
    IDL_NUM(valArg, 0);
    bool invert = ARGB(1);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl_sample_coverage((float)valArg, invert, S);
    UNDEF;
}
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
    STATE_RAW();
    if (is_context_lost(C_)) {
        if (C_->contextLostErrorPending) {
            C_->contextLostErrorPending = false;
            return JSValueMakeNumber(ctx, COUCH_GL_CONTEXT_LOST_WEBGL);
        }
        if (C_->stashedCount > 0) {
            uint32_t e = C_->stashedErrors[0];
            C_->stashedCount--;
            memmove(C_->stashedErrors, C_->stashedErrors + 1, sizeof(uint32_t) * (size_t)C_->stashedCount);
            return JSValueMakeNumber(ctx, e);
        }
        return JSValueMakeNumber(ctx, COUCH_GL_NO_ERROR);
    }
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
    STATE_RAW();
    if (!require_args(ctx, argc, 1, "getParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(pnameArg, 0);
    uint32_t pname = idl_u32(pnameArg);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    // Unpack state the shim applies itself (see pixelStorei); CanvasNative's own copy is not authoritative.
    switch (pname) {
        case COUCH_GL_UNPACK_FLIP_Y_WEBGL: return JSValueMakeBoolean(ctx, C_->unpackFlipY);
        case COUCH_GL_UNPACK_PREMULTIPLY_ALPHA_WEBGL: return JSValueMakeBoolean(ctx, C_->unpackPremultiply);
        case COUCH_GL_UNPACK_COLORSPACE_CONVERSION_WEBGL: return JSValueMakeNumber(ctx, C_->unpackColorspace);
        case COUCH_GL_UNPACK_ROW_LENGTH: if (C_->version >= 2) return JSValueMakeNumber(ctx, C_->unpack.rowLength); break;
        case COUCH_GL_UNPACK_IMAGE_HEIGHT: if (C_->version >= 2) return JSValueMakeNumber(ctx, C_->unpack.imageHeight); break;
        case COUCH_GL_UNPACK_SKIP_PIXELS: if (C_->version >= 2) return JSValueMakeNumber(ctx, C_->unpack.skipPixels); break;
        case COUCH_GL_UNPACK_SKIP_ROWS: if (C_->version >= 2) return JSValueMakeNumber(ctx, C_->unpack.skipRows); break;
        case COUCH_GL_UNPACK_SKIP_IMAGES: if (C_->version >= 2) return JSValueMakeNumber(ctx, C_->unpack.skipImages); break;
        default: break;
    }
    if (pname == COUCH_GL_COMPRESSED_TEXTURE_FORMATS) {
        uint32_t formats[64];
        size_t count = couch_gl_enabled_compressed_formats(C_->enabledExtensions, formats, COUNT_OF(formats));
        return typed_array_copy(ctx, kJSTypedArrayTypeUint32Array, formats, count, 4, exc);
    }
    if (pname == COUCH_GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_ANISOTROPIC)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM);
            return JSValueMakeNull(ctx);
        }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLfloat maxAniso = 1.0f;
        glGetFloatv((GLenum)COUCH_GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT, &maxAniso);
        return JSValueMakeNumber(ctx, (double)maxAniso);
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (pname == COUCH_GL_UNMASKED_VENDOR_WEBGL || pname == COUCH_GL_UNMASKED_RENDERER_WEBGL) {
        if (!(C_->enabledExtensions & COUCH_GL_EXT_DEBUG_RENDERER_INFO)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM);
            return JSValueMakeNull(ctx);
        }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        const char *str = (const char *)glGetString(pname == COUCH_GL_UNMASKED_VENDOR_WEBGL ? GL_VENDOR : GL_RENDERER);
        if (!str) return JSValueMakeNull(ctx);
        JSStringRef js = JSStringCreateWithUTF8CString(str);
        JSValueRef val = JSValueMakeString(ctx, js);
        JSStringRelease(js);
        return val;
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (C_->version >= 2 && pname == COUCH_GL_MAX_CLIENT_WAIT_TIMEOUT_WEBGL) return JSValueMakeNumber(ctx, 0);
    // CanvasNative backs the default framebuffer with an FBO of its own and omits READ_FRAMEBUFFER_BINDING and
    // DRAW_BUFFERi from its getParameter switch. Return the exact bound WebGLFramebuffer (or null on default)
    // and query GL directly for draw/read buffer enums.
    if (pname == COUCH_GL_FRAMEBUFFER_BINDING) return fb_track_lookup(ctx, C_, C_->drawFramebuffer);
    if (C_->version >= 2 && pname == COUCH_GL_READ_FRAMEBUFFER_BINDING) return fb_track_lookup(ctx, C_, C_->readFramebuffer);
    if (pname == 0x8919 /* SAMPLER_BINDING */) {
        if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLint activeTex = GL_TEXTURE0, boundSampler = 0;
        glGetIntegerv(GL_ACTIVE_TEXTURE, &activeTex);
        glGetIntegerv(GL_SAMPLER_BINDING, &boundSampler);
        if (!boundSampler) return JSValueMakeNull(ctx);
        uint32_t unit = activeTex >= GL_TEXTURE0 ? (uint32_t)(activeTex - GL_TEXTURE0) : 0;
        return obj_track_invoke(ctx, C_, 19, unit, (uint32_t)boundSampler, NULL, 0);
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (pname == 0x8C8F /* TRANSFORM_FEEDBACK_BUFFER_BINDING */) {
        if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLint boundBuf = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, &boundBuf);
        if (!boundBuf) return JSValueMakeNull(ctx);
        return obj_track_lookup(ctx, C_, COUCH_GL_HANDLE_BUFFER, (uint32_t)boundBuf);
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (pname == 0x8E25 /* TRANSFORM_FEEDBACK_BINDING */) {
        if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLint boundTf = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_BINDING, &boundTf);
        if (!boundTf) return JSValueMakeNull(ctx);
        return obj_track_lookup(ctx, C_, COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, (uint32_t)boundTf);
#else
        return JSValueMakeNull(ctx);
#endif
    }
    if (pname == 0x8E24 /* TRANSFORM_FEEDBACK_ACTIVE */ || pname == 0x8E23 /* TRANSFORM_FEEDBACK_PAUSED */) {
        if (C_->version < 2) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
#if COUCH_GL_HAS_GLES
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLboolean val = GL_FALSE;
        glGetBooleanv((GLenum)pname, &val);
        return JSValueMakeBoolean(ctx, val != GL_FALSE);
#else
        return JSValueMakeNull(ctx);
#endif
    }
#if COUCH_GL_HAS_GLES
    if (C_->version >= 2 && (pname == COUCH_GL_READ_BUFFER ||
                             (pname >= COUCH_GL_DRAW_BUFFER0 && pname < COUCH_GL_DRAW_BUFFER0 + C_->maxDrawBuffers))) {
        if (!canvas_native_webgl_make_current(C_->state)) return JSValueMakeNull(ctx);
        GLint val = 0;
        glGetIntegerv((GLenum)pname, &val);
        if (((pname == COUCH_GL_DRAW_BUFFER0 && C_->drawFramebuffer == 0) ||
             (pname == COUCH_GL_READ_BUFFER && C_->readFramebuffer == 0)) &&
            C_->defaultFramebuffer && (uint32_t)val == COUCH_GL_COLOR_ATTACHMENT0) {
            val = (GLint)COUCH_GL_BACK;
        }
        return JSValueMakeNumber(ctx, (uint32_t)val);
    }
#endif
    return take_result(ctx, C_->version >= 2 ? canvas_native_webgl2_get_parameter(pname, S)
                                             : canvas_native_webgl_get_parameter(pname, S), exc);
}
GLFN(isContextLost) { STATE_RAW(); return JSValueMakeBoolean(ctx, is_context_lost(C_)); }

static JSValueRef astc_profiles_cb(JSContextRef ctx, bool hdr, JSValueRef *exc) {
    JSStringRef sLdr = JSStringCreateWithUTF8CString("ldr");
    JSValueRef vals[2];
    vals[0] = JSValueMakeString(ctx, sLdr);
    JSStringRelease(sLdr);
    size_t n = 1;
    if (hdr) {
        JSStringRef sHdr = JSStringCreateWithUTF8CString("hdr");
        vals[1] = JSValueMakeString(ctx, sHdr);
        JSStringRelease(sHdr);
        n = 2;
    }
    return JSObjectMakeArray(ctx, n, vals, exc);
}
static JSValueRef astc_profiles_ldr(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                    const JSValueRef argv[], JSValueRef *exc) {
    (void)fn; (void)self; (void)argc; (void)argv;
    return astc_profiles_cb(ctx, false, exc);
}
static JSValueRef astc_profiles_ldr_hdr(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                        const JSValueRef argv[], JSValueRef *exc) {
    (void)fn; (void)self; (void)argc; (void)argv;
    return astc_profiles_cb(ctx, true, exc);
}

#define EXT_CACHE_KEY "__ckExtensions"
#define LOSE_CTX_GL_KEY "__ckLoseCtxGL"

typedef struct {
    CouchGLContext *context;
    struct WEBGL_lose_context *nativeExt;
} LoseContextExt;

static void lose_context_finalize(JSObjectRef obj) {
    LoseContextExt *le = JSObjectGetPrivate(obj);
    if (!le) return;
    if (le->nativeExt) canvas_native_webgl_WEBGL_lose_context_destroy(le->nativeExt);
    if (le->context) context_release(le->context);
    free(le);
}

static JSValueRef event_prevent_default(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                        const JSValueRef argv[], JSValueRef *exc) {
    (void)fn; (void)argc; (void)argv; (void)exc;
    if (!self) return JSValueMakeUndefined(ctx);
    JSStringRef k = JSStringCreateWithUTF8CString("defaultPrevented");
    JSObjectSetProperty(ctx, self, k, JSValueMakeBoolean(ctx, true), kJSPropertyAttributeNone, NULL);
    JSStringRelease(k);
    return JSValueMakeUndefined(ctx);
}

static void drain_native_gl_errors(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (canvas_native_webgl_make_current(c->state)) {
        for (int i = 0; i < 64 && glGetError() != GL_NO_ERROR; i++) {}
    }
#else
    (void)c;
#endif
}

static void delete_native_gl_handle(int kind, int64_t name, void *user) {
#if COUCH_GL_HAS_GLES
    CouchGLContext *c = user;
    if (name <= 0) return;
    GLuint id = (GLuint)name;
    switch (kind) {
        case COUCH_GL_HANDLE_BUFFER:        glDeleteBuffers(1, &id); break;
        case COUCH_GL_HANDLE_TEXTURE:       glDeleteTextures(1, &id); break;
        case COUCH_GL_HANDLE_FRAMEBUFFER:   glDeleteFramebuffers(1, &id); break;
        case COUCH_GL_HANDLE_RENDERBUFFER:  glDeleteRenderbuffers(1, &id); break;
        case COUCH_GL_HANDLE_SHADER:        glDeleteShader(id); break;
        case COUCH_GL_HANDLE_PROGRAM:       glDeleteProgram(id); break;
        case COUCH_GL_HANDLE_VERTEX_ARRAY:  if (c && c->version >= 2) glDeleteVertexArrays(1, &id); break;
        case COUCH_GL_HANDLE_SAMPLER:       if (c && c->version >= 2) glDeleteSamplers(1, &id); break;
        case COUCH_GL_HANDLE_QUERY:         if (c && c->version >= 2) glDeleteQueries(1, &id); break;
        case COUCH_GL_HANDLE_TRANSFORM_FEEDBACK: if (c && c->version >= 2) glDeleteTransformFeedbacks(1, &id); break;
        default: break;
    }
#else
    (void)kind; (void)name; (void)user;
#endif
}

static void end_active_native_queries(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2) return;
    static const GLenum kTargets[3] = {
        GL_ANY_SAMPLES_PASSED,
        GL_ANY_SAMPLES_PASSED_CONSERVATIVE,
        GL_TRANSFORM_FEEDBACK_PRIMITIVES_WRITTEN,
    };
    for (int i = 0; i < 3; i++) {
        GLint cur = 0;
        glGetQueryiv(kTargets[i], GL_CURRENT_QUERY, &cur);
        if (cur) glEndQuery(kTargets[i]);
    }
#else
    (void)c;
#endif
}

static void end_active_native_transform_feedbacks(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (!c || c->version < 2) return;
    GLint active = 0;
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
    if (active) glEndTransformFeedback();
    for (size_t i = 0; i < c->activeTFCount; i++) {
        GLuint id = c->activeTFs[i].name;
        if (!id || !glIsTransformFeedback(id)) continue;
        glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, id);
        active = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
        if (active) glEndTransformFeedback();
    }
    for (size_t i = 0; i < c->unownedLiveCount; i++) {
        if (c->unownedLive[i].kind != COUCH_GL_HANDLE_TRANSFORM_FEEDBACK) continue;
        GLuint id = c->unownedLive[i].name;
        if (!id || !glIsTransformFeedback(id)) continue;
        glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, id);
        active = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
        if (active) glEndTransformFeedback();
    }
    glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, 0);
    active = 0;
    glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
    if (active) glEndTransformFeedback();
    for (size_t i = 0; i < c->activeTFCount; i++) {
        if (c->activeTFs[i].orphaned && c->activeTFs[i].name) {
            GLuint id = c->activeTFs[i].name;
            glDeleteTransformFeedbacks(1, &id);
            if (c->activeTFs[i].handleId) couch_gl_handle_invalidate(c->activeTFs[i].handleId);
        }
    }
    c->activeTFCount = 0;
    c->defaultTFActive = false;
    c->defaultTFPaused = false;
    c->defaultTFBufCount = 0;
    c->boundTransformFeedback = 0;
    c->boundTransformFeedbackHandleId = 0;
#else
    (void)c;
#endif
}

// CanvasNative 3.0.23's WEBGL_lose_context::restore_context only re-attaches the existing EAGLContext without
// recreating it, so reset core GLES state back to WebGL defaults on restoration.
static void reset_native_gl_state(CouchGLContext *c) {
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(c->state)) return;
    glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)c->defaultFramebuffer);
    if (c->version >= 2) {
        GLenum defBuf = c->defaultFramebuffer ? GL_COLOR_ATTACHMENT0 : GL_BACK;
        glDrawBuffers(1, &defBuf);
        glReadBuffer(defBuf);
        glBindVertexArray(0);
        glBindTransformFeedback(GL_TRANSFORM_FEEDBACK, 0);
        glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
        glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
        glBindBuffer(GL_COPY_READ_BUFFER, 0);
        glBindBuffer(GL_COPY_WRITE_BUFFER, 0);
        glBindBuffer(GL_UNIFORM_BUFFER, 0);
        glBindBuffer(GL_TRANSFORM_FEEDBACK_BUFFER, 0);
        uint32_t maxUbo = c->maxUniformBufferBindings;
        if (maxUbo > 256) maxUbo = 256;
        for (uint32_t i = 0; i < maxUbo; i++) glBindBufferBase(GL_UNIFORM_BUFFER, i, 0);
        GLint maxTf = 0;
        glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxTf);
        if (maxTf > 64) maxTf = 64;
        for (GLint i = 0; i < maxTf; i++) glBindBufferBase(GL_TRANSFORM_FEEDBACK_BUFFER, (GLuint)i, 0);
        glDisable(GL_RASTERIZER_DISCARD);
        glPixelStorei(GL_PACK_ROW_LENGTH, 0);
        glPixelStorei(GL_PACK_SKIP_PIXELS, 0);
        glPixelStorei(GL_PACK_SKIP_ROWS, 0);
        glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        glPixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
        glPixelStorei(GL_UNPACK_SKIP_ROWS, 0);
        glPixelStorei(GL_UNPACK_IMAGE_HEIGHT, 0);
        glPixelStorei(GL_UNPACK_SKIP_IMAGES, 0);
    }
    glBindRenderbuffer(GL_RENDERBUFFER, 0);
    glUseProgram(0);
    glBindBuffer(GL_ARRAY_BUFFER, 0);
    glBindBuffer(GL_ELEMENT_ARRAY_BUFFER, 0);
    for (uint32_t i = 0; i < c->attribLimit; i++) {
        glDisableVertexAttribArray(i);
        glVertexAttrib4f(i, 0.0f, 0.0f, 0.0f, 1.0f);
        if (c->version >= 2) glVertexAttribDivisor(i, 0);
    }
    GLint maxUnits = 8;
    glGetIntegerv(GL_MAX_COMBINED_TEXTURE_IMAGE_UNITS, &maxUnits);
    if (maxUnits < 1) maxUnits = 8;
    if (maxUnits > 64) maxUnits = 64;
    for (GLint u = 0; u < maxUnits; u++) {
        glActiveTexture((GLenum)(GL_TEXTURE0 + u));
        glBindTexture(GL_TEXTURE_2D, 0);
        glBindTexture(GL_TEXTURE_CUBE_MAP, 0);
        if (c->version >= 2) {
            glBindTexture(GL_TEXTURE_3D, 0);
            glBindTexture(GL_TEXTURE_2D_ARRAY, 0);
            glBindSampler((GLuint)u, 0);
        }
    }
    glActiveTexture(GL_TEXTURE0);
    glColorMask(GL_TRUE, GL_TRUE, GL_TRUE, GL_TRUE);
    glDepthMask(GL_TRUE);
    glStencilMask(0xFFFFFFFFu);
    glClearColor(0.0f, 0.0f, 0.0f, 0.0f);
    glClearDepthf(1.0f);
    glClearStencil(0);
    glDisable(GL_BLEND);
    glDisable(GL_CULL_FACE);
    glDisable(GL_DEPTH_TEST);
    glDisable(GL_POLYGON_OFFSET_FILL);
    glDisable(GL_SAMPLE_ALPHA_TO_COVERAGE);
    glDisable(GL_SAMPLE_COVERAGE);
    glSampleCoverage(1.0f, GL_FALSE);
    glDisable(GL_SCISSOR_TEST);
    glDisable(GL_STENCIL_TEST);
    glEnable(GL_DITHER);
    glBlendColor(0.0f, 0.0f, 0.0f, 0.0f);
    glBlendEquation(GL_FUNC_ADD);
    glBlendFunc(GL_ONE, GL_ZERO);
    glCullFace(GL_BACK);
    glFrontFace(GL_CCW);
    glDepthFunc(GL_LESS);
    glDepthRangef(0.0f, 1.0f);
    glLineWidth(1.0f);
    glPolygonOffset(0.0f, 0.0f);
    glStencilFunc(GL_ALWAYS, 0, 0xFFFFFFFFu);
    glStencilOp(GL_KEEP, GL_KEEP, GL_KEEP);
    glPixelStorei(GL_PACK_ALIGNMENT, 4);
    glPixelStorei(GL_UNPACK_ALIGNMENT, 4);
    GLsizei w = (GLsizei)canvas_native_webgl_state_get_drawing_buffer_width(c->state);
    GLsizei h = (GLsizei)canvas_native_webgl_state_get_drawing_buffer_height(c->state);
    glViewport(0, 0, w, h);
    glScissor(0, 0, w, h);
    // Clear the reused drawing buffer so pre-loss pixels cannot survive restoration.
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
    for (int i = 0; i < 64 && glGetError() != GL_NO_ERROR; i++) {}
#else
    (void)c;
#endif
}

static void record_unowned_live_void(int kind, int64_t name, void *user) {
    (void)record_unowned_live(kind, name, user);
}

static void reset_context_state(JSContextRef ctx, CouchGLContext *c, JSObjectRef extObj, bool deleteNativeResources) {
    c->stashedCount = 0;
    c->enabledExtensions = 0;
    // Retire all pre-loss WebGL resource handles (and delete native GL objects when requested on a current context)
    // before switching to a fresh context serial (WebGL §5.15.2). If make_current fails during loss, stash live
    // handles into `unownedLive` so restoration deletes them once the context is current again.
    if (deleteNativeResources) {
#if COUCH_GL_HAS_GLES
        bool current = canvas_native_webgl_make_current(c->state);
        if (current) {
            end_active_native_queries(c);
            end_active_native_transform_feedbacks(c);
            for (size_t i = 0; i < c->unownedLiveCount; i++)
                delete_native_gl_handle(c->unownedLive[i].kind, c->unownedLive[i].name, c);
            c->unownedLiveCount = 0;
            couch_gl_handle_retire_with(c->serial, delete_native_gl_handle, c);
            for (int i = 0; i < 64 && glGetError() != GL_NO_ERROR; i++) {}
        } else {
            couch_gl_handle_retire_with(c->serial, record_unowned_live_void, c);
            // Any active/orphaned TFs stayed in activeTFs; transfer them to unownedLive so restore ends and deletes them.
            for (size_t i = 0; i < c->activeTFCount; i++) {
                if (!c->activeTFs[i].name) continue;
                if (c->unownedLiveCount == c->unownedLiveCap) {
                    size_t nextCap = c->unownedLiveCap ? c->unownedLiveCap * 2 : 16;
                    void *grown = realloc(c->unownedLive, nextCap * sizeof(*c->unownedLive));
                    if (!grown) break;
                    c->unownedLive = grown;
                    c->unownedLiveCap = nextCap;
                }
                c->unownedLive[c->unownedLiveCount].kind = (uint8_t)COUCH_GL_HANDLE_TRANSFORM_FEEDBACK;
                c->unownedLive[c->unownedLiveCount++].name = c->activeTFs[i].name;
            }
        }
#else
        c->unownedLiveCount = 0;
        couch_gl_handle_retire(c->serial);
#endif
    } else {
        c->unownedLiveCount = 0;
        couch_gl_handle_retire(c->serial);
    }
    c->serial = atomic_fetch_add(&gNextSerial, 1);
    c->unpack = (CouchGLUnpackParams){ .alignment = 4 };
    c->unpackFlipY = false;
    c->unpackPremultiply = false;
    c->unpackColorspace = COUCH_GL_BROWSER_DEFAULT_WEBGL;
    c->unpackBuffer = 0;
    c->packBuffer = 0;
    c->copyReadBuffer = 0;
    c->copyWriteBuffer = 0;
    c->copyReadKind = 0;
    c->copyWriteKind = 0;
    c->drawFramebuffer = 0;
    c->readFramebuffer = 0;
    c->arrayBuffer = 0;
    c->vertexArray = 0;
    c->hadBatchedFbBind = false;
    if (c->vertexStates && c->vertexStateCount > 0) {
        memset(c->vertexStates, 0, sizeof(CouchGLVertexState) * c->vertexStateCount);
        c->vertexStates[0].tracked = true;
    }
    for (size_t i = 0; i < c->shaderSourceCount; i++) JSStringRelease(c->shaderSources[i].source);
    c->shaderSourceCount = 0;
    c->programLinkGenCount = 0;
    c->hasDeletedProgramLinkGen = false;
    c->activeOcclusionQuery = 0;
    c->activeOcclusionTarget = 0;
    c->activeOcclusionHandleId = 0;
    c->activeTFQuery = 0;
    c->activeTFHandleId = 0;
    c->resolvedQueryCount = 0;
    c->boundTransformFeedback = 0;
    c->boundTransformFeedbackHandleId = 0;
    c->anyTFBufferEverBound = false;
    c->defaultTFActive = false;
    c->defaultTFPaused = false;
    c->defaultTFBufCount = 0;
    c->activeTFCount = 0;
    memset(c->currentAttribType, 0, sizeof(c->currentAttribType));
    obj_track_call(c, 6, 0, 0, NULL);
    // Clear cached extension objects on the context so post-restore getExtension returns fresh objects.
    if (extObj) {
        JSValueRef glVal = get_prop(ctx, extObj, LOSE_CTX_GL_KEY, NULL);
        JSObjectRef nativeGL = (glVal && JSValueIsObject(ctx, glVal)) ? ctx_object(ctx, (JSObjectRef)glVal) : NULL;
        JSValueRef cacheVal = nativeGL ? get_prop(ctx, nativeGL, EXT_CACHE_KEY, NULL) : NULL;
        if (cacheVal && JSValueIsObject(ctx, cacheVal)) {
            JSObjectRef cache = (JSObjectRef)cacheVal;
            JSPropertyNameArrayRef names = JSObjectCopyPropertyNames(ctx, cache);
            size_t count = JSPropertyNameArrayGetCount(names);
            for (size_t i = 0; i < count; i++) {
                JSObjectDeleteProperty(ctx, cache, JSPropertyNameArrayGetNameAtIndex(names, i), NULL);
            }
            JSPropertyNameArrayRelease(names);
        }
    }
}

// Returns true if the event's defaultPrevented flag was set by a listener.
static bool dispatch_context_event(JSContextRef ctx, JSObjectRef extObj, const char *typeName, bool cancelable,
                                   JSValueRef *exc) {
    JSValueRef glVal = get_prop(ctx, extObj, LOSE_CTX_GL_KEY, NULL);
    if (!glVal || !JSValueIsObject(ctx, glVal)) return false;
    JSValueRef canvasVal = get_prop(ctx, (JSObjectRef)glVal, "canvas", NULL);
    if (!canvasVal || !JSValueIsObject(ctx, canvasVal)) return false;
    JSObjectRef canvasObj = (JSObjectRef)canvasVal;
    JSValueRef dispatchVal = get_prop(ctx, canvasObj, "dispatchEvent", NULL);
    if (!dispatchVal || !JSValueIsObject(ctx, dispatchVal) || !JSObjectIsFunction(ctx, (JSObjectRef)dispatchVal)) return false;
    JSObjectRef evt = JSObjectMake(ctx, NULL, NULL);
    JSStringRef kType = JSStringCreateWithUTF8CString("type");
    JSStringRef vType = JSStringCreateWithUTF8CString(typeName);
    JSObjectSetProperty(ctx, evt, kType, JSValueMakeString(ctx, vType), kJSPropertyAttributeNone, NULL);
    JSStringRelease(vType); JSStringRelease(kType);
    JSStringRef kCancel = JSStringCreateWithUTF8CString("cancelable");
    JSObjectSetProperty(ctx, evt, kCancel, JSValueMakeBoolean(ctx, cancelable), kJSPropertyAttributeNone, NULL);
    JSStringRelease(kCancel);
    JSStringRef kDef = JSStringCreateWithUTF8CString("defaultPrevented");
    JSObjectSetProperty(ctx, evt, kDef, JSValueMakeBoolean(ctx, false), kJSPropertyAttributeNone, NULL);
    JSStringRelease(kDef);
    JSStringRef kTarget = JSStringCreateWithUTF8CString("target");
    JSObjectSetProperty(ctx, evt, kTarget, canvasObj, kJSPropertyAttributeNone, NULL);
    JSStringRelease(kTarget);
    JSStringRef kPrev = JSStringCreateWithUTF8CString("preventDefault");
    JSObjectRef prevFn = JSObjectMakeFunctionWithCallback(ctx, kPrev, event_prevent_default);
    JSObjectSetProperty(ctx, evt, kPrev, prevFn, kJSPropertyAttributeNone, NULL);
    JSStringRelease(kPrev);
    JSValueRef arg = evt;
    JSObjectCallAsFunction(ctx, (JSObjectRef)dispatchVal, canvasObj, 1, &arg, exc);
    JSValueRef dp = get_prop(ctx, evt, "defaultPrevented", NULL);
    return dp && JSValueToBoolean(ctx, dp);
}

#define CONTEXT_TASK_EXT_KEY "__ckLoseExt"

typedef struct {
    uint32_t gen;
    bool isRestore;
} ContextEventTask;

static void context_event_task_finalize(JSObjectRef obj) {
    free(JSObjectGetPrivate(obj));
}

static JSValueRef context_event_task_run(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                         const JSValueRef argv[], JSValueRef *exc) {
    (void)self; (void)argc; (void)argv;
    ContextEventTask *task = JSObjectGetPrivate(fn);
    if (!task) return JSValueMakeUndefined(ctx);
    JSValueRef extVal = get_prop(ctx, fn, CONTEXT_TASK_EXT_KEY, NULL);
    if (!extVal || !JSValueIsObjectOfClass(ctx, extVal, gLoseContextExtClass)) return JSValueMakeUndefined(ctx);
    JSObjectRef extObj = (JSObjectRef)extVal;
    LoseContextExt *le = JSObjectGetPrivate(extObj);
    CouchGLContext *c = le ? le->context : NULL;
    if (!c) return JSValueMakeUndefined(ctx);
    NativeScope scope = native_enter(c);
    if (task->gen == c->contextLostGen) {
        if (!task->isRestore) {
            if (c->contextLost) {
                bool prevented = dispatch_context_event(ctx, extObj, "webglcontextlost", true, exc);
                if (task->gen == c->contextLostGen && c->contextLost && prevented) {
                    c->contextRestorable = true;
                }
            }
        } else {
            if (c->contextLost) {
                if (le->nativeExt) canvas_native_webgl_lose_context_restore_context(le->nativeExt);
                reset_context_state(ctx, c, extObj, true);
                reset_native_gl_state(c);
                c->contextLost = false;
                c->contextLostErrorPending = false;
                c->contextRestorable = false;
                c->contextLostGen++;
                dispatch_context_event(ctx, extObj, "webglcontextrestored", false, exc);
            }
        }
    }
    native_exit(&scope);
    return JSValueMakeUndefined(ctx);
}

static void schedule_context_event_task(JSContextRef ctx, JSObjectRef extObj, uint32_t gen, bool isRestore) {
    ContextEventTask *task = calloc(1, sizeof(ContextEventTask));
    if (!task) return;
    task->gen = gen;
    task->isRestore = isRestore;
    JSObjectRef taskFn = JSObjectMake(ctx, gContextTaskClass, task);
    JSStringRef k = JSStringCreateWithUTF8CString(CONTEXT_TASK_EXT_KEY);
    JSObjectSetProperty(ctx, taskFn, k, extObj,
                        kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
    JSStringRelease(k);
    JSObjectRef global = JSContextGetGlobalObject(ctx);
    JSValueRef setTimeoutVal = get_prop(ctx, global, "setTimeout", NULL);
    JSValueRef ignoredExc = NULL;
    if (setTimeoutVal && JSValueIsObject(ctx, setTimeoutVal) && JSObjectIsFunction(ctx, (JSObjectRef)setTimeoutVal)) {
        JSValueRef args[2] = { taskFn, JSValueMakeNumber(ctx, 0) };
        JSObjectCallAsFunction(ctx, (JSObjectRef)setTimeoutVal, NULL, 2, args, &ignoredExc);
        return;
    }
    // Fallback for bare JSContexts without setTimeout: queue asynchronously via Promise.resolve().then(taskFn).
    JSValueRef promiseCtor = get_prop(ctx, global, "Promise", NULL);
    if (promiseCtor && JSValueIsObject(ctx, promiseCtor)) {
        JSValueRef resolveVal = get_prop(ctx, (JSObjectRef)promiseCtor, "resolve", NULL);
        if (resolveVal && JSValueIsObject(ctx, resolveVal) && JSObjectIsFunction(ctx, (JSObjectRef)resolveVal)) {
            JSValueRef p = JSObjectCallAsFunction(ctx, (JSObjectRef)resolveVal, (JSObjectRef)promiseCtor, 0, NULL, &ignoredExc);
            if (p && !ignoredExc && JSValueIsObject(ctx, p)) {
                JSValueRef thenVal = get_prop(ctx, (JSObjectRef)p, "then", NULL);
                if (thenVal && JSValueIsObject(ctx, thenVal) && JSObjectIsFunction(ctx, (JSObjectRef)thenVal)) {
                    JSValueRef arg = taskFn;
                    JSObjectCallAsFunction(ctx, (JSObjectRef)thenVal, (JSObjectRef)p, 1, &arg, &ignoredExc);
                }
            }
        }
    }
}

static JSValueRef lose_context_lose(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                    const JSValueRef argv[], JSValueRef *exc) {
    (void)fn; (void)argc; (void)argv;
    if (!self || !JSValueIsObjectOfClass(ctx, self, gLoseContextExtClass)) {
        throw_type_error(ctx, "WEBGL_lose_context.loseContext: Illegal invocation", exc);
        return JSValueMakeUndefined(ctx);
    }
    LoseContextExt *le = JSObjectGetPrivate(self);
    CouchGLContext *c = le ? le->context : NULL;
    if (!c) return JSValueMakeUndefined(ctx);
    NativeScope scope = native_enter(c);
    if (is_context_lost(c)) {
        stash_error(c, COUCH_GL_INVALID_OPERATION);
    } else {
        drain_native_gl_errors(c);
        reset_context_state(ctx, c, self, true);
        c->contextLost = true;
        c->contextLostErrorPending = true;
        c->contextRestorable = false;
        c->contextLostGen++;
        if (le->nativeExt) canvas_native_webgl_lose_context_lose_context(le->nativeExt);
        schedule_context_event_task(ctx, self, c->contextLostGen, false);
    }
    native_exit(&scope);
    return JSValueMakeUndefined(ctx);
}

static JSValueRef lose_context_restore(JSContextRef ctx, JSObjectRef fn, JSObjectRef self, size_t argc,
                                       const JSValueRef argv[], JSValueRef *exc) {
    (void)fn; (void)argc; (void)argv;
    if (!self || !JSValueIsObjectOfClass(ctx, self, gLoseContextExtClass)) {
        throw_type_error(ctx, "WEBGL_lose_context.restoreContext: Illegal invocation", exc);
        return JSValueMakeUndefined(ctx);
    }
    LoseContextExt *le = JSObjectGetPrivate(self);
    CouchGLContext *c = le ? le->context : NULL;
    if (!c) return JSValueMakeUndefined(ctx);
    NativeScope scope = native_enter(c);
    if (!is_context_lost(c)) {
        raise_error(c, COUCH_GL_INVALID_OPERATION);
    } else if (!c->contextRestorable) {
        stash_error(c, COUCH_GL_INVALID_OPERATION);
    } else {
        c->contextRestorable = false;
        schedule_context_event_task(ctx, self, c->contextLostGen, true);
    }
    native_exit(&scope);
    return JSValueMakeUndefined(ctx);
}

static const JSStaticFunction kLoseContextFunctions[] = {
    { "loseContext",    lose_context_lose,    kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete },
    { "restoreContext", lose_context_restore, kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete },
    { NULL, NULL, 0 },
};

typedef struct {
    const char *name;
    uint32_t bit;
} WebGLExtDesc;

static const WebGLExtDesc kSupportedExtTable[] = {
    { "EXT_color_buffer_float",         COUCH_GL_EXT_COLOR_BUFFER_FLOAT },
    { "EXT_color_buffer_half_float",    COUCH_GL_EXT_COLOR_BUFFER_HALF_FLOAT },
    { "EXT_float_blend",                COUCH_GL_EXT_FLOAT_BLEND },
    { "EXT_texture_filter_anisotropic", COUCH_GL_EXT_ANISOTROPIC },
    { "OES_texture_float_linear",       COUCH_GL_EXT_TEXTURE_FLOAT_LINEAR },
    { "OES_texture_half_float_linear",  COUCH_GL_EXT_TEXTURE_HALF_FLOAT_LINEAR },
    { "WEBGL_compressed_texture_astc",  COUCH_GL_EXT_ASTC },
    { "WEBGL_compressed_texture_etc",   COUCH_GL_EXT_ETC },
    { "WEBGL_compressed_texture_etc1",  COUCH_GL_EXT_ETC1 },
    { "WEBGL_compressed_texture_pvrtc", COUCH_GL_EXT_PVRTC },
    { "WEBGL_debug_renderer_info",      COUCH_GL_EXT_DEBUG_RENDERER_INFO },
    { "WEBGL_lose_context",             COUCH_GL_EXT_LOSE_CONTEXT },
};

static bool js_string_equals_ascii_ci(JSStringRef s, const char *ascii) {
    size_t len = strlen(ascii);
    if (JSStringGetLength(s) != len) return false;
    const JSChar *chars = JSStringGetCharactersPtr(s);
    if (!chars) return len == 0;
    for (size_t i = 0; i < len; i++) {
        if (chars[i] >= 128 || tolower((unsigned char)chars[i]) != tolower((unsigned char)ascii[i])) return false;
    }
    return true;
}

static void set_ext_const(JSContextRef ctx, JSObjectRef obj, const char *name, uint32_t value) {
    JSStringRef k = JSStringCreateWithUTF8CString(name);
    JSObjectSetProperty(ctx, obj, k, JSValueMakeNumber(ctx, value),
                        kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontDelete, NULL);
    JSStringRelease(k);
}

static JSObjectRef make_ext_object(JSContextRef ctx, CouchGLContext *c, JSObjectRef receiverGL, const WebGLExtDesc *desc) {
    uint32_t bit = desc->bit;
    if (bit == COUCH_GL_EXT_LOSE_CONTEXT) {
        LoseContextExt *le = calloc(1, sizeof(LoseContextExt));
        if (!le) return NULL;
        atomic_fetch_add(&c->refs, 1);
        le->context = c;
        struct WebGLExtension *raw = canvas_native_webgl_get_extension("WEBGL_lose_context", c->state);
        if (raw) {
            if (!canvas_native_webgl_context_extension_is_none(raw) &&
                canvas_native_webgl_context_extension_get_type(raw) == WebGLExtensionTypeWebGLExtensionTypeWEBGL_lose_context) {
                // to_lose_context consumes `raw` (Box::from_raw); do not destroy `raw` afterwards.
                le->nativeExt = canvas_native_webgl_context_extension_to_lose_context(raw);
            } else {
                canvas_native_webgl_extension_destroy(raw);
            }
        }
        JSObjectRef obj = JSObjectMake(ctx, gLoseContextExtClass, le);
        if (receiverGL) {
            JSStringRef k = JSStringCreateWithUTF8CString(LOSE_CTX_GL_KEY);
            JSObjectSetProperty(ctx, obj, k, receiverGL,
                                kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
            JSStringRelease(k);
        }
        return obj;
    }
    // Notify CanvasNative when it recognizes this extension, without relying on it to build the JS object.
    struct WebGLExtension *cnExt = canvas_native_webgl_get_extension(desc->name, c->state);
    if (cnExt) canvas_native_webgl_extension_destroy(cnExt);

    JSObjectRef obj = JSObjectMake(ctx, NULL, NULL);
    if (bit & (COUCH_GL_EXT_ETC | COUCH_GL_EXT_ETC1 | COUCH_GL_EXT_ASTC | COUCH_GL_EXT_PVRTC)) {
        for (size_t i = 0; i < COUNT_OF(kCompressedFormats); i++) {
            if (kCompressedFormats[i].ext != bit) continue;
            set_ext_const(ctx, obj, kCompressedFormats[i].name, kCompressedFormats[i].format);
        }
        if (bit == COUCH_GL_EXT_ASTC) {
            JSStringRef k = JSStringCreateWithUTF8CString("getSupportedProfiles");
            JSObjectRef f = JSObjectMakeFunctionWithCallback(ctx, k, c->astcHdr ? astc_profiles_ldr_hdr : astc_profiles_ldr);
            JSObjectSetProperty(ctx, obj, k, f, kJSPropertyAttributeNone, NULL);
            JSStringRelease(k);
        }
    } else if (bit == COUCH_GL_EXT_COLOR_BUFFER_HALF_FLOAT) {
        set_ext_const(ctx, obj, "RGBA16F_EXT", 0x881A);
        set_ext_const(ctx, obj, "RGB16F_EXT", 0x881B);
        set_ext_const(ctx, obj, "FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE_EXT", 0x8211);
        set_ext_const(ctx, obj, "UNSIGNED_NORMALIZED_EXT", 0x8C17);
    } else if (bit == COUCH_GL_EXT_ANISOTROPIC) {
        set_ext_const(ctx, obj, "TEXTURE_MAX_ANISOTROPY_EXT", COUCH_GL_TEXTURE_MAX_ANISOTROPY_EXT);
        set_ext_const(ctx, obj, "MAX_TEXTURE_MAX_ANISOTROPY_EXT", COUCH_GL_MAX_TEXTURE_MAX_ANISOTROPY_EXT);
    } else if (bit == COUCH_GL_EXT_DEBUG_RENDERER_INFO) {
        set_ext_const(ctx, obj, "UNMASKED_VENDOR_WEBGL", COUCH_GL_UNMASKED_VENDOR_WEBGL);
        set_ext_const(ctx, obj, "UNMASKED_RENDERER_WEBGL", COUCH_GL_UNMASKED_RENDERER_WEBGL);
    }
    return obj;
}

GLFN(getExtension) {
    STATE_RAW();
    if (!require_args(ctx, argc, 1, "getExtension", exc)) return JSValueMakeNull(ctx);
    JSStringRef s = JSValueToStringCopy(ctx, argv[0], exc);
    if (!s) return JSValueMakeNull(ctx);
    if (is_context_lost(C_)) {
        JSStringRelease(s);
        return JSValueMakeNull(ctx);
    }
    for (size_t i = 0; i < COUNT_OF(kSupportedExtTable); i++) {
        if (!js_string_equals_ascii_ci(s, kSupportedExtTable[i].name)) continue;
        JSStringRelease(s);
        if (!(C_->supportedExtensions & kSupportedExtTable[i].bit)) return JSValueMakeNull(ctx);
        JSObjectRef nativeGL = ctx_object(ctx, self);
        JSObjectRef cache = NULL;
        if (nativeGL) {
            JSValueRef cv = get_prop(ctx, nativeGL, EXT_CACHE_KEY, NULL);
            if (cv && JSValueIsObject(ctx, cv)) cache = (JSObjectRef)cv;
        }
        JSStringRef nameKey = JSStringCreateWithUTF8CString(kSupportedExtTable[i].name);
        if (cache) {
            JSValueRef existing = JSObjectGetProperty(ctx, cache, nameKey, NULL);
            if (existing && JSValueIsObject(ctx, existing)) {
                C_->enabledExtensions |= kSupportedExtTable[i].bit;
                JSStringRelease(nameKey);
                return existing;
            }
        }
        JSObjectRef extObj = make_ext_object(ctx, C_, self ? self : nativeGL, &kSupportedExtTable[i]);
        if (!extObj) {
            JSStringRelease(nameKey);
            return JSValueMakeNull(ctx);
        }
        C_->enabledExtensions |= kSupportedExtTable[i].bit;
        if (cache) {
            // Configurable so reset_context_state can clear cached extensions on context loss.
            JSObjectSetProperty(ctx, cache, nameKey, extObj, kJSPropertyAttributeReadOnly, NULL);
        }
        JSStringRelease(nameKey);
        return extObj;
    }
    JSStringRelease(s);
    return JSValueMakeNull(ctx);
}

GLFN(getSupportedExtensions) {
    STATE_RAW();
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    JSValueRef vals[COUNT_OF(kSupportedExtTable)];
    size_t n = 0;
    for (size_t i = 0; i < COUNT_OF(kSupportedExtTable); i++) {
        if (C_->supportedExtensions & kSupportedExtTable[i].bit) {
            JSStringRef s = JSStringCreateWithUTF8CString(kSupportedExtTable[i].name);
            vals[n++] = JSValueMakeString(ctx, s);
            JSStringRelease(s);
        }
    }
    return JSObjectMakeArray(ctx, n, vals, exc);
}

static bool is_array_buffer_view(JSContextRef ctx, JSValueRef v, JSValueRef *exc);

typedef struct { int32_t alignment, rowLength, skipPixels, skipRows; } PackState;

// The PACK_* settings GL applies to readPixels, read from GL itself where the shim can (CanvasNative's getter
// does not report every one); WebGL 1 has only PACK_ALIGNMENT.
static PackState pack_state(CouchGLContext *C_) {
    PackState p = { 4, 0, 0, 0 };
#if COUCH_GL_HAS_GLES
    if (canvas_native_webgl_make_current(C_->state)) {
        glGetIntegerv(GL_PACK_ALIGNMENT, &p.alignment);
        if (C_->version >= 2) {
            glGetIntegerv(GL_PACK_ROW_LENGTH, &p.rowLength);
            glGetIntegerv(GL_PACK_SKIP_PIXELS, &p.skipPixels);
            glGetIntegerv(GL_PACK_SKIP_ROWS, &p.skipRows);
        }
        return p;
    }
#endif
    p.alignment = int_parameter(C_, COUCH_GL_PACK_ALIGNMENT, 4);
    if (C_->version >= 2) {
        p.rowLength = int_parameter(C_, COUCH_GL_PACK_ROW_LENGTH, 0);
        p.skipPixels = int_parameter(C_, COUCH_GL_PACK_SKIP_PIXELS, 0);
        p.skipRows = int_parameter(C_, COUCH_GL_PACK_SKIP_ROWS, 0);
    }
    return p;
}

// readPixels(x, y, width, height, format, type, dstData)                   WebGL 1 and 2
// readPixels(x, y, width, height, format, type, pboOffset)                 WebGL 2, PIXEL_PACK_BUFFER bound
// readPixels(x, y, width, height, format, type, dstData, dstOffset)        WebGL 2
// GL writes width × height pixels laid out by the PACK_* settings, and CanvasNative hands it the client pointer
// unchecked, so the view must hold them from dstOffset; nothing that fails a check reaches GL.
GLFN(readPixels) {
    STATE();
    if (!require_args(ctx, argc, 7, "readPixels", exc)) UNDEF;
    double n[6];
    for (size_t i = 0; i < 6; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    int32_t x = idl_i32(n[0]), y = idl_i32(n[1]), w = idl_i32(n[2]), h = idl_i32(n[3]);
    uint32_t format = idl_u32(n[4]), type = idl_u32(n[5]);
    bool webgl2 = C_->version >= 2, withOffset = webgl2 && argc > 7;
    JSValueRef dst = argv[6];
    bool nullish = JSValueIsNull(ctx, dst) || JSValueIsUndefined(ctx, dst);
    bool view = !nullish && is_array_buffer_view(ctx, dst, exc);
    if (exc && *exc) UNDEF;
    if ((!nullish && !view && (JSValueIsObject(ctx, dst) || !webgl2 || withOffset)) || (nullish && withOffset)) {
        throw_type_error(ctx, "readPixels: parameter 7 is not of type 'ArrayBufferView'.", exc);
        UNDEF;
    }
    size_t needed;
    if (!view && !nullish) {
        double offsetArg;
        if (!idl_number(ctx, argc, argv, 6, &offsetArg, exc)) UNDEF;
        int64_t offset = idl_i64(offsetArg);
        if (!C_->packBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        if (tf_buffer_is_bound_indexed(C_, C_->packBuffer)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        if (offset < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
        PackState p = pack_state(C_);
        uint32_t err = couch_gl_pack_byte_length(format, type, w, h, p.alignment, p.rowLength, p.skipPixels, p.skipRows, &needed);
        if (err) { raise_error(C_, err); UNDEF; }
#if COUCH_GL_HAS_GLES
        // CanvasNative has no offset form. The write must fit the bound buffer from `offset`.
        if (!canvas_native_webgl_make_current(S)) UNDEF;
        GLint64 size = 0;
        glGetBufferParameteri64v(GL_PIXEL_PACK_BUFFER, GL_BUFFER_SIZE, &size);
        if (offset > size || needed > (uint64_t)(size - offset)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
        glReadPixels(x, y, w, h, format, type, (void *)(intptr_t)offset);
#else
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
#endif
        UNDEF;
    }
    double dstOffsetArg = 0;
    if (withOffset && !idl_number(ctx, argc, argv, 7, &dstOffsetArg, exc)) UNDEF;
    if (webgl2 && C_->packBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (nullish) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    PackState p = pack_state(C_);
    uint32_t err = couch_gl_pack_byte_length(format, type, w, h, p.alignment, p.rowLength, p.skipPixels, p.skipRows, &needed);
    if (err) { raise_error(C_, err); UNDEF; }
    // A DataView (type None) never matches: rejected before its getters run.
    JSTypedArrayType viewType = JSValueGetTypedArrayType(ctx, dst, exc);
    if (exc && *exc) UNDEF;
    if (!couch_gl_view_matches_type(viewType, type)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, dst, &b, exc)) {
        if (!(exc && *exc)) raise_error(C_, COUCH_GL_INVALID_OPERATION);  // detached
        UNDEF;
    }
    uint64_t dstOffset = idl_u64(dstOffsetArg);
    size_t es = element_size(b.type), count = b.byteLength / es, skip;
    if (dstOffset > count || __builtin_mul_overflow((size_t)dstOffset, es, &skip)) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    size_t available = b.byteLength - skip;
    if (needed > available) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    uint8_t *pixels = b.bytes ? (uint8_t *)b.bytes + skip : kEmptyPixels;  // a zero-size read writes nothing
    if (b.type == kJSTypedArrayTypeFloat32Array)
        canvas_native_webgl_read_pixels_f32(x, y, w, h, format, type, (float *)pixels, available / 4, S);
    else if (b.type == kJSTypedArrayTypeUint16Array)
        canvas_native_webgl_read_pixels_u16(x, y, w, h, format, type, (uint16_t *)pixels, available / 2, S);
    else
        canvas_native_webgl_read_pixels_u8(x, y, w, h, format, type, pixels, available, S);
    UNDEF;
}

// MARK: - WebGL2

GLFN(createVertexArray) {
    STATE_NULL();
    WEBGL2_ONLY("createVertexArray");
    uint32_t vao = canvas_native_webgl2_create_vertex_array(S);
    vertex_state_reset(C_, vao);
    return wrap_object(ctx, gVertexArrayClass, vao);
}
GLFN(bindVertexArray) {
    STATE();
    WEBGL2_ONLY("bindVertexArray");
    uint32_t vao = UNWRAP(0, gVertexArrayClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl2_bind_vertex_array(vao, S);
    track_bind_vertex_array(C_, vao);
    UNDEF;
}
GLFN(deleteVertexArray) {
    STATE();
    WEBGL2_ONLY("deleteVertexArray");
    uint32_t vao = UNWRAP(0, gVertexArrayClass);
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl2_delete_vertex_array_with_vertex_array(vao, S);
    if (vao) obj_track_call(C_, 3, COUCH_GL_HANDLE_VERTEX_ARRAY, vao, NULL);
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
static bool draw_program_ready(CouchGLContext *c, uint32_t progId) {
#if COUCH_GL_HAS_GLES
    GLuint prog = (GLuint)progId;
    GLint linked = GL_FALSE;
    glGetProgramiv(prog, GL_LINK_STATUS, &linked);
    if (!linked) return false;

    // 1) Check active vertex attribute float/int/uint compatibility across all matrix/array column slots.
    GLint activeCount = 0, maxLen = 0;
    glGetProgramiv(prog, GL_ACTIVE_ATTRIBUTES, &activeCount);
    glGetProgramiv(prog, GL_ACTIVE_ATTRIBUTE_MAX_LENGTH, &maxLen);
    if (activeCount > 0 && maxLen > 0) {
        char stackName[128];
        char *nameBuf = maxLen <= (GLint)sizeof(stackName) ? stackName : malloc((size_t)maxLen);
        if (!nameBuf) return false;
        bool ok = true;
        for (GLint i = 0; i < activeCount && ok; i++) {
            GLsizei len = 0;
            GLint size = 0;
            GLenum type = 0;
            glGetActiveAttrib(prog, (GLuint)i, maxLen, &len, &size, &type, nameBuf);
            if (len <= 0) continue;
            GLint loc = glGetAttribLocation(prog, nameBuf);
            if (loc < 0 || (uint32_t)loc >= c->attribLimit) continue;
            uint8_t wantKind = 0;
            if (type == GL_INT || type == GL_INT_VEC2 || type == GL_INT_VEC3 || type == GL_INT_VEC4) wantKind = 1;
            else if (type == GL_UNSIGNED_INT || type == GL_UNSIGNED_INT_VEC2 ||
                     type == GL_UNSIGNED_INT_VEC3 || type == GL_UNSIGNED_INT_VEC4) wantKind = 2;
            GLint cols = 1;
            switch (type) {
                case GL_FLOAT_MAT2: case GL_FLOAT_MAT2x3: case GL_FLOAT_MAT2x4: cols = 2; break;
                case GL_FLOAT_MAT3: case GL_FLOAT_MAT3x2: case GL_FLOAT_MAT3x4: cols = 3; break;
                case GL_FLOAT_MAT4: case GL_FLOAT_MAT4x2: case GL_FLOAT_MAT4x3: cols = 4; break;
                default: break;
            }
            GLint slots = cols * (size > 1 ? size : 1);
            for (GLint col = 0; col < slots; col++) {
                uint32_t slotLoc = (uint32_t)(loc + col);
                if (slotLoc >= c->attribLimit) break;
                GLint enabled = GL_FALSE;
                glGetVertexAttribiv(slotLoc, GL_VERTEX_ATTRIB_ARRAY_ENABLED, &enabled);
                if (enabled) {
                    GLint isInt = GL_FALSE, arrType = 0;
                    glGetVertexAttribiv(slotLoc, GL_VERTEX_ATTRIB_ARRAY_INTEGER, &isInt);
                    glGetVertexAttribiv(slotLoc, GL_VERTEX_ATTRIB_ARRAY_TYPE, &arrType);
                    if (wantKind == 0) {
                        if (isInt) { ok = false; break; }
                    } else if (wantKind == 1) {
                        bool signedArr = (arrType == GL_BYTE || arrType == GL_SHORT || arrType == GL_INT);
                        if (!isInt || !signedArr) { ok = false; break; }
                    } else {
                        bool unsignedArr = (arrType == GL_UNSIGNED_BYTE || arrType == GL_UNSIGNED_SHORT || arrType == GL_UNSIGNED_INT);
                        if (!isInt || !unsignedArr) { ok = false; break; }
                    }
                } else if (c->currentAttribType[slotLoc] != wantKind) {
                    ok = false;
                    break;
                }
            }
        }
        if (nameBuf != stackName) free(nameBuf);
        if (!ok) return false;
    }

    // 2) Check active uniform block backing buffers (WebGL 2 §5.14 ACTIVE_UNIFORM_BLOCK_BACKING).
    GLint blockCount = 0;
    glGetProgramiv(prog, GL_ACTIVE_UNIFORM_BLOCKS, &blockCount);
    if (blockCount > 0) {
        GLint prevUbo = 0;
        glGetIntegerv(GL_UNIFORM_BUFFER_BINDING, &prevUbo);
        bool uboOk = true;
        for (GLint b = 0; b < blockCount; b++) {
            GLint binding = 0, dataSize = 0;
            glGetActiveUniformBlockiv(prog, (GLuint)b, GL_UNIFORM_BLOCK_BINDING, &binding);
            glGetActiveUniformBlockiv(prog, (GLuint)b, GL_UNIFORM_BLOCK_DATA_SIZE, &dataSize);
            if (binding < 0 || (uint32_t)binding >= c->maxUniformBufferBindings) { uboOk = false; break; }
            GLint ubo = 0;
            glGetIntegeri_v(GL_UNIFORM_BUFFER_BINDING, (GLuint)binding, &ubo);
            if (ubo <= 0) { uboOk = false; break; }
            GLint64 boundStart = 0, boundSize = 0, bufSize = 0;
            glGetInteger64i_v(GL_UNIFORM_BUFFER_START, (GLuint)binding, &boundStart);
            glGetInteger64i_v(GL_UNIFORM_BUFFER_SIZE, (GLuint)binding, &boundSize);
            glBindBuffer(GL_UNIFORM_BUFFER, (GLuint)ubo);
            glGetBufferParameteri64v(GL_UNIFORM_BUFFER, GL_BUFFER_SIZE, &bufSize);
            GLint64 avail = (boundStart >= 0 && boundStart < bufSize) ? (bufSize - boundStart) : 0;
            if (boundSize > 0 && boundSize < avail) avail = boundSize;
            if (avail < (GLint64)dataSize) { uboOk = false; break; }
        }
        glBindBuffer(GL_UNIFORM_BUFFER, (GLuint)prevUbo);
        if (!uboOk) return false;
    }
    return true;
#else
    (void)c; (void)progId;
    return true;
#endif
}

GLFN(drawRangeElements) {
    STATE_RAW();
    WEBGL2_ONLY("drawRangeElements");
    if (!require_args(ctx, argc, 6, "drawRangeElements", exc)) UNDEF;
    IDL_NUM(modeArg, 0); IDL_NUM(startArg, 1); IDL_NUM(endArg, 2);
    IDL_NUM(countArg, 3); IDL_NUM(typeArg, 4); IDL_NUM(offsetArg, 5);
    if (is_context_lost(C_)) UNDEF;
    uint32_t mode = idl_u32(modeArg), start = idl_u32(startArg), end = idl_u32(endArg), type = idl_u32(typeArg);
    int32_t count = idl_i32(countArg);
    int64_t offset = idl_i64(offsetArg);
    if (mode > 0x0006 /* TRIANGLE_FAN */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    uint64_t indexSize = 0;
    if (type == 0x1401 /* UNSIGNED_BYTE */) indexSize = 1;
    else if (type == 0x1403 /* UNSIGNED_SHORT */) indexSize = 2;
    else if (type == 0x1405 /* UNSIGNED_INT */) indexSize = 4;
    else {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    if (end < start || count < 0 || offset < 0) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    if ((uint64_t)offset % indexSize != 0) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    gStats.drawCalls++;
    if (!draw_ready(C_, true)) UNDEF;
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(S)) UNDEF;
    GLint curProg = 0;
    glGetIntegerv(GL_CURRENT_PROGRAM, &curProg);
    if (curProg <= 0 || !draw_program_ready(C_, (uint32_t)curProg)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    if (count > 0) {
        GLint64 eabSize = 0;
        glGetBufferParameteri64v(GL_ELEMENT_ARRAY_BUFFER, GL_BUFFER_SIZE, &eabSize);
        uint64_t byteCount = (uint64_t)count * indexSize;
        if (eabSize < 0 || (uint64_t)offset > (uint64_t)eabSize || byteCount > (uint64_t)eabSize - (uint64_t)offset) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
    }
#endif
    canvas_native_webgl2_draw_range_elements(mode, start, end, count, type, (intptr_t)offset, S);
    UNDEF;
}
GLFN(vertexAttribDivisor) { STATE(); canvas_native_webgl2_vertex_attrib_divisor(ARGU(0), ARGU(1), S); UNDEF; }
GLFN(vertexAttribIPointer) { (void)fn; return attrib_pointer(ctx, self, argc, argv, exc, true); }
GLFN(vertexAttribI4i) {
    STATE_RAW();
    WEBGL2_ONLY("vertexAttribI4i");
    if (!require_args(ctx, argc, 5, "vertexAttribI4i", exc)) UNDEF;
    IDL_NUM(iArg, 0); IDL_NUM(xArg, 1); IDL_NUM(yArg, 2); IDL_NUM(zArg, 3); IDL_NUM(wArg, 4);
    if (is_context_lost(C_)) UNDEF;
    uint32_t idx = idl_u32(iArg);
    if (idx >= C_->attribLimit) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    canvas_native_webgl2_vertex_attrib_i4i(idx, idl_i32(xArg), idl_i32(yArg), idl_i32(zArg), idl_i32(wArg), S);
    C_->currentAttribType[idx] = 1;
    UNDEF;
}
GLFN(vertexAttribI4ui) {
    STATE_RAW();
    WEBGL2_ONLY("vertexAttribI4ui");
    if (!require_args(ctx, argc, 5, "vertexAttribI4ui", exc)) UNDEF;
    IDL_NUM(iArg, 0); IDL_NUM(xArg, 1); IDL_NUM(yArg, 2); IDL_NUM(zArg, 3); IDL_NUM(wArg, 4);
    if (is_context_lost(C_)) UNDEF;
    uint32_t idx = idl_u32(iArg);
    if (idx >= C_->attribLimit) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    canvas_native_webgl2_vertex_attrib_i4ui(idx, idl_u32(xArg), idl_u32(yArg), idl_u32(zArg), idl_u32(wArg), S);
    C_->currentAttribType[idx] = 2;
    UNDEF;
}
static bool webgl2_receiver(JSContextRef ctx, CouchGLContext *C_, const char *fn, JSValueRef *exc) {
    if (C_->version >= 2) return true;
    char msg[96];
    snprintf(msg, sizeof(msg), "%s: Illegal invocation", fn);
    throw_type_error(ctx, msg, exc);
    return false;
}
static JSValueRef attrib_i4v(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                             bool isUnsigned, const char *fn) {
    STATE_RAW();
    if (!webgl2_receiver(ctx, C_, fn, exc) || !require_args(ctx, argc, 2, fn, exc)) UNDEF;
    IDL_NUM(iArg, 0);
    uint32_t idx = idl_u32(iArg);
    IntArg ia;
    bool ok = int32_arg(ctx, C_, argc, argv, 1, argc,
                        isUnsigned ? kJSTypedArrayTypeUint32Array : kJSTypedArrayTypeInt32Array, &ia, exc);
    if (exc && *exc) { free(ia.heap); UNDEF; }
    if (is_context_lost(C_)) { free(ia.heap); UNDEF; }
    if (!ok || ia.n < 4 || idx >= C_->attribLimit) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        free(ia.heap);
        UNDEF;
    }
    if (isUnsigned) canvas_native_webgl2_vertex_attrib_i4uiv(idx, (const uint32_t *)ia.p, 4, S);
    else canvas_native_webgl2_vertex_attrib_i4iv(idx, ia.p, 4, S);
    C_->currentAttribType[idx] = isUnsigned ? 2 : 1;
    free(ia.heap);
    UNDEF;
}
GLFN(vertexAttribI4iv) { (void)fn; return attrib_i4v(ctx, self, argc, argv, exc, false, "vertexAttribI4iv"); }
GLFN(vertexAttribI4uiv) { (void)fn; return attrib_i4v(ctx, self, argc, argv, exc, true, "vertexAttribI4uiv"); }
static bool is_valid_draw_buffer_enum(const CouchGLContext *c, uint32_t b) {
    if (b == COUCH_GL_NONE || b == COUCH_GL_BACK) return true;
    return b >= COUCH_GL_COLOR_ATTACHMENT0 && b < COUCH_GL_COLOR_ATTACHMENT0 + c->maxColorAttachments;
}
GLFN(drawBuffers) {
    STATE();
    WEBGL2_ONLY("drawBuffers");
    if (!require_args(ctx, argc, 1, "drawBuffers", exc)) UNDEF;
    // WebGL 2 §5.14.4: buffers is WebIDL `sequence<GLenum>`, so every iterable (including Int32Array) iterates.
    NumberSeq q;
    bool ok = sequence_numbers(ctx, C_, argv[0], &q, exc);
    if (exc && *exc) { seq_free(&q); UNDEF; }
    if (is_context_lost(C_)) { seq_free(&q); UNDEF; }
    if (!ok) { raise_error(C_, COUCH_GL_INVALID_VALUE); seq_free(&q); UNDEF; }
    uint32_t stackBufs[VEC_STACK];
    uint32_t *heapBufs = NULL;
    uint32_t *bufs = q.n <= VEC_STACK ? stackBufs : (heapBufs = malloc(q.n * sizeof(uint32_t)));
    if (!bufs) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); seq_free(&q); UNDEF; }
    for (size_t k = 0; k < q.n; k++) bufs[k] = idl_u32(q.p[k]);
    size_t n = q.n;
    seq_free(&q);
    if (C_->drawFramebuffer == 0) {
        // Default framebuffer (backed by CanvasNative's own FBO): WebGL 2 / ES 3.0 §4.2.1 allows only
        // [BACK] or [NONE], mapping BACK to the backing FBO's COLOR_ATTACHMENT0.
        if (n > C_->maxDrawBuffers) {
            raise_error(C_, COUCH_GL_INVALID_VALUE);
        } else {
            bool badEnum = false;
            for (size_t k = 0; k < n; k++) {
                if (!is_valid_draw_buffer_enum(C_, bufs[k])) { badEnum = true; break; }
            }
            if (badEnum) {
                raise_error(C_, COUCH_GL_INVALID_ENUM);
            } else if (n != 1) {
                raise_error(C_, COUCH_GL_INVALID_OPERATION);
            } else {
                uint32_t b = bufs[0];
                if (b == COUCH_GL_BACK) {
                    uint32_t mapped = C_->defaultFramebuffer ? COUCH_GL_COLOR_ATTACHMENT0 : COUCH_GL_BACK;
                    canvas_native_webgl2_draw_buffers(&mapped, 1, S);
                } else if (b == COUCH_GL_NONE) {
                    uint32_t mapped = COUCH_GL_NONE;
                    canvas_native_webgl2_draw_buffers(&mapped, 1, S);
                } else {
                    raise_error(C_, COUCH_GL_INVALID_OPERATION);
                }
            }
        }
    } else {
        canvas_native_webgl2_draw_buffers(n ? bufs : (const uint32_t *)kEmptyBytes, n, S);
    }
    free(heapBufs);
    UNDEF;
}
GLFN(readBuffer) {
    STATE();
    WEBGL2_ONLY("readBuffer");
    if (!require_args(ctx, argc, 1, "readBuffer", exc)) UNDEF;
    IDL_NUM(srcArg, 0);
    if (is_context_lost(C_)) UNDEF;
    uint32_t src = idl_u32(srcArg);
    if (C_->readFramebuffer == 0) {
        if (src == COUCH_GL_BACK)
            canvas_native_webgl2_read_buffer(C_->defaultFramebuffer ? COUCH_GL_COLOR_ATTACHMENT0 : COUCH_GL_BACK, S);
        else if (src == COUCH_GL_NONE)
            canvas_native_webgl2_read_buffer(COUCH_GL_NONE, S);
        else if (src >= COUCH_GL_COLOR_ATTACHMENT0 && src < COUCH_GL_COLOR_ATTACHMENT0 + C_->maxColorAttachments)
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
        else
            raise_error(C_, COUCH_GL_INVALID_ENUM);
    } else {
        canvas_native_webgl2_read_buffer(src, S);
    }
    UNDEF;
}
GLFN(texStorage2D) { STATE(); canvas_native_webgl2_tex_storage2d(ARGU(0), ARGI(1), ARGU(2), ARGI(3), ARGI(4), S); UNDEF; }
// texImage3D(target, level, internalformat, width, height, depth, border, format, type,
//            srcData | null | pboOffset | source[, srcOffset])
GLFN(texImage3D) {
    STATE();
    TexUpload u = { .op = TEX_IMAGE_3D, .name = "texImage3D" };
    if (argc < 10) { throw_arity(ctx, u.name, argc, "10", exc); UNDEF; }
    u.target = ARGU(0); u.level = ARGI(1); u.internalformat = ARGI(2); u.w = ARGI(3); u.h = ARGI(4); u.d = ARGI(5);
    u.border = ARGI(6); u.format = ARGU(7); u.type = ARGU(8);
    tex_sized(ctx, C_, native_gl_object(ctx, self), &u, argc, argv, 9, exc);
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

// The three overloads, picked as WebIDL resolves them (WebGL 2 §3.7.6):
//   (..., format, type, GLintptr pboOffset)
//   (..., format, type, TexImageSource source)
//   (..., format, type, ArrayBufferView? srcData, optional unsigned long long srcOffset = 0)
GLFN(texSubImage3D) {
    STATE();
    if (!require_args(ctx, argc, 11, "texSubImage3D", exc)) UNDEF;
    double n[10];
    for (size_t i = 0; i < 10; i++) if (!idl_number(ctx, argc, argv, i, &n[i], exc)) UNDEF;
    TexUpload u = { .op = TEX_SUB_IMAGE_3D, .name = "texSubImage3D" };
    u.target = idl_u32(n[0]); u.level = idl_i32(n[1]); u.x = idl_i32(n[2]); u.y = idl_i32(n[3]); u.z = idl_i32(n[4]);
    u.w = idl_i32(n[5]); u.h = idl_i32(n[6]); u.d = idl_i32(n[7]); u.format = idl_u32(n[8]); u.type = idl_u32(n[9]);
    tex_sized(ctx, C_, native_gl_object(ctx, self), &u, argc, argv, 10, exc);
    UNDEF;
}

// uniform{1,2,3,4}ui(WebGLUniformLocation? location, GLuint v0, ...), WebGL 2.
static JSValueRef uniform_ui(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                             size_t width, const char *fn) {
    STATE();
    if (!webgl2_receiver(ctx, C_, fn, exc) || !require_args(ctx, argc, 1 + width, fn, exc)) UNDEF;
    int32_t loc;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, NULL, exc);
    if (status == LOC_THREW) UNDEF;
    uint32_t v[4] = { 0, 0, 0, 0 };
    for (size_t k = 0; k < width; k++) {
        double d;
        if (!idl_number(ctx, argc, argv, 1 + k, &d, exc)) UNDEF;
        v[k] = idl_u32(d);
    }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (loc < 0) UNDEF;
    switch (width) {
        case 1: canvas_native_webgl2_uniform1ui(loc, v[0], S); break;
        case 2: canvas_native_webgl2_uniform2ui(loc, v[0], v[1], S); break;
        case 3: canvas_native_webgl2_uniform3ui(loc, v[0], v[1], v[2], S); break;
        default: canvas_native_webgl2_uniform4ui(loc, v[0], v[1], v[2], v[3], S); break;
    }
    UNDEF;
}
GLFN(uniform1ui) { (void)fn; return uniform_ui(ctx, self, argc, argv, exc, 1, "uniform1ui"); }
GLFN(uniform2ui) { (void)fn; return uniform_ui(ctx, self, argc, argv, exc, 2, "uniform2ui"); }
GLFN(uniform3ui) { (void)fn; return uniform_ui(ctx, self, argc, argv, exc, 3, "uniform3ui"); }
GLFN(uniform4ui) { (void)fn; return uniform_ui(ctx, self, argc, argv, exc, 4, "uniform4ui"); }

// uniform{1,2,3,4}uiv(location, Uint32List data, optional srcOffset = 0, optional srcLength = 0), WebGL 2 §5.14.10:
// a non-sequence is a TypeError. A null location does nothing; another context's is INVALID_OPERATION; a range past
// the data, or a count that is zero or not a multiple of `width`, is INVALID_VALUE.
static JSValueRef uniform_uiv(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[], JSValueRef *exc,
                              size_t width, const char *fn) {
    STATE_RAW();
    if (!webgl2_receiver(ctx, C_, fn, exc) || !require_args(ctx, argc, 2, fn, exc)) UNDEF;
    int32_t loc;
    double locId = 0;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, &locId, exc);
    if (status == LOC_THREW) UNDEF;
    IntArg ia;
    bool ok = int32_arg(ctx, C_, argc, argv, 1, 2, kJSTypedArrayTypeUint32Array, &ia, exc);
    if ((exc && *exc) || is_context_lost(C_)) { free(ia.heap); UNDEF; }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); free(ia.heap); UNDEF; }
    if (loc < 0) { free(ia.heap); UNDEF; }
    if (!ok || ia.n == 0 || (ia.n % width) != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(ia.heap); UNDEF; }
    if (!uniform_location_valid_for_current_program(C_, locId, &loc)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        free(ia.heap);
        UNDEF;
    }
    const uint32_t *v = (const uint32_t *)ia.p;
    switch (width) {
        case 1: canvas_native_webgl2_uniform1uiv(loc, v, ia.n, S); break;
        case 2: canvas_native_webgl2_uniform2uiv(loc, v, ia.n, S); break;
        case 3: canvas_native_webgl2_uniform3uiv(loc, v, ia.n, S); break;
        default: canvas_native_webgl2_uniform4uiv(loc, v, ia.n, S); break;
    }
    free(ia.heap);
    UNDEF;
}
GLFN(uniform1uiv) { (void)fn; return uniform_uiv(ctx, self, argc, argv, exc, 1, "uniform1uiv"); }
GLFN(uniform2uiv) { (void)fn; return uniform_uiv(ctx, self, argc, argv, exc, 2, "uniform2uiv"); }
GLFN(uniform3uiv) { (void)fn; return uniform_uiv(ctx, self, argc, argv, exc, 3, "uniform3uiv"); }
GLFN(uniform4uiv) { (void)fn; return uniform_uiv(ctx, self, argc, argv, exc, 4, "uniform4uiv"); }

static JSValueRef uniform_matrix_rect(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                      JSValueRef *exc, size_t width, const char *fn,
                                      void (*cfn)(int32_t, bool, const float *, uintptr_t, struct WebGLState *)) {
    STATE_RAW();
    if (!webgl2_receiver(ctx, C_, fn, exc) || !require_args(ctx, argc, 3, fn, exc)) UNDEF;
    int32_t loc;
    double locId = 0;
    LocationStatus status = location_arg(ctx, C_, argc, argv, 0, fn, &loc, &locId, exc);
    if (status == LOC_THREW) UNDEF;
    bool transpose = ARGB(1);
    FloatArg fa;
    bool ok = float_arg(ctx, C_, argc, argv, 2, 3, &fa, exc);
    if (exc && *exc) { free(fa.heap); UNDEF; }
    if (is_context_lost(C_)) { free(fa.heap); UNDEF; }
    if (status == LOC_FOREIGN) { raise_error(C_, COUCH_GL_INVALID_OPERATION); free(fa.heap); UNDEF; }
    if (!ok || fa.n == 0 || fa.n % width) { raise_error(C_, COUCH_GL_INVALID_VALUE); free(fa.heap); UNDEF; }
    if (loc < 0) { free(fa.heap); UNDEF; }
    // Validate that the uniform location belongs to the currently bound program and its active link generation.
    if (!uniform_location_valid_for_current_program(C_, locId, &loc)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        free(fa.heap);
        UNDEF;
    }
    cfn(loc, transpose, fa.p, fa.n, S);
    free(fa.heap);
    UNDEF;
}
GLFN(uniformMatrix2x3fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 6, "uniformMatrix2x3fv", canvas_native_webgl2_uniform_matrix2x3fv); }
GLFN(uniformMatrix3x2fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 6, "uniformMatrix3x2fv", canvas_native_webgl2_uniform_matrix3x2fv); }
GLFN(uniformMatrix2x4fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 8, "uniformMatrix2x4fv", canvas_native_webgl2_uniform_matrix2x4fv); }
GLFN(uniformMatrix4x2fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 8, "uniformMatrix4x2fv", canvas_native_webgl2_uniform_matrix4x2fv); }
GLFN(uniformMatrix3x4fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 12, "uniformMatrix3x4fv", canvas_native_webgl2_uniform_matrix3x4fv); }
GLFN(uniformMatrix4x3fv) { (void)fn; return uniform_matrix_rect(ctx, self, argc, argv, exc, 12, "uniformMatrix4x3fv", canvas_native_webgl2_uniform_matrix4x3fv); }

// MARK: - Render-target extras (copies, layered attachments, typed clears, invalidation)


// A WebGLTexture argument that may be null: 0 for null, the GL name for a live texture of this context. A non-texture
// throws TypeError; a deleted texture or another context's raises INVALID_OPERATION. False when the call must stop.
static bool nullable_texture_arg(JSContextRef ctx, CouchGLContext *C_, JSValueRef v, const char *fn, size_t param,
                                 uint32_t *out, JSValueRef *exc) {
    *out = 0;
    if (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v)) return true;
    if (!JSValueIsObjectOfClass(ctx, v, gTextureClass)) {
        char msg[112];
        snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'WebGLTexture'.", fn, param);
        throw_type_error(ctx, msg, exc);
        return false;
    }
    int64_t name = 0;
    if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)v), COUCH_GL_HANDLE_TEXTURE, C_->serial,
                               &name) != COUCH_GL_HANDLE_LIVE) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    *out = (uint32_t)name;
    return true;
}

// The WebIDL type check of a `WebGLTexture?` argument (TypeError), done while arguments convert; liveness is
// checked afterwards by nullable_texture_arg.
static bool texture_type_ok(JSContextRef ctx, JSValueRef v, const char *fn, size_t param, JSValueRef *exc) {
    if (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v) || JSValueIsObjectOfClass(ctx, v, gTextureClass)) return true;
    char msg[112];
    snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'WebGLTexture'.", fn, param);
    throw_type_error(ctx, msg, exc);
    return false;
}

// Converts argv[0 ..< n] with ToNumber (in order, stopping at the first throw).
static bool idl_numbers(JSContextRef ctx, size_t argc, const JSValueRef argv[], size_t n, double *out, JSValueRef *exc) {
    for (size_t i = 0; i < n; i++) if (!idl_number(ctx, argc, argv, i, &out[i], exc)) return false;
    return true;
}

// GL here does not range-check the layer. The texture's target is not tracked, so the bound is the larger of the
// 3D and array limits: a layer between the two reaches GL, which leaves it undefined.
static bool layer_in_range(CouchGLContext *C_, int32_t layer) {
    if (layer < 0) return false;
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return true;
    GLint max3D = 0, maxLayers = 0;
    glGetIntegerv(GL_MAX_3D_TEXTURE_SIZE, &max3D);
    glGetIntegerv(GL_MAX_ARRAY_TEXTURE_LAYERS, &maxLayers);
    return layer < (max3D > maxLayers ? max3D : maxLayers);
#else
    (void)C_;
    return true;
#endif
}

// The WebGL framebuffer bound to `target`, or false (INVALID_ENUM raised) for a target that is not a framebuffer target.
static bool bound_framebuffer(CouchGLContext *C_, uint32_t target, uint32_t *out) {
    switch (target) {
        case COUCH_GL_FRAMEBUFFER: case COUCH_GL_DRAW_FRAMEBUFFER: *out = C_->drawFramebuffer; return true;
        case COUCH_GL_READ_FRAMEBUFFER: *out = C_->readFramebuffer; return true;
        default: raise_error(C_, COUCH_GL_INVALID_ENUM); return false;
    }
}

GLFN(framebufferTextureLayer) {
    STATE();
    WEBGL2_ONLY("framebufferTextureLayer");
    if (!require_args(ctx, argc, 5, "framebufferTextureLayer", exc)) UNDEF;
    double n[2];
    if (!idl_numbers(ctx, argc, argv, 2, n, exc)) UNDEF;
    if (!texture_type_ok(ctx, argv[2], "framebufferTextureLayer", 3, exc)) UNDEF;
    double level, layer;
    if (!idl_number(ctx, argc, argv, 3, &level, exc) || !idl_number(ctx, argc, argv, 4, &layer, exc)) UNDEF;
    uint32_t target = idl_u32(n[0]), bound, texture;
    if (!bound_framebuffer(C_, target, &bound)) UNDEF;
    // The default framebuffer has no attachments to change (CanvasNative's own FBO would accept the call).
    if (!bound) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (!nullable_texture_arg(ctx, C_, argv[2], "framebufferTextureLayer", 3, &texture, exc)) UNDEF;
    if (texture && !layer_in_range(C_, idl_i32(layer))) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    canvas_native_webgl2_framebuffer_texture_layer(target, idl_u32(n[1]), texture, idl_i32(level), idl_i32(layer), S);
    track_fbo_attachment(C_, target, idl_u32(n[1]), 0x1702 /* GL_TEXTURE */, texture, argv[2]);
    UNDEF;
}

// WebGL forbids a copy whose source is the destination's own image (a feedback loop): INVALID_OPERATION, where ES 3
// leaves the result undefined. The read framebuffer's read attachment is compared with the texture bound to
// `target` at `level` (and `layer`, for 3D / array textures). Targets are checked by the callers.
static bool copy_is_feedback(CouchGLContext *C_, uint32_t target, int32_t level, int32_t layer) {
#if COUCH_GL_HAS_GLES
    if (!C_->readFramebuffer || !canvas_native_webgl_make_current(C_->state)) return false;
    GLenum binding;
    switch (target) {
        case GL_TEXTURE_2D: binding = GL_TEXTURE_BINDING_2D; break;
        case GL_TEXTURE_3D: binding = GL_TEXTURE_BINDING_3D; break;
        case GL_TEXTURE_2D_ARRAY: binding = GL_TEXTURE_BINDING_2D_ARRAY; break;
        default:
            if (target < GL_TEXTURE_CUBE_MAP_POSITIVE_X || target > GL_TEXTURE_CUBE_MAP_NEGATIVE_Z) return false;
            binding = GL_TEXTURE_BINDING_CUBE_MAP;
    }
    GLint dst = 0, readBuffer = GL_NONE, type = GL_NONE, name = 0, attLevel = 0;
    glGetIntegerv(binding, &dst);
    glGetIntegerv(GL_READ_BUFFER, &readBuffer);
    if (!dst || readBuffer == GL_NONE) return false;
    glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, (GLenum)readBuffer, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &type);
    if (type != GL_TEXTURE) return false;
    glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, (GLenum)readBuffer, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_NAME, &name);
    glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, (GLenum)readBuffer, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LEVEL, &attLevel);
    if (name != dst || attLevel != level) return false;
    if (binding == GL_TEXTURE_BINDING_CUBE_MAP) {
        GLint face = 0;
        glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, (GLenum)readBuffer, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_CUBE_MAP_FACE, &face);
        return (uint32_t)face == target;
    }
    if (binding == GL_TEXTURE_BINDING_3D || binding == GL_TEXTURE_BINDING_2D_ARRAY) {
        if (layer < 0) return false;  // GL raises INVALID_VALUE
        GLint attLayer = 0;
        glGetFramebufferAttachmentParameteriv(GL_READ_FRAMEBUFFER, (GLenum)readBuffer, GL_FRAMEBUFFER_ATTACHMENT_TEXTURE_LAYER, &attLayer);
        return attLayer == layer;
    }
    return true;
#else
    (void)C_; (void)target; (void)level; (void)layer;
    return false;
#endif
}

static bool is_2d_image_target(uint32_t t) { return t == 0x0DE1 /* TEXTURE_2D */ || (t >= 0x8515 && t <= 0x851A) /* cube faces */; }
static bool is_3d_image_target(uint32_t t) { return t == 0x806F /* TEXTURE_3D */ || t == 0x8C1A /* TEXTURE_2D_ARRAY */; }

// copyTexImage2D(target, level, internalformat, x, y, width, height, border)
GLFN(copyTexImage2D) {
    STATE();
    if (!require_args(ctx, argc, 8, "copyTexImage2D", exc)) UNDEF;
    double n[8];
    if (!idl_numbers(ctx, argc, argv, 8, n, exc)) UNDEF;
    uint32_t target = idl_u32(n[0]), internalformat = idl_u32(n[2]);
    int32_t level = idl_i32(n[1]);
    if (!is_2d_image_target(target)) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    // WebGL 1 takes only the unsized formats; ES 3 underneath would accept sized ones.
    if (C_->version < 2 && !webgl1_format(internalformat)) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (copy_is_feedback(C_, target, level, 0)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    canvas_native_webgl_copy_tex_image2d(target, level, internalformat, idl_i32(n[3]), idl_i32(n[4]), idl_i32(n[5]),
                                         idl_i32(n[6]), idl_i32(n[7]), S);
    UNDEF;
}

// copyTexSubImage2D(target, level, xoffset, yoffset, x, y, width, height)
GLFN(copyTexSubImage2D) {
    STATE();
    if (!require_args(ctx, argc, 8, "copyTexSubImage2D", exc)) UNDEF;
    double n[8];
    if (!idl_numbers(ctx, argc, argv, 8, n, exc)) UNDEF;
    uint32_t target = idl_u32(n[0]);
    int32_t level = idl_i32(n[1]);
    if (!is_2d_image_target(target)) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (copy_is_feedback(C_, target, level, 0)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    canvas_native_webgl_copy_tex_sub_image2d(target, level, idl_i32(n[2]), idl_i32(n[3]), idl_i32(n[4]), idl_i32(n[5]),
                                             idl_i32(n[6]), idl_i32(n[7]), S);
    UNDEF;
}

// copyTexSubImage3D(target, level, xoffset, yoffset, zoffset, x, y, width, height)
GLFN(copyTexSubImage3D) {
    STATE();
    WEBGL2_ONLY("copyTexSubImage3D");
    if (!require_args(ctx, argc, 9, "copyTexSubImage3D", exc)) UNDEF;
    double n[9];
    if (!idl_numbers(ctx, argc, argv, 9, n, exc)) UNDEF;
    uint32_t target = idl_u32(n[0]);
    int32_t level = idl_i32(n[1]), zoffset = idl_i32(n[4]);
    if (!is_3d_image_target(target)) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (copy_is_feedback(C_, target, level, zoffset)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    canvas_native_webgl2_copy_tex_sub_image3d(target, level, idl_i32(n[2]), idl_i32(n[3]), zoffset, idl_i32(n[5]),
                                              idl_i32(n[6]), idl_i32(n[7]), idl_i32(n[8]), S);
    UNDEF;
}

typedef struct {
    const char *name;
    bool is3D, isSub;
    uint32_t target, format;
    int32_t level, x, y, z, w, h, d, border;
} CompressedUpload;

static bool has_bound_texture(CouchGLContext *C_, uint32_t target) {
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return true;
    GLenum binding = 0;
    switch (target) {
        case GL_TEXTURE_2D: binding = GL_TEXTURE_BINDING_2D; break;
        case GL_TEXTURE_3D: binding = GL_TEXTURE_BINDING_3D; break;
        case GL_TEXTURE_2D_ARRAY: binding = GL_TEXTURE_BINDING_2D_ARRAY; break;
        case GL_TEXTURE_CUBE_MAP_POSITIVE_X:
        case GL_TEXTURE_CUBE_MAP_NEGATIVE_X:
        case GL_TEXTURE_CUBE_MAP_POSITIVE_Y:
        case GL_TEXTURE_CUBE_MAP_NEGATIVE_Y:
        case GL_TEXTURE_CUBE_MAP_POSITIVE_Z:
        case GL_TEXTURE_CUBE_MAP_NEGATIVE_Z: binding = GL_TEXTURE_BINDING_CUBE_MAP; break;
        default: return false;
    }
    GLint tex = 0;
    glGetIntegerv(binding, &tex);
    return tex != 0;
#else
    (void)C_; (void)target; return true;
#endif
}

static void compressed_tex_upload(JSContextRef ctx, CouchGLContext *C_, const CompressedUpload *u,
                                  size_t argc, const JSValueRef argv[], size_t dataIdx, JSValueRef *exc) {
    struct WebGLState *S = C_->state;
    JSValueRef v = argv[dataIdx];
    bool webgl2 = C_->version >= 2;
    bool view = is_array_buffer_view(ctx, v, exc);
    if (exc && *exc) return;
    if (view) {
        // Convert optional WebGL 2 srcOffset (unsigned long long) / srcLengthOverride (GLuint) and borrow the view
        // before checking bindings: a DataView getter or valueOf may unbind the texture or bind a PBO.
        double srcOffArg = 0, srcLenArg = 0;
        if (webgl2 && argc > dataIdx + 1 && !idl_number(ctx, argc, argv, dataIdx + 1, &srcOffArg, exc)) return;
        if (webgl2 && argc > dataIdx + 2 && !idl_number(ctx, argc, argv, dataIdx + 2, &srcLenArg, exc)) return;
        CouchGLBytes b;
        bool borrowed = couch_gl_borrow_bytes(ctx, v, &b, exc);
        if (exc && *exc) return;
        if (is_context_lost(C_)) return;
        if (C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (u->is3D ? !is_3d_image_target(u->target) : !is_2d_image_target(u->target)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM); return;
        }
        if (!has_bound_texture(C_, u->target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (!u->isSub && u->border != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        size_t expected = 0;
        uint32_t err = couch_gl_compressed_byte_length(u->format, C_->enabledExtensions, u->is3D, u->isSub,
                                                       u->x, u->y, u->z, u->w, u->h, u->d, &expected);
        if (err) { raise_error(C_, err); return; }
        // ETC2/EAC and ASTC LDR support TEXTURE_2D_ARRAY but not TEXTURE_3D.
        if (u->is3D && u->target == COUCH_GL_TEXTURE_3D) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (!borrowed) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        size_t es = element_size(b.type);
        size_t elemCount = b.byteLength / es;
        uint64_t off = webgl2 && argc > dataIdx + 1 ? idl_u64(srcOffArg) : 0;
        uint32_t len = webgl2 && argc > dataIdx + 2 ? idl_u32(srcLenArg) : 0;
        if (off > (uint64_t)elemCount) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        uint64_t avail = (uint64_t)elemCount - off;
        if (len != 0 && (uint64_t)len > avail) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        size_t take = len == 0 ? (size_t)avail : (size_t)len;
        size_t byteLen = take * es;
        if (byteLen != expected) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        static const uint8_t kEmptyByte = 0;
        const uint8_t *ptr = (b.bytes && byteLen > 0) ? (const uint8_t *)b.bytes + (size_t)off * es : &kEmptyByte;
        if (!u->is3D && !u->isSub)
            canvas_native_webgl_compressed_tex_image2d(u->target, u->level, u->format, u->w, u->h, u->border, ptr, byteLen, S);
        else if (!u->is3D && u->isSub)
            canvas_native_webgl_compressed_tex_sub_image2d(u->target, u->level, u->x, u->y, u->w, u->h, u->format, ptr, byteLen, S);
        else if (u->is3D && !u->isSub)
            canvas_native_webgl2_compressed_tex_image3d(u->target, u->level, u->format, u->w, u->h, u->d, u->border, ptr, byteLen, 0, 0, S);
        else
            canvas_native_webgl2_compressed_tex_sub_image3d(u->target, u->level, u->x, u->y, u->z, u->w, u->h, u->d, u->format, ptr, byteLen, 0, 0, S);
        return;
    }
    // WebIDL overload resolution: in WebGL 2 at exact PBO arity (imageSize, offset), non-views select the numeric overload.
    if (webgl2 && argc == dataIdx + 2) {
        double pbo[2];
        if (!idl_numbers(ctx, 2, argv + dataIdx, 2, pbo, exc)) return;
        if (is_context_lost(C_)) return;
        int32_t imageSize = idl_i32(pbo[0]);
        int64_t offset = idl_i64(pbo[1]);
        if (!C_->unpackBuffer) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (tf_buffer_is_bound_indexed(C_, C_->unpackBuffer)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (u->is3D ? !is_3d_image_target(u->target) : !is_2d_image_target(u->target)) {
            raise_error(C_, COUCH_GL_INVALID_ENUM); return;
        }
        if (!has_bound_texture(C_, u->target)) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if (!u->isSub && u->border != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        if (imageSize < 0 || offset < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        size_t expected = 0;
        uint32_t err = couch_gl_compressed_byte_length(u->format, C_->enabledExtensions, u->is3D, u->isSub,
                                                       u->x, u->y, u->z, u->w, u->h, u->d, &expected);
        if (err) { raise_error(C_, err); return; }
        if (u->is3D && u->target == COUCH_GL_TEXTURE_3D) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return; }
        if ((size_t)imageSize != expected) { raise_error(C_, COUCH_GL_INVALID_VALUE); return; }
        if (u->is3D && !u->isSub) {
            canvas_native_webgl2_compressed_tex_image3d_none(u->target, u->level, u->format, u->w, u->h, u->d, u->border,
                                                             imageSize, (uintptr_t)offset, S);
        } else if (u->is3D && u->isSub) {
            canvas_native_webgl2_compressed_tex_sub_image3d_none(u->target, u->level, u->x, u->y, u->z, u->w, u->h, u->d,
                                                                 u->format, imageSize, (uintptr_t)offset, S);
        } else {
#if COUCH_GL_HAS_GLES
            if (canvas_native_webgl_make_current(S)) {
                if (!u->isSub)
                    glCompressedTexImage2D(u->target, u->level, u->format, u->w, u->h, u->border, imageSize, (const void *)(uintptr_t)offset);
                else
                    glCompressedTexSubImage2D(u->target, u->level, u->x, u->y, u->w, u->h, u->format, imageSize, (const void *)(uintptr_t)offset);
            }
#endif
        }
        return;
    }
    char msg[128];
    snprintf(msg, sizeof(msg), "%s: parameter %zu is not of type 'ArrayBufferView'.", u->name, dataIdx + 1);
    throw_type_error(ctx, msg, exc);
}

// compressedTexImage2D(target, level, internalformat, width, height, border, srcData[, srcOffset[, srcLengthOverride]] | imageSize, offset)
GLFN(compressedTexImage2D) {
    STATE();
    if (!require_args(ctx, argc, 7, "compressedTexImage2D", exc)) UNDEF;
    double n[6];
    if (!idl_numbers(ctx, argc, argv, 6, n, exc)) UNDEF;
    CompressedUpload u = { "compressedTexImage2D", false, false, idl_u32(n[0]), idl_u32(n[2]),
                           idl_i32(n[1]), 0, 0, 0, idl_i32(n[3]), idl_i32(n[4]), 1, idl_i32(n[5]) };
    compressed_tex_upload(ctx, C_, &u, argc, argv, 6, exc);
    UNDEF;
}

// compressedTexSubImage2D(target, level, xoffset, yoffset, width, height, format, srcData[, srcOffset[, srcLengthOverride]] | imageSize, offset)
GLFN(compressedTexSubImage2D) {
    STATE();
    if (!require_args(ctx, argc, 8, "compressedTexSubImage2D", exc)) UNDEF;
    double n[7];
    if (!idl_numbers(ctx, argc, argv, 7, n, exc)) UNDEF;
    CompressedUpload u = { "compressedTexSubImage2D", false, true, idl_u32(n[0]), idl_u32(n[6]),
                           idl_i32(n[1]), idl_i32(n[2]), idl_i32(n[3]), 0, idl_i32(n[4]), idl_i32(n[5]), 1, 0 };
    compressed_tex_upload(ctx, C_, &u, argc, argv, 7, exc);
    UNDEF;
}

// compressedTexImage3D(target, level, internalformat, width, height, depth, border, srcData[, srcOffset[, srcLengthOverride]] | imageSize, offset)
GLFN(compressedTexImage3D) {
    STATE();
    WEBGL2_ONLY("compressedTexImage3D");
    if (!require_args(ctx, argc, 8, "compressedTexImage3D", exc)) UNDEF;
    double n[7];
    if (!idl_numbers(ctx, argc, argv, 7, n, exc)) UNDEF;
    CompressedUpload u = { "compressedTexImage3D", true, false, idl_u32(n[0]), idl_u32(n[2]),
                           idl_i32(n[1]), 0, 0, 0, idl_i32(n[3]), idl_i32(n[4]), idl_i32(n[5]), idl_i32(n[6]) };
    compressed_tex_upload(ctx, C_, &u, argc, argv, 7, exc);
    UNDEF;
}

// compressedTexSubImage3D(target, level, xoffset, yoffset, zoffset, width, height, depth, format, srcData[, srcOffset[, srcLengthOverride]] | imageSize, offset)
GLFN(compressedTexSubImage3D) {
    STATE();
    WEBGL2_ONLY("compressedTexSubImage3D");
    if (!require_args(ctx, argc, 10, "compressedTexSubImage3D", exc)) UNDEF;
    double n[9];
    if (!idl_numbers(ctx, argc, argv, 9, n, exc)) UNDEF;
    CompressedUpload u = { "compressedTexSubImage3D", true, true, idl_u32(n[0]), idl_u32(n[8]),
                           idl_i32(n[1]), idl_i32(n[2]), idl_i32(n[3]), idl_i32(n[4]),
                           idl_i32(n[5]), idl_i32(n[6]), idl_i32(n[7]), 0 };
    compressed_tex_upload(ctx, C_, &u, argc, argv, 9, exc);
    UNDEF;
}

#define SYMBOL_ITERATOR_KEY "__ckSymbolIterator"

// Whether `v` can convert as a WebIDL sequence here: an iterable object with a `length` (a Set or a generator is
// iterable but not read by index, so it is not accepted). Anything else is a TypeError for the caller.
static bool is_list_like(JSContextRef ctx, JSObjectRef self, JSValueRef v, JSValueRef *exc) {
    if (!JSValueIsObject(ctx, v)) return false;
    JSObjectRef obj = (JSObjectRef)v;
    static JSStringRef iterPropKey, lengthKey;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        iterPropKey = JSStringCreateWithUTF8CString(SYMBOL_ITERATOR_KEY);
        lengthKey = JSStringCreateWithUTF8CString("length");
    });
    JSObjectRef gl = native_gl_object(ctx, self);
    JSValueRef iterSym = gl ? JSObjectGetProperty(ctx, gl, iterPropKey, NULL) : NULL;
    if (!iterSym || JSValueIsUndefined(ctx, iterSym)) return false;
    JSValueRef iterFn = JSObjectGetPropertyForKey(ctx, obj, iterSym, exc);
    if (exc && *exc) return false;
    if (!iterFn || !JSValueIsObject(ctx, iterFn) || !JSObjectIsFunction(ctx, (JSObjectRef)iterFn)) return false;
    if (JSValueIsArray(ctx, v)) return true;
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, v, exc);
    if (exc && *exc) return false;
    if (t != kJSTypedArrayTypeNone && t != kJSTypedArrayTypeArrayBuffer) return true;
    JSValueRef lengthVal = JSValueMakeString(ctx, lengthKey);
    return JSObjectHasPropertyForKey(ctx, obj, lengthVal, exc);
}

// clearBuffer*v values: a typed array of the function's own type is read in place; anything else converts as a
// WebIDL sequence. Only the elements GL reads (from srcOffset on) are kept.
typedef enum { CLEAR_FLOAT, CLEAR_INT, CLEAR_UINT } ClearKind;
typedef union { float f[4]; int32_t i[4]; uint32_t u[4]; } ClearValues;

static const char *const kClearNames[] = { "clearBufferfv", "clearBufferiv", "clearBufferuiv" };

// Whether the color buffer `drawBuffer` of the draw framebuffer stores `kind` (WebGL 2 §5.20: a mismatch is
// INVALID_OPERATION; ES 3 leaves it undefined). The default framebuffer is normalized fixed-point.
static bool clear_matches_color_buffer(CouchGLContext *C_, ClearKind kind, int32_t drawBuffer) {
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(C_->state)) return true;
    GLint maxDrawBuffers = 0, attachment = GL_NONE, type = GL_NONE, component = GL_NONE;
    glGetIntegerv(GL_MAX_DRAW_BUFFERS, &maxDrawBuffers);
    if (drawBuffer < 0 || drawBuffer >= maxDrawBuffers) return true;  // GL raises INVALID_VALUE
    glGetIntegerv(GL_DRAW_BUFFER0 + drawBuffer, &attachment);
    if (attachment == GL_NONE) return true;  // nothing to clear
    if (!C_->drawFramebuffer) return kind == CLEAR_FLOAT;
    if (glCheckFramebufferStatus(GL_DRAW_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) return true;  // let GL raise INVALID_FRAMEBUFFER_OPERATION
    glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER, (GLenum)attachment, GL_FRAMEBUFFER_ATTACHMENT_OBJECT_TYPE, &type);
    if (type == GL_NONE) return true;
    glGetFramebufferAttachmentParameteriv(GL_DRAW_FRAMEBUFFER, (GLenum)attachment, GL_FRAMEBUFFER_ATTACHMENT_COMPONENT_TYPE, &component);
    switch (component) {
        case GL_INT: return kind == CLEAR_INT;
        case GL_UNSIGNED_INT: return kind == CLEAR_UINT;
        case GL_NONE: return true;  // incomplete attachment: let GL raise INVALID_FRAMEBUFFER_OPERATION
        default: return kind == CLEAR_FLOAT;  // FLOAT, UNSIGNED_NORMALIZED, SIGNED_NORMALIZED
    }
#else
    return C_->drawFramebuffer || kind == CLEAR_FLOAT || drawBuffer != 0;
#endif
}

static JSValueRef clear_buffer_v(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                 JSValueRef *exc, ClearKind kind) {
    STATE();
    const char *fn = kClearNames[kind];
    char msg[128];
    if (C_->version < 2) {
        snprintf(msg, sizeof(msg), "%s: Illegal invocation", fn);
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    if (!require_args(ctx, argc, 3, fn, exc)) UNDEF;
    double n[2];
    if (!idl_numbers(ctx, argc, argv, 2, n, exc)) UNDEF;
    uint32_t buffer = idl_u32(n[0]);
    int32_t drawBuffer = idl_i32(n[1]);
    JSValueRef values = argv[2];
    static const JSTypedArrayType own[] = { kJSTypedArrayTypeFloat32Array, kJSTypedArrayTypeInt32Array, kJSTypedArrayTypeUint32Array };
    JSTypedArrayType t = JSValueGetTypedArrayType(ctx, values, exc);
    if (exc && *exc) UNDEF;
    bool typed = t == own[kind];
    if (!typed && !is_list_like(ctx, self, values, exc)) {
        if (exc && *exc) UNDEF;
        snprintf(msg, sizeof(msg), "%s: parameter 3 is not of type '%s'.", fn,
                 kind == CLEAR_FLOAT ? "Float32List" : kind == CLEAR_INT ? "Int32List" : "Uint32List");
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    // A sequence converts every element (each ToNumber may run script), then srcOffset, as WebIDL orders them.
    ClearValues v = {0};
    size_t count = 0;
    double offsetArg = 0, stackElems[16], *elems = stackElems;
    if (!typed) {
        JSObjectRef obj = (JSObjectRef)values;
        double len = get_length_prop(ctx, obj, exc);
        if (exc && *exc) UNDEF;
        count = len > 0 && len <= (double)(1 << 24) ? (size_t)len : 0;
        if (count > 16 && !(elems = malloc(count * sizeof(double)))) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); UNDEF; }
        for (size_t k = 0; k < count; k++) {
            JSValueRef e = JSObjectGetPropertyAtIndex(ctx, obj, (unsigned)k, exc);
            if (!(exc && *exc)) elems[k] = JSValueToNumber(ctx, e, exc);
            if (exc && *exc) { if (elems != stackElems) free(elems); UNDEF; }
        }
    }
    if (argc > 3 && !idl_number(ctx, argc, argv, 3, &offsetArg, exc)) { if (elems != stackElems) free(elems); UNDEF; }
    if (!typed) {
        uint64_t off = idl_u64(offsetArg);
        for (size_t k = 0; k < 4 && off <= count && (size_t)off + k < count; k++) {
            double d = elems[(size_t)off + k];
            if (kind == CLEAR_FLOAT) v.f[k] = (float)d;
            else v.u[k] = idl_u32(d);  // ToInt32 and ToUint32 share their bit pattern
        }
        if (elems != stackElems) free(elems);
    }
    uint64_t srcOffset = idl_u64(offsetArg);
    size_t needed;
    // fv clears COLOR or DEPTH, iv COLOR or STENCIL, uiv only COLOR.
    if (buffer == COUCH_GL_COLOR) needed = 4;
    else if ((buffer == COUCH_GL_DEPTH && kind == CLEAR_FLOAT) || (buffer == COUCH_GL_STENCIL && kind == CLEAR_INT)) needed = 1;
    else { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (typed) {  // borrowed last: the conversions above may have detached it
        CouchGLBytes b;
        if (!couch_gl_borrow_bytes(ctx, values, &b, exc)) { if (!(exc && *exc)) raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
        count = b.byteLength / 4;
        if (b.bytes && srcOffset < count) memcpy(&v, (const uint8_t *)b.bytes + (size_t)srcOffset * 4, (count - (size_t)srcOffset < 4 ? count - (size_t)srcOffset : 4) * 4);
    }
    if (srcOffset > count || count - (size_t)srcOffset < needed) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    if (buffer == COUCH_GL_COLOR && !clear_matches_color_buffer(C_, kind, drawBuffer)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    switch (kind) {
        case CLEAR_FLOAT: canvas_native_webgl2_clear_bufferfv(buffer, drawBuffer, v.f, needed, S); break;
        case CLEAR_INT: canvas_native_webgl2_clear_bufferiv(buffer, drawBuffer, v.i, needed, S); break;
        case CLEAR_UINT: canvas_native_webgl2_clear_bufferuiv(buffer, drawBuffer, v.u, needed, S); break;
    }
    UNDEF;
}
GLFN(clearBufferfv) { (void)fn; return clear_buffer_v(ctx, self, argc, argv, exc, CLEAR_FLOAT); }
GLFN(clearBufferiv) { (void)fn; return clear_buffer_v(ctx, self, argc, argv, exc, CLEAR_INT); }
GLFN(clearBufferuiv) { (void)fn; return clear_buffer_v(ctx, self, argc, argv, exc, CLEAR_UINT); }

// clearBufferfi(buffer, drawbuffer, depth, stencil)
GLFN(clearBufferfi) {
    STATE();
    WEBGL2_ONLY("clearBufferfi");
    if (!require_args(ctx, argc, 4, "clearBufferfi", exc)) UNDEF;
    double n[4];
    if (!idl_numbers(ctx, argc, argv, 4, n, exc)) UNDEF;
    canvas_native_webgl2_clear_bufferfi(idl_u32(n[0]), idl_i32(n[1]), (float)n[2], idl_i32(n[3]), S);
    UNDEF;
}

// invalidateFramebuffer(target, attachments) / invalidateSubFramebuffer(target, attachments, x, y, width, height).
// The WebGL default framebuffer names its buffers COLOR / DEPTH / STENCIL; CanvasNative backs it with an FBO of its
// own, so those become its attachments, and attachment names (which it does not accept) raise INVALID_ENUM.
// GL rejects DEPTH_STENCIL_ATTACHMENT here although WebGL 2 accepts it, so it is passed as DEPTH plus STENCIL.
static JSValueRef invalidate_framebuffer(JSContextRef ctx, JSObjectRef self, size_t argc, const JSValueRef argv[],
                                         JSValueRef *exc, bool sub) {
    STATE();
    const char *fn = sub ? "invalidateSubFramebuffer" : "invalidateFramebuffer";
    char msg[112];
    if (C_->version < 2) {
        snprintf(msg, sizeof(msg), "%s: Illegal invocation", fn);
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    if (!require_args(ctx, argc, sub ? 6 : 2, fn, exc)) UNDEF;
    double targetArg;
    if (!idl_number(ctx, argc, argv, 0, &targetArg, exc)) UNDEF;
    uint32_t target = idl_u32(targetArg);
    if (!is_list_like(ctx, self, argv[1], exc)) {
        if (exc && *exc) UNDEF;
        snprintf(msg, sizeof(msg), "%s: parameter 2 is not iterable.", fn);
        throw_type_error(ctx, msg, exc);
        UNDEF;
    }
    JSObjectRef list = (JSObjectRef)argv[1];
    double len = get_length_prop(ctx, list, exc);
    if (exc && *exc) UNDEF;
    if (len > 4096) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }  // far past any framebuffer's attachments
    size_t count = len > 0 ? (size_t)len : 0;
    // Room for each DEPTH_STENCIL_ATTACHMENT to become two entries.
    uint32_t stack[32], *attachments = count <= 16 ? stack : malloc(2 * count * sizeof(uint32_t));
    if (!attachments) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); UNDEF; }
    double rect[4] = {0, 0, 0, 0};
    bool ok = true;
    for (size_t k = 0; ok && k < count; k++) {
        JSValueRef e = JSObjectGetPropertyAtIndex(ctx, list, (unsigned)k, exc);
        double d = exc && *exc ? 0 : JSValueToNumber(ctx, e, exc);
        if (exc && *exc) ok = false;
        else attachments[k] = idl_u32(d);
    }
    for (size_t k = 0; ok && sub && k < 4; k++) ok = idl_number(ctx, argc, argv, 2 + k, &rect[k], exc);
    size_t total = count;
    if (ok) {
        bool isDefault = target == COUCH_GL_READ_FRAMEBUFFER ? !C_->readFramebuffer
                       : (target == COUCH_GL_FRAMEBUFFER || target == COUCH_GL_DRAW_FRAMEBUFFER) ? !C_->drawFramebuffer
                       : false;
        for (size_t k = 0; ok && k < count; k++) {
            uint32_t a = attachments[k];
            if (isDefault) {
                switch (a) {
                    case COUCH_GL_COLOR: attachments[k] = COUCH_GL_COLOR_ATTACHMENT0; break;
                    case COUCH_GL_DEPTH: attachments[k] = COUCH_GL_DEPTH_ATTACHMENT; break;
                    case COUCH_GL_STENCIL: attachments[k] = COUCH_GL_STENCIL_ATTACHMENT; break;
                    default: raise_error(C_, COUCH_GL_INVALID_ENUM); ok = false;
                }
            } else if (a == COUCH_GL_COLOR || a == COUCH_GL_DEPTH || a == COUCH_GL_STENCIL) {
                raise_error(C_, COUCH_GL_INVALID_ENUM);  // only the default framebuffer has these
                ok = false;
            } else if (a == COUCH_GL_DEPTH_STENCIL_ATTACHMENT) {
                attachments[k] = COUCH_GL_DEPTH_ATTACHMENT;
                attachments[total++] = COUCH_GL_STENCIL_ATTACHMENT;
            }
        }
    }
    if (ok) {
        if (sub)
            canvas_native_webgl2_invalidate_sub_framebuffer(target, attachments, total, idl_i32(rect[0]), idl_i32(rect[1]),
                                                            idl_i32(rect[2]), idl_i32(rect[3]), S);
        else
            canvas_native_webgl2_invalidate_framebuffer(target, attachments, total, S);
    }
    if (attachments != stack) free(attachments);
    UNDEF;
}
GLFN(invalidateFramebuffer) { (void)fn; return invalidate_framebuffer(ctx, self, argc, argv, exc, false); }
GLFN(invalidateSubFramebuffer) { (void)fn; return invalidate_framebuffer(ctx, self, argc, argv, exc, true); }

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

// MARK: - WebGL2: uniform buffers, sync objects, buffer readback

// A WebGLProgram argument (WebIDL): a TypeError unless it is one.
static bool program_arg(JSContextRef ctx, JSValueRef v, const char *fn, JSValueRef *exc) {
    if (JSValueIsObjectOfClass(ctx, v, gProgramClass)) return true;
    char msg[112];
    snprintf(msg, sizeof(msg), "%s: parameter 1 is not of type 'WebGLProgram'.", fn);
    throw_type_error(ctx, msg, exc);
    return false;
}
// The program's GL name; another context's program raises INVALID_OPERATION and a deleted one INVALID_VALUE.
static bool live_program(CouchGLContext *C_, JSContextRef ctx, JSValueRef v, uint32_t *program) {
    int64_t name = 0;
    switch (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)v), COUCH_GL_HANDLE_PROGRAM,
                                   C_->serial, &name)) {
        case COUCH_GL_HANDLE_LIVE: *program = (uint32_t)name; return true;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); return false;
        default: raise_error(C_, COUCH_GL_INVALID_VALUE); return false;
    }
}
// The uniform queries need a linked program: INVALID_OPERATION otherwise.
static bool linked_program(CouchGLContext *C_, uint32_t program) {
    struct WebGLResult *r = canvas_native_webgl_get_program_parameter(program, 0x8B82 /* LINK_STATUS */, C_->state);
    bool linked = r && canvas_native_webgl_result_get_type(r) == WebGLResultTypeBoolean && canvas_native_webgl_result_get_bool(r);
    if (r) canvas_native_webgl_WebGLResult_destroy(r);
    if (!linked) raise_error(C_, COUCH_GL_INVALID_OPERATION);
    return linked;
}
static int32_t program_int(CouchGLContext *C_, uint32_t program, uint32_t pname) {
    struct WebGLResult *r = canvas_native_webgl_get_program_parameter(program, pname, C_->state);
    if (!r) return 0;
    int32_t v = canvas_native_webgl_result_get_type(r) == WebGLResultTypeI32 ? canvas_native_webgl_result_get_i32(r) : 0;
    canvas_native_webgl_WebGLResult_destroy(r);
    return v;
}
static char *value_cstring(JSContextRef ctx, JSValueRef v, JSValueRef *exc) {
    JSStringRef str = JSValueToStringCopy(ctx, v, exc);
    if (!str) return NULL;
    size_t cap = JSStringGetMaximumUTF8CStringSize(str);
    char *buf = malloc(cap);
    if (buf) JSStringGetUTF8CString(str, buf, cap);
    JSStringRelease(str);
    return buf;
}
// A sequence<> argument: an array or a typed array (what WebGL callers pass, including the Uint32Array from
// UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES); a TypeError otherwise.
static bool sequence_arg(JSContextRef ctx, JSValueRef v, const char *fn, size_t param, size_t *count, JSValueRef *exc) {
    JSTypedArrayType tt = JSValueGetTypedArrayType(ctx, v, NULL);
    if (!JSValueIsArray(ctx, v) && (tt == kJSTypedArrayTypeNone || tt == kJSTypedArrayTypeArrayBuffer)) {
        char msg[112];
        snprintf(msg, sizeof(msg), "%s: parameter %zu is not a sequence.", fn, param);
        throw_type_error(ctx, msg, exc);
        return false;
    }
    double n = get_number_prop(ctx, (JSObjectRef)v, "length", exc);
    if ((exc && *exc) || !(n >= 0) || n > (double)(1u << 24)) {
        if (!(exc && *exc)) throw_type_error(ctx, "sequence is too long", exc);
        return false;
    }
    *count = (size_t)n;
    return true;
}
static JSValueRef number_array(JSContextRef ctx, const int32_t *values, size_t n, bool asUnsigned, JSValueRef *exc) {
    JSValueRef *items = n ? malloc(n * sizeof(JSValueRef)) : NULL;
    if (n && !items) return JSValueMakeNull(ctx);
    for (size_t i = 0; i < n; i++) items[i] = JSValueMakeNumber(ctx, asUnsigned ? (double)(uint32_t)values[i] : values[i]);
    JSValueRef arr = JSObjectMakeArray(ctx, n, items, exc);
    free(items);
    return arr;
}

enum {
    COUCH_GL_UNIFORM_BUFFER = 0x8A11, COUCH_GL_TRANSFORM_FEEDBACK_BUFFER = 0x8C8E, COUCH_GL_INVALID_INDEX = 0xFFFFFFFFu,
    COUCH_GL_ACTIVE_UNIFORMS = 0x8B86, COUCH_GL_ACTIVE_UNIFORM_BLOCKS = 0x8A36,
    COUCH_GL_UNIFORM_IS_ROW_MAJOR = 0x8A3E, COUCH_GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES = 0x8A43,
    COUCH_GL_SYNC_GPU_COMMANDS_COMPLETE = 0x9117, COUCH_GL_SYNC_FLUSH_COMMANDS_BIT = 1, COUCH_GL_WAIT_FAILED = 0x911D,
};

// The WebGLBuffer argument of bindBufferBase/Range: null unbinds; another type is a TypeError (checked in argument
// order); another context's or a deleted buffer is INVALID_OPERATION (reported by `buffer_status` after conversion).
static bool buffer_arg(JSContextRef ctx, JSValueRef v, const char *fn, JSValueRef *exc) {
    if (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v) || JSValueIsObjectOfClass(ctx, v, gBufferClass)) return true;
    char msg[112];
    snprintf(msg, sizeof(msg), "%s: parameter 3 is not of type 'WebGLBuffer'.", fn);
    throw_type_error(ctx, msg, exc);
    return false;
}
static bool buffer_status(CouchGLContext *C_, JSContextRef ctx, JSValueRef v, uint32_t *buffer) {
    *buffer = 0;
    if (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v)) return true;
    int64_t name = 0;
    if (couch_gl_handle_status((double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)v), COUCH_GL_HANDLE_BUFFER, C_->serial, &name) !=
        COUCH_GL_HANDLE_LIVE) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        return false;
    }
    *buffer = (uint32_t)name;
    return true;
}

static void track_indexed_buffer_bind(CouchGLContext *C_, uint32_t target, uint32_t index, uint32_t buffer,
                                      double handleId, JSValueRef bufObj) {
#if COUCH_GL_HAS_GLES
    bool isTF = (target == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER);
    uint32_t maxSlots = isTF ? C_->maxTransformFeedbackSeparateAttribs : C_->maxUniformBufferBindings;
    if (index >= maxSlots || !canvas_native_webgl_make_current(C_->state)) return;
    GLint actualSlot = 0;
    glGetIntegeri_v(isTF ? GL_TRANSFORM_FEEDBACK_BUFFER_BINDING : GL_UNIFORM_BUFFER_BINDING, index, &actualSlot);
    if ((uint32_t)actualSlot == buffer) {
        if (buffer && handleId) latch_buffer_target_kind(C_, handleId, target);
        if (isTF && buffer) C_->anyTFBufferEverBound = true;
        obj_track_call_d(C_, 25, isTF ? 1u : 0u, index, buffer ? bufObj : NULL, buffer);
    }
    if (isTF) {
        GLint curGen = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, &curGen);
        obj_track_call(C_, 24, (uint32_t)curGen, 0, (buffer && (uint32_t)curGen == buffer) ? bufObj : NULL);
    }
#else
    (void)C_; (void)target; (void)index; (void)buffer; (void)handleId; (void)bufObj;
#endif
}

GLFN(bindBufferBase) {
    STATE();
    WEBGL2_ONLY("bindBufferBase");
    if (!require_args(ctx, argc, 3, "bindBufferBase", exc)) UNDEF;
    IDL_NUM(targetArg, 0); IDL_NUM(indexArg, 1);
    if (!buffer_arg(ctx, argv[2], "bindBufferBase", exc)) UNDEF;
    if (is_context_lost(C_)) UNDEF;
    uint32_t target = idl_u32(targetArg), index = idl_u32(indexArg), buffer;
    if (target != COUCH_GL_UNIFORM_BUFFER && target != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    if (!buffer_status(C_, ctx, argv[2], &buffer)) UNDEF;
    double handleId = buffer ? (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[2]) : 0;
    if (buffer && !buffer_target_kind_compatible(C_, handleId, target)) UNDEF;
    canvas_native_webgl2_bind_buffer_base(target, index, buffer, S);  // GL checks the index
    track_indexed_buffer_bind(C_, target, index, buffer, handleId, argv[2]);
    UNDEF;
}
GLFN(bindBufferRange) {
    STATE();
    WEBGL2_ONLY("bindBufferRange");
    if (!require_args(ctx, argc, 5, "bindBufferRange", exc)) UNDEF;
    IDL_NUM(targetArg, 0); IDL_NUM(indexArg, 1);
    if (!buffer_arg(ctx, argv[2], "bindBufferRange", exc)) UNDEF;
    IDL_NUM(offsetArg, 3); IDL_NUM(sizeArg, 4);
    if (is_context_lost(C_)) UNDEF;
    uint32_t target = idl_u32(targetArg), index = idl_u32(indexArg), buffer;
    if (target != COUCH_GL_UNIFORM_BUFFER && target != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    if (!buffer_status(C_, ctx, argv[2], &buffer)) UNDEF;
    double handleId = buffer ? (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[2]) : 0;
    if (buffer && !buffer_target_kind_compatible(C_, handleId, target)) UNDEF;
    int64_t offset = idl_i64(offsetArg), size = idl_i64(sizeArg);
    if (buffer) {
        if (offset < 0 || size <= 0) {
            raise_error(C_, COUCH_GL_INVALID_VALUE);
            UNDEF;
        }
        // GL checks the index and UNIFORM_BUFFER_OFFSET_ALIGNMENT.
        canvas_native_webgl2_bind_buffer_range(target, index, buffer, (intptr_t)offset, (intptr_t)size, S);
    } else {
        // WebGL 2 §3.7.16 / GLES 3.0.6 §2.10.1.1: null/0 unbinds and ignores offset/size.
        canvas_native_webgl2_bind_buffer_base(target, index, 0, S);
    }
    track_indexed_buffer_bind(C_, target, index, buffer, handleId, argv[2]);
    UNDEF;
}

GLFN(copyBufferSubData) {
    STATE_RAW();
    WEBGL2_ONLY("copyBufferSubData");
    if (!require_args(ctx, argc, 5, "copyBufferSubData", exc)) UNDEF;
    IDL_NUM(rtArg, 0); IDL_NUM(wtArg, 1); IDL_NUM(roArg, 2); IDL_NUM(woArg, 3); IDL_NUM(szArg, 4);
    if (is_context_lost(C_)) UNDEF;
    uint32_t rt = idl_u32(rtArg), wt = idl_u32(wtArg);
    uint32_t rBind = buffer_binding_pname(rt), wBind = buffer_binding_pname(wt);
    if (!rBind || !wBind) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    int64_t ro = idl_i64(roArg), wo = idl_i64(woArg), sz = idl_i64(szArg);
    if (ro < 0 || wo < 0 || sz < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(S)) UNDEF;
    GLint rBuf = 0, wBuf = 0;
    glGetIntegerv(rBind, &rBuf);
    glGetIntegerv(wBind, &wBuf);
    if (!rBuf || !wBuf) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    // WebGL 2 §5.14: compare the buffers' actual binding kinds (element=1 vs non-element=2),
    // allowing neutral COPY_READ/COPY_WRITE buffers and rejecting element <-> non-element copies.
    uint32_t rKind = 0, wKind = 0;
    couch_gl_handle_get_meta_by_name(COUCH_GL_HANDLE_BUFFER, C_->serial, (int64_t)rBuf, &rKind, NULL);
    couch_gl_handle_get_meta_by_name(COUCH_GL_HANDLE_BUFFER, C_->serial, (int64_t)wBuf, &wKind, NULL);
    if (rKind == 0 && rt == 0x8F36 && (uint32_t)rBuf == C_->copyReadBuffer) rKind = C_->copyReadKind;
    if (rKind == 0 && rt == 0x8F37 && (uint32_t)rBuf == C_->copyWriteBuffer) rKind = C_->copyWriteKind;
    if (wKind == 0 && wt == 0x8F36 && (uint32_t)wBuf == C_->copyReadBuffer) wKind = C_->copyReadKind;
    if (wKind == 0 && wt == 0x8F37 && (uint32_t)wBuf == C_->copyWriteBuffer) wKind = C_->copyWriteKind;
    if (rKind == 0) rKind = buffer_target_kind_for(C_, rt);
    if (wKind == 0) wKind = buffer_target_kind_for(C_, wt);
    if (rKind != 0 && wKind != 0 && rKind != wKind) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    if ((rt == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER || wt == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER) &&
        (C_->defaultTFActive || C_->activeTFCount > 0)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    if ((rt == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && tf_buffer_is_double_bound(C_, (uint32_t)rBuf)) ||
        (wt == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && tf_buffer_is_double_bound(C_, (uint32_t)wBuf)) ||
        (rt != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && tf_buffer_is_bound_indexed(C_, (uint32_t)rBuf)) ||
        (wt != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && tf_buffer_is_bound_indexed(C_, (uint32_t)wBuf))) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    GLint64 rSize = 0, wSize = 0;
    glGetBufferParameteri64v(rt, GL_BUFFER_SIZE, &rSize);
    glGetBufferParameteri64v(wt, GL_BUFFER_SIZE, &wSize);
    if (rSize < 0 || wSize < 0 || ro > rSize || sz > rSize - ro || wo > wSize || sz > wSize - wo) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    if (rBuf == wBuf && sz > 0 && ro < wo + sz && wo < ro + sz) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    canvas_native_webgl2_copy_buffer_sub_data(rt, wt, (intptr_t)ro, (intptr_t)wo, (intptr_t)sz, S);
#else
    raise_error(C_, COUCH_GL_INVALID_OPERATION);
#endif
    UNDEF;
}

GLFN(getIndexedParameter) {
    STATE_RAW();
    WEBGL2_ONLY("getIndexedParameter");
    if (!require_args(ctx, argc, 2, "getIndexedParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0); IDL_NUM(indexArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), index = idl_u32(indexArg);
    bool isBuffer = false, isTF = false;
    switch (target) {
        case 0x8A28: isBuffer = true;  isTF = false; break; // UNIFORM_BUFFER_BINDING
        case 0x8A29: isBuffer = false; isTF = false; break; // UNIFORM_BUFFER_START
        case 0x8A2A: isBuffer = false; isTF = false; break; // UNIFORM_BUFFER_SIZE
        case 0x8C8F: isBuffer = true;  isTF = true;  break; // TRANSFORM_FEEDBACK_BUFFER_BINDING
        case 0x8C84: isBuffer = false; isTF = true;  break; // TRANSFORM_FEEDBACK_BUFFER_START
        case 0x8C85: isBuffer = false; isTF = true;  break; // TRANSFORM_FEEDBACK_BUFFER_SIZE
        default: raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx);
    }
    uint32_t limit = isTF ? C_->maxTransformFeedbackSeparateAttribs : C_->maxUniformBufferBindings;
    if (index >= limit) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(S)) return JSValueMakeNull(ctx);
    if (isBuffer) {
        GLint bound = 0;
        glGetIntegeri_v((GLenum)target, index, &bound);
        if (!bound) return JSValueMakeNull(ctx);
        return obj_track_invoke(ctx, C_, 26, isTF ? 1u : 0u, index, NULL, (uint32_t)bound);
    }
    GLint64 val = 0;
    glGetInteger64i_v((GLenum)target, index, &val);
    return JSValueMakeNumber(ctx, (double)val);
#else
    return JSValueMakeNull(ctx);
#endif
}

static bool is_valid_webgl2_renderbuffer_internalformat(const CouchGLContext *c, uint32_t fmt) {
    switch (fmt) {
        // Core color-renderable sized formats (ES 3.0 Table 3.12)
        case 0x8229: case 0x822B: case 0x8051: case 0x8058: case 0x8C43: // R8, RG8, RGB8, RGBA8, SRGB8_ALPHA8
        case 0x8D62: case 0x8056: case 0x8057: case 0x8059: case 0x906F: // RGB565, RGBA4, RGB5_A1, RGB10_A2, RGB10_A2UI
        case 0x8231: case 0x8232: case 0x8233: case 0x8234: case 0x8235: case 0x8236: // R8I..R32UI
        case 0x8237: case 0x8238: case 0x8239: case 0x823A: case 0x823B: case 0x823C: // RG8I..RG32UI
        case 0x8D8E: case 0x8D7C: case 0x8D88: case 0x8D76: case 0x8D82: case 0x8D70: // RGBA8I..RGBA32UI
        // Core depth / stencil renderable formats
        case 0x81A5: case 0x81A6: case 0x8CAC: // DEPTH_COMPONENT16, 24, 32F
        case 0x88F0: case 0x8CAD: case 0x8D48: // DEPTH24_STENCIL8, DEPTH32F_STENCIL8, STENCIL_INDEX8
            return true;
        // Extension-gated half-float color-renderable formats
        case 0x822D: case 0x822F: case 0x881A: // R16F, RG16F, RGBA16F
            return (c->enabledExtensions & (COUCH_GL_EXT_COLOR_BUFFER_FLOAT | COUCH_GL_EXT_COLOR_BUFFER_HALF_FLOAT)) != 0;
        // Extension-gated float / packed-float color-renderable formats
        case 0x822E: case 0x8230: case 0x8814: case 0x8C3A: // R32F, RG32F, RGBA32F, R11F_G11F_B10F
            return (c->enabledExtensions & COUCH_GL_EXT_COLOR_BUFFER_FLOAT) != 0;
        default:
            return false;
    }
}

GLFN(getInternalformatParameter) {
    STATE_RAW();
    WEBGL2_ONLY("getInternalformatParameter");
    if (!require_args(ctx, argc, 3, "getInternalformatParameter", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(targetArg, 0); IDL_NUM(fmtArg, 1); IDL_NUM(pnameArg, 2);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t target = idl_u32(targetArg), fmt = idl_u32(fmtArg), pname = idl_u32(pnameArg);
    if (target != 0x8D41 /* RENDERBUFFER */ || pname != 0x80A9 /* SAMPLES */ ||
        !is_valid_webgl2_renderbuffer_internalformat(C_, fmt)) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        return JSValueMakeNull(ctx);
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(S)) return JSValueMakeNull(ctx);
    GLint num = 0;
    glGetInternalformativ(GL_RENDERBUFFER, (GLenum)fmt, GL_NUM_SAMPLE_COUNTS, 1, &num);
    if (num < 0) num = 0;
    if (num > 64) num = 64;
    GLint samples[64] = {0};
    if (num > 0) glGetInternalformativ(GL_RENDERBUFFER, (GLenum)fmt, GL_SAMPLES, num, samples);
    return typed_array_copy(ctx, kJSTypedArrayTypeInt32Array, samples, (size_t)num, sizeof(int32_t), exc);
#else
    return JSValueMakeNull(ctx);
#endif
}

GLFN(getFragDataLocation) {
    STATE_RAW();
    WEBGL2_ONLY("getFragDataLocation");
    if (!require_args(ctx, argc, 2, "getFragDataLocation", exc)) return JSValueMakeNumber(ctx, -1);
    if (!program_arg(ctx, argv[0], "getFragDataLocation", exc)) return JSValueMakeNumber(ctx, -1);
    char *name = value_cstring(ctx, argv[1], exc);
    if (!name) return JSValueMakeNumber(ctx, -1);
    int32_t loc = -1;
    if (!is_context_lost(C_)) {
        uint32_t program = 0;
        if (live_program(C_, ctx, argv[0], &program) && linked_program(C_, program)) {
            loc = canvas_native_webgl2_get_frag_data_location(program, name, S);
        }
    }
    free(name);
    return JSValueMakeNumber(ctx, loc);
}

GLFN(getUniformBlockIndex) {
    STATE_RAW();
    WEBGL2_ONLY("getUniformBlockIndex");
    if (is_context_lost(C_)) return JSValueMakeNumber(ctx, COUCH_GL_INVALID_INDEX);
    if (!require_args(ctx, argc, 2, "getUniformBlockIndex", exc) || !program_arg(ctx, argv[0], "getUniformBlockIndex", exc)) UNDEF;
    char *name = value_cstring(ctx, argv[1], exc);
    if (!name) UNDEF;
    uint32_t program, index = COUCH_GL_INVALID_INDEX;
    if (live_program(C_, ctx, argv[0], &program)) index = canvas_native_webgl2_get_uniform_block_index(program, name, S);
    free(name);
    return JSValueMakeNumber(ctx, index);
}
// CanvasNative skips an out-of-range block or binding without an error; WebGL raises INVALID_VALUE.
GLFN(uniformBlockBinding) {
    STATE();
    WEBGL2_ONLY("uniformBlockBinding");
    if (!require_args(ctx, argc, 3, "uniformBlockBinding", exc) || !program_arg(ctx, argv[0], "uniformBlockBinding", exc)) UNDEF;
    IDL_NUM(indexArg, 1); IDL_NUM(bindingArg, 2);
    uint32_t program, index = idl_u32(indexArg), binding = idl_u32(bindingArg);
    if (!live_program(C_, ctx, argv[0], &program)) UNDEF;
    if (index >= (uint32_t)program_int(C_, program, COUCH_GL_ACTIVE_UNIFORM_BLOCKS) || binding >= C_->maxUniformBufferBindings) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    canvas_native_webgl2_uniform_block_binding(program, index, binding, S);
    UNDEF;
}
GLFN(getActiveUniformBlockParameter) {
    STATE_NULL();
    WEBGL2_ONLY("getActiveUniformBlockParameter");
    const char *name = "getActiveUniformBlockParameter";
    if (!require_args(ctx, argc, 3, name, exc) || !program_arg(ctx, argv[0], name, exc)) return JSValueMakeNull(ctx);
    IDL_NUM(indexArg, 1); IDL_NUM(pnameArg, 2);
    uint32_t program, index = idl_u32(indexArg), pname = idl_u32(pnameArg);
    if (!live_program(C_, ctx, argv[0], &program)) return JSValueMakeNull(ctx);
    switch (pname) {
        case 0x8A3F: case 0x8A40: case 0x8A42: case 0x8A43: case 0x8A44: case 0x8A46: break;  // BINDING ... REFERENCED_BY_*
        default: raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx);
    }
    if (index >= (uint32_t)program_int(C_, program, COUCH_GL_ACTIVE_UNIFORM_BLOCKS)) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNull(ctx);
    }
    struct WebGLResult *r = canvas_native_webgl2_get_active_uniform_block_parameter(program, index, pname, S);
    if (pname != COUCH_GL_UNIFORM_BLOCK_ACTIVE_UNIFORM_INDICES || !r) return take_result(ctx, r, exc);
    // CanvasNative reports the indices as GLint; WebGL returns a Uint32Array.
    JSValueRef v = JSValueMakeNull(ctx);
    if (canvas_native_webgl_result_get_type(r) == WebGLResultTypeI32Array) {
        struct I32Buffer *b = canvas_native_webgl_result_get_i32_array(r);
        v = typed_array_copy(ctx, kJSTypedArrayTypeUint32Array, canvas_native_i32_buffer_get_bytes(b),
                             canvas_native_i32_buffer_get_length(b), 4, exc);
        canvas_native_i32_buffer_release(b);
    }
    canvas_native_webgl_WebGLResult_destroy(r);
    return v;
}
GLFN(getActiveUniformBlockName) {
    STATE_NULL();
    WEBGL2_ONLY("getActiveUniformBlockName");
    const char *name = "getActiveUniformBlockName";
    if (!require_args(ctx, argc, 2, name, exc) || !program_arg(ctx, argv[0], name, exc)) return JSValueMakeNull(ctx);
    IDL_NUM(indexArg, 1);
    uint32_t program, index = idl_u32(indexArg);
    if (!live_program(C_, ctx, argv[0], &program)) return JSValueMakeNull(ctx);
    if (index >= (uint32_t)program_int(C_, program, COUCH_GL_ACTIVE_UNIFORM_BLOCKS)) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNull(ctx);
    }
    return take_native_string(ctx, canvas_native_webgl2_get_active_uniform_block_name(program, index, S));
}
GLFN(getUniformIndices) {
    STATE_NULL();
    WEBGL2_ONLY("getUniformIndices");
    const char *name = "getUniformIndices";
    size_t count;
    if (!require_args(ctx, argc, 2, name, exc) || !program_arg(ctx, argv[0], name, exc) ||
        !sequence_arg(ctx, argv[1], name, 2, &count, exc))
        return JSValueMakeNull(ctx);
    char **names = calloc(count ? count : 1, sizeof(char *));
    if (!names) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); return JSValueMakeNull(ctx); }
    JSValueRef result = JSValueMakeNull(ctx);
    size_t converted = 0;
    for (; converted < count; converted++) {
        JSValueRef item = JSObjectGetPropertyAtIndex(ctx, (JSObjectRef)argv[1], (unsigned)converted, exc);
        if ((exc && *exc) || !(names[converted] = value_cstring(ctx, item, exc))) break;
    }
    uint32_t program;
    if (converted == count && live_program(C_, ctx, argv[0], &program) && linked_program(C_, program)) {
        struct U32Buffer *b = canvas_native_webgl2_get_uniform_indices(program, (const char *const *)names, count, S);
        if (b) {
            result = number_array(ctx, (const int32_t *)canvas_native_u32_buffer_get_bytes(b), canvas_native_u32_buffer_get_length(b), true, exc);
            canvas_native_u32_buffer_release(b);
        }
    }
    for (size_t i = 0; i < converted; i++) free(names[i]);
    free(names);
    return result;
}
// UNIFORM_IS_ROW_MAJOR is read one index at a time: CanvasNative turns its GLint results into booleans byte by byte.
GLFN(getActiveUniforms) {
    STATE_NULL();
    WEBGL2_ONLY("getActiveUniforms");
    const char *name = "getActiveUniforms";
    size_t count;
    if (!require_args(ctx, argc, 3, name, exc) || !program_arg(ctx, argv[0], name, exc) ||
        !sequence_arg(ctx, argv[1], name, 2, &count, exc))
        return JSValueMakeNull(ctx);
    uint32_t *indices = calloc(count ? count : 1, sizeof(uint32_t));
    if (!indices) { raise_error(C_, COUCH_GL_OUT_OF_MEMORY); return JSValueMakeNull(ctx); }
    JSValueRef result = JSValueMakeNull(ctx);
    double pnameArg = 0;
    size_t converted = 0;
    for (; converted < count; converted++) {
        JSValueRef item = JSObjectGetPropertyAtIndex(ctx, (JSObjectRef)argv[1], (unsigned)converted, exc);
        if (exc && *exc) break;
        double d = JSValueToNumber(ctx, item, exc);
        if (exc && *exc) break;
        indices[converted] = idl_u32(d);
    }
    uint32_t program;
    if (converted == count && idl_number(ctx, argc, argv, 2, &pnameArg, exc) && live_program(C_, ctx, argv[0], &program) &&
        linked_program(C_, program)) {
        uint32_t pname = idl_u32(pnameArg), active = (uint32_t)program_int(C_, program, COUCH_GL_ACTIVE_UNIFORMS);
        bool known = pname == 0x8A37 || pname == 0x8A38 || (pname >= 0x8A3A && pname <= 0x8A3E);  // TYPE SIZE BLOCK_INDEX..IS_ROW_MAJOR
        bool inRange = true;
        for (size_t i = 0; i < count; i++) inRange = inRange && indices[i] < active;
        if (!known) raise_error(C_, COUCH_GL_INVALID_ENUM);
        else if (!inRange) raise_error(C_, COUCH_GL_INVALID_VALUE);
        else if (pname == COUCH_GL_UNIFORM_IS_ROW_MAJOR) {
            JSValueRef *items = calloc(count ? count : 1, sizeof(JSValueRef));
            if (items) {
                for (size_t i = 0; i < count; i++) {
                    struct WebGLResult *r = canvas_native_webgl2_get_active_uniforms(program, &indices[i], 1, pname, S);
                    items[i] = take_result(ctx, r, exc);  // a one-element boolean array
                    items[i] = JSValueIsObject(ctx, items[i])
                        ? JSObjectGetPropertyAtIndex(ctx, (JSObjectRef)items[i], 0, exc) : JSValueMakeBoolean(ctx, false);
                }
                result = JSObjectMakeArray(ctx, count, items, exc);
                free(items);
            }
        } else {
            struct WebGLResult *r = canvas_native_webgl2_get_active_uniforms(program, NONNULL(indices), count, pname, S);
            WebGLResultType t = r ? canvas_native_webgl_result_get_type(r) : WebGLResultTypeNone;
            if (t == WebGLResultTypeI32Array) {
                struct I32Buffer *b = canvas_native_webgl_result_get_i32_array(r);
                result = number_array(ctx, canvas_native_i32_buffer_get_bytes(b), canvas_native_i32_buffer_get_length(b), false, exc);
                canvas_native_i32_buffer_release(b);
            } else if (t == WebGLResultTypeU32Array) {
                struct U32Buffer *b = canvas_native_webgl_result_get_u32_array(r);
                result = number_array(ctx, (const int32_t *)canvas_native_u32_buffer_get_bytes(b), canvas_native_u32_buffer_get_length(b), true, exc);
                canvas_native_u32_buffer_release(b);
            }
            if (r) canvas_native_webgl_WebGLResult_destroy(r);
        }
    }
    free(indices);
    return result;
}

// MARK: - WebGL 2 Transform Feedback

static bool convert_string_sequence(JSContextRef ctx, CouchGLContext *C_, JSValueRef v, const char *fn, size_t param,
                                    char ***outNames, size_t *outCount, JSValueRef *exc) {
    *outNames = NULL;
    *outCount = 0;
    if (!C_->fbTrackFn) {
        char msg[112];
        snprintf(msg, sizeof(msg), "%s: parameter %zu is not a sequence.", fn, param);
        throw_type_error(ctx, msg, exc);
        return false;
    }
    JSValueRef args[4] = {
        JSValueMakeNumber(ctx, 23), JSValueMakeNumber(ctx, 0), JSValueMakeNumber(ctx, 0), v
    };
    JSValueRef outVal = JSObjectCallAsFunction(ctx, C_->fbTrackFn, NULL, 4, args, exc);
    if ((exc && *exc) || !outVal || !JSValueIsObject(ctx, outVal)) return false;
    JSObjectRef outObj = (JSObjectRef)outVal;
    double lenD = get_number_prop(ctx, outObj, "length", exc);
    if ((exc && *exc) || !(lenD >= 0)) return false;
    size_t count = (size_t)lenD;
    char **names = calloc(count ? count : 1, sizeof(char *));
    if (!names) {
        raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
        return false;
    }
    for (size_t i = 0; i < count; i++) {
        JSValueRef item = JSObjectGetPropertyAtIndex(ctx, outObj, (unsigned)i, exc);
        if ((exc && *exc) || !(names[i] = value_cstring(ctx, item, exc))) {
            for (size_t j = 0; j < i; j++) free(names[j]);
            free(names);
            if (!(exc && *exc)) raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
            return false;
        }
    }
    *outNames = names;
    *outCount = count;
    return true;
}

GLFN(createTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("createTransformFeedback");
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t name = canvas_native_webgl2_create_transform_feedback(S);
    if (!name) return JSValueMakeNull(ctx);
    JSValueRef obj = wrap_object(ctx, gTransformFeedbackClass, name);
    if (!obj || JSValueIsNull(ctx, obj)) {
        canvas_native_webgl2_delete_transform_feedback(name, S);
        return JSValueMakeNull(ctx);
    }
    return obj;
}

GLFN(deleteTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("deleteTransformFeedback");
    if (!require_args(ctx, argc, 1, "deleteTransformFeedback", exc)) UNDEF;
    if (JSValueIsNull(ctx, argv[0]) || JSValueIsUndefined(ctx, argv[0])) UNDEF;
    if (!JSValueIsObjectOfClass(ctx, argv[0], gTransformFeedbackClass)) {
        throw_type_error(ctx, "deleteTransformFeedback: parameter 1 is not of type 'WebGLTransformFeedback'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    double id = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[0]);
    int64_t name = 0;
    switch (couch_gl_handle_status(id, COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, C_->serial, &name)) {
        case COUCH_GL_HANDLE_LIVE: break;
        case COUCH_GL_HANDLE_FOREIGN: raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF;
        default: UNDEF;
    }
    if (name > 0 && is_tf_active(C_, (uint32_t)name)) {
        // ES 3.0.6 §2.14: deleting an active (running or paused) transform feedback generates INVALID_OPERATION.
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    if (name > 0 && (uint32_t)name == C_->boundTransformFeedback) {
        C_->boundTransformFeedback = 0;
        C_->boundTransformFeedbackHandleId = 0;
    }
    canvas_native_webgl2_delete_transform_feedback((uint32_t)name, S);
    if (name > 0) obj_track_call(C_, 3, COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, (uint32_t)name, argv[0]);
    invalidate(ctx, argc, argv, 0, gTransformFeedbackClass);
    sync_bound_tf_state(C_);
    UNDEF;
}

GLFN(bindTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("bindTransformFeedback");
    if (!require_args(ctx, argc, 2, "bindTransformFeedback", exc)) UNDEF;
    IDL_NUM(targetArg, 0);
    bool isNullish = JSValueIsNull(ctx, argv[1]) || JSValueIsUndefined(ctx, argv[1]);
    if (!isNullish && !JSValueIsObjectOfClass(ctx, argv[1], gTransformFeedbackClass)) {
        throw_type_error(ctx, "bindTransformFeedback: parameter 2 is not of type 'WebGLTransformFeedback'.", exc);
        UNDEF;
    }
    if (is_context_lost(C_)) UNDEF;
    uint32_t target = idl_u32(targetArg);
    if (target != 0x8E22 /* TRANSFORM_FEEDBACK */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
    int64_t name = 0;
    double handleId = 0;
    if (!isNullish) {
        handleId = (double)(uintptr_t)JSObjectGetPrivate((JSObjectRef)argv[1]);
        if (couch_gl_handle_status(handleId, COUCH_GL_HANDLE_TRANSFORM_FEEDBACK, C_->serial, &name) != COUCH_GL_HANDLE_LIVE) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
    }
#if COUCH_GL_HAS_GLES
    if (canvas_native_webgl_make_current(C_->state)) {
        GLint active = 0, paused = 0;
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_ACTIVE, &active);
        glGetIntegerv(GL_TRANSFORM_FEEDBACK_PAUSED, &paused);
        if (active && !paused) {
            raise_error(C_, COUCH_GL_INVALID_OPERATION);
            UNDEF;
        }
    }
#endif
    canvas_native_webgl2_bind_transform_feedback(target, (uint32_t)name, S);
    C_->boundTransformFeedback = (uint32_t)name;
    C_->boundTransformFeedbackHandleId = isNullish ? 0 : handleId;
    obj_track_call(C_, 22, (uint32_t)name, 0, isNullish ? NULL : argv[1]);
    sync_bound_tf_state(C_);
    UNDEF;
}

static bool reserve_tf_slot(CouchGLContext *c, uint32_t name) {
    if (!c || name == 0) return true;
    for (size_t i = 0; i < c->activeTFCount; i++) {
        if (c->activeTFs[i].name == name) return true;
    }
    if (c->activeTFCount < c->activeTFCap) return true;
    size_t cap = c->activeTFCap ? c->activeTFCap * 2 : 4;
    void *grown = realloc(c->activeTFs, cap * sizeof(*c->activeTFs));
    if (!grown) {
        raise_error(c, COUCH_GL_OUT_OF_MEMORY);
        return false;
    }
    c->activeTFs = grown;
    c->activeTFCap = cap;
    return true;
}

GLFN(beginTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("beginTransformFeedback");
    if (!require_args(ctx, argc, 1, "beginTransformFeedback", exc)) UNDEF;
    IDL_NUM(modeArg, 0);
    if (is_context_lost(C_)) UNDEF;
    uint32_t mode = idl_u32(modeArg);
    if (mode != 0x0000 /* POINTS */ && mode != 0x0001 /* LINES */ && mode != 0x0004 /* TRIANGLES */) {
        raise_error(C_, COUCH_GL_INVALID_ENUM);
        UNDEF;
    }
#if COUCH_GL_HAS_GLES
    // WebGL 2 §5.14: in SEPARATE_ATTRIBS mode, binding the same buffer to multiple active output slots is INVALID_OPERATION.
    if (canvas_native_webgl_make_current(C_->state)) {
        GLint prog = 0;
        glGetIntegerv(GL_CURRENT_PROGRAM, &prog);
        if (prog > 0) {
            GLint bufMode = 0, varyingCount = 0;
            glGetProgramiv((GLuint)prog, GL_TRANSFORM_FEEDBACK_BUFFER_MODE, &bufMode);
            glGetProgramiv((GLuint)prog, GL_TRANSFORM_FEEDBACK_VARYINGS, &varyingCount);
            if (bufMode == GL_SEPARATE_ATTRIBS && varyingCount > 1) {
                GLint maxAttribs = 0;
                glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxAttribs);
                GLint n = varyingCount;
                if (maxAttribs > 0 && n > maxAttribs) n = maxAttribs;
                if (n > 64) n = 64;
                GLint bufs[64] = {0};
                for (GLint i = 0; i < n; i++) {
                    glGetIntegeri_v(GL_TRANSFORM_FEEDBACK_BUFFER_BINDING, (GLuint)i, &bufs[i]);
                    if (!bufs[i]) continue;
                    for (GLint j = 0; j < i; j++) {
                        if (bufs[j] == bufs[i]) {
                            raise_error(C_, COUCH_GL_INVALID_OPERATION);
                            UNDEF;
                        }
                    }
                }
            }
        }
    }
#endif
    if (!reserve_tf_slot(C_, C_->boundTransformFeedback)) UNDEF;
    canvas_native_webgl2_begin_transform_feedback(mode, S);
    sync_bound_tf_state(C_);
    UNDEF;
}

GLFN(endTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("endTransformFeedback");
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl2_end_transform_feedback(S);
    sync_bound_tf_state(C_);
    reap_orphaned_tfs(C_);
    UNDEF;
}

GLFN(pauseTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("pauseTransformFeedback");
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl2_pause_transform_feedback(S);
    sync_bound_tf_state(C_);
    reap_orphaned_tfs(C_);
    UNDEF;
}

GLFN(resumeTransformFeedback) {
    STATE_RAW();
    WEBGL2_ONLY("resumeTransformFeedback");
    if (is_context_lost(C_)) UNDEF;
    canvas_native_webgl2_resume_transform_feedback(S);
    sync_bound_tf_state(C_);
    UNDEF;
}

GLFN(transformFeedbackVaryings) {
    STATE_RAW();
    WEBGL2_ONLY("transformFeedbackVaryings");
    if (!require_args(ctx, argc, 3, "transformFeedbackVaryings", exc)) UNDEF;
    if (!program_arg(ctx, argv[0], "transformFeedbackVaryings", exc)) UNDEF;
    char **names = NULL;
    size_t count = 0;
    if (!convert_string_sequence(ctx, C_, argv[1], "transformFeedbackVaryings", 2, &names, &count, exc)) UNDEF;
    double modeArg = 0;
    if (idl_number(ctx, argc, argv, 2, &modeArg, exc) && !is_context_lost(C_)) {
        uint32_t program = 0;
        uint32_t bufferMode = idl_u32(modeArg);
        if (live_program(C_, ctx, argv[0], &program)) {
            if (bufferMode != 0x8C8C /* INTERLEAVED_ATTRIBS */ && bufferMode != 0x8C8D /* SEPARATE_ATTRIBS */) {
                raise_error(C_, COUCH_GL_INVALID_ENUM);
            } else {
                canvas_native_webgl2_transform_feedback_varyings(program, (const char *const *)names, count, bufferMode, S);
            }
        }
    }
    for (size_t i = 0; i < count; i++) free(names[i]);
    free(names);
    UNDEF;
}

GLFN(getTransformFeedbackVarying) {
    STATE_RAW();
    WEBGL2_ONLY("getTransformFeedbackVarying");
    if (!require_args(ctx, argc, 2, "getTransformFeedbackVarying", exc)) return JSValueMakeNull(ctx);
    if (!program_arg(ctx, argv[0], "getTransformFeedbackVarying", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(indexArg, 1);
    if (is_context_lost(C_)) return JSValueMakeNull(ctx);
    uint32_t program = 0;
    if (!live_program(C_, ctx, argv[0], &program)) return JSValueMakeNull(ctx);
    uint32_t index = idl_u32(indexArg);
    int32_t count = program_int(C_, program, 0x8C83 /* TRANSFORM_FEEDBACK_VARYINGS */);
    if (count <= 0 || index >= (uint32_t)count) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        return JSValueMakeNull(ctx);
    }
    return take_active_info(ctx, canvas_native_webgl2_get_transform_feedback_varying(program, index, S));
}

// WebGLSync: CanvasNative's handle box (freed when the wrapper is collected; it owns no GL call), the creating
// context, and whether deleteSync ran. A sync collected without deleteSync keeps its GL fence until the context goes.
typedef struct { struct WebGLSync *sync; uint32_t owner; bool deleted; } CouchGLSyncObject;
static void sync_finalize(JSObjectRef obj) {
    CouchGLSyncObject *s = JSObjectGetPrivate(obj);
    if (!s) return;
    canvas_native_webgl2_sync_destroy(s->sync);
    free(s);
}
// The WebGLSync argument (WebIDL): a TypeError unless it is one, or null where `nullable`.
static bool sync_arg(JSContextRef ctx, JSValueRef v, const char *fn, bool nullable, CouchGLSyncObject **out, JSValueRef *exc) {
    *out = NULL;
    if (nullable && (JSValueIsNull(ctx, v) || JSValueIsUndefined(ctx, v))) return true;
    if (JSValueIsObjectOfClass(ctx, v, gSyncClass) && (*out = JSObjectGetPrivate((JSObjectRef)v))) return true;
    char msg[112];
    snprintf(msg, sizeof(msg), "%s: parameter 1 is not of type 'WebGLSync'.", fn);
    throw_type_error(ctx, msg, exc);
    return false;
}
// Another context's sync is INVALID_OPERATION, a deleted one INVALID_VALUE.
static bool sync_usable(CouchGLContext *C_, const CouchGLSyncObject *s) {
    if (s->owner != C_->serial) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return false; }
    if (s->deleted) { raise_error(C_, COUCH_GL_INVALID_VALUE); return false; }
    return true;
}

GLFN(fenceSync) {
    STATE_NULL();
    WEBGL2_ONLY("fenceSync");
    if (!require_args(ctx, argc, 2, "fenceSync", exc)) return JSValueMakeNull(ctx);
    IDL_NUM(conditionArg, 0); IDL_NUM(flagsArg, 1);
    if (idl_u32(conditionArg) != COUCH_GL_SYNC_GPU_COMMANDS_COMPLETE) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }
    if (idl_u32(flagsArg) != 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); return JSValueMakeNull(ctx); }
    struct WebGLSync *sync = canvas_native_webgl2_fence_sync(COUCH_GL_SYNC_GPU_COMMANDS_COMPLETE, 0, S);
    if (!sync) return JSValueMakeNull(ctx);
    if (!canvas_native_webgl2_is_sync(sync, S)) {  // CanvasNative boxes whatever glFenceSync returned, NULL included
        canvas_native_webgl2_sync_destroy(sync);
        return JSValueMakeNull(ctx);
    }
    CouchGLSyncObject *s = malloc(sizeof(*s));
    if (!s) {
        canvas_native_webgl2_delete_sync_with_sync(sync, S);
        canvas_native_webgl2_sync_destroy(sync);
        raise_error(C_, COUCH_GL_OUT_OF_MEMORY);
        return JSValueMakeNull(ctx);
    }
    *s = (CouchGLSyncObject){ sync, C_->serial, false };
    return JSObjectMake(ctx, gSyncClass, s);
}
// MAX_CLIENT_WAIT_TIMEOUT_WEBGL is 0 (getParameter reports it): the JS thread never blocks on the GPU.
GLFN(clientWaitSync) {
    STATE_RAW();
    WEBGL2_ONLY("clientWaitSync");
    JSValueRef failed = JSValueMakeNumber(ctx, COUCH_GL_WAIT_FAILED);
    if (is_context_lost(C_)) return failed;
    CouchGLSyncObject *s;
    if (!require_args(ctx, argc, 3, "clientWaitSync", exc) || !sync_arg(ctx, argv[0], "clientWaitSync", false, &s, exc)) return failed;
    IDL_NUM(flagsArg, 1); IDL_NUM(timeoutArg, 2);
    uint32_t flags = idl_u32(flagsArg);
    uint64_t timeout = idl_u64(timeoutArg);
    if (!sync_usable(C_, s)) return failed;
    if (flags & ~(uint32_t)COUCH_GL_SYNC_FLUSH_COMMANDS_BIT) { raise_error(C_, COUCH_GL_INVALID_VALUE); return failed; }
    if (timeout > 0) { raise_error(C_, COUCH_GL_INVALID_OPERATION); return failed; }
    return JSValueMakeNumber(ctx, canvas_native_webgl2_client_wait_sync(s->sync, flags, 0, S));
}
// One GL context runs its commands in order, so a server-side wait has nothing to order: after WebGL's checks
// it is a no-op (CanvasNative does not expose glWaitSync).
GLFN(waitSync) {
    STATE();
    WEBGL2_ONLY("waitSync");
    CouchGLSyncObject *s;
    if (!require_args(ctx, argc, 3, "waitSync", exc) || !sync_arg(ctx, argv[0], "waitSync", false, &s, exc)) UNDEF;
    IDL_NUM(flagsArg, 1); IDL_NUM(timeoutArg, 2);
    if (!sync_usable(C_, s)) UNDEF;
    if (idl_u32(flagsArg) != 0 || idl_i64(timeoutArg) != -1) raise_error(C_, COUCH_GL_INVALID_VALUE);  // TIMEOUT_IGNORED
    UNDEF;
}
GLFN(deleteSync) {
    STATE();
    WEBGL2_ONLY("deleteSync");
    CouchGLSyncObject *s;
    if (!require_args(ctx, argc, 1, "deleteSync", exc) || !sync_arg(ctx, argv[0], "deleteSync", true, &s, exc) || !s) UNDEF;
    if (s->owner != C_->serial) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (s->deleted) UNDEF;
    canvas_native_webgl2_delete_sync_with_sync(s->sync, S);
    s->deleted = true;
    UNDEF;
}
GLFN(isSync) {
    STATE_RAW();
    WEBGL2_ONLY("isSync");
    if (is_context_lost(C_)) return JSValueMakeBoolean(ctx, false);
    CouchGLSyncObject *s;
    if (!require_args(ctx, argc, 1, "isSync", exc) || !sync_arg(ctx, argv[0], "isSync", true, &s, exc)) UNDEF;
    if (!s || s->deleted || s->owner != C_->serial) return JSValueMakeBoolean(ctx, false);
    return JSValueMakeBoolean(ctx, canvas_native_webgl2_is_sync(s->sync, S));
}
GLFN(getSyncParameter) {
    STATE_NULL();
    WEBGL2_ONLY("getSyncParameter");
    CouchGLSyncObject *s;
    if (!require_args(ctx, argc, 2, "getSyncParameter", exc) || !sync_arg(ctx, argv[0], "getSyncParameter", false, &s, exc))
        return JSValueMakeNull(ctx);
    IDL_NUM(pnameArg, 1);
    uint32_t pname = idl_u32(pnameArg);
    if (!sync_usable(C_, s)) return JSValueMakeNull(ctx);
    if (pname < 0x9112 || pname > 0x9115) { raise_error(C_, COUCH_GL_INVALID_ENUM); return JSValueMakeNull(ctx); }  // OBJECT_TYPE..SYNC_FLAGS
    return take_result(ctx, canvas_native_webgl2_get_sync_parameter(s->sync, pname, S), exc);
}

// The binding a getBufferSubData target reads, or 0 for a target WebGL 2 does not have.
// getBufferSubData(target, srcByteOffset, dstBuffer, dstOffset = 0, length = 0): copies length elements (or the
// rest of the view) from the bound buffer. CanvasNative's own version never copies, so the shim maps the range
// itself after checking it against both the view and the buffer's size.
GLFN(getBufferSubData) {
    STATE();
    WEBGL2_ONLY("getBufferSubData");
    if (!require_args(ctx, argc, 3, "getBufferSubData", exc)) UNDEF;
    IDL_NUM(targetArg, 0); IDL_NUM(srcArg, 1);
    bool view = is_array_buffer_view(ctx, argv[2], exc);
    if (exc && *exc) UNDEF;
    if (!view) { throw_type_error(ctx, "getBufferSubData: parameter 3 is not of type 'ArrayBufferView'.", exc); UNDEF; }
    double dstOffsetArg = 0, lengthArg = 0;
    if (argc > 3 && !idl_number(ctx, argc, argv, 3, &dstOffsetArg, exc)) UNDEF;
    if (argc > 4 && !idl_number(ctx, argc, argv, 4, &lengthArg, exc)) UNDEF;
    uint32_t target = idl_u32(targetArg), length = idl_u32(lengthArg), binding = buffer_binding_pname(target);
    int64_t src = idl_i64(srcArg);
    uint64_t dstOffset = idl_u64(dstOffsetArg);
    CouchGLBytes b;
    if (!couch_gl_borrow_bytes(ctx, argv[2], &b, exc)) {
        if (!(exc && *exc)) raise_error(C_, COUCH_GL_INVALID_OPERATION);  // detached
        UNDEF;
    }
    if (!binding) { raise_error(C_, COUCH_GL_INVALID_ENUM); UNDEF; }
    if (src < 0) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    if (target == COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && (C_->defaultTFActive || C_->activeTFCount > 0)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
#if COUCH_GL_HAS_GLES
    if (!canvas_native_webgl_make_current(S)) UNDEF;
    GLint bound = 0;
    glGetIntegerv(binding, &bound);
    if (!bound) { raise_error(C_, COUCH_GL_INVALID_OPERATION); UNDEF; }
    if (target != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER && tf_buffer_is_bound_indexed(C_, (uint32_t)bound)) {
        raise_error(C_, COUCH_GL_INVALID_OPERATION);
        UNDEF;
    }
    size_t es = element_size(b.type), count = b.byteLength / es, copy;
    if (dstOffset > count) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    if (length == 0) copy = count - (size_t)dstOffset;
    else if (length > count - (size_t)dstOffset) { raise_error(C_, COUCH_GL_INVALID_VALUE); UNDEF; }
    else copy = length;
    size_t bytes = copy * es;  // <= byteLength
    GLint64 size = 0;
    glGetBufferParameteri64v(target, GL_BUFFER_SIZE, &size);
    if (size < 0 || (uint64_t)src > (uint64_t)size || bytes > (uint64_t)size - (uint64_t)src) {
        raise_error(C_, COUCH_GL_INVALID_VALUE);
        UNDEF;
    }
    if (bytes == 0) UNDEF;
    void *mapped = glMapBufferRange(target, (GLintptr)src, (GLsizeiptr)bytes, GL_MAP_READ_BIT);
    if (mapped) {  // otherwise GL raised the error
        memcpy((uint8_t *)b.bytes + (size_t)dstOffset * es, mapped, bytes);
        glUnmapBuffer(target);
    }
#else
    raise_error(C_, COUCH_GL_INVALID_OPERATION);
#endif
    UNDEF;
}

// MARK: - Context properties

static JSValueRef gl_drawing_buffer_width(JSContextRef ctx, JSObjectRef self, JSStringRef name, JSValueRef *exc) {
    (void)name; (void)exc;
    CouchGLContext *c = ctx_context(ctx, self);
    return JSValueMakeNumber(ctx, (c && c->state && !is_context_lost(c)) ? canvas_native_webgl_state_get_drawing_buffer_width(c->state) : 0);
}
static JSValueRef gl_drawing_buffer_height(JSContextRef ctx, JSObjectRef self, JSStringRef name, JSValueRef *exc) {
    (void)name; (void)exc;
    CouchGLContext *c = ctx_context(ctx, self);
    return JSValueMakeNumber(ctx, (c && c->state && !is_context_lost(c)) ? canvas_native_webgl_state_get_drawing_buffer_height(c->state) : 0);
}

// MARK: - Command batch executor

static inline int64_t b_i64(double d) {
    if (!isfinite(d) || d >= 9.2e18 || d <= -9.2e18) return 0;
    return (int64_t)d;
}
static inline size_t b_vec_width(double d) {
    if (d == 1.0) return 1;
    if (d == 2.0) return 2;
    if (d == 3.0) return 3;
    if (d == 4.0) return 4;
    return 0;
}
static inline size_t b_mat_width(double d) {
    if (d == 4.0) return 4;
    if (d == 9.0) return 9;
    if (d == 16.0) return 16;
    return 0;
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
    if (is_context_lost(c)) return;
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
            size_t w = b_vec_width(a[1]), n = r->valueCount;
            if (w == 0) break;
            if (a[0] == 0) break;
            int64_t locName = -1;
            uint32_t locProg = 0, locGen = 0;
            if (!couch_gl_handle_get_meta(a[0], COUCH_GL_HANDLE_UNIFORM_LOCATION, owner, &locName, &locProg, &locGen) ||
                locName < 0) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            if (n == 0 || (n % w) != 0 || !r->values) { raise_error(c, COUCH_GL_INVALID_VALUE); break; }
            if (!uniform_location_matches_current_program(c, locProg, locGen)) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            int32_t loc = (int32_t)locName;
            if (w == 1) canvas_native_webgl_uniform1fv(loc, r->values, n, S);
            else if (w == 2) canvas_native_webgl_uniform2fv(loc, r->values, n, S);
            else if (w == 3) canvas_native_webgl_uniform3fv(loc, r->values, n, S);
            else canvas_native_webgl_uniform4fv(loc, r->values, n, S);
            break;
        }
        case COUCH_GL_OP_UNIFORM_MATRIX: {
            size_t w = b_mat_width(a[1]), n = r->valueCount;
            if (w == 0) break;
            bool transpose = BB(2);
            if (a[0] == 0) {
                if (c->version < 2 && transpose) raise_error(c, COUCH_GL_INVALID_VALUE);
                break;
            }
            int64_t locName = -1;
            uint32_t locProg = 0, locGen = 0;
            if (!couch_gl_handle_get_meta(a[0], COUCH_GL_HANDLE_UNIFORM_LOCATION, owner, &locName, &locProg, &locGen) ||
                locName < 0) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            if (c->version < 2 && transpose) { raise_error(c, COUCH_GL_INVALID_VALUE); break; }
            if (n == 0 || (n % w) != 0 || !r->values) { raise_error(c, COUCH_GL_INVALID_VALUE); break; }
            if (!uniform_location_matches_current_program(c, locProg, locGen)) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            int32_t loc = (int32_t)locName;
            if (w == 4) canvas_native_webgl_uniform_matrix2fv(loc, transpose, r->values, n, S);
            else if (w == 9) canvas_native_webgl_uniform_matrix3fv(loc, transpose, r->values, n, S);
            else canvas_native_webgl_uniform_matrix4fv(loc, transpose, r->values, n, S);
            break;
        }
        case COUCH_GL_OP_USE_PROGRAM: {
            OBJ(program, 0, COUCH_GL_HANDLE_PROGRAM);
            canvas_native_webgl_use_program(program, S);
            purge_deleted_program_link_gens((CouchGLContext *)c);
            break;
        }
        case COUCH_GL_OP_BIND_VERTEX_ARRAY: {
            if (c->version < 2) break;
            ((CouchGLContext *)c)->hadBatchedFbBind = true;
            OBJ(vao, 0, COUCH_GL_HANDLE_VERTEX_ARRAY);
            canvas_native_webgl2_bind_vertex_array(vao, S);
            track_bind_vertex_array(c, vao);
            break;
        }
        case COUCH_GL_OP_BIND_TEXTURE: { OBJ(tex, 1, COUCH_GL_HANDLE_TEXTURE); canvas_native_webgl_bind_texture(BU(0), tex, S); break; }
        case COUCH_GL_OP_ACTIVE_TEXTURE: canvas_native_webgl_active_texture(BU(0), S); break;
        case COUCH_GL_OP_BIND_BUFFER: {
            uint32_t target = BU(0);
            if (target == COUCH_GL_ARRAY_BUFFER || target == 0x8C8E /* TRANSFORM_FEEDBACK_BUFFER */)
                ((CouchGLContext *)c)->hadBatchedFbBind = true;
            OBJ(buf, 1, COUCH_GL_HANDLE_BUFFER);
            if (buf && !check_buffer_target_kind((CouchGLContext *)c, a[1], target)) break;
            canvas_native_webgl_bind_buffer(target, buf, S);
            track_bind_buffer(c, target, buf);
            break;
        }
        case COUCH_GL_OP_BIND_FRAMEBUFFER: {
            ((CouchGLContext *)c)->hadBatchedFbBind = true;
            OBJ(fb, 1, COUCH_GL_HANDLE_FRAMEBUFFER);
            if (!is_valid_framebuffer_target(c, BU(0))) { raise_error((CouchGLContext *)c, COUCH_GL_INVALID_ENUM); break; }
            bind_framebuffer_native((CouchGLContext *)c, BU(0), fb);
            track_bind_framebuffer((CouchGLContext *)c, BU(0), fb);
            break;
        }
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
        case COUCH_GL_OP_BIND_BUFFER_BASE: {
            if (c->version < 2) break;
            ((CouchGLContext *)c)->hadBatchedFbBind = true;
            uint32_t target = idl_u32(a[0]), index = idl_u32(a[1]);
            if (target != COUCH_GL_UNIFORM_BUFFER && target != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER) {
                raise_error(c, COUCH_GL_INVALID_ENUM);
                break;
            }
            uint32_t buf = 0;
            double handleId = a[2];
            if (handleId != 0) {
                int64_t name = 0;
                if (couch_gl_handle_status(handleId, COUCH_GL_HANDLE_BUFFER, owner, &name) != COUCH_GL_HANDLE_LIVE) {
                    raise_error(c, COUCH_GL_INVALID_OPERATION);
                    break;
                }
                buf = (uint32_t)name;
            }
            if (buf && !buffer_target_kind_compatible(c, handleId, target)) break;
            canvas_native_webgl2_bind_buffer_base(target, index, buf, S);
            track_indexed_buffer_bind(c, target, index, buf, handleId, NULL);
            break;
        }
        case COUCH_GL_OP_BIND_BUFFER_RANGE: {
            if (c->version < 2) break;
            ((CouchGLContext *)c)->hadBatchedFbBind = true;
            uint32_t target = idl_u32(a[0]), index = idl_u32(a[1]);
            if (target != COUCH_GL_UNIFORM_BUFFER && target != COUCH_GL_TRANSFORM_FEEDBACK_BUFFER) {
                raise_error(c, COUCH_GL_INVALID_ENUM);
                break;
            }
            uint32_t buf = 0;
            double handleId = a[2];
            if (handleId != 0) {
                int64_t name = 0;
                if (couch_gl_handle_status(handleId, COUCH_GL_HANDLE_BUFFER, owner, &name) != COUCH_GL_HANDLE_LIVE) {
                    raise_error(c, COUCH_GL_INVALID_OPERATION);
                    break;
                }
                buf = (uint32_t)name;
            }
            if (buf && !buffer_target_kind_compatible(c, handleId, target)) break;
            int64_t offset = idl_i64(a[3]), size = idl_i64(a[4]);
            if (buf) {
                if (offset < 0 || size <= 0) {
                    raise_error(c, COUCH_GL_INVALID_VALUE);
                    break;
                }
                canvas_native_webgl2_bind_buffer_range(target, index, buf, (intptr_t)offset, (intptr_t)size, S);
            } else {
                canvas_native_webgl2_bind_buffer_base(target, index, 0, S);
            }
            track_indexed_buffer_bind(c, target, index, buf, handleId, NULL);
            break;
        }
        case COUCH_GL_OP_UNIFORM_IV: {
            size_t w = b_vec_width(a[1]), n = r->valueCount;
            if (w == 0) break;
            if (a[0] == 0) break;
            int64_t locName = -1;
            uint32_t locProg = 0, locGen = 0;
            if (!couch_gl_handle_get_meta(a[0], COUCH_GL_HANDLE_UNIFORM_LOCATION, owner, &locName, &locProg, &locGen) ||
                locName < 0) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            if (n == 0 || (n % w) != 0 || !r->intValues) { raise_error(c, COUCH_GL_INVALID_VALUE); break; }
            if (!uniform_location_matches_current_program(c, locProg, locGen)) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            int32_t loc = (int32_t)locName;
            if (w == 1) canvas_native_webgl_uniform1iv(loc, r->intValues, n, S);
            else if (w == 2) canvas_native_webgl_uniform2iv(loc, r->intValues, n, S);
            else if (w == 3) canvas_native_webgl_uniform3iv(loc, r->intValues, n, S);
            else canvas_native_webgl_uniform4iv(loc, r->intValues, n, S);
            break;
        }
        case COUCH_GL_OP_UNIFORM_UIV: {
            if (c->version < 2) break;
            size_t w = b_vec_width(a[1]), n = r->valueCount;
            if (w == 0) break;
            if (a[0] == 0) break;
            int64_t locName = -1;
            uint32_t locProg = 0, locGen = 0;
            if (!couch_gl_handle_get_meta(a[0], COUCH_GL_HANDLE_UNIFORM_LOCATION, owner, &locName, &locProg, &locGen) ||
                locName < 0) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            if (n == 0 || (n % w) != 0 || !r->uintValues) { raise_error(c, COUCH_GL_INVALID_VALUE); break; }
            if (!uniform_location_matches_current_program(c, locProg, locGen)) {
                raise_error(c, COUCH_GL_INVALID_OPERATION);
                break;
            }
            int32_t loc = (int32_t)locName;
            if (w == 1) canvas_native_webgl2_uniform1uiv(loc, r->uintValues, n, S);
            else if (w == 2) canvas_native_webgl2_uniform2uiv(loc, r->uintValues, n, S);
            else if (w == 3) canvas_native_webgl2_uniform3uiv(loc, r->uintValues, n, S);
            else canvas_native_webgl2_uniform4uiv(loc, r->uintValues, n, S);
            break;
        }
        default: break;
    }
}

#define BATCH_RECORDS 16384
#define BATCH_PAYLOAD 32768

// __registerBatch() -> [records, payload, header, retainFB, locLookup, version, bufLookup] once per context, null
// afterwards (arrays already handed out stay valid until the context is finalized, so they are never replaced).
GLFN(__registerBatch) {
    STATE_RAW();
    if (C_->queue.header) return JSValueMakeNull(ctx);
    JSValueRef arrays[7];
    if (!couch_gl_queue_create(&C_->queue, ctx, BATCH_RECORDS, BATCH_PAYLOAD, arrays, exc)) return JSValueMakeNull(ctx);
    arrays[3] = fb_track_retainer(ctx, C_);
    arrays[4] = obj_track_invoke(ctx, C_, 28, 0, 0, NULL, 0);
    arrays[5] = JSValueMakeNumber(ctx, C_->version);
    arrays[6] = obj_track_invoke(ctx, C_, 29, 0, 0, NULL, 0);
    return JSObjectMakeArray(ctx, 7, arrays, exc);
}
// __flushBatch(): entering any native method drains the queue.
GLFN(__flushBatch) { STATE_RAW(); UNDEF; }

void couch_gl_flush(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    if (!c) return;
    drain_batch(c);
    // This context's queue is empty, so none of its records can still name a collected handle.
    couch_gl_handle_reap_with(c->serial, record_unowned_live, c);
    reap_orphaned_tfs(c);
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
    if (!c) return;
    release_seq_helper(c);
    if (!c->state || !canvas_native_webgl_make_current(c->state)) return;
    end_active_native_queries(c);
    end_active_native_transform_feedbacks(c);
    c->activeOcclusionQuery = 0;
    c->activeOcclusionTarget = 0;
    c->activeOcclusionHandleId = 0;
    c->activeTFQuery = 0;
    c->activeTFHandleId = 0;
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
    // Drawing the compositor's fullscreen HUD triangle while a game occlusion query or transform feedback is active
    // would pollute query results, fail glUseProgram, or corrupt captured vertices.
    if (o->draw && (c->activeOcclusionQuery || bound_tf_is_active(c))) return false;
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
void couch_gl_overlay_shutdown(JSObjectRef gl) {
    CouchGLContext *c = gl ? JSObjectGetPrivate(gl) : NULL;
    release_seq_helper(c);
}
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
    gSamplerClass = make_wrapper_class("WebGLSampler");
    gQueryClass = make_wrapper_class("WebGLQuery");
    gTransformFeedbackClass = make_wrapper_class("WebGLTransformFeedback");
    JSClassDefinition info = kJSClassDefinitionEmpty;
    info.className = "WebGLActiveInfo";
    gActiveInfoClass = JSClassCreate(&info);
    JSClassDefinition sync = kJSClassDefinitionEmpty;
    sync.className = "WebGLSync";
    sync.finalize = sync_finalize;
    gSyncClass = JSClassCreate(&sync);
    JSClassDefinition precision = kJSClassDefinitionEmpty;
    precision.className = "WebGLShaderPrecisionFormat";
    gPrecisionFormatClass = JSClassCreate(&precision);
    JSClassDefinition loseCtx = kJSClassDefinitionEmpty;
    loseCtx.className = "WEBGL_lose_context";
    loseCtx.staticFunctions = kLoseContextFunctions;
    loseCtx.finalize = lose_context_finalize;
    gLoseContextExtClass = JSClassCreate(&loseCtx);
    JSClassDefinition ctxTask = kJSClassDefinitionEmpty;
    ctxTask.className = "CouchGLContextTask";
    ctxTask.callAsFunction = context_event_task_run;
    ctxTask.finalize = context_event_task_finalize;
    gContextTaskClass = JSClassCreate(&ctxTask);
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

static void install_seq_helper(JSGlobalContextRef ctx, CouchGLContext *c) {
    static const char *kSeqHelper =
        "(function(buf){'use strict';"
        "var Float64=Float64Array,TypeErr=TypeError;"
        "var isArray=Array.isArray,apply=Reflect.apply,empty=[];"
        "var symIter=Symbol.iterator,arrayIter=Array.prototype[symIter];"
        "var iterProto=Object.getPrototypeOf([][symIter]()),iterNext=iterProto.next;"
        "var f64Set=Function.prototype.call.bind(Float64.prototype.set);"
        "var f64Buf=Function.prototype.call.bind(Object.getOwnPropertyDescriptor(Object.getPrototypeOf(Float64.prototype),'buffer').get);"
        "var MAX=16777216,busy=false;"
        "function writeTo(dst,i,d){"
        "if(i<dst.length){dst[i]=d;return dst;}"
        "if(dst.length>=MAX)return null;"
        "var nx=new Float64(dst.length*2);f64Set(nx,dst);nx[i]=d;return nx;}"
        "function closeIt(it){var r=it.return;if(r!==undefined&&r!==null){try{apply(r,it,empty);}catch(_){}}}"
        "function stepIt(it,nextFn){"
        "var sp=new Float64(64),i=0;"
        "for(;;){"
        "var r=apply(nextFn,it,empty);"
        "if((typeof r!=='object'||r===null)&&typeof r!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "if(r.done)return new Float64(f64Buf(sp),0,i);"
        "var x=r.value,d;"
        "try{d=typeof x==='number'?x:+x;}catch(e){closeIt(it);throw e;}"
        "sp=writeTo(sp,i,d);if(sp===null){closeIt(it);return null;}i++;}}"
        "return function(v){"
        "if((typeof v!=='object'||v===null)&&typeof v!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "if(!busy&&isArray(v)){"
        "var m=v[symIter];"
        "if(m===arrayIter){"
        "var cn=iterProto.next;"
        "if(cn===iterNext){"
        "var cap=buf.length;busy=true;"
        "try{var i=0,sp=null;"
        "for(;;i++){"
        "var len=v.length;"
        "if(typeof len!=='number')len=+len;"
        "if(len!==(len|0))len=len>0?(len>=9007199254740991?9007199254740991:len-(len%1)):0;"
        "if(!(i<len))break;"
        "var x=v[i],d=typeof x==='number'?x:+x;"
        "if(sp!==null){sp=writeTo(sp,i,d);if(sp===null)return null;}"
        "else if(i<cap){buf[i]=d;}"
        "else{sp=new Float64(cap*2);f64Set(sp,buf);sp[i]=d;}}"
        "return sp!==null?new Float64(f64Buf(sp),0,i):i;"
        "}finally{busy=false;}}"
        "if(typeof cn!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "return stepIt(apply(arrayIter,v,empty),cn);}"
        "if(typeof m!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "var it=apply(m,v,empty);"
        "if((typeof it!=='object'||it===null)&&typeof it!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "var nf=it.next;"
        "if(typeof nf!=='function')throw new TypeErr('The provided value cannot be converted to a sequence.');"
        "return stepIt(it,nf);}"
        "if(busy){"
        "var sp2=new Float64(64),i2=0;"
        "for(var x2 of v){var d2=typeof x2==='number'?x2:+x2;sp2=writeTo(sp2,i2,d2);if(sp2===null)return null;i2++;}"
        "return new Float64(f64Buf(sp2),0,i2);}"
        "busy=true;"
        "try{var cap3=buf.length,sp3=null,i3=0;"
        "for(var x3 of v){"
        "var d3=typeof x3==='number'?x3:+x3;"
        "if(sp3!==null){sp3=writeTo(sp3,i3,d3);if(sp3===null)return null;}"
        "else if(i3<cap3){buf[i3]=d3;}"
        "else{sp3=new Float64(cap3*2);f64Set(sp3,buf);sp3[i3]=d3;}"
        "i3++;}"
        "return sp3!==null?new Float64(f64Buf(sp3),0,i3):i3;"
        "}finally{busy=false;}};})";
    static const char *kFbTrackHelper =
        "(function(){'use strict';"
        "var Mp=Map,WM=WeakMap,K=[null,new Mp(),new Mp(),new Mp(),new Mp(),new Mp(),new Mp(),new Mp(),null,new Mp(),new Mp(),new Mp()];"
        "var R=new Set(),AS=new WM(),FA=new WM(),VB=new WM(),DV=new Mp(),SU=new Mp(),AQ=new Mp(),UB=new Mp(),TFB=new WM(),DTFB=new Mp(),UL=new WM(),BF=new WM(),WR=WeakRef,call=Function.prototype.call,bind=Function.prototype.bind;"
        "var oCreate=Object.create,TE=TypeError,RE=RangeError;"
        "var mGet=bind.call(call,Mp.prototype.get),mSet=bind.call(call,Mp.prototype.set);"
        "var mDel=bind.call(call,Mp.prototype.delete),mClr=bind.call(call,Mp.prototype.clear),mForEach=bind.call(call,Mp.prototype.forEach);"
        "var mSize=bind.call(call,Object.getOwnPropertyDescriptor(Mp.prototype,'size').get);"
        "var wmGet=bind.call(call,WM.prototype.get),wmSet=bind.call(call,WM.prototype.set),wmDel=bind.call(call,WM.prototype.delete);"
        "var wDeref=bind.call(call,WeakRef.prototype.deref);"
        "var sAdd=bind.call(call,Set.prototype.add),sClr=bind.call(call,Set.prototype.clear);"
        "var dN=0,dO=null,rN=0,rO=null,abN=0,abO=null,tfbN=0,tfbO=null,vaN=0,vaO=null,tfN=0,tfO=null;"
        "function deref(k,n){"
        "if(!n)return null;"
        "if(k===5){if(n===dN&&dO)return dO;if(n===rN&&rO)return rO;}"
        "else if(k===3){if(n===abN&&abO)return abO;if(n===tfbN&&tfbO)return tfbO;}"
        "else if(k===7){if(n===vaN&&vaO)return vaO;}"
        "else if(k===11){if(n===tfN&&tfO)return tfO;}"
        "var m=K[k];if(!m)return null;var w=mGet(m,n);return w?(wDeref(w)||null):null;}"
        "function vaoMap(a,create){if(a===0)return DV;var v=deref(7,a);if(!v)return null;var m=wmGet(VB,v);if(!m&&create){m=new Mp();wmSet(VB,v,m);}return m;}"
        "function tfMap(a,create){if(a===0)return DTFB;var t=deref(11,a);if(!t)return null;var m=wmGet(TFB,t);if(!m&&create){m=new Mp();wmSet(TFB,t,m);}return m;}"
        "return function(op,a,b,c,d){"
        "if(op===0){var m=K[a];if(!m)return null;if(mSize(m)>128)mForEach(m,function(w,k){if(!wDeref(w))mDel(m,k);});if(b&&c){mSet(m,b,new WR(c));if(a===3&&d)wmSet(BF,c,d);}return null;}"
        "if(op===1)return deref(a,b);"
        "if(op===2){var f=deref(5,a);if(b&1){dN=a;dO=f;}if(b&2){rN=a;rO=f;}return null;}"
        "if(op===3){var o3=deref(a,b);var m3=K[a];if(m3)mDel(m3,b);"
        "if(a===5){if(dN===b){dN=0;dO=null;}if(rN===b){rN=0;rO=null;}if(o3)wmDel(FA,o3);}"
        "else if(a===3){var b3=c||o3;if(abN===b){abN=0;abO=null;}if(tfbN===b){tfbN=0;tfbO=null;}if(b3){wmDel(BF,b3);mForEach(UB,function(v,u){if(v===b3)mDel(UB,u);});var mt3=tfMap(tfN,false);if(mt3)mForEach(mt3,function(v,u){if(v===b3)mDel(mt3,u);});}}"
        "else if(a===2){if(o3)wmDel(AS,o3);}"
        "else if(a===7){if(vaN===b){vaN=0;vaO=null;}if(o3)wmDel(VB,o3);}"
        "else if(a===9){var target3=c||o3;if(target3)mForEach(SU,function(v,u){if(v===target3)mDel(SU,u);});}"
        "else if(a===10){var q3=c||o3;if(q3)mForEach(AQ,function(v,t){if(v===q3)mDel(AQ,t);});}"
        "else if(a===11){if(tfN===b){tfN=0;tfO=null;}if(o3)wmDel(TFB,o3);}"
        "return null;}"
        "if(op===4){sClr(R);return null;}"
        "if(op===5){return function(x){if(x)sAdd(R,x);};}"
        "if(op===6){for(var i=1;i<K.length;i++)if(K[i])mClr(K[i]);sClr(R);mClr(DV);mClr(SU);mClr(AQ);mClr(UB);mClr(DTFB);AS=new WM();FA=new WM();VB=new WM();TFB=new WM();UL=new WM();BF=new WM();dN=0;dO=null;rN=0;rO=null;abN=0;abO=null;tfbN=0;tfbO=null;vaN=0;vaO=null;tfN=0;tfO=null;return null;}"
        "if(op===7){var o7=deref(3,a);abN=a;abO=o7;return null;}"
        "if(op===8){var p8=deref(2,a);if(!p8||!b||!c)return null;var ms=wmGet(AS,p8);if(!ms){ms=new Mp();wmSet(AS,p8,ms);}mSet(ms,b,c);return null;}"
        "if(op===9){var p9=deref(2,a);if(!p9)return null;var ms9=wmGet(AS,p9);if(ms9){mDel(ms9,b);if(mSize(ms9)===0)wmDel(AS,p9);}return null;}"
        "if(op===10){var p10=deref(2,a);var ms10=p10?wmGet(AS,p10):null;return (ms10&&mGet(ms10,b))||deref(1,b);}"
        "if(op===11){var f11=deref(5,a);if(!f11)return null;var mf=wmGet(FA,f11);if(c){if(!mf){mf=new Mp();wmSet(FA,f11,mf);}mSet(mf,b,c);}else if(mf){mDel(mf,b);if(mSize(mf)===0)wmDel(FA,f11);}return null;}"
        "if(op===12){var f12=deref(5,c);var mf12=f12?wmGet(FA,f12):null;var att12=mf12?(mGet(mf12,d)||(d===0x821A?mGet(mf12,0x8D00):null)):null;return att12||deref(a,b);}"
        "if(op===13){var mv=vaoMap(a,!!d);if(!mv)return null;if(d){var ob=deref(3,d);if(ob)mSet(mv,b,ob);}else{mDel(mv,b);}return null;}"
        "if(op===14){var mv14=vaoMap(a,false);var vb14=mv14?mGet(mv14,b):null;return vb14||deref(3,d);}"
        "if(op===15){var mv15=vaoMap(a,false);if(!mv15)return true;var cur15=mGet(mv15,b);if(!cur15||!c||cur15===c){mDel(mv15,b);return true;}return false;}"
        "if(op===16){var o16=deref(7,a);vaN=a;vaO=o16;return null;}"
        "if(op===17){var p17=deref(2,a);var ms17=p17?wmGet(AS,p17):null;return !!(ms17&&mGet(ms17,b)===c);}"
        "if(op===18){if(b&&c)mSet(SU,a,c);else mDel(SU,a);return null;}"
        "if(op===19){var su19=mGet(SU,a);return su19||deref(9,b);}"
        "if(op===20){if(b&&c)mSet(AQ,a,c);else mDel(AQ,a);return null;}"
        "if(op===21){var aq21=mGet(AQ,a);return aq21||deref(10,b);}"
        "if(op===22){var o22=c||deref(11,a);tfN=a;tfO=a?o22:null;return null;}"
        "if(op===23){if(c===null||(typeof c!=='object'&&typeof c!=='function'))throw new TE('parameter is not a sequence');var out=oCreate(null),i23=0;for(var x23 of c){if(i23>=16777216)throw new RE('sequence is too long');out[i23++]=`${x23}`;}out.length=i23;return out;}"
        "if(op===24){var o24=c||deref(3,a);tfbN=a;tfbO=a?o24:null;return null;}"
        "if(op===25){var o25=c||(d?deref(3,d):null);var m25=a?tfMap(tfN,!!o25):UB;if(m25){if(o25)mSet(m25,b,o25);else mDel(m25,b);}return null;}"
        "if(op===26){var m26=a?tfMap(tfN,false):UB;var o26=m26?mGet(m26,b):null;return o26||deref(3,d);}"
        "if(op===27){if(c&&d)wmSet(UL,c,d);return null;}"
        "if(op===28){return function(o){return wmGet(UL,o)||0;};}"
        "if(op===29){return function(o){return wmGet(BF,o)||0;};}"
        "return null;};})()";
    c->seqCtx = ctx;
    JSValueRef exc = NULL;
    JSStringRef fbSrc = JSStringCreateWithUTF8CString(kFbTrackHelper);
    JSValueRef fbFn = JSEvaluateScript(ctx, fbSrc, NULL, NULL, 1, &exc);
    JSStringRelease(fbSrc);
    if (fbFn && !exc && JSValueIsObject(ctx, fbFn) && JSObjectIsFunction(ctx, (JSObjectRef)fbFn)) {
        JSValueProtect(ctx, fbFn);
        c->fbTrackFn = (JSObjectRef)fbFn;
    }
    exc = NULL;
    SeqStorage *st = calloc(1, sizeof(SeqStorage));
    if (!st) return;
    atomic_init(&st->refs, 2);
    JSObjectRef view = JSObjectMakeTypedArrayWithBytesNoCopy(
        ctx, kJSTypedArrayTypeFloat64Array, st->buf, sizeof(st->buf),
        seq_storage_deallocate, st, &exc);
    if (!view || exc) {
        seq_storage_release(st);
        return;
    }
    JSStringRef src = JSStringCreateWithUTF8CString(kSeqHelper);
    JSValueRef factory = JSEvaluateScript(ctx, src, NULL, NULL, 1, &exc);
    JSStringRelease(src);
    if (!factory || exc || !JSValueIsObject(ctx, factory) || !JSObjectIsFunction(ctx, (JSObjectRef)factory)) {
        seq_storage_release(st);
        return;
    }
    JSValueRef arg = view;
    JSValueRef fn = JSObjectCallAsFunction(ctx, (JSObjectRef)factory, NULL, 1, &arg, &exc);
    if (!fn || exc || !JSValueIsObject(ctx, fn) || !JSObjectIsFunction(ctx, (JSObjectRef)fn)) {
        seq_storage_release(st);
        return;
    }
    JSValueProtect(ctx, fn);
    c->seqStorage = st;
    c->seqFn = (JSObjectRef)fn;
}

#if COUCH_GL_HAS_GLES
// Checks whether a 1x1 texture of (internalformat, format, type) is color-renderable on the active ES3 context,
// restoring framebuffer and texture bindings and draining any probe error.
static bool gles_probe_color_renderable(GLenum internalformat, GLenum format, GLenum type) {
    while (glGetError() != GL_NO_ERROR) {}
    GLint prevDrawFb = 0, prevReadFb = 0, prevTex = 0;
    glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING, &prevDrawFb);
    glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &prevReadFb);
    glGetIntegerv(GL_TEXTURE_BINDING_2D, &prevTex);
    GLuint tex = 0, fbo = 0;
    glGenTextures(1, &tex);
    glGenFramebuffers(1, &fbo);
    bool ok = false;
    if (tex && fbo) {
        glBindTexture(GL_TEXTURE_2D, tex);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
        glTexImage2D(GL_TEXTURE_2D, 0, (GLint)internalformat, 1, 1, 0, format, type, NULL);
        if (glGetError() == GL_NO_ERROR) {
            glBindFramebuffer(GL_FRAMEBUFFER, fbo);
            glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
            ok = (glGetError() == GL_NO_ERROR && glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
        }
    }
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, (GLuint)prevDrawFb);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, (GLuint)prevReadFb);
    glBindTexture(GL_TEXTURE_2D, (GLuint)prevTex);
    if (fbo) glDeleteFramebuffers(1, &fbo);
    if (tex) glDeleteTextures(1, &tex);
    while (glGetError() != GL_NO_ERROR) {}
    return ok;
}
#endif

static bool gles_has_extension(int version, const char *name) {
#if COUCH_GL_HAS_GLES
    if (version >= 2) {
        GLint n = 0;
        glGetIntegerv(GL_NUM_EXTENSIONS, &n);
        for (GLint i = 0; i < n; i++) {
            const char *ext = (const char *)glGetStringi(GL_EXTENSIONS, (GLuint)i);
            if (ext && strcmp(ext, name) == 0) return true;
        }
        return false;
    } else {
        const char *exts = (const char *)glGetString(GL_EXTENSIONS);
        if (!exts) return false;
        size_t len = strlen(name);
        const char *p = exts;
        while ((p = strstr(p, name)) != NULL) {
            if ((p == exts || p[-1] == ' ') && (p[len] == '\0' || p[len] == ' ')) return true;
            p += len;
        }
        return false;
    }
#else
    (void)version; (void)name;
    return false;
#endif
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
    atomic_init(&c->queryTaskEpoch, 1);
    atomic_init(&c->queryEpochScheduled, false);
    c->vertexStates = calloc(16, sizeof(CouchGLVertexState));
    c->vertexStateCount = c->vertexStates ? 16 : 0;
    if (c->vertexStates) c->vertexStates[0].tracked = true;
    c->attribLimit = v >= 2 ? 16 : 8;  // the ES 3.0 / 2.0 minimum, if GL cannot say
    if (v >= 2) {
        c->maxUniformBufferBindings = (uint32_t)int_parameter(c, COUCH_GL_MAX_UNIFORM_BUFFER_BINDINGS, 24);
        int32_t maxTfAttribs = int_parameter(c, 0x8C8B /* MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS */, 4);
        c->maxTransformFeedbackSeparateAttribs = maxTfAttribs > 0 ? (uint32_t)maxTfAttribs : 4;
        c->maxDrawBuffers = (uint32_t)int_parameter(c, COUCH_GL_MAX_DRAW_BUFFERS, 4);
        c->maxColorAttachments = (uint32_t)int_parameter(c, COUCH_GL_MAX_COLOR_ATTACHMENTS, 4);
        int32_t maxUnits = int_parameter(c, 0x8B4D /* MAX_COMBINED_TEXTURE_IMAGE_UNITS */, 32);
        c->maxCombinedTextureUnits = maxUnits > 0 ? (uint32_t)maxUnits : 32;
    }
#if COUCH_GL_HAS_GLES
    // Restore CanvasNative's default framebuffer first so reinstalling into an existing surface cannot
    // capture a previously bound user FBO as `defaultFramebuffer`.
    canvas_native_webgl_bind_frame_buffer(COUCH_GL_FRAMEBUFFER, 0, c->state);
    if (canvas_native_webgl_make_current(c->state)) {
        GLint defFb = 0;
        glGetIntegerv(v >= 2 ? GL_DRAW_FRAMEBUFFER_BINDING : GL_FRAMEBUFFER_BINDING, &defFb);
        c->defaultFramebuffer = defFb;
        if (v >= 2) {
            end_active_native_queries(c);
            end_active_native_transform_feedbacks(c);
            glDisable(GL_RASTERIZER_DISCARD);
            glBindBuffer(GL_TRANSFORM_FEEDBACK_BUFFER, 0);
            GLint maxTf = 0;
            glGetIntegerv(GL_MAX_TRANSFORM_FEEDBACK_SEPARATE_ATTRIBS, &maxTf);
            if (maxTf > 64) maxTf = 64;
            for (GLint i = 0; i < maxTf; i++) glBindBufferBase(GL_TRANSFORM_FEEDBACK_BUFFER, (GLuint)i, 0);
        }
    }
#endif
    struct WebGLResult *maxAttribs = canvas_native_webgl_get_parameter(COUCH_GL_MAX_VERTEX_ATTRIBS, c->state);
    if (maxAttribs) {
        if (canvas_native_webgl_result_get_type(maxAttribs) == WebGLResultTypeI32) {
            int32_t m = canvas_native_webgl_result_get_i32(maxAttribs);
            if (m > 0) c->attribLimit = m < COUCH_GL_MAX_ATTRIBS ? (uint32_t)m : COUCH_GL_MAX_ATTRIBS;
        }
        canvas_native_webgl_WebGLResult_destroy(maxAttribs);
    }
    c->unpack.alignment = 4;
    c->unpackColorspace = COUCH_GL_BROWSER_DEFAULT_WEBGL;
    install_seq_helper(ctx, c);
#if COUCH_GL_HAS_GLES
    if (canvas_native_webgl_make_current(c->state)) {
        static const char *const kEtc2WebGL1Exts[] = {
            "GL_OES_compressed_ETC2_RGB8_texture",
            "GL_OES_compressed_ETC2_sRGB8_texture",
            "GL_OES_compressed_ETC2_punchthroughA_RGBA8_texture",
            "GL_OES_compressed_ETC2_punchthroughA_sRGB8_alpha_texture",
            "GL_OES_compressed_ETC2_RGBA8_texture",
            "GL_OES_compressed_ETC2_sRGB8_alpha8_texture",
            "GL_OES_compressed_EAC_R11_unsigned_texture",
            "GL_OES_compressed_EAC_R11_signed_texture",
            "GL_OES_compressed_EAC_RG11_unsigned_texture",
            "GL_OES_compressed_EAC_RG11_signed_texture",
        };
        bool hasAllEtc2 = v >= 2;
        if (!hasAllEtc2) {
            hasAllEtc2 = true;
            for (size_t i = 0; i < COUNT_OF(kEtc2WebGL1Exts); i++) {
                if (!gles_has_extension(v, kEtc2WebGL1Exts[i])) { hasAllEtc2 = false; break; }
            }
        }
        if (hasAllEtc2)
            c->supportedExtensions |= COUCH_GL_EXT_ETC;
        if (gles_has_extension(v, "GL_OES_compressed_ETC1_RGB8_texture"))
            c->supportedExtensions |= COUCH_GL_EXT_ETC1;
        if (gles_has_extension(v, "GL_KHR_texture_compression_astc_ldr")) {
            c->supportedExtensions |= COUCH_GL_EXT_ASTC;
            if (gles_has_extension(v, "GL_KHR_texture_compression_astc_hdr"))
                c->astcHdr = true;
        }
        if (gles_has_extension(v, "GL_IMG_texture_compression_pvrtc"))
            c->supportedExtensions |= COUCH_GL_EXT_PVRTC;

        // Float / half-float color buffers, float filtering, float blend, and anisotropy.
        bool hasColorBufFloat = false;
        if (v >= 2) {
            hasColorBufFloat = gles_has_extension(v, "GL_EXT_color_buffer_float");
            if (!hasColorBufFloat) {
                // Some Apple GLES 3 drivers support all EXT_color_buffer_float targets without advertising the token.
                static const struct { GLenum internalFmt, fmt, type; } kFloatColorFormats[] = {
                    { GL_R16F,           GL_RED,  GL_HALF_FLOAT },
                    { GL_RG16F,          GL_RG,   GL_HALF_FLOAT },
                    { GL_RGBA16F,        GL_RGBA, GL_HALF_FLOAT },
                    { GL_R32F,           GL_RED,  GL_FLOAT },
                    { GL_RG32F,          GL_RG,   GL_FLOAT },
                    { GL_RGBA32F,        GL_RGBA, GL_FLOAT },
                    { GL_R11F_G11F_B10F, GL_RGB,  GL_UNSIGNED_INT_10F_11F_11F_REV },
                };
                hasColorBufFloat = true;
                for (size_t i = 0; i < COUNT_OF(kFloatColorFormats); i++) {
                    if (!gles_probe_color_renderable(kFloatColorFormats[i].internalFmt,
                                                     kFloatColorFormats[i].fmt, kFloatColorFormats[i].type)) {
                        hasColorBufFloat = false;
                        break;
                    }
                }
            }
            if (hasColorBufFloat)
                c->supportedExtensions |= COUCH_GL_EXT_COLOR_BUFFER_FLOAT;
            // EXT_color_buffer_half_float on WebGL 1 requires OES_texture_half_float (not exposed on WebGL 1).
            // On WebGL 2, verify all three required half-float formats (R16F, RG16F, RGBA16F) if not listed by string.
            bool hasColorBufHalfFloat = gles_has_extension(v, "GL_EXT_color_buffer_half_float") || hasColorBufFloat;
            if (!hasColorBufHalfFloat) {
                hasColorBufHalfFloat =
                    gles_probe_color_renderable(GL_R16F,    GL_RED,  GL_HALF_FLOAT) &&
                    gles_probe_color_renderable(GL_RG16F,   GL_RG,   GL_HALF_FLOAT) &&
                    gles_probe_color_renderable(GL_RGBA16F, GL_RGBA, GL_HALF_FLOAT);
            }
            if (hasColorBufHalfFloat)
                c->supportedExtensions |= COUCH_GL_EXT_COLOR_BUFFER_HALF_FLOAT;
        }
        if (gles_has_extension(v, "GL_EXT_float_blend"))
            c->supportedExtensions |= COUCH_GL_EXT_FLOAT_BLEND;
        if (gles_has_extension(v, "GL_OES_texture_float_linear"))
            c->supportedExtensions |= COUCH_GL_EXT_TEXTURE_FLOAT_LINEAR;
        if (v == 1 && gles_has_extension(v, "GL_OES_texture_half_float_linear"))
            c->supportedExtensions |= COUCH_GL_EXT_TEXTURE_HALF_FLOAT_LINEAR;
        if (gles_has_extension(v, "GL_EXT_texture_filter_anisotropic"))
            c->supportedExtensions |= COUCH_GL_EXT_ANISOTROPIC;
    }
#endif
    c->supportedExtensions |= COUCH_GL_EXT_LOSE_CONTEXT | COUCH_GL_EXT_DEBUG_RENDERER_INFO;

    JSObjectRef gl = JSObjectMake(ctx, v == 2 ? gGL2Class : gGL1Class, c);
    set_constants(ctx, gl, v);
    // Null-prototype per-context extension cache attached directly to `gl` (no C-side JSValueProtect cycle).
    {
        JSObjectRef extCache = JSObjectMake(ctx, NULL, NULL);
        JSObjectSetPrototype(ctx, extCache, JSValueMakeNull(ctx));
        JSStringRef key = JSStringCreateWithUTF8CString(EXT_CACHE_KEY);
        JSObjectSetProperty(ctx, gl, key, extCache,
                            kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
        JSStringRelease(key);
    }
    // The canvas engine's pixel reader, as installed before the game runs: image-source uploads call it.
    JSValueRef reader = get_prop(ctx, JSContextGetGlobalObject(ctx), "__CK_C_GET_IMG", NULL);
    if (reader && JSValueIsObject(ctx, reader) && JSObjectIsFunction(ctx, (JSObjectRef)reader)) {
        JSStringRef key = JSStringCreateWithUTF8CString(CANVAS_READER_KEY);
        JSObjectSetProperty(ctx, gl, key, reader,
                            kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
        JSStringRelease(key);
    }
    // Capture Symbol.iterator before game scripts can shadow global Symbol.
    JSValueRef symCtor = get_prop(ctx, JSContextGetGlobalObject(ctx), "Symbol", NULL);
    if (symCtor && JSValueIsObject(ctx, symCtor)) {
        JSValueRef iterSym = get_prop(ctx, (JSObjectRef)symCtor, "iterator", NULL);
        if (iterSym && !JSValueIsUndefined(ctx, iterSym)) {
            JSStringRef key = JSStringCreateWithUTF8CString(SYMBOL_ITERATOR_KEY);
            JSObjectSetProperty(ctx, gl, key, iterSym,
                                kJSPropertyAttributeReadOnly | kJSPropertyAttributeDontEnum | kJSPropertyAttributeDontDelete, NULL);
            JSStringRelease(key);
        }
    }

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
    publish_constructor(ctx, "WebGLSampler", gSamplerClass, 0);
    publish_constructor(ctx, "WebGLQuery", gQueryClass, 0);
    publish_constructor(ctx, "WebGLTransformFeedback", gTransformFeedbackClass, 0);
    publish_constructor(ctx, "WebGLActiveInfo", gActiveInfoClass, 0);
    publish_constructor(ctx, "WebGLShaderPrecisionFormat", gPrecisionFormatClass, 0);
    publish_constructor(ctx, "WebGLSync", gSyncClass, 0);

    if (globalName && globalName[0]) {
        JSStringRef g = JSStringCreateWithUTF8CString(globalName);
        JSObjectSetProperty(ctx, JSContextGetGlobalObject(ctx), g, gl, kJSPropertyAttributeNone, NULL);
        JSStringRelease(g);
    }
    return gl;
}

#else

static bool gles_has_extension(int version, const char *name) {
#if COUCH_GL_HAS_GLES
    if (version >= 2) {
        GLint n = 0;
        glGetIntegerv(GL_NUM_EXTENSIONS, &n);
        for (GLint i = 0; i < n; i++) {
            const char *ext = (const char *)glGetStringi(GL_EXTENSIONS, (GLuint)i);
            if (ext && strcmp(ext, name) == 0) return true;
        }
        return false;
    } else {
        const char *exts = (const char *)glGetString(GL_EXTENSIONS);
        if (!exts) return false;
        size_t len = strlen(name);
        const char *p = exts;
        while ((p = strstr(p, name)) != NULL) {
            if ((p == exts || p[-1] == ' ') && (p[len] == '\0' || p[len] == ' ')) return true;
            p += len;
        }
        return false;
    }
#else
    (void)version; (void)name;
    return false;
#endif
}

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
