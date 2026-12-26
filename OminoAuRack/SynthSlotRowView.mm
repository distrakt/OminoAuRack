#import "SynthSlotRowView.h"
#import "VUMeterView.h"
#include <cmath>

@interface MIDIActivityLEDView : NSView
@property (nonatomic, strong) NSColor *activeColor;
@property (nonatomic, assign) double intensity;
@end

@implementation MIDIActivityLEDView

- (instancetype)initWithActiveColor:(NSColor *)activeColor {
    self = [super initWithFrame:NSMakeRect(0, 0, 30, 30)];
    if (self) {
        _activeColor = activeColor;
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
    NSRect bounds = NSInsetRect(self.bounds, 1.25, 1.25);
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:bounds];

    NSColor *idleColor = [[NSColor tertiaryLabelColor] colorWithAlphaComponent:0.45];
    NSColor *litColor = _activeColor ?: [NSColor systemGreenColor];
    NSColor *fillColor = [idleColor blendedColorWithFraction:_intensity ofColor:litColor] ?: idleColor;

    [fillColor setFill];
    [circle fill];

    if (_intensity > 0.1) {
        NSColor *ringColor = [litColor colorWithAlphaComponent:0.5 * _intensity];
        [ringColor setStroke];
        circle.lineWidth = 1.25;
        [circle stroke];
    } else {
        [[[NSColor separatorColor] colorWithAlphaComponent:0.6] setStroke];
        circle.lineWidth = 1.0;
        [circle stroke];
    }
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
    NSButton *_uiButton;
    NSSlider *_volumeSlider;
    VUMeterView *_vuMeter;
    NSTextField *_volumeLabel;
    NSButton *_removeButton;
}

- (instancetype)initWithSlot:(SynthSlot *)slot {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _slot = slot;
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;
        self.layer.borderWidth = 1.0;
        [self updateLayerColors];
        [self buildSubviews];
        [self refreshUIState];
    }
    return self;
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateLayerColors];
}

- (void)updateLayerColors {
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = [NSColor controlBackgroundColor].CGColor;
        self.layer.borderColor = [[NSColor separatorColor] colorWithAlphaComponent:0.75].CGColor;
    }];
}

- (void)buildSubviews {
    _midiInLED = [[MIDIActivityLEDView alloc] initWithActiveColor:[NSColor systemGreenColor]];
    _midiInLED.toolTip = @"MIDI Input Activity";

    _midiOutLED = [[MIDIActivityLEDView alloc] initWithActiveColor:[NSColor systemOrangeColor]];
    _midiOutLED.toolTip = @"MIDI Output Activity";

    _ledStack = [NSStackView stackViewWithViews:@[_midiInLED, _midiOutLED]];
    _ledStack.translatesAutoresizingMaskIntoConstraints = NO;
    _ledStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _ledStack.alignment = NSLayoutAttributeCenterX;
    _ledStack.spacing = 5.0;
    _ledStack.detachesHiddenViews = YES;

    _nameField = [NSTextField textFieldWithString:_slot.displayName];
    _nameField.translatesAutoresizingMaskIntoConstraints = NO;
    _nameField.bordered = NO;
    _nameField.drawsBackground = NO;
    _nameField.editable = YES;
    _nameField.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightSemibold];
    _nameField.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameField.delegate = self;
    _nameField.toolTip = @"Click to rename slot and its virtual CoreMIDI port(s)";

    _subtitleLabel = [NSTextField labelWithString:@""];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightRegular];
    _subtitleLabel.textColor = [NSColor secondaryLabelColor];
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _uiButton = [NSButton buttonWithTitle:@"UI" target:self action:@selector(uiButtonClicked:)];
    _uiButton.translatesAutoresizingMaskIntoConstraints = NO;
    _uiButton.bezelStyle = NSBezelStyleRounded;
    _uiButton.controlSize = NSControlSizeRegular;
    _uiButton.toolTip = @"Toggle Plugin Editor Window";

    _volumeSlider = [NSSlider sliderWithValue:_slot.volume
                                     minValue:0.0
                                     maxValue:1.5
                                       target:self
                                       action:@selector(volumeSliderChanged:)];
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeSlider.continuous = YES;
    _volumeSlider.controlSize = NSControlSizeSmall;
    _volumeSlider.toolTip = @"Slot Volume";

    _vuMeter = [[VUMeterView alloc] initWithMode:VUMeterModeSingle];
    _vuMeter.toolTip = @"Slot Output Level (Post-Fader, Stereo L/R)";

    _volumeLabel = [NSTextField labelWithString:formatGainDB(_slot.volume)];
    _volumeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeLabel.font = [NSFont monospacedDigitSystemFontOfSize:11.0 weight:NSFontWeightRegular];
    _volumeLabel.textColor = [NSColor secondaryLabelColor];
    _volumeLabel.alignment = NSTextAlignmentRight;

    NSImage *removeImg = [NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Remove Synth"];
    if (removeImg) {
        _removeButton = [NSButton buttonWithImage:removeImg target:self action:@selector(removeButtonClicked:)];
    } else {
        _removeButton = [NSButton buttonWithTitle:@"✕" target:self action:@selector(removeButtonClicked:)];
    }
    _removeButton.translatesAutoresizingMaskIntoConstraints = NO;
    _removeButton.bezelStyle = NSBezelStyleRounded;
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

        [_midiInLED.widthAnchor constraintEqualToConstant:10.0],
        [_midiInLED.heightAnchor constraintEqualToConstant:10.0],
        [_midiOutLED.widthAnchor constraintEqualToConstant:10.0],
        [_midiOutLED.heightAnchor constraintEqualToConstant:10.0],

        [_ledStack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14.0],
        [_ledStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_ledStack.widthAnchor constraintEqualToConstant:12.0],

        [_nameField.leadingAnchor constraintEqualToAnchor:_ledStack.trailingAnchor constant:10.0],
        [_nameField.topAnchor constraintEqualToAnchor:self.topAnchor constant:10.0],
        [_nameField.trailingAnchor constraintLessThanOrEqualToAnchor:_uiButton.leadingAnchor constant:-12.0],

        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_nameField.leadingAnchor],
        [_subtitleLabel.topAnchor constraintEqualToAnchor:_nameField.bottomAnchor constant:2.0],
        [_subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_uiButton.leadingAnchor constant:-12.0],

        [_uiButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_uiButton.trailingAnchor constraintEqualToAnchor:_volumeSlider.leadingAnchor constant:-12.0],
        [_uiButton.widthAnchor constraintEqualToConstant:52.0],

        [_volumeSlider.topAnchor constraintEqualToAnchor:self.topAnchor constant:13.0],
        [_volumeSlider.trailingAnchor constraintEqualToAnchor:_volumeLabel.leadingAnchor constant:-8.0],
        [_volumeSlider.widthAnchor constraintEqualToConstant:120.0],

        [_vuMeter.topAnchor constraintEqualToAnchor:_volumeSlider.bottomAnchor constant:4.0],
        [_vuMeter.leadingAnchor constraintEqualToAnchor:_volumeSlider.leadingAnchor],
        [_vuMeter.trailingAnchor constraintEqualToAnchor:_volumeSlider.trailingAnchor],
        [_vuMeter.heightAnchor constraintEqualToConstant:11.0],

        [_volumeLabel.centerYAnchor constraintEqualToAnchor:_volumeSlider.centerYAnchor],
        [_volumeLabel.trailingAnchor constraintEqualToAnchor:_removeButton.leadingAnchor constant:-10.0],
        [_volumeLabel.widthAnchor constraintEqualToConstant:56.0],

        [_removeButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_removeButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12.0],
        [_removeButton.widthAnchor constraintEqualToConstant:30.0],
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
            _uiButton.contentTintColor = [NSColor controlAccentColor];
            _uiButton.title = @"UI ●";
            break;
        case SynthSlotPluginUIStateHidden:
            _uiButton.contentTintColor = nil;
            _uiButton.title = @"UI ○";
            break;
        case SynthSlotPluginUIStateNone:
        default:
            _uiButton.contentTintColor = nil;
            _uiButton.title = @"UI";
            break;
    }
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
