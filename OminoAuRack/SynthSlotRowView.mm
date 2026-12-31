#import "SynthSlotRowView.h"
#import "MIDIActivityView.h"
#import "Theme.h"
#import "VUMeterView.h"
#include <cmath>

static const CGFloat kHideKeysRowWidthThreshold     = 620.0;
static const CGFloat kHideChannelsRowWidthThreshold = 490.0;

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
    NSStackView *_activityStack;
    MIDIChannelGridView *_channelGrid;
    NSLayoutConstraint *_activityLeadingConstraint;
    NSLayoutConstraint *_activityWidthConstraint;
    NSSlider *_volumeSlider;
    VUMeterView *_vuMeter;
    NSTextField *_volumeLabel;
    ThemedFlatButton *_removeButton;
    NSString *_loadingTitle;
    NSString *_loadingSubtitle;
    float _loadingVolume;
}

- (instancetype)initWithSlot:(SynthSlot *)slot {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _slot = slot;
        _isLoadingPlaceholder = NO;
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

- (instancetype)initWithLoadingTitle:(NSString *)title
                            subtitle:(NSString *)subtitle
                              volume:(float)volume {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _slot = nil;
        _isLoadingPlaceholder = YES;
        _loadingTitle = [title copy] ?: @"Synth";
        _loadingSubtitle = [subtitle copy] ?: @"Loading…";
        _loadingVolume = MAX(0.0f, MIN(volume, 1.5f));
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

- (void)setQwertyFocused:(BOOL)qwertyFocused {
    if (_qwertyFocused != qwertyFocused) {
        _qwertyFocused = qwertyFocused;
        [self updateBorderStyle];
    }
}

- (void)updateBorderStyle {
    ThemeManager *theme = [ThemeManager shared];
    if (_isLoadingPlaceholder) {
        self.layer.borderWidth = 1.0;
        self.layer.borderColor = [theme colorForKey:@"slotLoadingBorder"].CGColor;
        return;
    }
    self.layer.borderWidth = _qwertyFocused ? 1.5 : 1.0;
    self.layer.borderColor = [theme colorForKey:(_qwertyFocused ? @"buttonActiveBorder" : @"slotBorder")].CGColor;
}

- (void)applyTheme {
    ThemeManager *theme = [ThemeManager shared];
    self.layer.cornerRadius = [theme metricForKey:@"slotCornerRadius" defaultValue:1.0];
    self.layer.backgroundColor = [theme colorForKey:(_isLoadingPlaceholder ? @"slotLoadingBg" : @"slotBg")].CGColor;
    [self updateBorderStyle];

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
    [_channelGrid setNeedsDisplay:YES];
    [_keyGrid setNeedsDisplay:YES];
    [_uiButton setNeedsDisplay:YES];
    [_removeButton setNeedsDisplay:YES];
    [_volumeSlider setNeedsDisplay:YES];
    [_vuMeter setNeedsDisplay:YES];
}

- (void)layout {
    [self updateResponsiveActivityVisibility];
    [super layout];
}

- (void)updateResponsiveActivityVisibility {
    CGFloat rowWidth = NSWidth(self.bounds);
    if (rowWidth <= 1.0) {
        return;
    }
    BOOL hideKeys = (rowWidth < kHideKeysRowWidthThreshold);
    BOOL hideChannels = (rowWidth < kHideChannelsRowWidthThreshold);

    if (_keyGrid.hidden != hideKeys) {
        _keyGrid.hidden = hideKeys;
    }
    if (_channelGrid.hidden != hideChannels) {
        _channelGrid.hidden = hideChannels;
    }

    BOOL hideAll = hideKeys && hideChannels;
    if (_activityStack.hidden != hideAll) {
        _activityStack.hidden = hideAll;
    }
    CGFloat targetWidth = hideAll ? 0.0 : (hideKeys ? 30.0 : (30.0 + 8.0 + 126.0));
    if (std::fabs(_activityWidthConstraint.constant - targetWidth) > 0.5) {
        _activityWidthConstraint.constant = targetWidth;
    }
    CGFloat targetLeading = hideAll ? 0.0 : 12.0;
    if (std::fabs(_activityLeadingConstraint.constant - targetLeading) > 0.5) {
        _activityLeadingConstraint.constant = targetLeading;
    }
}

- (void)buildSubviews {
    _midiInLED = [[MIDIActivityLEDView alloc] init];
    _midiInLED.toolTip = @"MIDI Input Activity (Green: Note, Amber: Control, Blue: SysEx)";

    _midiOutLED = [[MIDIActivityLEDView alloc] init];
    _midiOutLED.toolTip = @"MIDI Output Activity (Green: Note, Amber: Control, Blue: SysEx)";

    _ledStack = [NSStackView stackViewWithViews:@[_midiInLED, _midiOutLED]];
    _ledStack.translatesAutoresizingMaskIntoConstraints = NO;
    _ledStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _ledStack.alignment = NSLayoutAttributeCenterX;
    _ledStack.spacing = 4.0;
    _ledStack.detachesHiddenViews = YES;

    _nameField = [NSTextField textFieldWithString:(_slot ? _slot.displayName : (_loadingTitle ?: @"Synth"))];
    _nameField.translatesAutoresizingMaskIntoConstraints = NO;
    _nameField.bordered = NO;
    _nameField.drawsBackground = NO;
    _nameField.editable = !_isLoadingPlaceholder;
    _nameField.usesSingleLineMode = YES;
    _nameField.cell.scrollable = YES;
    _nameField.lineBreakMode = NSLineBreakByTruncatingTail;
    _nameField.delegate = self;
    _nameField.toolTip = _isLoadingPlaceholder ? @"Loading Audio Unit…" : @"Click to rename the MIDI port(s)";

    _subtitleLabel = [NSTextField labelWithString:@""];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

    _uiButton = [[ThemedFlatButton alloc] initWithFrame:NSZeroRect];
    _uiButton.title = @"UI";
    _uiButton.enabled = !_isLoadingPlaceholder;
    _uiButton.target = self;
    _uiButton.action = @selector(uiButtonClicked:);
    _uiButton.toolTip = @"Toggle Plugin Editor Window";

    _channelGrid = [[MIDIChannelGridView alloc] init];
    _channelGrid.toolTip = @"Active MIDI Input Channels (0x00 top-left .. 0x0F bottom-right)";

    _keyGrid = [[MIDIKeyGridView alloc] init];
    _keyGrid.interactive = !_isLoadingPlaceholder;
    _keyGrid.toolTip = @"Active MIDI Input Keys (32..95 bottom-right upward; dark square = Middle C)";

    _activityStack = [NSStackView stackViewWithViews:@[_channelGrid, _keyGrid]];
    _activityStack.translatesAutoresizingMaskIntoConstraints = NO;
    _activityStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    _activityStack.alignment = NSLayoutAttributeCenterY;
    _activityStack.spacing = 8.0;
    _activityStack.detachesHiddenViews = YES;

    float initialVolume = _slot ? _slot.volume : _loadingVolume;
    _volumeSlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    _volumeSlider.cell = [[ThemedSliderCell alloc] init];
    _volumeSlider.minValue = 0.0;
    _volumeSlider.maxValue = 1.5;
    _volumeSlider.floatValue = initialVolume;
    _volumeSlider.enabled = !_isLoadingPlaceholder;
    _volumeSlider.target = self;
    _volumeSlider.action = @selector(volumeSliderChanged:);
    _volumeSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeSlider.continuous = YES;
    _volumeSlider.controlSize = NSControlSizeSmall;
    _volumeSlider.toolTip = @"Slot Volume";

    _vuMeter = [[VUMeterView alloc] initWithMode:VUMeterModeSingle];
    _vuMeter.toolTip = @"Slot Output Level (Post-Fader, Stereo L/R)";

    _volumeLabel = [NSTextField labelWithString:formatGainDB(initialVolume)];
    _volumeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _volumeLabel.alignment = NSTextAlignmentRight;

    _removeButton = [[ThemedFlatButton alloc] initWithFrame:NSZeroRect];
    _removeButton.title = @"✕";
    _removeButton.isDangerButton = YES;
    _removeButton.enabled = !_isLoadingPlaceholder;
    _removeButton.target = self;
    _removeButton.action = @selector(removeButtonClicked:);
    _removeButton.toolTip = @"Remove Synth Slot";

    [self addSubview:_ledStack];
    [self addSubview:_nameField];
    [self addSubview:_subtitleLabel];
    [self addSubview:_uiButton];
    [self addSubview:_activityStack];
    [self addSubview:_volumeSlider];
    [self addSubview:_vuMeter];
    [self addSubview:_volumeLabel];
    [self addSubview:_removeButton];

    [_nameField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_subtitleLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_nameField setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_subtitleLabel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_activityStack setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];

    _activityLeadingConstraint = [_activityStack.leadingAnchor constraintEqualToAnchor:_uiButton.trailingAnchor constant:12.0];
    _activityWidthConstraint = [_activityStack.widthAnchor constraintEqualToConstant:(30.0 + 8.0 + 126.0)];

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
        [_uiButton.widthAnchor constraintEqualToConstant:48.0],
        [_uiButton.heightAnchor constraintEqualToConstant:24.0],

        _activityLeadingConstraint,
        _activityWidthConstraint,
        [_activityStack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_activityStack.trailingAnchor constraintEqualToAnchor:_volumeSlider.leadingAnchor constant:-12.0],
        [_channelGrid.widthAnchor constraintEqualToConstant:30.0],
        [_channelGrid.heightAnchor constraintEqualToConstant:30.0],
        [_keyGrid.widthAnchor constraintEqualToConstant:126.0],
        [_keyGrid.heightAnchor constraintEqualToConstant:30.0],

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
    if (_isLoadingPlaceholder || !_slot) {
        _nameField.stringValue = _loadingTitle ?: @"Synth";
        _subtitleLabel.stringValue = _loadingSubtitle ?: @"Loading…";
        _midiOutLED.hidden = YES;
        _volumeSlider.floatValue = _loadingVolume;
        _volumeLabel.stringValue = formatGainDB(_loadingVolume);
        _uiButton.activeState = NO;
        _uiButton.title = @"UI";
        [_uiButton setNeedsDisplay:YES];
        return;
    }

    _nameField.stringValue = _slot.displayName;
    BOOL hasOut = _slot.midiEndpoint.hasMIDIOutput;
    _midiOutLED.hidden = !hasOut;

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
    if (_isLoadingPlaceholder || !_slot) {
        return;
    }
    if (_slot.midiEndpoint) {
        MIDIActivitySnapshot inSnap = [_slot.midiEndpoint inputActivitySnapshot];
        _midiInLED.activityState = inSnap.summary;
        [_channelGrid updateWithChannels:inSnap.channels];
        [_keyGrid updateWithKeys:inSnap.keys];

        if (_slot.midiEndpoint.hasMIDIOutput) {
            MIDIActivitySnapshot outSnap = [_slot.midiEndpoint outputActivitySnapshot];
            _midiOutLED.activityState = outSnap.summary;
        }
    } else {
        _midiInLED.activityState = {MIDIActivityKindNone, 0.0f};
        _midiOutLED.activityState = {MIDIActivityKindNone, 0.0f};
        [_channelGrid reset];
        [_keyGrid reset];
    }
}

- (void)updateVUMeter {
    if (_isLoadingPlaceholder || !_slot) {
        return;
    }
    AudioLevelSnapshot snap = [_slot.levelMeter currentSnapshot];
    [_vuMeter updateWithLeftLevel:snap.leftRMS
                       rightLevel:snap.rightRMS
                         leftPeak:snap.leftPeak
                        rightPeak:snap.rightPeak];
}

- (void)uiButtonClicked:(id)sender {
    (void)sender;
    if (_slot && self.onToggleUI) {
        self.onToggleUI(_slot);
    }
}

- (void)volumeSliderChanged:(id)sender {
    (void)sender;
    if (!_slot) {
        return;
    }
    float vol = _volumeSlider.floatValue;
    _volumeLabel.stringValue = formatGainDB(vol);
    if (self.onVolumeChanged) {
        self.onVolumeChanged(_slot, vol);
    }
}

- (void)removeButtonClicked:(id)sender {
    (void)sender;
    if (_slot && self.onRemove) {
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
