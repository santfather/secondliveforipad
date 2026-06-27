@import AVFoundation;
@import CoreMedia;

/// Enqueue to AVSampleBufferDisplayLayer; catches Obj-C NSException (invisible to Swift try/catch).
void SecMonSafeEnqueue(AVSampleBufferDisplayLayer *layer,
                       CMSampleBufferRef sampleBuffer,
                       void (^ _Nullable onException)(NSString *message));
