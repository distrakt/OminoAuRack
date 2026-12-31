#pragma once

#import <AppKit/AppKit.h>
#import "MIDIActivityTracker.h"

NS_ASSUME_NONNULL_BEGIN

/// Single square MIDI In / Out activity LED driven by MIDIActivityCellState
/// (green attack/sustain for notes, amber for controls, blue for SysEx).
@interface MIDIActivityLEDView : NSView

@property (nonatomic, assign) MIDIActivityCellState activityState;

- (instancetype)init;

@end

/// 4x4 grid showing MIDI Input activity per channel (0x00 top-left .. 0x0F bottom-right).
@interface MIDIChannelGridView : NSView

- (instancetype)init;
- (void)updateWithChannels:(const MIDIActivityCellState * _Nonnull)channels;
- (void)reset;

@end

/// 16x4 grid showing MIDI Input note activity (pitches 32..95, bottom-right = 32 going upward
/// and right-to-left, with pitches <32 and >95 folded into right/left 8 columns).
@interface MIDIKeyGridView : NSView

@property (nonatomic, assign) BOOL interactive;

+ (NSCursor *)musicalNoteCursor;

- (instancetype)init;
- (void)updateWithKeys:(const float * _Nonnull)keys;
- (void)reset;

/// Maps a point in view coordinates to a primary grid pitch (32..95), or 0xFF if outside cells.
- (uint8_t)pitchAtPoint:(NSPoint)point;

/// Overlap-aware hit test returning a 64-bit mask of cell indices (pitch = 32 + bit).
- (uint64_t)hitTestKeyMaskAtPoint:(NSPoint)point;

@end

NS_ASSUME_NONNULL_END
