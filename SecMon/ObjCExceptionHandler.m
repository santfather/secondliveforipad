#import "ObjCExceptionHandler.h"

void SecMonSafeEnqueue(AVSampleBufferDisplayLayer *layer,
                       CMSampleBufferRef sampleBuffer,
                       void (^onException)(NSString *message)) {
    @try {
        [layer enqueueSampleBuffer:sampleBuffer];
    } @catch (NSException *exception) {
        if (onException) {
            NSString *msg = [NSString stringWithFormat:@"%@: %@",
                             exception.name,
                             exception.reason ?: @"(no reason)"];
            onException(msg);
        }
    }
}
