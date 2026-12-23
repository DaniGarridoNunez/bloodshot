#import "encode.h"
#import <VideoToolbox/VideoToolbox.h>

AVAssetWriterInput *picture_input(NSDictionary *settings, NSError **error) {
    @try {
        return [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    } @catch (NSException *e) {}
    NSMutableDictionary *slower = [settings mutableCopy], *how = [settings[AVVideoCompressionPropertiesKey] mutableCopy];
    [how removeObjectForKey:(id)kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality];
    slower[AVVideoCompressionPropertiesKey] = how;
    @try {
        return [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:slower];
    } @catch (NSException *e) {
        *error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorEncoderNotFound userInfo:@{
            NSLocalizedDescriptionKey: @"macOS cannot encode video right now. Try again in a moment.", NSDebugDescriptionErrorKey: e.reason ?: @"" }];
        return nil;
    }
}
