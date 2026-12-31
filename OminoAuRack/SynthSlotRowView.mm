#import "SynthSlotRowView.h"
#import "Theme.h"
#import "VUMeterView.h"
#include <cmath>

@interface MIDIActivityLEDView : NSView
@property (nonatomic, copy) NSString *activeColorKey;
@property (nonatomic, assign) double intensity;
@end

@implementation MIDIActivityLEDView

- (instancetype)initWithActiveColorKey:(NSString *)activeColorKey {
    self = [super initWithFrame:NSMakeRect(0, 0, 10, 10)];
    if (self) {
        _activeColorKey = [activeColorKey copy];
        self.wantsLayer = YES;
        self.translatesAutoresizingMaskIntoConstraints = NO;
    }
    return self;
}

- (void)setIntensity:(double)intensity {
    double clamped = MAX(0.0, MIN(1.0, intensity));
    if (std::fabs(clamped - _intensity) > 0.02) {
        _intensity = clamped;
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
    NSColor *litColor = [theme colorForKey:_activeColorKey];
    NSColor *fillColor = [idleColor blendedColorWithFraction:_intensity ofColor:litColor] ?: idleColor;

    [fillColor setFill];
    [shape fill];

    NSColor *borderColor = (_intensity > 0.15)
        ? [litColor colorWithAlphaComponent:0.85]
        : [theme colorForKey:@"ledBorder"];
    [borderColor setStroke];
    shape.lineWidth = 1.0;
    [shape stroke];
}

@end

static NSString *formatGainDB(float linearGain) {
    if (linearGain <= 0.0001f) {
        return @"-∞ dB";
    }
    float db = 20.0f * std::log10(linearGain);
    return [NSString stringWithFormat:@"%+.1f dB", db];
}

@implementation SynthSlotRowView {
    NSStackView *_ledStack;
    MIDIActivityLEDView *_midiInLED;
    MIDIActivityLEDView *_midiOutLED;
    NSTextField *_nameField;
    NSTextField *_subtitleLabel;
    ThemedFlatButton *_uiButton;
    NSSlider *_volumeSlider;
    VUMeterView *_vuMeter;
    NSTextField *_volumeLabel;
    ThemedFlatButton *_removeButton;
}

- (instancetype)initWithSlot:(SynthSlot *)slot {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _slot = slot;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.layer.borderWidth = 1.0;
        [self buildSubviews];
        [self applyTheme];
        [self refreshUIState];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applyTheme)
                                                     name:OminoThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self applyTheme];
}

- (void)applyTheme {
    ThemeManager *theme = [ThemeManager shared];
    self.layer.cornerRadius = [theme metricForKey:@"slotCornerRadius" defaultValue:1.0];
    self.layer.backgroundColor = [theme colorForKey:@"slotBg"].CGColor;
    self.layer.borderColor = [theme colorForKey:@"slotBorder"].CGColor;

    _nameField.font = [theme fontOfSize:13.5 weight:NSFontWeightSemibold];
    _nameField.textColor = [theme colorForKey:@"textPrimary"];

    _subtitleLabel.font = [theme fontOfSize:11.0 weight:NSFontWeightRegular];
    _subtitleLabel.textColor = [theme colorForKey:@"textSecondary"];

    _volumeLabel.font = [theme monoDigitsFontOfSize:11.0 weight:NSFontWeightMedium];
    _volumeLabel.textColor = [theme colorForKey:@"textSecondary"];

    _uiButton.font = [theme fontOfSize:11.5 weight:NSFontWeightSemibold];
    _removeButton.font = [theme fontOfSize:12.0 weight:NSFontWeightSemibold];

    [_midiInLED setNeedsDisplay:YES];
    [_midiOutLED setNeedsDisplay:YES];
    [_uiButton setNeedsDisplay:YES];
    [_removeButton setNeedsDisplay:YES];
    [_volumeSlider setNeedsDisplay:YES];
    [_vuMeter setNeedsDisplay:YES];
}

- (void)buildSubviews {
    _midiInLED = [[MIDIActivityLEDView alloc] initWithActiveColorKey:@"ledMidiIn"];
    _midiInLED.toolTip = @"MIDI Input Activity";

    _midiOutLED = [[MIDIActivityLEDView alloc] initWithActiveColorKey:@"ledMidiOut"];
    _midiOutLED.toolTip = @"MIDI Output Activity";

    _ledStack = [NSStackView stackViewWithViews:@[_midiInLED, _midiOutLED]];
    _ledStack.translatesAutoresizingMaskIntoConstraints = NO;
    _ledStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _ledStack.alignment = NSLayoutAttributeCenterX;
    _ledStack.spacing = 4.0;
    _ledStack.detachesHiddenViews = YES;

    _nameField = [NSTextField textFieldWithString:_slot.displayName];
    _nameField.translatesAutoresizingMaskIntoConstraints = NO;
    _nameField.bordered = NO;
    _nameField.drawsBackground = NO;
    _nameField.editable = YES;
    _nameField.usesSingleLineMode = YES;
    _nameField.cell.scrollable = YES;
    _nameField.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameField.delegate = self;
    _nameField.toolTip = @"Click to rename the MIDI port(s)";

    _subtitleLabel = [NSTextField labelWithString:@""];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _uiButton = [[ThemedFlatButton alloc] initWithFrame:NSZeroRect];
    _uiButton.title = @"UI";
    _uiButton.target = self;
    _uiButton.action = @selector(uiButtonClicked:);
    _uiButton.toolTip = @"Toggle Plugin Editor Window";

    _volumeSlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    _volumeSlider.cell = [[ThemedSliderCell alloc] init];
    _volumeSlider.minValue = 0.0;
    _volumeSlider.maxValue = 1.5;
    _volumeSlider.floatValue = _slot.volume;
    _volumeSlider.target = self;
    _volumeSlider.action = @selector(volumeSliderChanged:);
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeSlider.continuous = YES;
    _volumeSlider.controlSize = NSControlSizeSmall;
    _volumeSlider.toolTip = @"Slot Volume";

    _vuMeter = [[VUMeterView alloc] initWithMode:VUMeterModeSingle];
    _vuMeter.toolTip = @"Slot Output Level (Post-Fader, Stereo L/R)";

    _volumeLabel = [NSTextField labelWithString:formatGainDB(_slot.volume)];
    _volumeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeLabel.alignment = NSTextAlignmentRight;

    _removeButton = [[ThemedFlatButton alloc] initWithFrame:NSZeroRect];
    _removeButton.title = @"✕";
    _removeButton.isDangerButton = YES;
    _removeButton.target = self;
    _removeButton.action = @selector(removeButtonClicked:);
    _removeButton.toolTip = @"Remove Synth Slot";

    [self addSubview:_ledStack];
    [self addSubview:_nameField];
    [self addSubview:_subtitleLabel];
    [self addSubview:_uiButton];
    [self addSubview:_volumeSlider];
    [self addSubview:_vuMeter];
    [self addSubview:_volumeLabel];
    [self addSubview:_removeButton];

    [_nameField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_subtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    [NSLayoutConstraint activateConstraints:@[
        [self.heightAnchor constraintEqualToConstant:58.0],

        [_midiInLED.widthAnchor constraintEqualToConstant:9.0],
        [_midiInLED.heightAnchor constraintEqualToConstant:9.0],
        [_midiOutLED.widthAnchor constraintEqualToConstant:9.0],
        [_midiOutLED.heightAnchor constraintEqualToConstant:9.0],

        [_ledStack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12.0],
        [_ledStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_ledStack.widthAnchor constraintEqualToConstant:10.0],

        [_nameField.leadingAnchor constraintEqualToAnchor:_ledStack.trailingAnchor constant:10.0],
        [_nameField.topAnchor constraintEqualToAnchor:self.topAnchor constant:9.0],
        [_nameField.trailingAnchor constraintEqualToAnchor:_uiButton.leadingAnchor constant:-12.0],

        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_nameField.leadingAnchor],
        [_subtitleLabel.topAnchor constraintEqualToAnchor:_nameField.bottomAnchor constant:2.0],
        [_subtitleLabel.trailingAnchor constraintEqualToAnchor:_uiButton.leadingAnchor constant:-12.0],

        [_uiButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_uiButton.trailingAnchor constraintEqualToAnchor:_volumeSlider.leadingAnchor constant:-12.0],
        [_uiButton.widthAnchor constraintEqualToConstant:48.0],
        [_uiButton.heightAnchor constraintEqualToConstant:24.0],

        [_volumeSlider.topAnchor constraintEqualToAnchor:self.topAnchor constant:12.0],
        [_volumeSlider.trailingAnchor constraintEqualToAnchor:_volumeLabel.leadingAnchor constant:-8.0],
        [_volumeSlider.widthAnchor constraintEqualToConstant:124.0],
        [_volumeSlider.heightAnchor constraintEqualToConstant:16.0],

        [_vuMeter.topAnchor constraintEqualToAnchor:_volumeSlider.bottomAnchor constant:4.0],
        [_vuMeter.leadingAnchor constraintEqualToAnchor:_volumeSlider.leadingAnchor],
        [_vuMeter.trailingAnchor constraintEqualToAnchor:_volumeSlider.trailingAnchor],
        [_vuMeter.heightAnchor constraintEqualToConstant:11.0],

        [_volumeLabel.centerYAnchor constraintEqualToAnchor:_volumeSlider.centerYAnchor],
        [_volumeLabel.trailingAnchor constraintEqualToAnchor:_removeButton.leadingAnchor constant:-10.0],
        [_volumeLabel.widthAnchor constraintEqualToConstant:56.0],

        [_removeButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_removeButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-10.0],
        [_removeButton.widthAnchor constraintEqualToConstant:24.0],
        [_removeButton.heightAnchor constraintEqualToConstant:24.0],
    ]];
}

- (void)refreshUIState {
    _nameField.stringValue = _slot.displayName;
    BOOL hasOut = _slot.midiEndpoint.hasMIDIOutput;
    _midiOutLED.hidden = !hasOut;

    NSString *portName = _slot.midiEndpoint.portName ?: @"(No MIDI Port)";
    NSString *directionLabel = hasOut ? @"MIDI In/Out" : @"MIDI In";
    _subtitleLabel.stringValue = [NSString stringWithFormat:@"%@ · %@: %@", _slot.manufacturerName, directionLabel, portName];
    _subtitleLabel.stringValue = [NSString stringWithFormat:@"%@ · %@", _slot.manufacturerName, _slot.componentName];

    _volumeSlider.floatValue = _slot.volume;
    _volumeLabel.stringValue = formatGainDB(_slot.volume);

    switch (_slot.pluginUIState) {
        case SynthSlotPluginUIStateVisible:
            _uiButton.activeState = YES;
            _uiButton.title = @"UI ●";
            break;
        case SynthSlotPluginUIStateHidden:
            _uiButton.activeState = NO;
            _uiButton.title = @"UI ○";
            break;
        case SynthSlotPluginUIStateNone:
        default:
            _uiButton.activeState = NO;
            _uiButton.title = @"UI";
            break;
    }
    [_uiButton setNeedsDisplay:YES];
}

- (void)updateMIDIActivity {
    _midiInLED.intensity = _slot.midiEndpoint ? [_slot.midiEndpoint activityIntensity] : 0.0;
    if (_slot.midiEndpoint.hasMIDIOutput) {
        _midiOutLED.intensity = [_slot.midiEndpoint outputActivityIntensity];
    }
}

- (void)updateVUMeter {
    AudioLevelSnapshot snap = [_slot.levelMeter currentSnapshot];
    [_vuMeter updateWithLeftLevel:snap.leftRMS
                       rightLevel:snap.rightRMS
                         leftPeak:snap.leftPeak
                        rightPeak:snap.rightPeak];
}

- (void)uiButtonClicked:(id)sender {
    (void)sender;
    if (self.onToggleUI) {
        self.onToggleUI(_slot);
    }
}

- (void)volumeSliderChanged:(id)sender {
    (void)sender;
    float vol = _volumeSlider.floatValue;
    _volumeLabel.stringValue = formatGainDB(vol);
    if (self.onVolumeChanged) {
        self.onVolumeChanged(_slot, vol);
    }
}

- (void)removeButtonClicked:(id)sender {
    (void)sender;
    if (self.onRemove) {
        self.onRemove(_slot);
    }
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    (void)textView;
    if (commandSelector == @selector(insertNewline:)) {
        [self.window makeFirstResponder:nil];
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        [control abortEditing];
        _nameField.stringValue = _slot.displayName;
        [self.window makeFirstResponder:nil];
        return YES;
    }
    return NO;
}

- (void)controlTextDidEndEditing:(NSNotification *)obj {
    (void)obj;
    NSString *newName = [_nameField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (newName.length == 0) {
        _nameField.stringValue = _slot.displayName;
        return;
    }
    if (![newName isEqualToString:_slot.displayName] && self.onRename) {
        self.onRename(_slot, newName);
    }
}

@end
