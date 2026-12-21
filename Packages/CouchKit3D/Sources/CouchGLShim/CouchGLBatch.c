#include "CouchGLShim.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdatomic.h>
#include <os/lock.h>

static const signed char kOpArgc[COUCH_GL_OP_COUNT] = {
    [0] = -1,
    [COUCH_GL_OP_DRAW_ELEMENTS] = 4,
    [COUCH_GL_OP_DRAW_ARRAYS] = 3,
    [COUCH_GL_OP_DRAW_ELEMENTS_INSTANCED] = 5,
    [COUCH_GL_OP_DRAW_ARRAYS_INSTANCED] = 4,
    [COUCH_GL_OP_UNIFORM1F] = 2,
    [COUCH_GL_OP_UNIFORM2F] = 3,
    [COUCH_GL_OP_UNIFORM3F] = 4,
    [COUCH_GL_OP_UNIFORM4F] = 5,
    [COUCH_GL_OP_UNIFORM1I] = 2,
    [COUCH_GL_OP_UNIFORM2I] = 3,
    [COUCH_GL_OP_UNIFORM3I] = 4,
    [COUCH_GL_OP_UNIFORM4I] = 5,
    [COUCH_GL_OP_UNIFORM_FV] = 4,
    [COUCH_GL_OP_UNIFORM_MATRIX] = 5,
    [COUCH_GL_OP_USE_PROGRAM] = 1,
    [COUCH_GL_OP_BIND_VERTEX_ARRAY] = 1,
    [COUCH_GL_OP_BIND_TEXTURE] = 2,
    [COUCH_GL_OP_ACTIVE_TEXTURE] = 1,
    [COUCH_GL_OP_BIND_BUFFER] = 2,
    [COUCH_GL_OP_BIND_FRAMEBUFFER] = 2,
    [COUCH_GL_OP_ENABLE] = 1,
    [COUCH_GL_OP_DISABLE] = 1,
    [COUCH_GL_OP_BLEND_FUNC] = 2,
    [COUCH_GL_OP_BLEND_FUNC_SEPARATE] = 4,
    [COUCH_GL_OP_DEPTH_MASK] = 1,
    [COUCH_GL_OP_DEPTH_FUNC] = 1,
    [COUCH_GL_OP_CULL_FACE] = 1,
    [COUCH_GL_OP_FRONT_FACE] = 1,
    [COUCH_GL_OP_VIEWPORT] = 4,
    [COUCH_GL_OP_SCISSOR] = 4,
    [COUCH_GL_OP_CLEAR] = 1,
    [COUCH_GL_OP_CLEAR_COLOR] = 4,
    [COUCH_GL_OP_POLYGON_OFFSET] = 2,
    [COUCH_GL_OP_COLOR_MASK] = 4,
    [COUCH_GL_OP_BIND_BUFFER_BASE] = 3,
    [COUCH_GL_OP_BIND_BUFFER_RANGE] = 5,
    [COUCH_GL_OP_UNIFORM_IV] = 4,
    [COUCH_GL_OP_UNIFORM_UIV] = 4,
};

int couch_gl_batch_op_argc(int op) {
    if (op <= 0 || op >= COUCH_GL_OP_COUNT) return -1;
    return kOpArgc[op] > 0 ? kOpArgc[op] : -1;
}

static int is_index(double d, size_t limit) {
    return d >= 0 && d <= (double)limit && d == floor(d);
}

size_t couch_gl_batch_decode(const double *queue, size_t count, const float *payload, size_t payloadCount,
                             CouchGLBatchSink sink, void *user) {
    if (!queue || !sink) return 0;
    size_t i = 0, delivered = 0;
    while (i < count) {
        double d = queue[i];
        if (!(d >= 1 && d < COUCH_GL_OP_COUNT) || d != floor(d)) break;
        int op = (int)d;
        int argc = couch_gl_batch_op_argc(op);
        if (argc < 0 || i + 1 + (size_t)argc > count) break;
        CouchGLBatchOp rec = { op, argc, queue + i + 1, NULL, NULL, NULL, 0 };
        if (op == COUCH_GL_OP_UNIFORM_FV || op == COUCH_GL_OP_UNIFORM_MATRIX ||
            op == COUCH_GL_OP_UNIFORM_IV || op == COUCH_GL_OP_UNIFORM_UIV) {
            size_t at = op == COUCH_GL_OP_UNIFORM_MATRIX ? 3 : 2;
            double off = rec.args[at], n = rec.args[at + 1];
            if (!is_index(off, payloadCount) || !is_index(n, payloadCount) || off + n > (double)payloadCount) break;
            if (payload) {
                const void *ptr = payload + (size_t)off;
                if (op == COUCH_GL_OP_UNIFORM_IV) rec.intValues = (const int32_t *)ptr;
                else if (op == COUCH_GL_OP_UNIFORM_UIV) rec.uintValues = (const uint32_t *)ptr;
                else rec.values = (const float *)ptr;
                rec.valueCount = (size_t)n;
            }
        }
        sink(&rec, user);
        delivered++;
        i += 1 + (size_t)argc;
    }
    return delivered;
}

// MARK: - Handle registry

#define HANDLE_SLOT_BITS 24
#define HANDLE_SLOT_MASK ((1u << HANDLE_SLOT_BITS) - 1)
#define HANDLE_GEN_MASK 0x0FFFFFFFu

typedef struct {
    int64_t name;
    uint32_t gen;
    uint32_t owner;
    uint32_t meta0;
    uint32_t meta1;
    uint8_t kind;
    uint8_t alive;
    uint8_t used;
    uint8_t collected;
} HandleSlot;
static HandleSlot *gHandles;
static uint32_t gHandleCount, gHandleCapacity;
static uint32_t *gFreeSlots;
static uint32_t gFreeCount, gFreeCapacity;
static uint32_t *gCollected;
static uint32_t gCollectedCount, gCollectedCapacity;
// Wrapper finalizers may run on any thread, so every registry access holds this lock.
static os_unfair_lock gRegistryLock = OS_UNFAIR_LOCK_INIT;
#define LOCKED(body) do { os_unfair_lock_lock(&gRegistryLock); body; os_unfair_lock_unlock(&gRegistryLock); } while (0)

static double encode_handle(uint32_t slot) {
    return (double)(((uint64_t)gHandles[slot].gen << HANDLE_SLOT_BITS) | (uint64_t)(slot + 1));
}

static bool decode_handle(double id, uint32_t *slot) {
    if (!(id >= 1 && id < 4503599627370496.0) || id != floor(id)) return false;
    uint64_t v = (uint64_t)id;
    uint32_t s = (uint32_t)(v & HANDLE_SLOT_MASK);
    if (s == 0 || s > gHandleCount) return false;
    s -= 1;
    if (!gHandles[s].used || gHandles[s].gen != (uint32_t)(v >> HANDLE_SLOT_BITS)) return false;
    *slot = s;
    return true;
}

static bool push_slot(uint32_t **list, uint32_t *count, uint32_t *capacity, uint32_t s) {
    if (*count == *capacity) {
        uint32_t cap = *capacity ? *capacity * 2 : 256;
        uint32_t *grown = realloc(*list, (size_t)cap * sizeof(uint32_t));
        if (!grown) return false;
        *list = grown;
        *capacity = cap;
    }
    (*list)[(*count)++] = s;
    return true;
}

static void free_slot(uint32_t s) {
    gHandles[s].alive = 0;
    gHandles[s].used = 0;
    gHandles[s].collected = 0;
    gHandles[s].meta0 = 0;
    gHandles[s].meta1 = 0;
    gHandles[s].gen = (gHandles[s].gen + 1) & HANDLE_GEN_MASK;
    if (gHandles[s].gen == 0) gHandles[s].gen = 1;
    push_slot(&gFreeSlots, &gFreeCount, &gFreeCapacity, s);  // on failure the slot leaks rather than being reused
}

static double handle_new_locked(int kind, uint32_t owner, int64_t name) {
    uint32_t s;
    if (gFreeCount > 0) {
        s = gFreeSlots[--gFreeCount];
    } else {
        if (gHandleCount >= HANDLE_SLOT_MASK - 1) return 0;
        if (gHandleCount == gHandleCapacity) {
            uint32_t cap = gHandleCapacity ? gHandleCapacity * 2 : 256;
            HandleSlot *grown = realloc(gHandles, (size_t)cap * sizeof(HandleSlot));
            if (!grown) return 0;
            gHandles = grown;
            gHandleCapacity = cap;
        }
        s = gHandleCount++;
        gHandles[s].gen = 1;
    }
    gHandles[s].name = name;
    gHandles[s].owner = owner;
    gHandles[s].meta0 = 0;
    gHandles[s].meta1 = 0;
    gHandles[s].kind = (uint8_t)kind;
    gHandles[s].alive = 1;
    gHandles[s].used = 1;
    gHandles[s].collected = 0;
    return encode_handle(s);
}

static bool handle_lookup_locked(double id, int kind, uint32_t owner, int64_t *name) {
    uint32_t s;
    if (!decode_handle(id, &s)) return false;
    const HandleSlot *h = &gHandles[s];
    if (!h->alive || h->kind != kind || h->owner != owner) return false;
    *name = h->name;
    return true;
}

static void handle_release_locked(double id) {
    uint32_t s;
    if (!decode_handle(id, &s) || gHandles[s].collected) return;
    // A dead handle (deleted, or its context gone) resolves for nobody, so it is freed at once. A live one
    // may still be named by its owner's queued records and keeps resolving until that owner reaps. If the
    // list cannot grow, the slot stays live forever (leaked) rather than vanishing under a queued record.
    if (!gHandles[s].alive) free_slot(s);
    else if (push_slot(&gCollected, &gCollectedCount, &gCollectedCapacity, s)) gHandles[s].collected = 1;
}

static void handle_reap_locked(uint32_t owner) {
    uint32_t kept = 0;
    for (uint32_t k = 0; k < gCollectedCount; k++) {
        uint32_t s = gCollected[k];
        if (gHandles[s].owner == owner) free_slot(s);
        else gCollected[kept++] = s;
    }
    gCollectedCount = kept;
}

static void handle_retire_locked(uint32_t owner) {
    handle_reap_locked(owner);
    for (uint32_t s = 0; s < gHandleCount; s++) {
        if (gHandles[s].used && gHandles[s].owner == owner) gHandles[s].alive = 0;
    }
}

double couch_gl_handle_new(int kind, uint32_t owner, int64_t name) {
    double id;
    LOCKED(id = handle_new_locked(kind, owner, name));
    return id;
}
void couch_gl_handle_set_meta(double id, uint32_t meta0, uint32_t meta1) {
    LOCKED({
        uint32_t s;
        if (decode_handle(id, &s) && gHandles[s].alive) {
            gHandles[s].meta0 = meta0;
            gHandles[s].meta1 = meta1;
        }
    });
}
bool couch_gl_handle_lookup(double id, int kind, uint32_t owner, int64_t *name) {
    bool ok;
    LOCKED(ok = handle_lookup_locked(id, kind, owner, name));
    return ok;
}
bool couch_gl_handle_get_meta(double id, int kind, uint32_t owner, int64_t *name, uint32_t *meta0, uint32_t *meta1) {
    bool ok = false;
    LOCKED({
        uint32_t s;
        if (decode_handle(id, &s)) {
            const HandleSlot *h = &gHandles[s];
            if (h->alive && h->kind == kind && h->owner == owner) {
                if (name) *name = h->name;
                if (meta0) *meta0 = h->meta0;
                if (meta1) *meta1 = h->meta1;
                ok = true;
            }
        }
    });
    return ok;
}
bool couch_gl_handle_get_meta_by_name(int kind, uint32_t owner, int64_t name, uint32_t *meta0, uint32_t *meta1) {
    bool ok = false;
    LOCKED({
        for (uint32_t s = 0; s < gHandleCount; s++) {
            const HandleSlot *h = &gHandles[s];
            if (h->used && h->alive && h->kind == kind && h->owner == owner && h->name == name) {
                if (meta0) *meta0 = h->meta0;
                if (meta1) *meta1 = h->meta1;
                ok = true;
                break;
            }
        }
    });
    return ok;
}
CouchGLHandleStatus couch_gl_handle_status(double id, int kind, uint32_t owner, int64_t *name) {
    CouchGLHandleStatus status = COUCH_GL_HANDLE_INVALID;
    LOCKED({
        uint32_t s;
        if (decode_handle(id, &s) && gHandles[s].kind == kind) {
            const HandleSlot *h = &gHandles[s];
            if (h->owner != owner) status = COUCH_GL_HANDLE_FOREIGN;
            else if (!h->alive) { status = COUCH_GL_HANDLE_DELETED; *name = h->name; }
            else { status = COUCH_GL_HANDLE_LIVE; *name = h->name; }
        }
    });
    return status;
}
void couch_gl_handle_invalidate(double id) {
    LOCKED({ uint32_t s; if (decode_handle(id, &s)) gHandles[s].alive = 0; });
}
void couch_gl_handle_release(double id) { LOCKED(handle_release_locked(id)); }
void couch_gl_handle_reap(uint32_t owner) {
    os_unfair_lock_lock(&gRegistryLock);
    if (gCollectedCount) handle_reap_locked(owner);
    os_unfair_lock_unlock(&gRegistryLock);
}
void couch_gl_handle_reap_with(uint32_t owner, bool (*onLive)(int kind, int64_t name, void *user), void *user) {
    if (!onLive) { couch_gl_handle_reap(owner); return; }
    typedef struct { uint32_t slot; int kind; int64_t name; } ReapEntry;
    ReapEntry batch[64];
    for (;;) {
        size_t count = 0;
        os_unfair_lock_lock(&gRegistryLock);
        if (gCollectedCount) {
            uint32_t kept = 0;
            for (uint32_t k = 0; k < gCollectedCount; k++) {
                uint32_t s = gCollected[k];
                if (gHandles[s].owner != owner) {
                    gCollected[kept++] = s;
                } else if (!gHandles[s].alive) {
                    free_slot(s);
                } else if (count < 64) {
                    batch[count].slot = s;
                    batch[count].kind = gHandles[s].kind;
                    batch[count].name = gHandles[s].name;
                    count++;
                } else {
                    gCollected[kept++] = s;
                }
            }
            gCollectedCount = kept;
        }
        os_unfair_lock_unlock(&gRegistryLock);
        if (count == 0) break;
        bool anyRequeued = false;
        for (size_t i = 0; i < count; i++) {
            bool recorded = onLive(batch[i].kind, batch[i].name, user);
            os_unfair_lock_lock(&gRegistryLock);
            if (recorded) {
                free_slot(batch[i].slot);
            } else {
                // Keep the live slot in gCollected (or un-collected but still used/alive) so retire_with deletes it.
                if (!push_slot(&gCollected, &gCollectedCount, &gCollectedCapacity, batch[i].slot))
                    gHandles[batch[i].slot].collected = 0;
                anyRequeued = true;
            }
            os_unfair_lock_unlock(&gRegistryLock);
        }
        if (anyRequeued) break;
    }
}
void couch_gl_handle_retire(uint32_t owner) { LOCKED(handle_retire_locked(owner)); }

void couch_gl_handle_retire_with(uint32_t owner, void (*onLive)(int kind, int64_t name, void *user), void *user) {
    if (!onLive) { couch_gl_handle_retire(owner); return; }
    typedef struct { int kind; int64_t name; } RetiredEntry;
    RetiredEntry batch[64];
    for (;;) {
        size_t count = 0;
        os_unfair_lock_lock(&gRegistryLock);
        for (uint32_t s = 0; s < gHandleCount && count < 64; s++) {
            if (!gHandles[s].used || gHandles[s].owner != owner || !gHandles[s].alive) continue;
            batch[count].kind = gHandles[s].kind;
            batch[count].name = gHandles[s].name;
            gHandles[s].alive = 0;
            count++;
        }
        if (count == 0) handle_retire_locked(owner);
        os_unfair_lock_unlock(&gRegistryLock);
        if (count == 0) break;
        for (size_t i = 0; i < count; i++) onLive(batch[i].kind, batch[i].name, user);
    }
}

// MARK: - Shared queue

// One allocation shared by the owner and the three typed arrays; freed when the last of them lets go,
// so a view that outlives the GL context never points at freed memory.
typedef struct QueueStorage {
    atomic_int refs;
    double *queue;
    float *payload;
    int32_t *header;
} QueueStorage;

static void storage_release(QueueStorage *st) {
    if (!st || atomic_fetch_sub(&st->refs, 1) != 1) return;
    free(st->queue);
    free(st->payload);
    free(st->header);
    free(st);
}
static void storage_deallocate(void *bytes, void *context) { (void)bytes; storage_release(context); }

bool couch_gl_queue_create(CouchGLQueue *queue, JSContextRef ctx, size_t queueCapacity, size_t payloadCapacity,
                           JSValueRef out[3], JSValueRef *exception) {
    memset(queue, 0, sizeof(*queue));
    out[0] = out[1] = out[2] = NULL;
    if (queueCapacity == 0 || payloadCapacity == 0 || queueCapacity > (1u << 24) || payloadCapacity > (1u << 24)) return false;
    QueueStorage *st = calloc(1, sizeof(QueueStorage));
    if (!st) return false;
    st->queue = calloc(queueCapacity, sizeof(double));
    st->payload = calloc(payloadCapacity, sizeof(float));
    st->header = calloc(COUCH_GL_QUEUE_HEADER_LENGTH, sizeof(int32_t));
    atomic_init(&st->refs, 4);  // owner + three arrays
    if (!st->queue || !st->payload || !st->header) { atomic_store(&st->refs, 1); storage_release(st); return false; }
    struct { JSTypedArrayType type; void *bytes; size_t length; } views[3] = {
        { kJSTypedArrayTypeFloat64Array, st->queue, queueCapacity * sizeof(double) },
        { kJSTypedArrayTypeFloat32Array, st->payload, payloadCapacity * sizeof(float) },
        { kJSTypedArrayTypeInt32Array, st->header, COUCH_GL_QUEUE_HEADER_LENGTH * sizeof(int32_t) },
    };
    bool ok = true;
    for (int k = 0; k < 3; k++) {
        // A failed creation has already called the deallocator (dropping that view's reference); views
        // never attempted drop theirs here.
        out[k] = ok ? JSObjectMakeTypedArrayWithBytesNoCopy(ctx, views[k].type, views[k].bytes, views[k].length,
                                                           storage_deallocate, st, exception) : NULL;
        if (!out[k]) {
            if (!ok) storage_release(st);
            ok = false;
        }
    }
    if (!ok) { storage_release(st); return false; }
    queue->storage = st;
    queue->queue = st->queue;
    queue->queueCapacity = queueCapacity;
    queue->payload = st->payload;
    queue->payloadCapacity = payloadCapacity;
    queue->header = st->header;
    return true;
}

void couch_gl_queue_destroy(CouchGLQueue *queue) {
    storage_release(queue->storage);
    memset(queue, 0, sizeof(*queue));
}

size_t couch_gl_queue_drain(CouchGLQueue *queue, CouchGLBatchSink sink, void *user) {
    if (!couch_gl_queue_pending(queue)) return 0;
    int32_t n = queue->header[COUCH_GL_QUEUE_RECORDS];
    int32_t p = queue->header[COUCH_GL_QUEUE_PAYLOAD];
    size_t count = (size_t)n < queue->queueCapacity ? (size_t)n : queue->queueCapacity;
    size_t payloadCount = p <= 0 ? 0 : ((size_t)p < queue->payloadCapacity ? (size_t)p : queue->payloadCapacity);
    // Cleared first: the replay never re-enters JS, but a stale count must not survive a partial decode.
    queue->header[COUCH_GL_QUEUE_RECORDS] = 0;
    queue->header[COUCH_GL_QUEUE_PAYLOAD] = 0;
    return couch_gl_batch_decode(queue->queue, count, queue->payload, payloadCount, sink, user);
}
