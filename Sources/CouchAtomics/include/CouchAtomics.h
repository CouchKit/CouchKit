#ifndef COUCH_ATOMICS_H
#define COUCH_ATOMICS_H

#include <stdint.h>

// Shared state between audio producers and the real-time render thread: an opaque C struct whose fields
// are real C11 `_Atomic(int64_t)`, allocated and initialized in C. All accessors are lock-free
// (ldar/stlr/ldaddal on arm64); none allocate or block.

typedef struct CouchAudioShared CouchAudioShared;

/// Number of 64-bit slots; callers index them with their own enum.
#define COUCH_AUDIO_SHARED_SLOTS 16

/// Returns a zeroed struct, or NULL if allocation fails. Call from a non-real-time thread.
CouchAudioShared *couch_audio_shared_create(void);
void couch_audio_shared_destroy(CouchAudioShared *shared);

int64_t couch_audio_shared_load(const CouchAudioShared *shared, int32_t slot);
void couch_audio_shared_store(CouchAudioShared *shared, int32_t slot, int64_t value);
/// Adds `delta` and returns the previous value. Producers only; the render thread uses plain stores.
int64_t couch_audio_shared_fetch_add(CouchAudioShared *shared, int32_t slot, int64_t delta);

/// Render entry point called from the source node's block: `context` is the mixer (borrowed for the call)
/// and `bufferList` the AudioBufferList. Must be real-time safe.
typedef int32_t (*CouchRenderFunction)(void *context, uint32_t frameCount, void *bufferList);
/// Drops the reference on `context` that `couch_make_source_node` took ownership of.
typedef void (*CouchReleaseFunction)(void *context);

#ifdef __OBJC__
@class AVAudioSourceNode;
@class AVAudioFormat;

/// Creates an AVAudioSourceNode whose render block is built here in Objective-C and forwards straight to
/// `function(context, ...)`. Swift cannot pass a block to that initializer without wrapping it in a closure
/// that retains its context on every call. The block owns `context`: the caller passes a +1 reference, and
/// `releaseContext(context)` runs once the block is disposed, so the node can outlive the caller. A render
/// call reads two raw pointers and touches no reference counts. Call from a non-real-time thread.
AVAudioSourceNode *couch_make_source_node(AVAudioFormat *format, CouchRenderFunction function, void *context,
                                          CouchReleaseFunction releaseContext)
    __attribute__((ns_returns_retained));
#endif

#endif
