#import "MainWindowController.h"
#import "LocalMIDIInputController.h"
#import "SynthSlotRowView.h"
#import "Theme.h"
#import "VUMeterView.h"
#include <cmath>

@protocol RackWindowInputDelegate <NSObject>
- (void)rackWindow:(NSWindow *)window interactedWithRow:(nullable SynthSlotRowView *)row;
- (void)rackWindow:(NSWindow *)window strumMouseDown:(NSEvent *)event;
- (void)rackWindow:(NSWindow *)window strumMouseDragged:(NSEvent *)event;
- (void)rackWindow:(NSWindow *)window strumMouseUp:(NSEvent *)event;
- (BOOL)rackWindow:(NSWindow *)window handleKeyDown:(NSEvent *)event;
- (BOOL)rackWindow:(NSWindow *)window handleKeyUp:(NSEvent *)event;
- (void)rackWindow:(NSWindow *)window modifierFlagsChanged:(NSEvent *)event;
@end

static BOOL isInteractiveControlView(NSView * _Nullable view) {
    NSView *cur = view;
    while (cur != nil) {
        if ([cur isKindOfClass:[NSButton class]] ||
            [cur isKindOfClass:[NSSlider class]] ||
            [cur isKindOfClass:[NSPopUpButton class]] ||
            [cur isKindOfClass:[NSScroller class]] ||
            [cur isKindOfClass:[NSTextView class]]) {
            return YES;
        }
        if ([cur isKindOfClass:[NSTextField class]]) {
            NSTextField *tf = (NSTextField *)cur;
            if (tf.isEditable || tf.isSelectable) {
                return YES;
            }
        }
        cur = cur.superview;
    }
    return NO;
}

static SynthSlotRowView * _Nullable enclosingSlotRowView(NSView * _Nullable view) {
    NSView *cur = view;
    while (cur != nil) {
        if ([cur isKindOfClass:[SynthSlotRowView class]]) {
            return (SynthSlotRowView *)cur;
        }
        cur = cur.superview;
    }
    return nil;
}

@interface RackWindow : NSWindow
@property (nonatomic, weak, nullable) id<RackWindowInputDelegate> inputDelegate;
- (void)cancelStrumTracking;
@end

@implementation RackWindow {
    BOOL _trackingStrumDrag;
}

- (void)sendEvent:(NSEvent *)event {
    if (event.type == NSEventTypeFlagsChanged) {
        [self.inputDelegate rackWindow:self modifierFlagsChanged:event];
        [super sendEvent:event];
        return;
    }

    if (event.type == NSEventTypeKeyDown) {
        if ([self.inputDelegate rackWindow:self handleKeyDown:event]) {
            return;
        }
        [super sendEvent:event];
        return;
    }

    if (event.type == NSEventTypeKeyUp) {
        if ([self.inputDelegate rackWindow:self handleKeyUp:event]) {
            return;
        }
        [super sendEvent:event];
        return;
    }

    if (event.type == NSEventTypeLeftMouseDown) {
        if ([self.firstResponder isKindOfClass:[NSTextView class]]) {
            NSTextView *editor = (NSTextView *)self.firstResponder;
            NSView *hitView = [self.contentView hitTest:event.locationInWindow];
            NSView *ownerView = [editor.delegate isKindOfClass:[NSView class]] ? (NSView *)editor.delegate : nil;
            BOOL clickedInsideEditor = (hitView != nil) &&
                ([hitView isDescendantOf:editor] || (ownerView != nil && [hitView isDescendantOf:ownerView]));
            if (!clickedInsideEditor) {
                [self makeFirstResponder:nil];
            }
        }

        // Track last-interacted slot for Qwerty Play (clicking outside all slots clears focus).
        // Start a rack-wide strum drag if the click lands on any non-control area inside content.
        NSRect safeContent = NSInsetRect(self.contentView.frame, 3.0, 3.0);
        if (NSPointInRect(event.locationInWindow, safeContent)) {
            NSView *hit = [self.contentView hitTest:event.locationInWindow];
            [self.inputDelegate rackWindow:self interactedWithRow:enclosingSlotRowView(hit)];
            if (!isInteractiveControlView(hit)) {
                if (!self.isKeyWindow) {
                    [self makeKeyAndOrderFront:nil];
                }
                _trackingStrumDrag = YES;
                [self.inputDelegate rackWindow:self strumMouseDown:event];
                return;
            }
        }
    } else if (event.type == NSEventTypeLeftMouseDragged && _trackingStrumDrag) {
        [self.inputDelegate rackWindow:self strumMouseDragged:event];
        return;
    } else if (event.type == NSEventTypeLeftMouseUp && _trackingStrumDrag) {
        _trackingStrumDrag = NO;
        [self.inputDelegate rackWindow:self strumMouseUp:event];
        return;
    }

    [super sendEvent:event];
}

- (void)cancelStrumTracking {
    _trackingStrumDrag = NO;
}

@end

@interface FlippedDocumentView : NSView
@property (nonatomic, weak) NSView *contentStackView;
@end

@implementation FlippedDocumentView
- (BOOL)isFlipped {
    return YES;
}
- (void)layout {
    [super layout];
    if (self.contentStackView && self.superview) {
        CGFloat width = NSWidth(self.superview.bounds);
        CGFloat minHeight = NSHeight(self.superview.bounds);
        CGFloat contentHeight = self.contentStackView.fittingSize.height;
        CGFloat targetHeight = MAX(minHeight, contentHeight);
        if (std::fabs(NSWidth(self.frame) - width) > 0.5 || std::fabs(NSHeight(self.frame) - targetHeight) > 0.5) {
            self.frame = NSMakeRect(0, 0, width, targetHeight);
        }
    }
}
@end

static NSString *formatMasterDB(float linearGain) {
    if (linearGain <= 0.0001f) {
        return @"-∞ dB";
    }
    float db = 20.0f * std::log10(linearGain);
    return [NSString stringWithFormat:@"%+.1f dB", db];
}

@interface MainWindowController () <RackWindowInputDelegate>
@end

@implementation MainWindowController {
    NSView *_headerBar;
    NSTextField *_outputTitle;
    NSPopUpButton *_outputDevicePopup;
    NSButton *_hogModeCheckbox;
    NSPopUpButton *_addSynthPopup;
    NSTextField *_masterTitle;
    NSSlider *_masterGainSlider;
    VUMeterView *_masterVUMeter;
    NSTextField *_masterGainLabel;
    NSTextField *_statusLabel;

    NSView *_rackWellContainer;
    NSScrollView *_scrollView;
    FlippedDocumentView *_documentView;
    NSStackView *_rackStackView;
    NSTextField *_emptyStateLabel;

    NSArray<AudioOutputDeviceInfo *> *_cachedDevices;
    NSMutableArray<SynthSlotRowView *> *_rowViews;
    NSTimer *_midiActivityTimer;
    LocalMIDIInputController *_localMIDIInput;
    BOOL _applyingSavedWindowFrame;
}

- (instancetype)initWithEngine:(AudioGraphEngine *)engine rackDocument:(RackDocument *)rackDocument {
    NSWindowStyleMask style = NSWindowStyleMaskTitled
                            | NSWindowStyleMaskClosable
                            | NSWindowStyleMaskMiniaturizable
                            | NSWindowStyleMaskResizable;
    RackWindow *window = [[RackWindow alloc] initWithContentRect:NSMakeRect(0, 0, 760, 500)
                                                       styleMask:style
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
    window.title = @"OminoAuRack";
    window.minSize = NSMakeSize(500, 340);
    window.titlebarAppearsTransparent = YES;
    [window center];

    self = [super initWithWindow:window];
    if (self) {
        _engine = engine;
        _rackDocument = rackDocument;
        _rowViews = [NSMutableArray array];
        _cachedDevices = @[];

        window.delegate = self;
        window.inputDelegate = self;

        if (!_rackDocument.hasMainWindowFrame) {
            _rackDocument.mainWindowFrame = window.frame;
        }

        [self buildUI];
        _localMIDIInput = [[LocalMIDIInputController alloc] initWithWindow:window
                                                                scrollView:_scrollView
                                                                  rowViews:_rowViews];
        [self applyTheme];
        [self wireEngineCallbacks];
        [self reloadAllUI];
        [self startActivityTimer];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(applyTheme)
                                                     name:OminoThemeDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [_localMIDIInput endAllInteraction];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_midiActivityTimer invalidate];
}

- (void)applyTheme {
    ThemeManager *theme = [ThemeManager shared];

    self.window.appearance = theme.preferDarkAppearance
        ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
        : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    self.window.backgroundColor = [theme colorForKey:@"windowBg"];

    NSView *content = self.window.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = [theme colorForKey:@"windowBg"].CGColor;

    _headerBar.wantsLayer = YES;
    _headerBar.layer.backgroundColor = [theme colorForKey:@"headerBg"].CGColor;

    _rackWellContainer.wantsLayer = YES;
    _rackWellContainer.layer.backgroundColor = [theme colorForKey:@"rackWellBg"].CGColor;
    _rackWellContainer.layer.borderColor = [theme colorForKey:@"rackWellBorder"].CGColor;
    _rackWellContainer.layer.borderWidth = 1.0;
    _rackWellContainer.layer.cornerRadius = [theme metricForKey:@"rackWellCornerRadius" defaultValue:1.0];

    _outputTitle.font = [theme fontOfSize:12.0 weight:NSFontWeightMedium];
    _outputTitle.textColor = [theme colorForKey:@"textSecondary"];

    _masterTitle.font = [theme fontOfSize:12.0 weight:NSFontWeightMedium];
    _masterTitle.textColor = [theme colorForKey:@"textSecondary"];

    _hogModeCheckbox.font = [theme fontOfSize:12.0 weight:NSFontWeightRegular];

    _masterGainLabel.font = [theme monoDigitsFontOfSize:11.0 weight:NSFontWeightMedium];
    _masterGainLabel.textColor = [theme colorForKey:@"textSecondary"];

    _statusLabel.font = [theme fontOfSize:11.0 weight:NSFontWeightRegular];
    _statusLabel.textColor = [theme colorForKey:@"textMuted"];

    _emptyStateLabel.font = [theme fontOfSize:13.0 weight:NSFontWeightRegular];
    _emptyStateLabel.textColor = [theme colorForKey:@"textMuted"];

    [_masterGainSlider setNeedsDisplay:YES];
    [_masterVUMeter setNeedsDisplay:YES];
}

- (void)wireEngineCallbacks {
    __weak MainWindowController *weakSelf = self;
    _engine.onSlotsChanged = ^{
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf rebuildRackRows];
        [strongSelf updateStatusLabel];
        [strongSelf.rackDocument scheduleAutoSaveForEngine:strongSelf.engine];
    };

    _engine.onAudioDevicesChanged = ^{
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf reloadOutputDevicePopup];
        [strongSelf refreshMasterControls];
    };

    _engine.onEngineStateChanged = ^{
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf refreshMasterControls];
        [strongSelf updateStatusLabel];
    };

    _rackDocument.onRestoreProgressChanged = ^{
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf rebuildRackRows];
        [strongSelf updateStatusLabel];
        [strongSelf updateWindowTitle];
        [strongSelf->_rackWellContainer displayIfNeeded];
    };

    _rackDocument.onMainWindowFrameLoaded = ^(NSRect frame) {
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf applySavedMainWindowFrame:frame];
    };
}

- (void)applySavedMainWindowFrame:(NSRect)savedFrame {
    NSMutableArray<NSValue *> *visibleRects = [NSMutableArray array];
    NSScreen *mainScreen = [NSScreen mainScreen];
    if (mainScreen) {
        [visibleRects addObject:[NSValue valueWithRect:mainScreen.visibleFrame]];
    }
    for (NSScreen *s in [NSScreen screens]) {
        if (s != mainScreen) {
            [visibleRects addObject:[NSValue valueWithRect:s.visibleFrame]];
        }
    }

    NSRect clamped = OminoSanitizedWindowFrame(savedFrame, visibleRects, self.window.minSize);
    if (NSIsEmptyRect(clamped)) {
        return;
    }

    _applyingSavedWindowFrame = YES;
    [self.window setFrame:clamped display:YES];
    _applyingSavedWindowFrame = NO;
    _rackDocument.mainWindowFrame = self.window.frame;
}

- (void)buildUI {
    NSView *content = self.window.contentView;

    // --- Master Header Bar ---
    _headerBar = [[NSView alloc] initWithFrame:NSZeroRect];
    _headerBar.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_headerBar];

    _outputTitle = [NSTextField labelWithString:@"Send To:"];
    _outputTitle.translatesAutoresizingMaskIntoConstraints = NO;

    _outputDevicePopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    _outputDevicePopup.translatesAutoresizingMaskIntoConstraints = NO;
    _outputDevicePopup.target = self;
    _outputDevicePopup.action = @selector(outputDeviceChanged:);
    _outputDevicePopup.toolTip = @"Select CoreAudio Output Device";

    _hogModeCheckbox = [NSButton checkboxWithTitle:@"Mute other apps" target:self action:@selector(hogModeToggled:)];
    _hogModeCheckbox.translatesAutoresizingMaskIntoConstraints = NO;
    _hogModeCheckbox.toolTip = @"Exclusive access on this output device via CoreAudio Hog Mode; other app audio is blocked or routed elsewhere";

    _addSynthPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    _addSynthPopup.translatesAutoresizingMaskIntoConstraints = NO;
    _addSynthPopup.menu.delegate = self;
    _addSynthPopup.toolTip = @"Instantiate an installed Audio Unit Synthesizer (aumu)";
    [_addSynthPopup addItemWithTitle:@"+ Add Synth"];

    _masterTitle = [NSTextField labelWithString:@"Master:"];
    _masterTitle.translatesAutoresizingMaskIntoConstraints = NO;

    _masterGainSlider = [[NSSlider alloc] initWithFrame:NSZeroRect];
    _masterGainSlider.cell = [[ThemedSliderCell alloc] init];
    _masterGainSlider.minValue = 0.0;
    _masterGainSlider.maxValue = 1.5;
    _masterGainSlider.floatValue = _engine.masterGain;
    _masterGainSlider.target = self;
    _masterGainSlider.action = @selector(masterGainChanged:);
    _masterGainSlider.translatesAutoresizingMaskIntoConstraints = NO;
    _masterGainSlider.continuous = YES;
    _masterGainSlider.controlSize = NSControlSizeSmall;
    _masterGainSlider.toolTip = @"Master Gain (before Peak Limiter)";

    _masterVUMeter = [[VUMeterView alloc] initWithMode:VUMeterModePrePost];
    _masterVUMeter.toolTip = @"Master Output Level (Stereo L/R, Pre & Post Peak Limiter)";

    _masterGainLabel = [NSTextField labelWithString:formatMasterDB(_engine.masterGain)];
    _masterGainLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _masterGainLabel.alignment = NSTextAlignmentRight;

    _statusLabel = [NSTextField labelWithString:@""];
    _statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusLabel.alignment = NSTextAlignmentRight;
    _statusLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [_statusLabel setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    [_headerBar addSubview:_outputTitle];
    [_headerBar addSubview:_outputDevicePopup];
    [_headerBar addSubview:_hogModeCheckbox];
    [_headerBar addSubview:_addSynthPopup];
    [_headerBar addSubview:_masterTitle];
    [_headerBar addSubview:_masterGainSlider];
    [_headerBar addSubview:_masterVUMeter];
    [_headerBar addSubview:_masterGainLabel];
    [_headerBar addSubview:_statusLabel];

    // --- Recessed Scrollable Rack Well ---
    _rackWellContainer = [[NSView alloc] initWithFrame:NSZeroRect];
    _rackWellContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_rackWellContainer];

    _scrollView = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    _scrollView.hasVerticalScroller = YES;
    _scrollView.drawsBackground = NO;
    _scrollView.borderType = NSNoBorder;
    _scrollView.automaticallyAdjustsContentInsets = NO;

    _documentView = [[FlippedDocumentView alloc] initWithFrame:NSMakeRect(0, 0, 760, 400)];
    _documentView.translatesAutoresizingMaskIntoConstraints = YES;
    _documentView.autoresizingMask = NSViewWidthSizable;

    _rackStackView = [[NSStackView alloc] initWithFrame:NSZeroRect];
    _rackStackView.translatesAutoresizingMaskIntoConstraints = NO;
    _rackStackView.orientation = NSUserInterfaceLayoutOrientationVertical;
    _rackStackView.alignment = NSLayoutAttributeLeading;
    _rackStackView.spacing = 6.0;
    _rackStackView.edgeInsets = NSEdgeInsetsMake(10, 10, 10, 10);

    _documentView.contentStackView = _rackStackView;
    [_documentView addSubview:_rackStackView];
    _scrollView.documentView = _documentView;
    [_rackWellContainer addSubview:_scrollView];

    _emptyStateLabel = [NSTextField labelWithString:@"No synthesizers loaded.\nClick \"+ Add Synth\" to instantiate an Audio Unit instrument."];
    _emptyStateLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _emptyStateLabel.alignment = NSTextAlignmentCenter;
    _emptyStateLabel.maximumNumberOfLines = 2;
    [_rackWellContainer addSubview:_emptyStateLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_headerBar.topAnchor constraintEqualToAnchor:content.topAnchor],
        [_headerBar.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [_headerBar.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [_headerBar.heightAnchor constraintEqualToConstant:92.0],

        // Row 1: Output Device, Hog Mode, + Add Synth
        [_outputTitle.leadingAnchor constraintEqualToAnchor:_headerBar.leadingAnchor constant:14.0],
        [_outputTitle.topAnchor constraintEqualToAnchor:_headerBar.topAnchor constant:12.0],

        [_outputDevicePopup.leadingAnchor constraintEqualToAnchor:_outputTitle.trailingAnchor constant:8.0],
        [_outputDevicePopup.centerYAnchor constraintEqualToAnchor:_outputTitle.centerYAnchor],
        [_outputDevicePopup.widthAnchor constraintGreaterThanOrEqualToConstant:150.0],
        [_outputDevicePopup.widthAnchor constraintLessThanOrEqualToConstant:340.0],

        [_hogModeCheckbox.leadingAnchor constraintEqualToAnchor:_outputDevicePopup.trailingAnchor constant:12.0],
        [_hogModeCheckbox.centerYAnchor constraintEqualToAnchor:_outputTitle.centerYAnchor],

        [_addSynthPopup.trailingAnchor constraintEqualToAnchor:_headerBar.trailingAnchor constant:-14.0],
        [_addSynthPopup.centerYAnchor constraintEqualToAnchor:_outputTitle.centerYAnchor],
        [_addSynthPopup.leadingAnchor constraintGreaterThanOrEqualToAnchor:_hogModeCheckbox.trailingAnchor constant:12.0],

        // Row 2: Master Gain + VU + Status
        [_masterTitle.leadingAnchor constraintEqualToAnchor:_headerBar.leadingAnchor constant:14.0],
        [_masterTitle.topAnchor constraintEqualToAnchor:_outputTitle.bottomAnchor constant:20.0],

        [_masterGainSlider.leadingAnchor constraintEqualToAnchor:_masterTitle.trailingAnchor constant:12.0],
        [_masterGainSlider.centerYAnchor constraintEqualToAnchor:_masterTitle.centerYAnchor],
        [_masterGainSlider.widthAnchor constraintEqualToConstant:180.0],
        [_masterGainSlider.heightAnchor constraintEqualToConstant:16.0],

        [_masterVUMeter.topAnchor constraintEqualToAnchor:_masterGainSlider.bottomAnchor constant:4.0],
        [_masterVUMeter.leadingAnchor constraintEqualToAnchor:_masterGainSlider.leadingAnchor],
        [_masterVUMeter.trailingAnchor constraintEqualToAnchor:_masterGainSlider.trailingAnchor],
        [_masterVUMeter.heightAnchor constraintEqualToConstant:11.0],

        [_masterGainLabel.leadingAnchor constraintEqualToAnchor:_masterGainSlider.trailingAnchor constant:8.0],
        [_masterGainLabel.centerYAnchor constraintEqualToAnchor:_masterTitle.centerYAnchor],
        [_masterGainLabel.widthAnchor constraintEqualToConstant:58.0],

        [_statusLabel.trailingAnchor constraintEqualToAnchor:_headerBar.trailingAnchor constant:-14.0],
        [_statusLabel.centerYAnchor constraintEqualToAnchor:_masterTitle.centerYAnchor],
        [_statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_masterGainLabel.trailingAnchor constant:12.0],

        // Recessed Rack Well framed inside architectural outer margin
        [_rackWellContainer.topAnchor constraintEqualToAnchor:_headerBar.bottomAnchor constant:2.0],
        [_rackWellContainer.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:12.0],
        [_rackWellContainer.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-12.0],
        [_rackWellContainer.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-12.0],

        // ScrollView fills the recessed well
        [_scrollView.topAnchor constraintEqualToAnchor:_rackWellContainer.topAnchor],
        [_scrollView.leadingAnchor constraintEqualToAnchor:_rackWellContainer.leadingAnchor],
        [_scrollView.trailingAnchor constraintEqualToAnchor:_rackWellContainer.trailingAnchor],
        [_scrollView.bottomAnchor constraintEqualToAnchor:_rackWellContainer.bottomAnchor],

        // StackView pinned to top/leading/trailing of flipped document view
        [_rackStackView.topAnchor constraintEqualToAnchor:_documentView.topAnchor],
        [_rackStackView.leadingAnchor constraintEqualToAnchor:_documentView.leadingAnchor],
        [_rackStackView.trailingAnchor constraintEqualToAnchor:_documentView.trailingAnchor],

        // Empty state
        [_emptyStateLabel.centerXAnchor constraintEqualToAnchor:_rackWellContainer.centerXAnchor],
        [_emptyStateLabel.centerYAnchor constraintEqualToAnchor:_rackWellContainer.centerYAnchor],
    ]];
}

- (void)startActivityTimer {
    [_midiActivityTimer invalidate];
    __weak MainWindowController *weakSelf = self;
    _midiActivityTimer = [NSTimer scheduledTimerWithTimeInterval:(1.0 / 30.0) repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        MainWindowController *strongSelf = weakSelf;
        if (!strongSelf) return;
        for (SynthSlotRowView *row in strongSelf->_rowViews) {
            [row updateMIDIActivity];
            [row updateVUMeter];
        }
        AudioLevelSnapshot pre = [strongSelf->_engine.masterPreLimiterMeter currentSnapshot];
        AudioLevelSnapshot post = [strongSelf->_engine.masterPostLimiterMeter currentSnapshot];
        [strongSelf->_masterVUMeter updateWithPreLeft:pre.leftRMS
                                             preRight:pre.rightRMS
                                          preLeftPeak:pre.leftPeak
                                         preRightPeak:pre.rightPeak
                                             postLeft:post.leftRMS
                                            postRight:post.rightRMS
                                         postLeftPeak:post.leftPeak
                                        postRightPeak:post.rightPeak];
    }];
}

- (void)reloadAllUI {
    [self reloadOutputDevicePopup];
    [self refreshMasterControls];
    [self rebuildRackRows];
    [self updateStatusLabel];
    [self updateWindowTitle];
}

- (void)updateWindowTitle {
    NSURL *url = _rackDocument.currentDocumentURL;
    if (!url) {
        self.window.title = @"OminoAuRack — Untitled";
    } else if (![url.path isEqualToString:[RackDocument defaultDocumentURL].path]) {
        self.window.title = [NSString stringWithFormat:@"OminoAuRack — %@", url.lastPathComponent];
    } else {
        self.window.title = @"OminoAuRack";
    }
}

- (void)reloadOutputDevicePopup {
    _cachedDevices = [_engine.deviceManager outputDevices];
    [_outputDevicePopup removeAllItems];

    NSInteger selectedIdx = -1;
    for (NSUInteger i = 0; i < _cachedDevices.count; ++i) {
        AudioOutputDeviceInfo *info = _cachedDevices[i];
        NSString *title = [NSString stringWithFormat:@"%@ (%uch · %.1f kHz)",
                           info.name,
                           (unsigned int)info.outputChannelCount,
                           info.nominalSampleRate / 1000.0];
        [_outputDevicePopup addItemWithTitle:title];
        if (info.deviceID == _engine.currentOutputDeviceID) {
            selectedIdx = (NSInteger)i;
        }
    }

    if (_cachedDevices.count == 0) {
        [_outputDevicePopup addItemWithTitle:@"No Output Devices"];
        _outputDevicePopup.enabled = NO;
    } else {
        _outputDevicePopup.enabled = YES;
        if (selectedIdx >= 0) {
            [_outputDevicePopup selectItemAtIndex:selectedIdx];
        }
    }
}

- (void)refreshMasterControls {
    BOOL hogSupported = [_engine.deviceManager isHogModeSupportedOnDevice:_engine.currentOutputDeviceID];
    _hogModeCheckbox.enabled = hogSupported;
    _hogModeCheckbox.state = _engine.hogModeEnabled ? NSControlStateValueOn : NSControlStateValueOff;

    _masterGainSlider.floatValue = _engine.masterGain;
    _masterGainLabel.stringValue = formatMasterDB(_engine.masterGain);

    // Ensure popup selection matches currentOutputDeviceID.
    for (NSUInteger i = 0; i < _cachedDevices.count; ++i) {
        if (_cachedDevices[i].deviceID == _engine.currentOutputDeviceID) {
            [_outputDevicePopup selectItemAtIndex:(NSInteger)i];
            break;
        }
    }
}

- (void)updateStatusLabel {
    if (_rackDocument.isRestoring && _rackDocument.totalRestoreSlotCount > 0) {
        NSUInteger total = _rackDocument.totalRestoreSlotCount;
        NSUInteger current = MIN(_engine.slots.count + 1, total);
        NSString *slotWord = (total == 1) ? @"synth" : @"synths";
        _statusLabel.stringValue = [NSString stringWithFormat:@"Loading %lu of %lu %@…",
                                    (unsigned long)current, (unsigned long)total, slotWord];
        return;
    }
    NSUInteger count = _engine.slots.count;
    NSString *slotWord = (count == 1) ? @"synth" : @"synths";
    NSString *engineState = _engine.isRunning ? @"Running" : @"Stopped";
    _statusLabel.stringValue = [NSString stringWithFormat:@"%lu %@ · Peak Limiter · %@",
                                (unsigned long)count, slotWord, engineState];
}

- (void)rebuildRackRows {
    [_localMIDIInput releaseAllNotes];

    for (NSView *view in [_rackStackView.arrangedSubviews copy]) {
        [_rackStackView removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    [_rowViews removeAllObjects];

    NSArray<SynthSlot *> *slots = _engine.slots;
    NSMutableSet<NSUUID *> *loadedSlotIDs = [NSMutableSet setWithCapacity:slots.count];
    for (SynthSlot *slot in slots) {
        [loadedSlotIDs addObject:slot.slotID];
    }

    NSMutableArray<PendingSlotDescriptor *> *remainingPending = [NSMutableArray array];
    for (PendingSlotDescriptor *desc in _rackDocument.pendingRestoreSlots) {
        if (![loadedSlotIDs containsObject:desc.slotID]) {
            [remainingPending addObject:desc];
        }
    }

    _emptyStateLabel.hidden = (slots.count > 0 || remainingPending.count > 0);

    __weak MainWindowController *weakSelf = self;
    for (SynthSlot *slot in slots) {
        SynthSlotRowView *row = [[SynthSlotRowView alloc] initWithSlot:slot];
        __weak SynthSlotRowView *weakRow = row;

        slot.onPluginUIStateChanged = ^(SynthSlot *changedSlot, SynthSlotPluginUIState state) {
            (void)changedSlot;
            (void)state;
            [weakRow refreshUIState];
        };

        slot.onPluginUIFrameChanged = ^(SynthSlot *changedSlot) {
            (void)changedSlot;
            MainWindowController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.rackDocument scheduleAutoSaveForEngine:strongSelf.engine];
        };

        row.onToggleUI = ^(SynthSlot *targetSlot) {
            MainWindowController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [targetSlot togglePluginUIWithParentWindow:strongSelf.window];
        };

        row.onVolumeChanged = ^(SynthSlot *targetSlot, float volume) {
            MainWindowController *strongSelf = weakSelf;
            if (!strongSelf) return;
            targetSlot.volume = volume;
            [strongSelf.rackDocument scheduleAutoSaveForEngine:strongSelf.engine];
        };

        row.onRename = ^(SynthSlot *targetSlot, NSString *newName) {
            MainWindowController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf.engine renameSlot:targetSlot toName:newName];
        };

        row.onRemove = ^(SynthSlot *targetSlot) {
            MainWindowController *strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf->_localMIDIInput releaseNotesForSlot:targetSlot];
            [strongSelf.engine removeSlot:targetSlot];
        };

        [_rackStackView addArrangedSubview:row];
        [row.leadingAnchor constraintEqualToAnchor:_rackStackView.leadingAnchor constant:10.0].active = YES;
        [row.trailingAnchor constraintEqualToAnchor:_rackStackView.trailingAnchor constant:-10.0].active = YES;
        [_rowViews addObject:row];
    }

    for (PendingSlotDescriptor *desc in remainingPending) {
        SynthSlotRowView *placeholder = [[SynthSlotRowView alloc] initWithLoadingTitle:desc.displayName
                                                                              subtitle:@"Loading…"
                                                                                volume:desc.volume];
        [_rackStackView addArrangedSubview:placeholder];
        [placeholder.leadingAnchor constraintEqualToAnchor:_rackStackView.leadingAnchor constant:10.0].active = YES;
        [placeholder.trailingAnchor constraintEqualToAnchor:_rackStackView.trailingAnchor constant:-10.0].active = YES;
        [_rowViews addObject:placeholder];
    }

    [_localMIDIInput syncWithRebuiltRows];
    [_documentView setNeedsLayout:YES];
    [_documentView layoutSubtreeIfNeeded];
}

#pragma mark - Actions

- (void)outputDeviceChanged:(id)sender {
    (void)sender;
    NSInteger idx = _outputDevicePopup.indexOfSelectedItem;
    if (idx < 0 || (NSUInteger)idx >= _cachedDevices.count) {
        return;
    }
    AudioOutputDeviceInfo *chosen = _cachedDevices[(NSUInteger)idx];
    NSError *err = nil;
    if (![_engine selectOutputDeviceWithID:chosen.deviceID error:&err]) {
        [self showErrorAlertTitle:@"Output Device Error" message:err.localizedDescription ?: @"Could not switch output device."];
    }
    [self refreshMasterControls];
    [_rackDocument scheduleAutoSaveForEngine:_engine];
}

- (void)hogModeToggled:(id)sender {
    (void)sender;
    BOOL wantHog = (_hogModeCheckbox.state == NSControlStateValueOn);
    NSError *err = nil;
    if (![_engine setHogMode:wantHog error:&err]) {
        _hogModeCheckbox.state = _engine.hogModeEnabled ? NSControlStateValueOn : NSControlStateValueOff;
        [self showErrorAlertTitle:@"Hog Mode Unavailable" message:err.localizedDescription ?: @"Failed to toggle Hog Mode."];
        return;
    }
    [_rackDocument scheduleAutoSaveForEngine:_engine];
}

- (void)masterGainChanged:(id)sender {
    (void)sender;
    _engine.masterGain = _masterGainSlider.floatValue;
    _masterGainLabel.stringValue = formatMasterDB(_engine.masterGain);
    [_rackDocument scheduleAutoSaveForEngine:_engine];
}

#pragma mark - Add Synth Menu (NSMenuDelegate)

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu != _addSynthPopup.menu) {
        return;
    }

    // Keep item 0 as the pull-down button title.
    while (menu.numberOfItems > 1) {
        [menu removeItemAtIndex:1];
    }

    NSArray<AVAudioUnitComponent *> *components = [_engine availableSynthComponents];
    if (components.count == 0) {
        NSMenuItem *noneItem = [[NSMenuItem alloc] initWithTitle:@"No AU Synths Found" action:nil keyEquivalent:@""];
        noneItem.enabled = NO;
        [menu addItem:noneItem];
        return;
    }

    // Group by manufacturer or just flat, depending.
    NSMutableOrderedSet<NSString *> *manufacturers = [NSMutableOrderedSet orderedSet];
    for (AVAudioUnitComponent *comp in components) {
        [manufacturers addObject:(comp.manufacturerName ?: @"Unknown")];
    }

    if (manufacturers.count <= 32 && components.count < 32) {
        for (AVAudioUnitComponent *comp in components) {
            NSString *display = [NSString stringWithFormat:@"%@ (%@)", comp.name ?: @"synth", comp.manufacturerName ?: @"?"];

            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:display
                                                          action:@selector(addSynthMenuItemSelected:)
                                                   keyEquivalent:@""];
            item.target = self;
            item.representedObject = comp;
            [menu addItem:item];
        }
    } else {
        for (NSString *mfg in manufacturers) {

            NSMenuItem *mfgItem = [[NSMenuItem alloc] initWithTitle:mfg action:nil keyEquivalent:@""];
            NSMenu *subMenu = [[NSMenu alloc] initWithTitle:mfg];
            for (AVAudioUnitComponent *comp in components) {
                if ([(comp.manufacturerName ?: @"Unknown") isEqualToString:mfg]) {
                    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:comp.name
                                                                  action:@selector(addSynthMenuItemSelected:)
                                                           keyEquivalent:@""];
                    item.target = self;
                    item.representedObject = comp;
                    [subMenu addItem:item];
                }
            }
            mfgItem.submenu = subMenu;
            [menu addItem:mfgItem];
        }
    }
}

- (void)addSynthMenuItemSelected:(NSMenuItem *)sender {
    AVAudioUnitComponent *component = sender.representedObject;
    if (![component isKindOfClass:[AVAudioUnitComponent class]]) {
        return;
    }

    __weak MainWindowController *weakSelf = self;
    _engine.slotIndex++;
    [_engine addSynthWithComponentDescription:component.audioComponentDescription
                                       slotID:nil
                                  displayName:component.name
                                       volume:1.0f
                                    fullState:nil
                                    slotIndex:_engine.slotIndex
                                   completion:^(SynthSlot * _Nullable slot, NSError * _Nullable error) {
        if (!slot) {
            [weakSelf showErrorAlertTitle:@"Failed to Load Synthesizer"
                                  message:error.localizedDescription ?: @"The selected Audio Unit could not be instantiated."];
        }
    }];
}

- (void)showErrorAlertTitle:(NSString *)title message:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    if (self.window) {
        [alert beginSheetModalForWindow:self.window completionHandler:nil];
    } else {
        [alert runModal];
    }
}

#pragma mark - RackWindowInputDelegate & NSWindowDelegate

- (void)rackWindow:(NSWindow *)window interactedWithRow:(nullable SynthSlotRowView *)row {
    (void)window;
    [_localMIDIInput handleSlotInteractionWithRow:row];
}

- (void)rackWindow:(NSWindow *)window strumMouseDown:(NSEvent *)event {
    (void)window;
    [_localMIDIInput handleStrumMouseDown:event];
}

- (void)rackWindow:(NSWindow *)window strumMouseDragged:(NSEvent *)event {
    (void)window;
    [_localMIDIInput handleStrumMouseDragged:event];
}

- (void)rackWindow:(NSWindow *)window strumMouseUp:(NSEvent *)event {
    (void)window;
    [_localMIDIInput handleStrumMouseUp:event];
}

- (BOOL)rackWindow:(NSWindow *)window handleKeyDown:(NSEvent *)event {
    (void)window;
    return [_localMIDIInput handleKeyDown:event];
}

- (BOOL)rackWindow:(NSWindow *)window handleKeyUp:(NSEvent *)event {
    (void)window;
    return [_localMIDIInput handleKeyUp:event];
}

- (void)rackWindow:(NSWindow *)window modifierFlagsChanged:(NSEvent *)event {
    (void)window;
    [_localMIDIInput handleModifierFlagsChanged:event];
}

- (void)windowDidMove:(NSNotification *)notification {
    (void)notification;
    if (!_applyingSavedWindowFrame) {
        _rackDocument.mainWindowFrame = self.window.frame;
        [_rackDocument scheduleAutoSaveForEngine:_engine];
    }
}

- (void)windowDidResize:(NSNotification *)notification {
    (void)notification;
    if (!_applyingSavedWindowFrame) {
        _rackDocument.mainWindowFrame = self.window.frame;
        [_rackDocument scheduleAutoSaveForEngine:_engine];
    }
}

- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    if ([self.window isKindOfClass:[RackWindow class]]) {
        [(RackWindow *)self.window cancelStrumTracking];
    }
    [_localMIDIInput endAllInteraction];
}

@end
