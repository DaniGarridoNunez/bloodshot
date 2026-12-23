#pragma once
#import <AVFoundation/AVFoundation.h>

// What a writer takes pictures with, or nil and why. A Mac encodes only so many videos at once in hardware, those of
// other programs too. The next one is made in software, for which AVFoundation throws on being told to hurry.
AVAssetWriterInput *picture_input(NSDictionary *settings, NSError **error);
