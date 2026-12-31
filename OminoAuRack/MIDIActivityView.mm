#import "MIDIActivityView.h"
#import "Theme.h"

#include <cmath>
#include <cstring>

namespace {

constexpr CGFloat kGridCellSize = 6.0;
constexpr CGFloat kGridCellGap  = 2.0;
constexpr CGFloat kGridPitch    = kGridCellSize + kGridCellGap;
constexpr float   kRepaintEpsilon = 0.015f;

inline NSColor *colorForActivityState(MIDIActivityCellState state, NSColor *idleColor, ThemeManager *theme) {
    float intensity = MAX(0.0f, MIN(1.0f, state.intensity));
    if (state.kind == MIDIActivityKindNone || intensity <= 0.005f) {
        return idleColor;
    }

    switch (state.kind) {
        case MIDIActivityKindNote: {
            NSColor *sustainColor = [theme colorForKey:@"midiNoteSustain"];
            NSColor *attackColor  = [theme colorForKey:@"midiNoteAttack"];
            if (intensity <= kMIDIActivitySustainIntensity) {
                CGFloat frac = (kMIDIActivitySustainIntensity > 0.0f)
                    ? static_cast<CGFloat>(intensity / kMIDIActivitySustainIntensity)
                    : 1.0;
                return [idleColor blendedColorWithFraction:frac ofColor:sustainColor] ?: sustainColor;
            }
            CGFloat frac = static_cast<CGFloat>((intensity - kMIDIActivitySustainIntensity) /
                                                (1.0f - kMIDIActivitySustainIntensity));
            return [sustainColor blendedColorWithFraction:frac ofColor:attackColor] ?: attackColor;
        }
        case MIDIActivityKindControl: {
            NSColor *ctrlColor = [theme colorForKey:@"midiControl"];
            return [idleColor blendedColorWithFraction:intensity ofColor:ctrlColor] ?: ctrlColor;
        }
        case MIDIActivityKindSysEx: {
            NSColor *sysexColor = [theme colorForKey:@"midiSysEx"];
            return [idleColor blendedColorWithFraction:intensity ofColor:sysexColor] ?: sysexColor;
        }
        case MIDIActivityKindNone:
        default:
            return idleColor;
    }
}

inline NSColor *borderColorForActivityState(MIDIActivityCellState state, ThemeManager *theme) {
    if (state.kind == MIDIActivityKindNone || state.intensity <= 0.15f) {
        return [theme colorForKey:@"ledBorder"];
    }
    NSColor *accent = nil;
    switch (state.kind) {
        case MIDIActivityKindNote:
            accent = (state.intensity > kMIDIActivitySustainIntensity + 0.05f)
                ? [theme colorForKey:@"midiNoteAttack"]
                : [theme colorForKey:@"midiNoteSustain"];
            break;
        case MIDIActivityKindControl:
            accent = [theme colorForKey:@"midiControl"];
            break;
        case MIDIActivityKindSysEx:
            accent = [theme colorForKey:@"midiSysEx"];
            break;
        case MIDIActivityKindNone:
        default:
            accent = [theme colorForKey:@"ledBorder"];
            break;
    }
    return [accent colorWithAlphaComponent:0.85];
}

} // namespace

#pragma mark - MIDIActivityLEDView

@implementation MIDIActivityLEDView

- (instancetype)init {
    self = [super initWithFrame:NSMakeRect(0, 0, 9, 9)];
    if (self) {
        _activityState = {MIDIActivityKindNone, 0.0f};
        self.wantsLayer = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (void)setActivityState:(MIDIActivityCellState)activityState {
    float clamped = MAX(0.0f, MIN(1.0f, activityState.intensity));
    MIDIActivityKind kind = (clamped <= 0.005f) ? MIDIActivityKindNone : activityState.kind;
    if (kind != _activityState.kind || std::fabs(clamped - _activityState.intensity) > kRepaintEpsilon) {
        _activityState = {kind, clamped};
        [self setNeedsDisplay:YES];
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    ThemeManager *theme = [ThemeManager shared];
    CGFloat radius = [theme metricForKey:@"ledCornerRadius" defaultValue:1.0];
    NSRect bounds = NSInsetRect(self.bounds, 0.75, 0.75);
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:bounds xRadius:radius yRadius:radius];

    NSColor *idleColor = [theme colorForKey:@"ledIdle"];
    NSColor *fillColor = colorForActivityState(_activityState, idleColor, theme);
    [fillColor setFill];
    [shape fill];

    [borderColorForActivityState(_activityState, theme) setStroke];
    shape.lineWidth = 1.0;
    [shape stroke];
}

@end

#pragma mark - MIDIChannelGridView

@implementation MIDIChannelGridView {
    MIDIActivityCellState _channels[16];
}

- (instancetype)init {
    CGFloat side = 4.0 * kGridCellSize + 3.0 * kGridCellGap; // 30 pt
    self = [super initWithFrame:NSMakeRect(0, 0, side, side)];
    if (self) {
        std::memset(_channels, 0, sizeof(_channels));
        self.wantsLayer = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    CGFloat side = 4.0 * kGridCellSize + 3.0 * kGridCellGap;
    return NSMakeSize(side, side);
}

- (void)updateWithChannels:(const MIDIActivityCellState *)channels {
    if (!channels) {
        return;
    }
    BOOL dirty = NO;
    for (int i = 0; i < 16; ++i) {
        float clamped = MAX(0.0f, MIN(1.0f, channels[i].intensity));
        MIDIActivityKind kind = (clamped <= 0.005f) ? MIDIActivityKindNone : channels[i].kind;
        if (kind != _channels[i].kind || std::fabs(clamped - _channels[i].intensity) > kRepaintEpsilon) {
            _channels[i] = {kind, clamped};
            dirty = YES;
        }
    }
    if (dirty) {
        [self setNeedsDisplay:YES];
    }
}

- (void)reset {
    MIDIActivityCellState empty[16] = {};
    [self updateWithChannels:empty];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    ThemeManager *theme = [ThemeManager shared];
    NSColor *idleColor = [theme colorForKey:@"midiGridChannelIdle"];

    for (int rowFromTop = 0; rowFromTop < 4; ++rowFromTop) {
        for (int col = 0; col < 4; ++col) {
            int ch = MIDIActivityChannelForGridCoords(col, rowFromTop);
            CGFloat x = col * kGridPitch;
            CGFloat y = (3 - rowFromTop) * kGridPitch;
            NSRect cellRect = NSMakeRect(x, y, kGridCellSize, kGridCellSize);

            NSColor *fill = colorForActivityState(_channels[ch], idleColor, theme);
            [fill setFill];
            NSRectFill(cellRect);
        }
    }
}

@end

#pragma mark - MIDIKeyGridView

@implementation MIDIKeyGridView {
    float _keys[64];
}

- (instancetype)init {
    CGFloat w = kMIDIActivityKeyGridCols * kGridCellSize + (kMIDIActivityKeyGridCols - 1) * kGridCellGap; // 126 pt
    CGFloat h = kMIDIActivityKeyGridRows * kGridCellSize + (kMIDIActivityKeyGridRows - 1) * kGridCellGap; // 30 pt
    self = [super initWithFrame:NSMakeRect(0, 0, w, h)];
    if (self) {
        std::memset(_keys, 0, sizeof(_keys));
        self.wantsLayer = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (NSSize)intrinsicContentSize {
    CGFloat w = kMIDIActivityKeyGridCols * kGridCellSize + (kMIDIActivityKeyGridCols - 1) * kGridCellGap;
    CGFloat h = kMIDIActivityKeyGridRows * kGridCellSize + (kMIDIActivityKeyGridRows - 1) * kGridCellGap;
    return NSMakeSize(w, h);
}

- (void)updateWithKeys:(const float *)keys {
    if (!keys) {
        return;
    }
    BOOL dirty = NO;
    for (int i = 0; i < 64; ++i) {
        float clamped = MAX(0.0f, MIN(1.0f, keys[i]));
        if (clamped <= 0.005f) {
            clamped = 0.0f;
        }
        if (std::fabs(clamped - _keys[i]) > kRepaintEpsilon) {
            _keys[i] = clamped;
            dirty = YES;
        }
    }
    if (dirty) {
        [self setNeedsDisplay:YES];
    }
}

- (void)reset {
    float empty[64] = {};
    [self updateWithKeys:empty];
}

- (uint8_t)pitchAtPoint:(NSPoint)point {
    if (point.x < 0.0 || point.y < 0.0) {
        return 0xFFu;
    }
    int col = static_cast<int>(std::floor(point.x / kGridPitch));
    int row = static_cast<int>(std::floor(point.y / kGridPitch));
    CGFloat inCellX = point.x - col * kGridPitch;
    CGFloat inCellY = point.y - row * kGridPitch;
    if (inCellX > kGridCellSize || inCellY > kGridCellSize) {
        return 0xFFu;
    }
    return MIDIActivityPitchForGridCoords(col, row);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    ThemeManager *theme = [ThemeManager shared];
    NSColor *idleColor    = [theme colorForKey:@"midiGridKeyIdle"];
    NSColor *middleCColor = [theme colorForKey:@"midiGridMiddleCIdle"];

    for (int cell = 0; cell < 64; ++cell) {
        int colFromLeft = 0;
        int rowFromBottom = 0;
        MIDIActivityGridCoordsForKeyCell(cell, &colFromLeft, &rowFromBottom);

        CGFloat x = colFromLeft * kGridPitch;
        CGFloat y = rowFromBottom * kGridPitch;
        NSRect cellRect = NSMakeRect(x, y, kGridCellSize, kGridCellSize);

        NSColor *baseIdle = (cell == kMIDIActivityMiddleCCellIndex) ? middleCColor : idleColor;
        MIDIActivityCellState state = (_keys[cell] > 0.0f)
            ? MIDIActivityCellState{MIDIActivityKindNote, _keys[cell]}
            : MIDIActivityCellState{MIDIActivityKindNone, 0.0f};

        NSColor *fill = colorForActivityState(state, baseIdle, theme);
        [fill setFill];
        NSRectFill(cellRect);
    }
}

@end
