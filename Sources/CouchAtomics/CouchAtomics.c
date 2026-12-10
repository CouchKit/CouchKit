#include "CouchAtomics.h"

#include <stdatomic.h>
#include <stdlib.h>

struct CouchAudioShared {
    _Atomic(int64_t) slots[COUCH_AUDIO_SHARED_SLOTS];
};

_Static_assert(ATOMIC_LLONG_LOCK_FREE == 2, "64-bit atomics must be lock-free for the render thread");

CouchAudioShared *couch_audio_shared_create(void) {
    CouchAudioShared *shared = malloc(sizeof(CouchAudioShared));
    if (!shared) return NULL;
    for (int i = 0; i < COUCH_AUDIO_SHARED_SLOTS; i++) atomic_init(&shared->slots[i], 0);
    return shared;
}

void couch_audio_shared_destroy(CouchAudioShared *shared) { free(shared); }

static inline int32_t clamp_slot(int32_t slot) {
    return slot < 0 ? 0 : slot >= COUCH_AUDIO_SHARED_SLOTS ? COUCH_AUDIO_SHARED_SLOTS - 1 : slot;
}

int64_t couch_audio_shared_load(const CouchAudioShared *shared, int32_t slot) {
    return atomic_load_explicit((_Atomic(int64_t) *)&shared->slots[clamp_slot(slot)], memory_order_acquire);
}

void couch_audio_shared_store(CouchAudioShared *shared, int32_t slot, int64_t value) {
    atomic_store_explicit(&shared->slots[clamp_slot(slot)], value, memory_order_release);
}

int64_t couch_audio_shared_fetch_add(CouchAudioShared *shared, int32_t slot, int64_t delta) {
    return atomic_fetch_add_explicit(&shared->slots[clamp_slot(slot)], delta, memory_order_acq_rel);
}
