#import "SynthSlot.h"
#import "RackDocument.h"
#import <CoreAudioKit/CoreAudioKit.h>

static NSArray<NSValue *> *currentVisibleScreenRects(void) {
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    NSScreen *mainScreen = [NSScreen mainScreen];
    if (mainScreen) {
        [rects addObject:[NSValue valueWithRect:mainScreen.visibleFrame]];
    }
    for (NSScreen *s in [NSScreen screens]) {
        if (s != mainScreen) {
            [rects addObject:[NSValue valueWithRect:s.visibleFrame]];
        }
    }
    return rects;
}

static id _Nullable sanitizePlistValue(id value) {
    if (!value || value == [NSNull null]) {
        return nil;
    }
    if ([value isKindOfClass:[NSString class]] ||
        [value isKindOfClass:[NSData class]] ||
        [value isKindOfClass:[NSNumber class]] ||
        [value isKindOfClass:[NSDate class]]) {
        return value;
    }
    if ([value isKindOfClass:[NSArray class]]) {
        NSMutableArray *out = [NSMutableArray array];
        for (id item in (NSArray *)value) {
            id clean = sanitizePlistValue(item);
            if (clean) {
                [out addObject:clean];
            }
        }
        return out;
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *out = [NSMutableDictionary dictionary];
        [(NSDictionary *)value enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
            (void)stop;
            if ([key isKindOfClass:[NSString class]]) {
                id clean = sanitizePlistValue(obj);
                if (clean) {
                    out[key] = clean;
                }
            }
        }];
        return out;
    }
    return nil;
}

@implementation SynthSlot {
    NSWindow *_pluginWindow;
    NSViewController *_pluginViewController;
    BOOL _pluginWindowVisible;
    BOOL _requestingViewController;
}

- (instancetype)initWithSlotID:(nullable NSUUID *)slotID
                   displayName:(NSString *)displayName
                 componentName:(NSString *)componentName
              manufacturerName:(NSString *)manufacturerName
          componentDescription:(AudioComponentDescription)componentDescription
                    instrument:(AVAudioUnitMIDIInstrument *)instrument
                     mixerNode:(AVAudioMixerNode *)mixerNode
                     slotIndex:(int)slotIndex
{
    self = [super init];
    if (self) {
        _slotID = slotID ?: [NSUUID UUID];
        _displayName = [displayName copy];
        _componentName = [componentName copy];
        _manufacturerName = [manufacturerName copy];
        _componentDescription = componentDescription;
        _instrument = instrument;
        _mixerNode = mixerNode;
        _levelMeter = [[AudioLevelMeter alloc] init];
        _volume = 1.0f;
        _mixerNode.outputVolume = 1.0f;
        _slotIndex = slotIndex;
    }
    return self;
}

- (void)dealloc {
    [self closePluginUI];
}

- (void)setDisplayName:(NSString *)displayName {
    _displayName = [displayName copy];
    if (_pluginWindow) {
        _pluginWindow.title = _displayName;
    }
}

- (void)setVolume:(float)volume {
    _volume = MAX(0.0f, MIN(volume, 2.0f));
    _mixerNode.outputVolume = _volume;
}

- (SynthSlotPluginUIState)pluginUIState {
    if (!_pluginWindow) {
        return SynthSlotPluginUIStateNone;
    }
    return _pluginWindowVisible ? SynthSlotPluginUIStateVisible : SynthSlotPluginUIStateHidden;
}

- (BOOL)isPluginWindowVisible {
    return self.pluginUIState == SynthSlotPluginUIStateVisible;
}

- (void)notifyPluginUIStateChanged {
    if (self.onPluginUIStateChanged) {
        self.onPluginUIStateChanged(self, self.pluginUIState);
    }
}

- (void)togglePluginUIWithParentWindow:(nullable NSWindow *)parentWindow {
    if (_pluginWindow) {
        if (_pluginWindowVisible) {
            [_pluginWindow orderOut:nil];
            _pluginWindowVisible = NO;
        } else {
            [_pluginWindow makeKeyAndOrderFront:nil];
            _pluginWindowVisible = YES;
        }
        [self notifyPluginUIStateChanged];
        return;
    }

    if (_requestingViewController) {
        return;
    }
    _requestingViewController = YES;

    __weak SynthSlot *weakSelf = self;
    __weak NSWindow *weakParent = parentWindow;

    [self.instrument.AUAudioUnit requestViewControllerWithCompletionHandler:^(NSViewController * _Nullable viewController) {
        dispatch_async(dispatch_get_main_queue(), ^{
            SynthSlot *strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf->_requestingViewController = NO;

            NSViewController *vc = viewController;
            BOOL isGeneric = NO;
            if (!vc) {
                AUGenericViewController *genericVC = [[AUGenericViewController alloc] init];
                genericVC.auAudioUnit = strongSelf.instrument.AUAudioUnit;
                vc = genericVC;
                isGeneric = YES;
            }

            NSView *pluginView = vc.view;
            NSSize preferred = vc.preferredContentSize;
            NSSize viewFrame = pluginView.frame.size;
            NSSize fitting = pluginView.fittingSize;

            NSSize contentSize = preferred;
            if (contentSize.width < 100 || contentSize.height < 80) {
                if (viewFrame.width >= 100 && viewFrame.height >= 80) {
                    contentSize = viewFrame;
                } else if (fitting.width >= 100 && fitting.height >= 80) {
                    contentSize = fitting;
                } else {
                    contentSize = isGeneric ? NSMakeSize(560, 440) : NSMakeSize(640, 420);
                }
            }

            NSWindow *parent = weakParent;
            NSScreen *screen = parent.screen ?: [NSScreen mainScreen];
            if (screen) {
                NSRect visible = screen.visibleFrame;
                CGFloat maxW = MIN(1200.0, floor(NSWidth(visible) * 0.80));
                CGFloat maxH = MIN(760.0, floor(NSHeight(visible) * 0.80));
                if (contentSize.width > maxW || contentSize.height > maxH) {
                    CGFloat scale = MIN(maxW / contentSize.width, maxH / contentSize.height);
                    contentSize.width = MAX(260.0, floor(contentSize.width * scale));
                    contentSize.height = MAX(180.0, floor(contentSize.height * scale));
                }
            }

            NSWindowStyleMask style = NSWindowStyleMaskTitled
                                    | NSWindowStyleMaskClosable
                                    | NSWindowStyleMaskMiniaturizable
                                    | NSWindowStyleMaskResizable;

            NSSize minContentSize = NSMakeSize(260, 180);
            NSSize minWindowSize = [NSWindow frameRectForContentRect:NSMakeRect(0, 0, minContentSize.width, minContentSize.height)
                                                           styleMask:style].size;
            NSRect restoredFrame = OminoSanitizedWindowFrame(strongSelf->_savedUIWindowFrame,
                                                             currentVisibleScreenRects(),
                                                             minWindowSize);
            BOOL hasRestoredFrame = !NSIsEmptyRect(restoredFrame);
            if (hasRestoredFrame) {
                contentSize = [NSWindow contentRectForFrameRect:restoredFrame styleMask:style].size;
            }

            NSLog(@"[SynthSlot] UI '%@' (%@, inProcess=%d): preferred=%.0fx%.0f frame=%.0fx%.0f -> %.0fx%.0f%@",
                  strongSelf.displayName,
                  NSStringFromClass([vc class]),
                  strongSelf.instrument.AUAudioUnit.isLoadedInProcess ? 1 : 0,
                  preferred.width, preferred.height,
                  viewFrame.width, viewFrame.height,
                  contentSize.width, contentSize.height,
                  hasRestoredFrame ? @" (restored)" : @"");

            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)
                                                           styleMask:style
                                                             backing:NSBackingStoreBuffered
                                                               defer:NO];
            window.title = strongSelf.displayName;
            window.level = NSNormalWindowLevel;
            window.hidesOnDeactivate = NO;
            window.releasedWhenClosed = NO;
            window.contentMinSize = minContentSize;
            window.delegate = strongSelf;

            // Clear preferredContentSize AND deactivate its already-installed priority-501
            // width/height constraints on NSRemoteView (setting NSZeroSize stops re-creation,
            // while deactivating clears the existing constraints so AUv3 windows resize).
            vc.preferredContentSize = NSZeroSize;
            for (NSLayoutConstraint *c in [pluginView.constraints copy]) {
                if (c.firstItem == pluginView && c.secondItem == nil &&
                    (c.firstAttribute == NSLayoutAttributeWidth || c.firstAttribute == NSLayoutAttributeHeight)) {
                    c.active = NO;
                }
            }
            NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, contentSize.width, contentSize.height)];
            container.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            window.contentView = container;

            pluginView.translatesAutoresizingMaskIntoConstraints = NO;
            [pluginView setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [pluginView setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
            [pluginView setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            [pluginView setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];
            [container addSubview:pluginView];
            [NSLayoutConstraint activateConstraints:@[
                [pluginView.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
                [pluginView.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
                [pluginView.topAnchor constraintEqualToAnchor:container.topAnchor],
                [pluginView.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
            ]];

            if (hasRestoredFrame) {
                [window setFrame:restoredFrame display:NO];
            } else {
                [window setContentSize:contentSize];
                if (parent) {
                    NSRect parentFrame = parent.frame;
                    NSPoint origin = NSMakePoint(NSMaxX(parentFrame) + 18.0,
                                                 NSMaxY(parentFrame) - NSHeight(window.frame));
                    if (screen) {
                        NSRect visible = screen.visibleFrame;
                        if (origin.x + NSWidth(window.frame) > NSMaxX(visible)) {
                            origin.x = MAX(NSMinX(visible), NSMaxX(visible) - NSWidth(window.frame) - 16.0);
                        }
                        if (origin.y < NSMinY(visible)) {
                            origin.y = NSMinY(visible) + 16.0;
                        }
                    }
                    [window setFrameOrigin:origin];
                } else {
                    [window center];
                }
            }

            strongSelf->_pluginViewController = vc;
            strongSelf->_pluginWindow = window;
            strongSelf->_pluginWindowVisible = YES;
            [window makeKeyAndOrderFront:nil];
            strongSelf->_savedUIWindowFrame = window.frame;
            [strongSelf notifyPluginUIStateChanged];
        });
    }];
}

- (void)closePluginUI {
    _pluginWindowVisible = NO;
    if (_pluginWindow) {
        _pluginWindow.delegate = nil;
        [_pluginWindow orderOut:nil];
        [_pluginViewController.view removeFromSuperview];
        _pluginWindow.contentViewController = nil;
        _pluginWindow = nil;
    }
    _pluginViewController = nil;
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == _pluginWindow) {
        _savedUIWindowFrame = _pluginWindow.frame;
        _pluginWindowVisible = NO;
        [self notifyPluginUIStateChanged];
    }
}

- (void)windowDidMove:(NSNotification *)notification {
    if (notification.object == _pluginWindow && _pluginWindowVisible) {
        _savedUIWindowFrame = _pluginWindow.frame;
        if (self.onPluginUIFrameChanged) {
            self.onPluginUIFrameChanged(self);
        }
    }
}

- (void)windowDidResize:(NSNotification *)notification {
    if (notification.object == _pluginWindow && _pluginWindowVisible) {
        _savedUIWindowFrame = _pluginWindow.frame;
        if (self.onPluginUIFrameChanged) {
            self.onPluginUIFrameChanged(self);
        }
    }
}

- (nullable NSDictionary<NSString *, id> *)sanitizedFullState {
    NSDictionary<NSString *, id> *rawState = self.instrument.AUAudioUnit.fullState;
    if (!rawState) {
        return nil;
    }
    id sanitized = sanitizePlistValue(rawState);
    if ([sanitized isKindOfClass:[NSDictionary class]]) {
        return (NSDictionary<NSString *, id> *)sanitized;
    }
    return nil;
}

- (void)applyFullState:(nullable NSDictionary<NSString *, id> *)fullState {
    if (!fullState || fullState.count == 0) {
        return;
    }
    @try {
        self.instrument.AUAudioUnit.fullState = fullState;
    } @catch (NSException *exception) {
        NSLog(@"[SynthSlot] Exception applying fullState to %@: %@", self.displayName, exception);
    }
}

@end
