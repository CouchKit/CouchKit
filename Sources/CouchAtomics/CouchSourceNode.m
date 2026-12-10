#import <AVFoundation/AVFoundation.h>

#include "CouchAtomics.h"

/// Holds the caller's +1 reference on the render context and drops it when the last block copy is
/// disposed, which is after the node (and so any render call) is gone.
@interface CouchRenderContextOwner : NSObject {
@public
    void *_context;
    CouchReleaseFunction _release;
}
@end

@implementation CouchRenderContextOwner
- (void)dealloc {
    if (_release) _release(_context);
#if !__has_feature(objc_arc)
    [super dealloc];
#endif
}
@end

AVAudioSourceNode *couch_make_source_node(AVAudioFormat *format, CouchRenderFunction function, void *context,
                                          CouchReleaseFunction releaseContext) {
    CouchRenderContextOwner *owner = [[CouchRenderContextOwner alloc] init];
    owner->_context = context;
    owner->_release = releaseContext;
    // The block captures `owner` (retained by the block copy, released on disposal) only to own the context;
    // the invoke path reads the raw `function` and `context` copies and never touches the owner.
    AVAudioSourceNodeRenderBlock block = ^OSStatus(BOOL *isSilence, const AudioTimeStamp *timestamp,
                                                   AVAudioFrameCount frameCount, AudioBufferList *bufferList) {
        (void)isSilence;
        (void)timestamp;
        (void)owner;
        return function(context, frameCount, bufferList);
    };
#if __has_feature(objc_arc)
    return [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:block];
#else
    AVAudioSourceNodeRenderBlock heapBlock = [block copy];
    [owner release];
    AVAudioSourceNode *node = [[AVAudioSourceNode alloc] initWithFormat:format renderBlock:heapBlock];
    [heapBlock release];
    return node;
#endif
}
