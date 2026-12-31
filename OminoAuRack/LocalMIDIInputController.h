#pragma once

#import <AppKit/AppKit.h>
#import "SynthSlotRowView.h"

NS_ASSUME_NONNULL_BEGIN

/// Coordinates local rack MIDI performance input:
/// - Rack-wide click/strum across slot Active Keys grids (with 1 pt border overlap)
/// - Qwerty Play on the last-interacted slot (4-row chromatic grid, m/j/u/7 = Middle C)
/// - Shared Option velocity (100 vs 70) and Shift sustain with re-strike
@interface LocalMIDIInputController : NSObject

@property (nonatomic, readonly, nullable) NSUUID *focusedSlotID;

- (instancetype)initWithWindow:(NSWindow *)window
                    scrollView:(NSScrollView *)scrollView
                      rowViews:(NSArray<SynthSlotRowView *> *)rowViews;

/// Called on any mouse-down in the window to track the last-interacted slot.
/// Passing nil (click outside all slot rows) clears Qwerty Play focus.
- (void)handleSlotInteractionWithRow:(nullable SynthSlotRowView *)row;

/// Re-syncs focus border indicators after rack rows are rebuilt (and drops focus if removed).
- (void)syncWithRebuiltRows;

- (void)handleStrumMouseDown:(NSEvent *)event;
- (void)handleStrumMouseDragged:(NSEvent *)event;
- (void)handleStrumMouseUp:(NSEvent *)event;

/// Returns YES if the key event was consumed by Qwerty Play.
- (BOOL)handleKeyDown:(NSEvent *)event;
- (BOOL)handleKeyUp:(NSEvent *)event;
- (void)handleModifierFlagsChanged:(NSEvent *)event;

- (void)releaseNotesForSlot:(SynthSlot *)slot;
- (void)releaseAllNotes;
- (void)endAllInteraction;

@end

NS_ASSUME_NONNULL_END
