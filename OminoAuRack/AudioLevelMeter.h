#pragma once

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    float leftRMS;
    float rightRMS;
    float leftPeak;
    float rightPeak;
} AudioLevelSnapshot;

/// Lock-free stereo level meter accumulator fed from AVAudioEngine tap callbacks
/// and read on the main thread by the UI timer.
@interface AudioLevelMeter : NSObject

- (void)recordBuffer:(AVAudioPCMBuffer *)buffer;
- (AudioLevelSnapshot)currentSnapshot;
- (void)reset;

@end

NS_ASSUME_NONNULL_END
