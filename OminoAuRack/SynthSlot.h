#pragma once

#import <AppKit/AppKit.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import "AudioLevelMeter.h"
#import "MIDIHub.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SynthSlotPluginUIState) {
    SynthSlotPluginUIStateNone = 0,
    SynthSlotPluginUIStateHidden,
    SynthSlotPluginUIStateVisible,
};

@interface SynthSlot : NSObject <NSWindowDelegate>

@property (nonatomic, readonly) NSUUID *slotID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy, readonly) NSString *componentName;
@property (nonatomic, copy, readonly) NSString *manufacturerName;
@property (nonatomic, readonly) AudioComponentDescription componentDescription;

@property (nonatomic, readonly) AVAudioUnitMIDIInstrument *instrument;
@property (nonatomic, readonly) AVAudioMixerNode *mixerNode;
@property (nonatomic, readonly) AudioLevelMeter *levelMeter;
@property (nonatomic, strong, nullable) MIDISlotEndpoint *midiEndpoint;

@property (nonatomic, assign) float volume;
@property (nonatomic, readonly) SynthSlotPluginUIState pluginUIState;
@property (nonatomic, readonly) BOOL isPluginWindowVisible;
@property (nonatomic, assign) NSRect savedUIWindowFrame;
@property (nonatomic, copy, nullable) void (^onPluginUIStateChanged)(SynthSlot *slot, SynthSlotPluginUIState state);
@property (nonatomic, copy, nullable) void (^onPluginUIFrameChanged)(SynthSlot *slot);

@property (nonatomic, readonly) int slotIndex;

- (instancetype)initWithSlotID:(nullable NSUUID *)slotID
                   displayName:(NSString *)displayName
                 componentName:(NSString *)componentName
              manufacturerName:(NSString *)manufacturerName
          componentDescription:(AudioComponentDescription)componentDescription
                    instrument:(AVAudioUnitMIDIInstrument *)instrument
                     mixerNode:(AVAudioMixerNode *)mixerNode
                     slotIndex:(int)slotIndex;

- (void)togglePluginUIWithParentWindow:(nullable NSWindow *)parentWindow;
- (void)closePluginUI;

- (nullable NSDictionary<NSString *, id> *)sanitizedFullState;
- (void)applyFullState:(nullable NSDictionary<NSString *, id> *)fullState;

@end

NS_ASSUME_NONNULL_END
