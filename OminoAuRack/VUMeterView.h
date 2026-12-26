#pragma once

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VUMeterMode) {
    /// Single stereo level (e.g. per-slot post-fader level).
    VUMeterModeSingle = 0,
    /// Dual-stage stereo levels (e.g. master pre-limiter and post-limiter).
    VUMeterModePrePost,
};

/// Horizontal stereo (L/R) segmented VU meter view.
/// All visual styling and drawing lives in VUMeterView.mm for easy customization.
@interface VUMeterView : NSView

@property (nonatomic, readonly) VUMeterMode mode;

- (instancetype)initWithMode:(VUMeterMode)mode;

/// Update for VUMeterModeSingle with linear amplitudes (0.0 .. 1.0+, where 1.0 = 0 dBFS).
- (void)updateWithLeftLevel:(float)leftLinear
                 rightLevel:(float)rightLinear
                   leftPeak:(float)leftPeakLinear
                  rightPeak:(float)rightPeakLinear;

/// Update for VUMeterModePrePost with both pre-stage and post-stage linear amplitudes.
- (void)updateWithPreLeft:(float)preLeftLinear
                 preRight:(float)preRightLinear
              preLeftPeak:(float)preLeftPeakLinear
             preRightPeak:(float)preRightPeakLinear
                 postLeft:(float)postLeftLinear
                postRight:(float)postRightLinear
             postLeftPeak:(float)postLeftPeakLinear
            postRightPeak:(float)postRightPeakLinear;

- (void)reset;

@end

NS_ASSUME_NONNULL_END
