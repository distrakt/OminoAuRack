#import "AudioLevelMeter.h"
#include <atomic>
#include <cmath>
#include <time.h>

// If no tap buffer has arrived within this window (e.g. engine stopped or
// reconfiguring), treat the signal as silence so meters decay cleanly.
static const uint64_t kStaleTimeoutNanos = 250ULL * 1000ULL * 1000ULL;

// Sub-window length for RMS calculation so brief percussive synth transients
// inside a ~100 ms AVAudioEngine tap buffer still register crisply.
static const AVAudioFrameCount kRMSSubWindowFrames = 512;

static inline void computeChannelLevels(const float *samples,
                                        AVAudioFrameCount count,
                                        float *outRMS,
                                        float *outPeak) {
    if (!samples || count == 0) {
        *outRMS = 0.0f;
        *outPeak = 0.0f;
        return;
    }

    float maxPeak = 0.0f;
    float maxWindowRMS = 0.0f;

    AVAudioFrameCount idx = 0;
    while (idx < count) {
        AVAudioFrameCount chunk = count - idx;
        if (chunk > kRMSSubWindowFrames) {
            chunk = kRMSSubWindowFrames;
        }

        double sumSq = 0.0;
        for (AVAudioFrameCount i = 0; i < chunk; ++i) {
            float s = samples[idx + i];
            float a = std::fabs(s);
            if (a > maxPeak) {
                maxPeak = a;
            }
            sumSq += static_cast<double>(s) * static_cast<double>(s);
        }

        float rms = static_cast<float>(std::sqrt(sumSq / static_cast<double>(chunk)));
        if (rms > maxWindowRMS) {
            maxWindowRMS = rms;
        }
        idx += chunk;
    }

    *outRMS = maxWindowRMS;
    *outPeak = maxPeak;
}

@implementation AudioLevelMeter {
    std::atomic<float> _rmsL;
    std::atomic<float> _rmsR;
    std::atomic<float> _peakL;
    std::atomic<float> _peakR;
    std::atomic<uint64_t> _lastUpdateNanos;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _rmsL.store(0.0f, std::memory_order_relaxed);
        _rmsR.store(0.0f, std::memory_order_relaxed);
        _peakL.store(0.0f, std::memory_order_relaxed);
        _peakR.store(0.0f, std::memory_order_relaxed);
        _lastUpdateNanos.store(0, std::memory_order_relaxed);
    }
    return self;
}

- (void)recordBuffer:(AVAudioPCMBuffer *)buffer {
    if (!buffer) {
        return;
    }
    AVAudioFrameCount frameLength = buffer.frameLength;
    float *const *channelData = buffer.floatChannelData;
    AVAudioChannelCount channelCount = buffer.format.channelCount;
    if (!channelData || channelCount == 0 || frameLength == 0) {
        return;
    }

    float rmsL = 0.0f, peakL = 0.0f;
    float rmsR = 0.0f, peakR = 0.0f;

    computeChannelLevels(channelData[0], frameLength, &rmsL, &peakL);
    if (channelCount >= 2) {
        computeChannelLevels(channelData[1], frameLength, &rmsR, &peakR);
    } else {
        rmsR = rmsL;
        peakR = peakL;
    }

    _rmsL.store(rmsL, std::memory_order_relaxed);
    _rmsR.store(rmsR, std::memory_order_relaxed);
    _peakL.store(peakL, std::memory_order_relaxed);
    _peakR.store(peakR, std::memory_order_relaxed);
    _lastUpdateNanos.store(clock_gettime_nsec_np(CLOCK_UPTIME_RAW), std::memory_order_release);
}

- (AudioLevelSnapshot)currentSnapshot {
    uint64_t last = _lastUpdateNanos.load(std::memory_order_acquire);
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (last == 0 || (now > last && (now - last) > kStaleTimeoutNanos)) {
        return {0.0f, 0.0f, 0.0f, 0.0f};
    }
    return {
        _rmsL.load(std::memory_order_relaxed),
        _rmsR.load(std::memory_order_relaxed),
        _peakL.load(std::memory_order_relaxed),
        _peakR.load(std::memory_order_relaxed),
    };
}

- (void)reset {
    _rmsL.store(0.0f, std::memory_order_relaxed);
    _rmsR.store(0.0f, std::memory_order_relaxed);
    _peakL.store(0.0f, std::memory_order_relaxed);
    _peakR.store(0.0f, std::memory_order_relaxed);
    _lastUpdateNanos.store(0, std::memory_order_release);
}

@end
