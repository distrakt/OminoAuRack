#import <XCTest/XCTest.h>
#import <AVFoundation/AVFoundation.h>
#import "AudioLevelMeter.h"
#include <cmath>

static AVAudioPCMBuffer *makeFloatBuffer(AVAudioChannelCount channels, AVAudioFrameCount frames) {
    AVAudioFormat *format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000.0
                                                                           channels:channels];
    AVAudioPCMBuffer *buffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:frames];
    buffer.frameLength = frames;
    for (AVAudioChannelCount c = 0; c < channels; ++c) {
        memset(buffer.floatChannelData[c], 0, frames * sizeof(float));
    }
    return buffer;
}

@interface AudioLevelMeterTests : XCTestCase
@end

@implementation AudioLevelMeterTests

- (void)testInitialStateIsSilent {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    AudioLevelSnapshot snap = [meter currentSnapshot];
    XCTAssertEqual(snap.leftRMS, 0.0f);
    XCTAssertEqual(snap.rightRMS, 0.0f);
    XCTAssertEqual(snap.leftPeak, 0.0f);
    XCTAssertEqual(snap.rightPeak, 0.0f);
}

- (void)testStereoConstantAndSineLevels {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    const AVAudioFrameCount frames = 1024;
    AVAudioPCMBuffer *buf = makeFloatBuffer(2, frames);

    float *left = buf.floatChannelData[0];
    float *right = buf.floatChannelData[1];
    const float sineAmp = 0.8f;
    for (AVAudioFrameCount i = 0; i < frames; ++i) {
        left[i] = -0.5f; // Negative constant -> |peak| = 0.5, RMS = 0.5
        double phase = (2.0 * M_PI * static_cast<double>(i)) / 128.0; // Exact 8 cycles
        right[i] = sineAmp * static_cast<float>(std::sin(phase));
    }

    [meter recordBuffer:buf];
    AudioLevelSnapshot snap = [meter currentSnapshot];

    XCTAssertEqualWithAccuracy(snap.leftPeak, 0.5f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.leftRMS, 0.5f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.rightPeak, sineAmp, 0.002f);
    XCTAssertEqualWithAccuracy(snap.rightRMS, sineAmp / std::sqrt(2.0f), 0.005f);
}

- (void)testMonoBufferMirrorsLeftToRight {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    AVAudioPCMBuffer *buf = makeFloatBuffer(1, 512);
    float *mono = buf.floatChannelData[0];
    for (AVAudioFrameCount i = 0; i < 512; ++i) {
        mono[i] = 0.25f;
    }

    [meter recordBuffer:buf];
    AudioLevelSnapshot snap = [meter currentSnapshot];

    XCTAssertEqualWithAccuracy(snap.leftRMS, 0.25f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.rightRMS, 0.25f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.leftPeak, 0.25f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.rightPeak, 0.25f, 0.001f);
}

- (void)testSubWindowRMSPreservesBriefTransientInLongBuffer {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    // 4096 frames (~85 ms tap buffer) with a single 512-frame pluck in the middle.
    AVAudioPCMBuffer *buf = makeFloatBuffer(2, 4096);
    float *left = buf.floatChannelData[0];
    for (AVAudioFrameCount i = 1024; i < 1536; ++i) {
        left[i] = 0.6f;
    }

    [meter recordBuffer:buf];
    AudioLevelSnapshot snap = [meter currentSnapshot];

    XCTAssertEqualWithAccuracy(snap.leftPeak, 0.6f, 0.001f);
    XCTAssertEqualWithAccuracy(snap.leftRMS, 0.6f, 0.001f);
    XCTAssertEqual(snap.rightPeak, 0.0f);
    XCTAssertEqual(snap.rightRMS, 0.0f);
}

- (void)testResetClearsLevels {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    AVAudioPCMBuffer *buf = makeFloatBuffer(2, 256);
    for (AVAudioFrameCount i = 0; i < 256; ++i) {
        buf.floatChannelData[0][i] = 0.9f;
        buf.floatChannelData[1][i] = 0.4f;
    }

    [meter recordBuffer:buf];
    XCTAssertGreaterThan([meter currentSnapshot].leftPeak, 0.8f);

    [meter reset];
    AudioLevelSnapshot snap = [meter currentSnapshot];
    XCTAssertEqual(snap.leftRMS, 0.0f);
    XCTAssertEqual(snap.rightRMS, 0.0f);
    XCTAssertEqual(snap.leftPeak, 0.0f);
    XCTAssertEqual(snap.rightPeak, 0.0f);
}

- (void)testZeroFrameBufferIsIgnoredSafely {
    AudioLevelMeter *meter = [[AudioLevelMeter alloc] init];
    AVAudioPCMBuffer *empty = makeFloatBuffer(2, 16);
    empty.frameLength = 0;

    [meter recordBuffer:empty];
    AudioLevelSnapshot snap = [meter currentSnapshot];
    XCTAssertEqual(snap.leftRMS, 0.0f);
    XCTAssertEqual(snap.leftPeak, 0.0f);
}

@end
