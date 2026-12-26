#import "VUMeterView.h"
#include <cmath>
#include <time.h>

// ============================================================================
// VU METER TUNING & APPEARANCE
// Edit these constants or -drawChannelInRect:... below to customize the meter.
// ============================================================================

static const float kMeterMinDB           = -54.0f; // Leftmost segment floor (dBFS)
static const float kMeterMaxDB           =   0.0f; // Rightmost segment ceiling (dBFS)
static const float kYellowThresholdDB    = -12.0f; // Green -> Yellow transition
static const float kRedThresholdDB       =  -3.0f; // Yellow -> Red transition

static const float kFallRateDBPerSec     =  36.0f; // Bar decay speed (dB/sec)
static const float kPeakHoldSeconds      =   0.85f;// Peak tick hold time (sec)
static const float kPeakFallRateDBPerSec =  22.0f; // Peak decay speed after hold (dB/sec)

static const CGFloat kTroughPadding      =   1.5;  // Inner padding around L/R bars (pt)
static const CGFloat kTroughCornerRadius =   2.5;  // Outer rounded frame radius (pt)
static const CGFloat kChannelGap         =   1.5;  // Vertical gap between L and R bars (pt)
static const CGFloat kSegmentPitch       =   5.5;  // Approximate width + gap per LED segment (pt)
static const CGFloat kSegmentGap         =   1.25; // Horizontal gap between LED segments (pt)
static const CGFloat kSegmentCorner      =   1.0;  // Corner radius of each LED segment (pt)

static const float kSilenceDB            = -96.0f;

static inline float linearToDB(float linear) {
    if (linear <= 0.0000158f) { // ~ -96 dB
        return kSilenceDB;
    }
    return 20.0f * std::log10(linear);
}

struct MeterChannelBallistics {
    float levelDB = kSilenceDB;
    float peakDB = kSilenceDB;
    double peakHoldUntil = 0.0;

    /// Returns YES if visible state changed enough to warrant redraw.
    bool advance(float inputLevelDB, float inputPeakDB, double now, double dt) {
        float prevLevel = levelDB;
        float prevPeak = peakDB;

        float clampedInput = MAX(kSilenceDB, inputLevelDB);
        if (clampedInput >= levelDB) {
            levelDB = clampedInput;
        } else {
            levelDB = MAX(kSilenceDB, levelDB - kFallRateDBPerSec * static_cast<float>(dt));
            if (levelDB < clampedInput) {
                levelDB = clampedInput;
            }
        }

        float clampedPeak = MAX(kSilenceDB, MAX(inputPeakDB, clampedInput));
        if (clampedPeak >= peakDB) {
            peakDB = clampedPeak;
            peakHoldUntil = now + kPeakHoldSeconds;
        } else if (now >= peakHoldUntil) {
            peakDB = MAX(kSilenceDB, peakDB - kPeakFallRateDBPerSec * static_cast<float>(dt));
            if (peakDB < levelDB) {
                peakDB = levelDB;
            }
        }

        // Only trigger redraw when above visible floor or transitioning into floor.
        bool wasVisible = (prevLevel > kMeterMinDB - 1.0f || prevPeak > kMeterMinDB - 1.0f);
        bool isVisible = (levelDB > kMeterMinDB - 1.0f || peakDB > kMeterMinDB - 1.0f);
        if (!wasVisible && !isVisible) {
            return false;
        }
        return (std::fabs(levelDB - prevLevel) > 0.15f || std::fabs(peakDB - prevPeak) > 0.15f);
    }

    void reset() {
        levelDB = kSilenceDB;
        peakDB = kSilenceDB;
        peakHoldUntil = 0.0;
    }
};

@implementation VUMeterView {
    // Primary stereo channels (slot post-fader in Single mode; master post-limiter in PrePost mode).
    MeterChannelBallistics _left;
    MeterChannelBallistics _right;

    // Pre-stage stereo channels (used only in VUMeterModePrePost, e.g. master pre-limiter).
    MeterChannelBallistics _preLeft;
    MeterChannelBallistics _preRight;

    double _lastUpdateTime;
}

- (instancetype)initWithMode:(VUMeterMode)mode {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _mode = mode;
        _lastUpdateTime = 0.0;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        _mode = VUMeterModeSingle;
        _lastUpdateTime = 0.0;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (double)nextDeltaTime:(double *)outNow {
    double now = static_cast<double>(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) * 1e-9;
    double dt = (_lastUpdateTime > 0.0) ? (now - _lastUpdateTime) : (1.0 / 30.0);
    dt = MAX(0.001, MIN(dt, 0.25));
    _lastUpdateTime = now;
    if (outNow) {
        *outNow = now;
    }
    return dt;
}

- (void)updateWithLeftLevel:(float)leftLinear
                 rightLevel:(float)rightLinear
                   leftPeak:(float)leftPeakLinear
                  rightPeak:(float)rightPeakLinear {
    double now = 0.0;
    double dt = [self nextDeltaTime:&now];

    bool dirty = false;
    dirty |= _left.advance(linearToDB(leftLinear), linearToDB(leftPeakLinear), now, dt);
    dirty |= _right.advance(linearToDB(rightLinear), linearToDB(rightPeakLinear), now, dt);

    if (dirty) {
        [self setNeedsDisplay:YES];
    }
}

- (void)updateWithPreLeft:(float)preLeftLinear
                 preRight:(float)preRightLinear
              preLeftPeak:(float)preLeftPeakLinear
             preRightPeak:(float)preRightPeakLinear
                 postLeft:(float)postLeftLinear
                postRight:(float)postRightLinear
             postLeftPeak:(float)postLeftPeakLinear
            postRightPeak:(float)postRightPeakLinear {
    double now = 0.0;
    double dt = [self nextDeltaTime:&now];

    bool dirty = false;
    dirty |= _left.advance(linearToDB(postLeftLinear), linearToDB(postLeftPeakLinear), now, dt);
    dirty |= _right.advance(linearToDB(postRightLinear), linearToDB(postRightPeakLinear), now, dt);
    dirty |= _preLeft.advance(linearToDB(preLeftLinear), linearToDB(preLeftPeakLinear), now, dt);
    dirty |= _preRight.advance(linearToDB(preRightLinear), linearToDB(preRightPeakLinear), now, dt);

    if (dirty) {
        [self setNeedsDisplay:YES];
    }
}

- (void)reset {
    _left.reset();
    _right.reset();
    _preLeft.reset();
    _preRight.reset();
    _lastUpdateTime = 0.0;
    [self setNeedsDisplay:YES];
}

#pragma mark - Drawing

- (NSColor *)segmentColorForDB:(float)db {
    if (db >= kRedThresholdDB) {
        return [NSColor systemRedColor];
    }
    if (db >= kYellowThresholdDB) {
        return [NSColor systemYellowColor];
    }
    return [NSColor systemGreenColor];
}

- (void)drawChannelInRect:(NSRect)barRect
                  levelDB:(float)levelDB
                   peakDB:(float)peakDB
               preLevelDB:(float)preLevelDB
                prePeakDB:(float)prePeakDB
                isPrePost:(BOOL)isPrePost {
    CGFloat totalWidth = NSWidth(barRect);
    if (totalWidth < 8.0 || NSHeight(barRect) < 1.0) {
        return;
    }

    NSInteger segmentCount = MAX(8, (NSInteger)std::floor((totalWidth + kSegmentGap) / kSegmentPitch));
    CGFloat segWidth = (totalWidth - kSegmentGap * (segmentCount - 1)) / static_cast<CGFloat>(segmentCount);
    float dbRange = kMeterMaxDB - kMeterMinDB;

    NSColor *unlitColor = [[NSColor labelColor] colorWithAlphaComponent:0.10];
    // Pre-limiter excess (gain reduction) color when pre > post in VUMeterModePrePost.
    NSColor *limiterGainReductionColor = [[NSColor systemOrangeColor] colorWithAlphaComponent:0.55];

    // Map peakDB to a single segment index (if visible).
    NSInteger peakSegIndex = -1;
    if (peakDB > kMeterMinDB) {
        float norm = (peakDB - kMeterMinDB) / dbRange;
        peakSegIndex = MAX(0, MIN(segmentCount - 1, (NSInteger)std::floor(norm * segmentCount)));
    }

    NSInteger prePeakSegIndex = -1;
    if (isPrePost && prePeakDB > kMeterMinDB) {
        float norm = (prePeakDB - kMeterMinDB) / dbRange;
        prePeakSegIndex = MAX(0, MIN(segmentCount - 1, (NSInteger)std::floor(norm * segmentCount)));
    }

    for (NSInteger i = 0; i < segmentCount; ++i) {
        float segLowDB  = kMeterMinDB + (static_cast<float>(i) / static_cast<float>(segmentCount)) * dbRange;
        float segMidDB  = kMeterMinDB + ((static_cast<float>(i) + 0.5f) / static_cast<float>(segmentCount)) * dbRange;

        CGFloat x = NSMinX(barRect) + i * (segWidth + kSegmentGap);
        NSRect segRect = NSMakeRect(x, NSMinY(barRect), segWidth, NSHeight(barRect));
        NSBezierPath *segPath = [NSBezierPath bezierPathWithRoundedRect:segRect
                                                                xRadius:kSegmentCorner
                                                                yRadius:kSegmentCorner];

        BOOL isLit = (levelDB >= segLowDB && levelDB > kMeterMinDB);
        BOOL isPeakSeg = (i == peakSegIndex);
        BOOL isPreExcess = isPrePost && !isLit && (preLevelDB >= segLowDB && preLevelDB > kMeterMinDB);
        BOOL isPrePeakSeg = isPrePost && (i == prePeakSegIndex) && (prePeakSegIndex > peakSegIndex);

        if (isLit) {
            [[self segmentColorForDB:segMidDB] setFill];
        } else if (isPeakSeg) {
            [[[self segmentColorForDB:segMidDB] colorWithAlphaComponent:0.95] setFill];
        } else if (isPreExcess) {
            [limiterGainReductionColor setFill];
        } else if (isPrePeakSeg) {
            [[[NSColor systemOrangeColor] colorWithAlphaComponent:0.85] setFill];
        } else {
            [unlitColor setFill];
        }

        [segPath fill];
    }

    // In PrePost mode, if pre-limiter audio exceeds 0 dBFS, tint the rightmost segment bright red
    // as a quick visual indicator that the limiter is actively clamping hot peaks.
    if (isPrePost && prePeakDB > kMeterMaxDB + 0.1f) {
        CGFloat lastX = NSMinX(barRect) + (segmentCount - 1) * (segWidth + kSegmentGap);
        NSRect capRect = NSMakeRect(lastX, NSMinY(barRect), segWidth, NSHeight(barRect));
        NSBezierPath *capPath = [NSBezierPath bezierPathWithRoundedRect:capRect
                                                                xRadius:kSegmentCorner
                                                                yRadius:kSegmentCorner];
        [[NSColor systemRedColor] setFill];
        [capPath fill];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;

    // 1. Subtle recessed trough background.
    NSBezierPath *trough = [NSBezierPath bezierPathWithRoundedRect:bounds
                                                           xRadius:kTroughCornerRadius
                                                           yRadius:kTroughCornerRadius];
    [[[NSColor blackColor] colorWithAlphaComponent:0.18] setFill];
    [trough fill];

    [[[NSColor separatorColor] colorWithAlphaComponent:0.45] setStroke];
    trough.lineWidth = 0.75;
    [trough stroke];

    // 2. Split interior into top (Left) and bottom (Right) horizontal bars.
    NSRect inner = NSInsetRect(bounds, kTroughPadding, kTroughPadding);
    CGFloat barHeight = (NSHeight(inner) - kChannelGap) * 0.5;
    if (barHeight < 1.0) {
        return;
    }

    // Note: AppKit NSView default coordinates have Y=0 at bottom, so Left is on top.
    NSRect rightBarRect = NSMakeRect(NSMinX(inner), NSMinY(inner), NSWidth(inner), barHeight);
    NSRect leftBarRect  = NSMakeRect(NSMinX(inner), NSMinY(inner) + barHeight + kChannelGap, NSWidth(inner), barHeight);

    BOOL isPrePost = (_mode == VUMeterModePrePost);

    [self drawChannelInRect:leftBarRect
                    levelDB:_left.levelDB
                     peakDB:_left.peakDB
                 preLevelDB:_preLeft.levelDB
                  prePeakDB:_preLeft.peakDB
                  isPrePost:isPrePost];

    [self drawChannelInRect:rightBarRect
                    levelDB:_right.levelDB
                     peakDB:_right.peakDB
                 preLevelDB:_preRight.levelDB
                  prePeakDB:_preRight.peakDB
                  isPrePost:isPrePost];
}

@end
