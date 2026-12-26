#import "SynthSlot.h"
#import <CoreAudioKit/CoreAudioKit.h>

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

            NSSize contentSize = vc.preferredContentSize;
            if (contentSize.width < 100 || contentSize.height < 80) {
                NSSize fitting = vc.view.fittingSize;
                if (fitting.width >= 100 && fitting.height >= 80) {
                    contentSize = fitting;
                } else {
                    contentSize = isGeneric ? NSMakeSize(560, 440) : NSMakeSize(640, 420);
                }
            }

            NSWindowStyleMask style = NSWindowStyleMaskTitled
                                    | NSWindowStyleMaskClosable
                                    | NSWindowStyleMaskMiniaturizable
                                    | NSWindowStyleMaskResizable;

            NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)
                                                           styleMask:style
                                                             backing:NSBackingStoreBuffered
                                                               defer:NO];
            window.title = strongSelf.displayName;
            window.level = NSFloatingWindowLevel;
            window.hidesOnDeactivate = YES;
            window.releasedWhenClosed = NO;
            window.delegate = strongSelf;
            window.contentViewController = vc;
            [window setContentSize:contentSize];

            NSWindow *parent = weakParent;
            if (parent) {
                NSRect parentFrame = parent.frame;
                NSPoint origin = NSMakePoint(NSMaxX(parentFrame) + 18.0,
                                             NSMaxY(parentFrame) - NSHeight(window.frame));
                NSScreen *screen = parent.screen ?: [NSScreen mainScreen];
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

            strongSelf->_pluginWindow = window;
            strongSelf->_pluginWindowVisible = YES;
            [window makeKeyAndOrderFront:nil];
            [strongSelf notifyPluginUIStateChanged];
        });
    }];
}

- (void)closePluginUI {
    _pluginWindowVisible = NO;
    if (_pluginWindow) {
        _pluginWindow.delegate = nil;
        [_pluginWindow orderOut:nil];
        _pluginWindow.contentViewController = nil;
        _pluginWindow = nil;
    }
}

- (void)windowWillClose:(NSNotification *)notification {
    if (notification.object == _pluginWindow) {
        _pluginWindowVisible = NO;
        [self notifyPluginUIStateChanged];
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
