#pragma once

#import <AppKit/AppKit.h>
#import "MIDIActivityView.h"
#import "SynthSlot.h"

NS_ASSUME_NONNULL_BEGIN

@interface SynthSlotRowView : NSView <NSTextFieldDelegate>

@property (nonatomic, readonly, nullable) SynthSlot *slot;
@property (nonatomic, readonly) BOOL isLoadingPlaceholder;
@property (nonatomic, readonly) MIDIKeyGridView *keyGrid;
@property (nonatomic, assign) BOOL qwertyFocused;

@property (nonatomic, copy, nullable) void (^onToggleUI)(SynthSlot *slot);
@property (nonatomic, copy, nullable) void (^onVolumeChanged)(SynthSlot *slot, float volume);
@property (nonatomic, copy, nullable) void (^onRename)(SynthSlot *slot, NSString *newName);
@property (nonatomic, copy, nullable) void (^onRemove)(SynthSlot *slot);

- (instancetype)initWithSlot:(SynthSlot *)slot;
- (instancetype)initWithLoadingTitle:(NSString *)title
                            subtitle:(NSString *)subtitle
                              volume:(float)volume;
- (void)refreshUIState;
- (void)updateMIDIActivity;
- (void)updateVUMeter;

@end

NS_ASSUME_NONNULL_END
