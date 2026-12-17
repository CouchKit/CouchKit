#ifndef COUCH_GL_SHIM_H
#define COUCH_GL_SHIM_H

#include <JavaScriptCore/JavaScriptCore.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CouchGLStats {
    uint64_t calls;
    uint64_t drawCalls;
    uint64_t typedArrayBorrows;
    uint64_t typedArrayBytes;
} CouchGLStats;

/// A borrowed view of a JS binary value's bytes. `bytes` points at the first byte of the *view*
/// (typed-array / DataView `byteOffset` already applied) and stays valid only until JS runs again.
typedef struct CouchGLBytes {
    const void *bytes;
    size_t byteLength;
    JSTypedArrayType type;
    bool isDataView;
} CouchGLBytes;

/// Borrows the bytes behind an ArrayBuffer, any typed-array view, or a DataView without copying.
/// Returns false (and zeroes `out`) for anything else, including detached or out-of-range views.
bool couch_gl_borrow_bytes(JSContextRef ctx, JSValueRef value, CouchGLBytes *out, JSValueRef *exception);

/// True when this build links CanvasNative (tvOS / iOS / visionOS / Mac Catalyst).
bool couch_gl_is_available(void);

/// Installs a WebGL-shaped object as `globalName` on the global object and returns it (NULL when
/// CanvasNative is unavailable). `webglState` is the `WebGLState *` held by
/// `NSCCanvas.nativeContext` after `initContext("webgl" | "webgl2")`; `version` is 1 or 2.
/// The returned object is a `WebGL2RenderingContext` (or `WebGLRenderingContext`) instance;
/// wrapper classes (`WebGLBuffer`, `WebGLProgram`, ...) and the context constructors carrying all
/// numeric constants are also published as globals when not already defined.
JSObjectRef couch_gl_install(JSGlobalContextRef ctx, void *webglState, int version, const char *globalName);

/// Skeletal pose kernels, bit-identical to the equivalent JS loops (see CouchPoseKernels.c).
/// Defines `poseCompose`, `posePalette`, `poseEvalClip`, `poseBlend`, and `poseRenormRot` on `target`.
/// Float arrays may be Float32Array or Float64Array; indices are Int32Array; optional masks are Uint8Array.
void couch_pose_install(JSGlobalContextRef ctx, JSObjectRef target);

/// True for a valid `getShaderPrecisionFormat(shaderType, precisionType)` enum pair (VERTEX / FRAGMENT_SHADER
/// with LOW_FLOAT … HIGH_INT); anything else is WebGL's INVALID_ENUM.
bool couch_gl_is_valid_precision_query(uint32_t shaderType, uint32_t precisionType);

/// Bytes `glTexSubImage3D` reads from client memory for a `width × height × depth` box of `format` / `type`
/// at `alignment` (1, 2, 4, 8; anything else counts as 4): every row but the last is padded. Returns 0 and
/// sets `*out`, or the WebGL error: INVALID_ENUM for a format / type WebGL 2 does not accept with an
/// ArrayBufferView (including FLOAT_32_UNSIGNED_INT_24_8_REV), INVALID_VALUE for a negative size, and
/// INVALID_OPERATION when the size overflows.
uint32_t couch_gl_unpack_byte_length(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t depth,
                                     int32_t alignment, size_t *out);

/// Bytes `glReadPixels` writes to client memory for a `width × height` rectangle of `format` / `type` with the
/// given PACK_ALIGNMENT (1, 2, 4, 8; anything else counts as 4), PACK_ROW_LENGTH and PACK_SKIP_* (negative counts
/// as 0). Returns 0 and sets `*out`, or the WebGL error: INVALID_ENUM for a format / type readPixels cannot return,
/// INVALID_VALUE for a negative size, and INVALID_OPERATION when PACK_SKIP_PIXELS + width exceeds PACK_ROW_LENGTH
/// (width when PACK_ROW_LENGTH is 0) or the size overflows.
uint32_t couch_gl_pack_byte_length(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t alignment,
                                   int32_t rowLength, int32_t skipPixels, int32_t skipRows, size_t *out);

/// True when a typed array of `view` type may carry pixels of `type` (WebGL 2 §3.7.6 table); DataView and
/// untyped buffers never match.
bool couch_gl_view_matches_type(JSTypedArrayType view, uint32_t type);

/// Pixel-store unpack parameters the shim applies itself: CanvasNative forwards only UNPACK_ALIGNMENT to GL.
typedef struct CouchGLUnpackParams {
    int32_t alignment;    // UNPACK_ALIGNMENT: 1, 2, 4 or 8
    int32_t rowLength;    // UNPACK_ROW_LENGTH; 0 means the upload width
    int32_t imageHeight;  // UNPACK_IMAGE_HEIGHT; 0 means the upload height (3D uploads only)
    int32_t skipPixels;   // UNPACK_SKIP_PIXELS
    int32_t skipRows;     // UNPACK_SKIP_ROWS
    int32_t skipImages;   // UNPACK_SKIP_IMAGES (3D uploads only)
} CouchGLUnpackParams;

/// Where a `width × height × depth` upload sits in client memory (GL ES 3.0 §3.8.3, WebGL 2 §5.35).
typedef struct CouchGLUnpackLayout {
    size_t bytesPerPixel;
    size_t rowBytes;     // width * bytesPerPixel
    size_t rowStride;    // bytes between rows: rowLength (or width) pixels, padded to the alignment
    size_t imageStride;  // bytes between images: imageHeight (or height) rows
    size_t firstByte;    // the skipped bytes before the first texel
    size_t byteLength;   // bytes GL reads, the skipped ones included; 0 for an empty box
} CouchGLUnpackLayout;

/// Lays out a client-memory upload under `params`; `threeD` false ignores imageHeight and skipImages, as 2D uploads
/// do. False for an unknown format / type pair, a negative size or parameter, or a size that overflows.
bool couch_gl_unpack_layout(uint32_t format, uint32_t type, int32_t width, int32_t height, int32_t depth,
                            const CouchGLUnpackParams *params, bool threeD, CouchGLUnpackLayout *out);

/// Copies the box `layout` describes out of `src` into `dst` laid out with default unpack parameters at `alignment`
/// (rows padded, nothing skipped), reversing the row order when `flipY`. `dst` must hold
/// `couch_gl_unpack_byte_length(…, alignment)` bytes.
void couch_gl_unpack_repack(const uint8_t *src, const CouchGLUnpackLayout *layout, int32_t width, int32_t height,
                            int32_t depth, int32_t alignment, bool flipY, uint8_t *dst);

/// Bytes per texel when RGBA8 image pixels are converted to `format` / `type` for a TexImageSource upload, or 0
/// when the shim does not convert to that pair.
size_t couch_gl_image_texel_size(uint32_t format, uint32_t type);

/// WebGL predefined color spaces (`drawingBufferColorSpace` / `unpackColorSpace`).
typedef enum CouchGLColorSpace {
    COUCH_GL_COLORSPACE_SRGB = 0,
    COUCH_GL_COLORSPACE_DISPLAY_P3 = 1,
} CouchGLColorSpace;

/// Converts `rows` rows of `width` RGBA8 pixels (row i at `src + i * srcStride`, premultiplied when
/// `srcPremultiplied`) to `format` / `type` texels in `dst`, rows padded to `alignment`. Alpha ends up premultiplied
/// when `premultiply` and straight otherwise; `flipY` reverses the row order. False for an unsupported pair.
bool couch_gl_convert_rgba8(const uint8_t *src, size_t srcStride, int32_t width, int32_t rows, bool srcPremultiplied,
                            uint32_t format, uint32_t type, bool premultiply, bool flipY, int32_t alignment,
                            uint8_t *dst);

/// Like `couch_gl_convert_rgba8`, additionally converting straight RGB between `srcColorSpace` and `dstColorSpace`
/// in linear light (before premultiplication) when the two differ.
bool couch_gl_convert_rgba8_colorspace(const uint8_t *src, size_t srcStride, int32_t width, int32_t rows,
                                       bool srcPremultiplied, CouchGLColorSpace srcColorSpace,
                                       CouchGLColorSpace dstColorSpace, uint32_t format, uint32_t type,
                                       bool premultiply, bool flipY, int32_t alignment, uint8_t *dst);

/// Number of numeric constants installed on every context (WebGL1 + WebGL2 core).
size_t couch_gl_constant_count(void);

/// Bitmask of WebGL extensions supported / enabled on a WebGL context (bits 0..3 are compressed textures).
typedef enum CouchGLCompressedExt {
    COUCH_GL_EXT_ETC                       = 1 << 0,
    COUCH_GL_EXT_ETC1                      = 1 << 1,
    COUCH_GL_EXT_ASTC                      = 1 << 2,
    COUCH_GL_EXT_PVRTC                     = 1 << 3,
    COUCH_GL_EXT_COLOR_BUFFER_FLOAT        = 1 << 4,
    COUCH_GL_EXT_COLOR_BUFFER_HALF_FLOAT   = 1 << 5,
    COUCH_GL_EXT_FLOAT_BLEND               = 1 << 6,
    COUCH_GL_EXT_TEXTURE_FLOAT_LINEAR      = 1 << 7,
    COUCH_GL_EXT_TEXTURE_HALF_FLOAT_LINEAR = 1 << 8,
    COUCH_GL_EXT_ANISOTROPIC               = 1 << 9,
    COUCH_GL_EXT_LOSE_CONTEXT              = 1 << 10,
    COUCH_GL_EXT_DEBUG_RENDERER_INFO       = 1 << 11,
} CouchGLCompressedExt;

/// Validates a compressed texture upload and computes its expected byte length. Returns 0 and sets `*out`,
/// or a WebGL error code: INVALID_ENUM for an unknown or unenabled format, INVALID_VALUE for negative
/// dimensions, non-power-of-two PVRTC sizes or overflow, and INVALID_OPERATION for disallowed 3D/sub-image
/// usage or unaligned block offsets.
uint32_t couch_gl_compressed_byte_length(uint32_t format, uint32_t enabledExts, bool is3D, bool isSub,
                                         int32_t xoffset, int32_t yoffset, int32_t zoffset,
                                         int32_t width, int32_t height, int32_t depth,
                                         size_t *out);

/// Writes the compressed texture format enums for all extensions enabled in `enabledExts` into `out` (up to `cap`)
/// and returns the total number of formats written.
size_t couch_gl_enabled_compressed_formats(uint32_t enabledExts, uint32_t *out, size_t cap);

/// Names of every method the shim exposes for the given version, NULL-terminated.
const char *const *couch_gl_method_names(int version);

/// GL command batch. JS appends `[op, args...]` records to a Float64Array (vector payloads go to a
/// Float32Array) shared with native code, so per-argument JSC C API calls (each a full JSLock acquire
/// under `callJSCallbackFunction`) are skipped entirely for queued calls. Every native GL entry point
/// drains the queue before it runs, so ordering holds however a method is reached. Handles travel as
/// their registry id (`__id`). Op numbers are shared with `CouchGLBatch.script` in CouchKit3D.
typedef enum CouchGLBatchOpCode {
    COUCH_GL_OP_DRAW_ELEMENTS = 1,        // mode, count, type, offset
    COUCH_GL_OP_DRAW_ARRAYS,              // mode, first, count
    COUCH_GL_OP_DRAW_ELEMENTS_INSTANCED,  // mode, count, type, offset, instances
    COUCH_GL_OP_DRAW_ARRAYS_INSTANCED,    // mode, first, count, instances
    COUCH_GL_OP_UNIFORM1F,                // loc, x
    COUCH_GL_OP_UNIFORM2F,                // loc, x, y
    COUCH_GL_OP_UNIFORM3F,                // loc, x, y, z
    COUCH_GL_OP_UNIFORM4F,                // loc, x, y, z, w
    COUCH_GL_OP_UNIFORM1I,
    COUCH_GL_OP_UNIFORM2I,
    COUCH_GL_OP_UNIFORM3I,
    COUCH_GL_OP_UNIFORM4I,
    COUCH_GL_OP_UNIFORM_FV,               // loc, width (1-4), payloadOffset, payloadCount
    COUCH_GL_OP_UNIFORM_MATRIX,           // loc, width (4, 9, 16), transpose, payloadOffset, payloadCount
    COUCH_GL_OP_USE_PROGRAM,              // program
    COUCH_GL_OP_BIND_VERTEX_ARRAY,        // vao
    COUCH_GL_OP_BIND_TEXTURE,             // target, texture
    COUCH_GL_OP_ACTIVE_TEXTURE,           // unit
    COUCH_GL_OP_BIND_BUFFER,              // target, buffer
    COUCH_GL_OP_BIND_FRAMEBUFFER,         // target, framebuffer
    COUCH_GL_OP_ENABLE,                   // cap
    COUCH_GL_OP_DISABLE,                  // cap
    COUCH_GL_OP_BLEND_FUNC,               // src, dst
    COUCH_GL_OP_BLEND_FUNC_SEPARATE,      // srcRGB, dstRGB, srcA, dstA
    COUCH_GL_OP_DEPTH_MASK,               // flag (0 / 1)
    COUCH_GL_OP_DEPTH_FUNC,               // func
    COUCH_GL_OP_CULL_FACE,                // mode
    COUCH_GL_OP_FRONT_FACE,               // mode
    COUCH_GL_OP_VIEWPORT,                 // x, y, w, h
    COUCH_GL_OP_SCISSOR,                  // x, y, w, h
    COUCH_GL_OP_CLEAR,                    // mask
    COUCH_GL_OP_CLEAR_COLOR,              // r, g, b, a
    COUCH_GL_OP_POLYGON_OFFSET,           // factor, units
    COUCH_GL_OP_COLOR_MASK,               // r, g, b, a (0 / 1)
    COUCH_GL_OP_COUNT
} CouchGLBatchOpCode;

typedef struct CouchGLBatchOp {
    int op;
    int argc;
    const double *args;
    /// Vector payload for UNIFORM_FV / UNIFORM_MATRIX (already bounds-checked), else NULL.
    const float *values;
    size_t valueCount;
} CouchGLBatchOp;

typedef void (*CouchGLBatchSink)(const CouchGLBatchOp *op, void *user);

/// Number of argument slots following `op`, or -1 for an unknown op.
int couch_gl_batch_op_argc(int op);

/// Decodes `count` doubles of records, calling `sink` once per op in order. Stops at the first unknown
/// op, truncated record or out-of-range payload. Returns the number of ops delivered.
size_t couch_gl_batch_decode(const double *queue, size_t count, const float *payload, size_t payloadCount,
                             CouchGLBatchSink sink, void *user);

/// Handle registry. Every WebGL wrapper object (buffer, texture, uniform location, ...) owns one slot,
/// tagged with its kind and the context (`owner`, a per-context serial) that created it. Its id encodes
/// slot and generation, so a deleted or collected handle never resolves to a reused slot, and a lookup
/// resolves only for the right kind and owner (a texture passed to bindBuffer, or another context's
/// buffer, resolves to nothing).
typedef enum CouchGLHandleKind {
    COUCH_GL_HANDLE_SHADER = 1,
    COUCH_GL_HANDLE_PROGRAM,
    COUCH_GL_HANDLE_BUFFER,
    COUCH_GL_HANDLE_TEXTURE,
    COUCH_GL_HANDLE_FRAMEBUFFER,
    COUCH_GL_HANDLE_RENDERBUFFER,
    COUCH_GL_HANDLE_VERTEX_ARRAY,
    COUCH_GL_HANDLE_UNIFORM_LOCATION,
    COUCH_GL_HANDLE_SAMPLER,
    COUCH_GL_HANDLE_QUERY,
    COUCH_GL_HANDLE_TRANSFORM_FEEDBACK,
} CouchGLHandleKind;

/// Registers a live handle and returns its id (> 0, an exact integer below 2^53), or 0 when full.
double couch_gl_handle_new(int kind, uint32_t owner, int64_t name);
/// Attaches two caller-defined 32-bit metadata tags (e.g. program name + link generation for a
/// uniform location) to an existing live handle slot.
void couch_gl_handle_set_meta(double id, uint32_t meta0, uint32_t meta1);
/// True (and `*name` set) only for a live handle of `kind` created by `owner`.
bool couch_gl_handle_lookup(double id, int kind, uint32_t owner, int64_t *name);
/// Like `couch_gl_handle_lookup`, also returning the metadata tags saved via `couch_gl_handle_set_meta`.
bool couch_gl_handle_get_meta(double id, int kind, uint32_t owner, int64_t *name, uint32_t *meta0, uint32_t *meta1);
typedef enum CouchGLHandleStatus {
    COUCH_GL_HANDLE_INVALID = 0,  // not a handle of that kind (or never registered)
    COUCH_GL_HANDLE_LIVE,         // live and owned by `owner`; `*name` is set
    COUCH_GL_HANDLE_DELETED,      // owned by `owner` but deleted (WebGL: INVALID_VALUE)
    COUCH_GL_HANDLE_FOREIGN,      // created by another context (WebGL: INVALID_OPERATION)
} CouchGLHandleStatus;
/// Like `couch_gl_handle_lookup`, but says why a handle does not resolve.
CouchGLHandleStatus couch_gl_handle_status(double id, int kind, uint32_t owner, int64_t *name);
/// Marks a handle deleted (glDelete*); its id stops resolving but the slot stays owned by its wrapper.
void couch_gl_handle_invalidate(double id);
/// The wrapper was collected. A dead handle's slot is freed at once; a live one keeps resolving (its
/// owner's queued records may name it) until that owner calls `couch_gl_handle_reap`.
void couch_gl_handle_release(double id);
/// Frees `owner`'s collected slots. Call only when `owner`'s queue holds no unreplayed records.
void couch_gl_handle_reap(uint32_t owner);
/// Like `couch_gl_handle_reap`, invoking `onLive(kind, name, user)` (outside the lock) for each collected slot
/// whose handle was still live (not deleted via `gl.delete*`). If `onLive` returns false, the slot is kept so
/// `couch_gl_handle_retire_with` still finds it on context loss.
void couch_gl_handle_reap_with(uint32_t owner, bool (*onLive)(int kind, int64_t name, void *user), void *user);
/// The owning context is gone: frees its collected slots and kills its live handles (their wrappers free
/// the slots when collected).
void couch_gl_handle_retire(uint32_t owner);
/// Like `couch_gl_handle_retire`, but also invokes `onLive(kind, name, user)` (outside the registry lock) for
/// every live handle owned by `owner` so a reused GL context can delete its native GL objects on context loss.
void couch_gl_handle_retire_with(uint32_t owner, void (*onLive)(int kind, int64_t name, void *user), void *user);

/// Shared command queue. Native code owns the memory and hands JS no-copy typed arrays over it, so the
/// pointers never move and JS cannot detach them out from under the replay:
/// `records` Float64Array, `payload` Float32Array, and `header` Int32Array
/// [recordCount, payloadCount, nativeDepth]. JS appends records and keeps the counts current; native
/// entry points drain before running and bump `nativeDepth` while they run, so a hot op reached from
/// inside a native call (a `valueOf` during argument conversion) calls through instead of queueing.
enum { COUCH_GL_QUEUE_RECORDS = 0, COUCH_GL_QUEUE_PAYLOAD = 1, COUCH_GL_QUEUE_DEPTH = 2, COUCH_GL_QUEUE_HEADER_LENGTH = 4 };

typedef struct CouchGLQueue {
    void *storage;
    double *queue;
    size_t queueCapacity;
    float *payload;
    size_t payloadCapacity;
    int32_t *header;
} CouchGLQueue;

/// Allocates the queue and creates the three typed arrays over it in `out` (records, payload, header).
/// The memory is shared by the owner and the arrays and freed when the owner has called
/// `couch_gl_queue_destroy` and all three arrays have been collected.
bool couch_gl_queue_create(CouchGLQueue *queue, JSContextRef ctx, size_t queueCapacity, size_t payloadCapacity,
                           JSValueRef out[3], JSValueRef *exception);
void couch_gl_queue_destroy(CouchGLQueue *queue);
/// True when JS has queued records that have not been replayed.
static inline bool couch_gl_queue_pending(const CouchGLQueue *queue) {
    return queue && queue->header && queue->header[COUCH_GL_QUEUE_RECORDS] > 0;
}
/// Replays and clears the pending records. Returns the number of ops delivered.
size_t couch_gl_queue_drain(CouchGLQueue *queue, CouchGLBatchSink sink, void *user);

/// Replays anything `gl` (an object returned by `couch_gl_install`) has queued; the host calls this
/// before presenting the frame.
void couch_gl_flush(JSObjectRef gl);

/// 2D overlay compositing: draws a premultiplied RGBA8 canvas (top-left origin) over the WebGL default
/// framebuffer, aspect-fit, after the frame's GL commands and before present. All GL state it touches is
/// restored. WebGL2 contexts only.
typedef struct CouchGLRect { int32_t x, y, width, height; } CouchGLRect;
typedef struct CouchGLOverlay {
    const uint8_t *bytes;
    int32_t width, height;
    size_t rowBytes;
    const CouchGLRect *rects;  // regions where texture `target` differs from the canvas (ignored when reallocating)
    size_t rectCount;
    bool reallocate;           // texture `target` takes every pixel (first use, size change, reset)
    bool draw;                 // false when the canvas is fully transparent
    int32_t target;            // which of the COUCH_GL_OVERLAY_TEXTURES ring textures to update and draw
    int64_t damagePixels, damageTilePixels;  // diagnostics for COUCHKIT_HUD_GL_STATS
    const void *surface;       // IOSurfaceRef to sample in place (no upload; rects/reallocate/target ignored)
} CouchGLOverlay;
#define COUCH_GL_OVERLAY_TEXTURES 4
/// Builds the compositor's GL objects. Call once after `couch_gl_install`, before any game GL. False when
/// unsupported (WebGL1, shader failure, or no CanvasNative).
bool couch_gl_overlay_prepare(JSObjectRef gl);
/// Replays pending batched commands, uploads the changed regions and draws. False when not prepared.
bool couch_gl_overlay_composite(JSObjectRef gl, const CouchGLOverlay *overlay);
/// True while overlay frames may carry an IOSurface (EAGL texImageIOSurface works for the canvas format).
bool couch_gl_overlay_surface_usable(JSObjectRef gl);
/// Releases IOSurfaces whose GPU reads have completed. Call on frames that skip the composite.
void couch_gl_overlay_poll(JSObjectRef gl);
/// Waits for outstanding GPU reads and frees the compositor's surface textures. Call before the GL wrapper
/// is replaced or the surface goes away.
void couch_gl_overlay_shutdown(JSObjectRef gl);

/// Surface attachment configuration for the Display P3 drawing buffer FBO. Call once after `couch_gl_install`.
void couch_gl_set_surface_config(JSObjectRef gl, bool depth, bool stencil, bool preserveDrawingBuffer);

#define COUCH_GL_P3_MAX_SLOTS 3
typedef struct CouchGLP3State {
    bool active;
    int32_t width;
    int32_t height;
    int32_t slotCount;                              // 0 when IOSurface textures are unavailable (Simulator)
    const void *ioSurfaces[COUCH_GL_P3_MAX_SLOTS];  // IOSurfaceRef per slot; valid until callback with active=false
} CouchGLP3State;
typedef void (*CouchGLP3StateCallback)(void *user, const CouchGLP3State *state);

/// Registers the host callback notified when `drawingBufferColorSpace` switches between `'srgb'` and `'display-p3'`.
/// Invoked with `active = false` before any P3 IOSurface is released; cleared in `couch_gl_overlay_shutdown`.
void couch_gl_set_p3_callback(JSObjectRef gl, CouchGLP3StateCallback callback, void *user);

/// Flushes pending batched and GLES commands before presenting the Display P3 drawing buffer.
/// Returns true when Display P3 is active and sets `*outSlot` to the slot just rendered.
bool couch_gl_p3_prepare_present(JSObjectRef gl, int32_t *outSlot);

/// Reattaches the Display P3 default framebuffer to `nextSlot` and clears it for the next frame
/// (used when `preserveDrawingBuffer` is false so the GPU can read the just-presented slot without races).
bool couch_gl_p3_advance_slot(JSObjectRef gl, int32_t nextSlot);

/// Reads the Display P3 drawing buffer into `dst` as bottom-up RGBA8 (Simulator fallback when `slotCount == 0`).
bool couch_gl_p3_read_pixels(JSObjectRef gl, uint8_t *dst, size_t byteLength, int32_t *outWidth, int32_t *outHeight);

CouchGLStats couch_gl_stats(void);
void couch_gl_reset_stats(void);

/// Rewrites variable right shifts (`>>` / `>>=`) in a GLSL ES 3.00 shader to mask the shift amount
/// with `& 31` via typed `highp` helpers, working around the Apple TV HD (A8) GPU bug (#31).
/// Returns a newly `malloc`'d string (caller frees), or NULL when the source is unchanged (not
/// `#version 300 es`, no non-literal right shift, or out of memory).
char *couch_gl_rewrite_a8_shifts(const char *src);

/// Override the A8 right-shift rewrite in `shaderSource` for tests or diagnostics:
/// `-1` = auto (active on Apple TV HD / A8 GPU only, or `COUCHKIT_GL_MASK_RIGHT_SHIFT=1|0`),
/// `0` = force off, `1` = force on.
void couch_gl_set_mask_right_shift_override(int mode);

/// True when `shaderSource` currently applies `couch_gl_rewrite_a8_shifts`.
bool couch_gl_mask_right_shift_active(void);

#ifdef __cplusplus
}
#endif

#endif
