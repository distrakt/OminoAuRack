#import "Theme.h"
#include <cmath>

NSNotificationName const OminoThemeDidChangeNotification = @"OminoThemeDidChangeNotification";

namespace {

static NSColor *colorFromRGBA(uint32_t rgba) {
    CGFloat r = static_cast<CGFloat>((rgba >> 24) & 0xFFu) / 255.0;
    CGFloat g = static_cast<CGFloat>((rgba >> 16) & 0xFFu) / 255.0;
    CGFloat b = static_cast<CGFloat>((rgba >>  8) & 0xFFu) / 255.0;
    CGFloat a = static_cast<CGFloat>( rgba        & 0xFFu) / 255.0;
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:a];
}

static std::map<std::string, OminoThemeSpec> buildDefaultThemes() {
    std::map<std::string, OminoThemeSpec> themes;

    // -------------------------------------------------------------------------
    // "omino": Architectural mid-gray canvas, recessed charcoal rack well,
    // crisp light pewter buttons, electric cyan & coral-red accents.
    // -------------------------------------------------------------------------
    OminoThemeSpec omino;
    omino.displayName = "Omino";
    omino.preferDarkAppearance = true;
    omino.fontRegular = "AvenirNext-Regular";
    omino.fontMedium  = "AvenirNext-Medium";
    omino.fontBold    = "AvenirNext-DemiBold";
    omino.colors = {
        // Window & panels
        {"windowBg",          0x848484FF},
        {"headerBg",          0x848484FF},
        {"rackWellBg",        0x6B6B6BFF},
        {"rackWellBorder",    0x5A5A5AFF},
        {"divider",           0x646464FF},

        // Slot cards inside the recessed well
        {"slotBg",            0x828282FF},
        {"slotBorder",        0x595959FF},
        {"slotLoadingBg",     0x638C8EFF}, // Cyan-tinted equal-luminance placeholder while loading
        {"slotLoadingBorder", 0x4A6D6FFF},

        // Text hierarchy
        {"textPrimary",       0xFFFFFFFF},
        {"textSecondary",     0xE0E0E0FF},
        {"textMuted",         0xC6C6C6FF},
        {"buttonText",        0x141414FF},
        {"buttonActiveText",  0x141414FF},

        // Flat geometric buttons (light pewter cells)
        {"buttonBg",          0xB8B8B8FF},
        {"buttonHoverBg",     0xCCCCCCFF},
        {"buttonPressedBg",   0xA2A2A2FF},
        {"buttonActiveBg",    0xEFEFEFFF},
        {"buttonBorder",      0x555555FF},
        {"buttonActiveBorder",0x36F4F6FF},
        {"accent",            0x36F4F6FF}, // Electric cyan
        {"danger",            0xEA7272FF}, // Coral-salmon red

        // Flat sliders
        {"sliderTrackBg",     0x545454FF},
        {"sliderTrackBorder", 0x444444FF},
        {"sliderFill",        0x36F4F6FF},
        {"sliderKnob",        0xE8E8E8FF},
        {"sliderKnobBorder",  0x3A3A3AFF},

        // Square MIDI LEDs & activity grids
        {"ledIdle",           0x545454FF},
        {"ledBorder",         0x424242FF},
        {"ledMidiIn",         0x26C83AFF}, // Crisp signal green
        {"ledMidiOut",        0xEA7272FF}, // Coral-red
        {"midiNoteAttack",    0x7CFF90FF}, // Bright attack green flash
        {"midiNoteSustain",   0x2BC444FF}, // Steady sustain green
        {"midiControl",       0xF2A629FF}, // Warm amber for CC / pitch bend / controls
        {"midiSysEx",         0x3E98FFFF}, // Signal blue for SysEx
        {"midiGridChannelIdle", 0x3C3C3CFF}, // Darker 4x4 channel squares
        {"midiGridKeyIdle",     0x686868FF}, // Lighter 16x4 key squares
        {"midiGridMiddleCIdle", 0x3C3C3CFF}, // Middle C marker square

        // Segmented VU meters
        {"vuTroughBg",        0x505050FF},
        {"vuTroughBorder",    0x404040FF},
        {"vuUnlit",           0x636363FF},
        {"vuLow",             0x36F4F6FF}, // Electric cyan (-54 .. -12 dB)
        {"vuMid",             0xE8DC74FF}, // Soft yellow (-12 .. -3 dB)
        {"vuHigh",            0xEA7272FF}, // Coral-red (-3 .. 0 dB)
        {"vuLimiterGR",       0xEA727299}, // Translucent coral for limiter gain reduction
        {"vuClip",            0xFF5252FF}, // Bright red clip cap (> 0 dBFS)
    };
    omino.metrics = {
        {"rackWellCornerRadius", 1.0f},
        {"slotCornerRadius",     1.0f},
        {"buttonCornerRadius",   2.0f},
        {"ledCornerRadius",      1.0f},
        {"vuCornerRadius",       1.0f},
        {"vuSegmentCorner",      0.0f},
    };
    themes["omino"] = std::move(omino);

    // -------------------------------------------------------------------------
    // "dark": Deeper charcoal variant sharing the same cyan/coral accents
    // (ready for a future Theme menu).
    // -------------------------------------------------------------------------
    OminoThemeSpec dark = themes["omino"];
    dark.displayName = "Dark Studio";
    dark.colors["windowBg"]       = 0x2A2A2CFF;
    dark.colors["headerBg"]       = 0x2A2A2CFF;
    dark.colors["rackWellBg"]     = 0x1E1E20FF;
    dark.colors["rackWellBorder"] = 0x3A3A3EFF;
    dark.colors["divider"]        = 0x3A3A3EFF;
    dark.colors["slotBg"]         = 0x323236FF;
    dark.colors["slotBorder"]     = 0x46464BFF;
    dark.colors["slotLoadingBg"]     = 0x24383BFF;
    dark.colors["slotLoadingBorder"] = 0x365559FF;
    dark.colors["textSecondary"]  = 0xB8B8BEFF;
    dark.colors["textMuted"]      = 0x8E8E96FF;
    dark.colors["buttonBg"]        = 0x4A4A50FF;
    dark.colors["buttonHoverBg"]   = 0x5A5A62FF;
    dark.colors["buttonPressedBg"] = 0x3E3E44FF;
    dark.colors["buttonActiveBg"]  = 0xD8D8DEFF;
    dark.colors["buttonText"]      = 0xF0F0F4FF;
    dark.colors["buttonActiveText"]= 0x141416FF;
    dark.colors["sliderTrackBg"]  = 0x1B1B1EFF;
    dark.colors["vuTroughBg"]     = 0x18181BFF;
    dark.colors["vuUnlit"]        = 0x2E2E34FF;
    dark.colors["midiGridChannelIdle"] = 0x1E1E22FF;
    dark.colors["midiGridKeyIdle"]     = 0x45454DFF;
    dark.colors["midiGridMiddleCIdle"] = 0x26262CFF;
    themes["dark"] = std::move(dark);

    return themes;
}

} // namespace

@implementation ThemeManager {
    std::map<std::string, OminoThemeSpec> _themes;
    std::string _activeKey;
}

+ (instancetype)shared {
    static ThemeManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ThemeManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _themes = buildDefaultThemes();
        _activeKey = "omino";
    }
    return self;
}

- (const OminoThemeSpec &)activeSpec {
    auto it = _themes.find(_activeKey);
    if (it != _themes.end()) {
        return it->second;
    }
    return _themes.begin()->second;
}

- (NSString *)currentThemeName {
    return [NSString stringWithUTF8String:_activeKey.c_str()];
}

- (NSArray<NSString *> *)availableThemeNames {
    NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:_themes.size()];
    for (const auto &kv : _themes) {
        [names addObject:[NSString stringWithUTF8String:kv.first.c_str()]];
    }
    return names;
}

- (BOOL)preferDarkAppearance {
    return [self activeSpec].preferDarkAppearance ? YES : NO;
}

- (BOOL)selectThemeNamed:(NSString *)themeName {
    if (!themeName) {
        return NO;
    }
    std::string key(themeName.UTF8String);
    if (_themes.find(key) == _themes.end()) {
        return NO;
    }
    if (_activeKey == key) {
        return YES;
    }
    _activeKey = key;
    [[NSNotificationCenter defaultCenter] postNotificationName:OminoThemeDidChangeNotification object:self];
    return YES;
}

- (NSColor *)colorForKey:(NSString *)key {
    if (!key) {
        return [NSColor magentaColor];
    }
    const auto &colors = [self activeSpec].colors;
    auto it = colors.find(key.UTF8String);
    if (it != colors.end()) {
        return colorFromRGBA(it->second);
    }
    return [NSColor magentaColor];
}

- (CGFloat)metricForKey:(NSString *)key defaultValue:(CGFloat)defaultValue {
    if (!key) {
        return defaultValue;
    }
    const auto &metrics = [self activeSpec].metrics;
    auto it = metrics.find(key.UTF8String);
    if (it != metrics.end()) {
        return static_cast<CGFloat>(it->second);
    }
    return defaultValue;
}

- (NSFont *)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight {
    const auto &spec = [self activeSpec];
    const std::string *name = &spec.fontRegular;
    if (weight >= NSFontWeightSemibold) {
        name = &spec.fontBold;
    } else if (weight >= NSFontWeightMedium) {
        name = &spec.fontMedium;
    }
    if (!name->empty()) {
        NSFont *f = [NSFont fontWithName:[NSString stringWithUTF8String:name->c_str()] size:size];
        if (f) {
            return f;
        }
    }
    return [NSFont systemFontOfSize:size weight:weight];
}

- (NSFont *)monoDigitsFontOfSize:(CGFloat)size weight:(NSFontWeight)weight {
    return [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
}

@end

#pragma mark - ThemedFlatButton

@implementation ThemedFlatButton {
    NSTrackingArea *_trackingArea;
    BOOL _hovered;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        self.bordered = NO;
        self.wantsLayer = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (void)setActiveState:(BOOL)activeState {
    if (_activeState != activeState) {
        _activeState = activeState;
        [self setNeedsDisplay:YES];
    }
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_trackingArea) {
        [self removeTrackingArea:_trackingArea];
    }
    _trackingArea = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                 options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect)
                                                   owner:self
                                                userInfo:nil];
    [self addTrackingArea:_trackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    _hovered = YES;
    [self setNeedsDisplay:YES];
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    _hovered = NO;
    [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    ThemeManager *theme = [ThemeManager shared];
    CGFloat radius = [theme metricForKey:@"buttonCornerRadius" defaultValue:2.0];
    NSRect rect = NSInsetRect(self.bounds, 0.5, 0.5);

    BOOL pressed = self.cell.isHighlighted;
    NSColor *bgColor = nil;
    if (pressed) {
        bgColor = _isDangerButton ? [theme colorForKey:@"danger"] : [theme colorForKey:@"buttonPressedBg"];
    } else if (_activeState) {
        bgColor = [theme colorForKey:@"buttonActiveBg"];
    } else if (_hovered) {
        bgColor = _isDangerButton ? [[theme colorForKey:@"danger"] colorWithAlphaComponent:0.85]
                                  : [theme colorForKey:@"buttonHoverBg"];
    } else {
        bgColor = [theme colorForKey:@"buttonBg"];
    }

    NSColor *borderColor = _activeState ? [theme colorForKey:@"buttonActiveBorder"]
                                        : [theme colorForKey:@"buttonBorder"];

    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius];
    [bgColor setFill];
    [path fill];

    [borderColor setStroke];
    path.lineWidth = _activeState ? 1.25 : 1.0;
    [path stroke];

    NSString *title = self.title ?: @"";
    if (title.length > 0) {
        NSFont *font = self.font ?: [theme fontOfSize:11.5 weight:NSFontWeightSemibold];
        NSColor *fgColor = [theme colorForKey:(_activeState ? @"buttonActiveText" : @"buttonText")];
        NSDictionary *attrs = @{
            NSFontAttributeName: font,
            NSForegroundColorAttributeName: fgColor,
        };
        NSSize textSize = [title sizeWithAttributes:attrs];
        NSPoint pt = NSMakePoint(std::floor((NSWidth(self.bounds) - textSize.width) * 0.5),
                                 std::floor((NSHeight(self.bounds) - textSize.height) * 0.5) + 0.5);
        [title drawAtPoint:pt withAttributes:attrs];
    }
}

@end

#pragma mark - ThemedSliderCell

@implementation ThemedSliderCell

- (void)drawBarInside:(NSRect)rect flipped:(BOOL)flipped {
    (void)flipped;
    ThemeManager *theme = [ThemeManager shared];
    CGFloat barHeight = 4.0;
    NSRect track = NSMakeRect(NSMinX(rect),
                              std::floor(NSMidY(rect) - barHeight * 0.5),
                              NSWidth(rect),
                              barHeight);

    NSBezierPath *trackPath = [NSBezierPath bezierPathWithRoundedRect:track xRadius:1.0 yRadius:1.0];
    [[theme colorForKey:@"sliderTrackBg"] setFill];
    [trackPath fill];

    double minV = self.minValue;
    double maxV = self.maxValue;
    double frac = (maxV > minV) ? ((self.doubleValue - minV) / (maxV - minV)) : 0.0;
    frac = MAX(0.0, MIN(1.0, frac));

    if (frac > 0.001) {
        NSRect fillRect = NSMakeRect(NSMinX(track), NSMinY(track), NSWidth(track) * frac, NSHeight(track));
        NSBezierPath *fillPath = [NSBezierPath bezierPathWithRoundedRect:fillRect xRadius:1.0 yRadius:1.0];
        [[theme colorForKey:@"sliderFill"] setFill];
        [fillPath fill];
    }

    [[theme colorForKey:@"sliderTrackBorder"] setStroke];
    trackPath.lineWidth = 0.75;
    [trackPath stroke];
}

- (void)drawKnob:(NSRect)knobRect {
    ThemeManager *theme = [ThemeManager shared];
    CGFloat w = 7.0;
    CGFloat h = 13.0;
    NSRect r = NSMakeRect(std::floor(NSMidX(knobRect) - w * 0.5) + 0.5,
                          std::floor(NSMidY(knobRect) - h * 0.5) + 0.5,
                          w,
                          h);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:1.0 yRadius:1.0];
    [[theme colorForKey:@"sliderKnob"] setFill];
    [path fill];

    [[theme colorForKey:@"sliderKnobBorder"] setStroke];
    path.lineWidth = 1.0;
    [path stroke];
}

@end
