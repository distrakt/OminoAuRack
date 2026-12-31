#import "LocalMIDIInputController.h"
#import "MIDIActivityTracker.h"
#import "MIDIActivityView.h"

#include <string>
#include <unordered_map>

static uint8_t localMIDIVelocityForModifiers(NSEventModifierFlags flags) {
    return (flags & NSEventModifierFlagOption) ? kMIDIStrumOptionVelocity : kMIDIStrumDefaultVelocity;
}

@implementation LocalMIDIInputController {
    __weak NSWindow *_window;
    __weak NSScrollView *_scrollView;
    __weak NSArray<SynthSlotRowView *> *_rowViews;

    std::unordered_map<std::string, MIDIStrumSlotState> _slotStates;
    NSUUID *_focusedSlotID;
    BOOL _strumDragActive;
    BOOL _shiftDown;
    BOOL _pushedNoteCursor;
}

- (instancetype)initWithWindow:(NSWindow *)window
                    scrollView:(NSScrollView *)scrollView
                      rowViews:(NSArray<SynthSlotRowView *> *)rowViews {
    self = [super init];
    if (self) {
        _window = window;
        _scrollView = scrollView;
        _rowViews = rowViews;
    }
    return self;
}

- (void)dealloc {
    [self endAllInteraction];
}

- (nullable NSUUID *)focusedSlotID {
    return _focusedSlotID;
}

- (void)applyTransition:(MIDIStrumTransition)transition
                  toRow:(SynthSlotRowView *)row
               velocity:(uint8_t)velocity {
    MIDISlotEndpoint *endpoint = row.slot.midiEndpoint;
    if (!endpoint) {
        return;
    }

    uint64_t offs = transition.noteOffMask;
    while (offs != 0) {
        int cell = __builtin_ctzll(offs);
        offs &= (offs - 1);
        uint8_t pitch = static_cast<uint8_t>(kMIDIActivityKeyRangeLow + cell);
        [endpoint sendNoteOff:pitch channel:kMIDIStrumDefaultChannel];
    }

    uint64_t ons = transition.noteOnMask;
    while (ons != 0) {
        int cell = __builtin_ctzll(ons);
        ons &= (ons - 1);
        uint8_t pitch = static_cast<uint8_t>(kMIDIActivityKeyRangeLow + cell);
        [endpoint sendNoteOn:pitch velocity:velocity channel:kMIDIStrumDefaultChannel];
    }

    if (transition.noteOffMask != 0 || transition.noteOnMask != 0) {
        [row updateMIDIActivity];
    }
}

- (nullable SynthSlotRowView *)rowForSlotID:(nullable NSUUID *)slotID {
    if (!slotID) {
        return nil;
    }
    for (SynthSlotRowView *row in _rowViews) {
        if (row.slot && [row.slot.slotID isEqual:slotID]) {
            return row;
        }
    }
    return nil;
}

- (void)setFocusedSlotID:(nullable NSUUID *)slotID {
    BOOL same = (_focusedSlotID == slotID) || (slotID != nil && [_focusedSlotID isEqual:slotID]);
    if (same) {
        return;
    }

    // Release physically held Qwerty keys on the previously focused slot before switching.
    if (_focusedSlotID) {
        SynthSlotRowView *prevRow = [self rowForSlotID:_focusedSlotID];
        std::string prevKey = _focusedSlotID.UUIDString.UTF8String;
        auto it = _slotStates.find(prevKey);
        if (it != _slotStates.end() && prevRow) {
            MIDIStrumTransition tr = it->second.releaseQwertyKeys();
            [self applyTransition:tr toRow:prevRow velocity:kMIDIStrumDefaultVelocity];
        }
    }

    _focusedSlotID = slotID;
    [self refreshFocusIndicators];
}

- (void)refreshFocusIndicators {
    for (SynthSlotRowView *row in _rowViews) {
        BOOL isFocused = (row.slot != nil && _focusedSlotID != nil && [row.slot.slotID isEqual:_focusedSlotID]);
        row.qwertyFocused = isFocused;
    }
}

- (void)handleSlotInteractionWithRow:(nullable SynthSlotRowView *)row {
    [self setFocusedSlotID:(row && row.slot) ? row.slot.slotID : nil];
}

- (void)syncWithRebuiltRows {
    // Drop states for any slots no longer present; preserve focus if the focused slot still exists.
    if (_focusedSlotID && ![self rowForSlotID:_focusedSlotID]) {
        _focusedSlotID = nil;
    }
    std::unordered_map<std::string, MIDIStrumSlotState> kept;
    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        auto it = _slotStates.find(key);
        if (it != _slotStates.end()) {
            kept.emplace(key, it->second);
        }
    }
    _slotStates = std::move(kept);
    [self refreshFocusIndicators];
}

#pragma mark - Cursor Management

- (void)pushStrumNoteCursor {
    NSWindow *win = _window;
    if (!_pushedNoteCursor && win) {
        [win disableCursorRects];
        [[MIDIKeyGridView musicalNoteCursor] push];
        _pushedNoteCursor = YES;
    }
}

- (void)popStrumNoteCursor {
    if (_pushedNoteCursor) {
        [NSCursor pop];
        NSWindow *win = _window;
        if (win) {
            [win enableCursorRects];
            [win invalidateCursorRectsForView:win.contentView];
        }
        _pushedNoteCursor = NO;
    }
}

#pragma mark - Mouse Strum

- (void)updateStrumWithWindowPoint:(NSPoint)windowPoint
                         shiftDown:(BOOL)shiftDown
                          velocity:(uint8_t)velocity {
    NSScrollView *scroll = _scrollView;
    BOOL inVisibleRack = NO;
    if (scroll) {
        NSPoint clipPt = [scroll.contentView convertPoint:windowPoint fromView:nil];
        inVisibleRack = NSPointInRect(clipPt, scroll.contentView.bounds);
    }

    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        uint64_t newMask = 0;
        if (inVisibleRack && !row.keyGrid.isHiddenOrHasHiddenAncestor) {
            NSPoint gridPt = [row.keyGrid convertPoint:windowPoint fromView:nil];
            newMask = [row.keyGrid hitTestKeyMaskAtPoint:gridPt];
        }
        if (newMask != 0) {
            [self setFocusedSlotID:row.slot.slotID];
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        MIDIStrumTransition tr = _slotStates[key].updateDragMask(newMask, shiftDown);
        [self applyTransition:tr toRow:row velocity:velocity];
    }
}

- (void)handleStrumMouseDown:(NSEvent *)event {
    _strumDragActive = YES;
    _shiftDown = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    [self pushStrumNoteCursor];
    [self updateStrumWithWindowPoint:event.locationInWindow
                           shiftDown:_shiftDown
                            velocity:localMIDIVelocityForModifiers(event.modifierFlags)];
}

- (void)handleStrumMouseDragged:(NSEvent *)event {
    if (!_strumDragActive) {
        return;
    }
    _shiftDown = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    [self updateStrumWithWindowPoint:event.locationInWindow
                           shiftDown:_shiftDown
                            velocity:localMIDIVelocityForModifiers(event.modifierFlags)];
}

- (void)handleStrumMouseUp:(NSEvent *)event {
    _strumDragActive = NO;
    _shiftDown = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    [self popStrumNoteCursor];
    uint8_t vel = localMIDIVelocityForModifiers(event.modifierFlags);
    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        auto it = _slotStates.find(key);
        if (it != _slotStates.end()) {
            MIDIStrumTransition tr = it->second.updateDragMask(0, _shiftDown);
            [self applyTransition:tr toRow:row velocity:vel];
        }
    }
}

#pragma mark - Qwerty Play & Modifiers

- (BOOL)isEditingText {
    NSWindow *win = _window;
    return win && [win.firstResponder isKindOfClass:[NSTextView class]];
}

- (BOOL)handleKeyDown:(NSEvent *)event {
    if (!_focusedSlotID || [self isEditingText]) {
        return NO;
    }
    NSEventModifierFlags flags = event.modifierFlags;
    if ((flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)) != 0) {
        return NO;
    }

    uint8_t pitch = MIDIActivityPitchForQwertyKeyCode(event.keyCode);
    if (pitch == 0xFFu) {
        return NO;
    }
    if (event.isARepeat) {
        return YES; // Consume repeats cleanly without macOS beep.
    }

    SynthSlotRowView *targetRow = [self rowForSlotID:_focusedSlotID];
    if (!targetRow) {
        return NO;
    }

    int cellIndex = MIDIActivityKeyCellForPitch(pitch);
    if (cellIndex < 0 || cellIndex >= 64) {
        return NO;
    }

    _shiftDown = (flags & NSEventModifierFlagShift) != 0;
    uint8_t vel = localMIDIVelocityForModifiers(flags);
    std::string key = targetRow.slot.slotID.UUIDString.UTF8String;
    MIDIStrumTransition tr = _slotStates[key].setQwertyKeyDown(uint64_t{1} << cellIndex, true, _shiftDown);
    [self applyTransition:tr toRow:targetRow velocity:vel];
    return YES;
}

- (BOOL)handleKeyUp:(NSEvent *)event {
    uint8_t pitch = MIDIActivityPitchForQwertyKeyCode(event.keyCode);
    if (pitch == 0xFFu) {
        return NO;
    }
    int cellIndex = MIDIActivityKeyCellForPitch(pitch);
    if (cellIndex < 0 || cellIndex >= 64) {
        return NO;
    }

    const uint64_t bit = uint64_t{1} << cellIndex;
    _shiftDown = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    uint8_t vel = localMIDIVelocityForModifiers(event.modifierFlags);

    // Release across any slot that currently holds this Qwerty key so a focus change
    // or modifier press before key-up can never leave a hanging note.
    BOOL handled = NO;
    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        auto it = _slotStates.find(key);
        if (it != _slotStates.end() && (it->second.qwertyMask & bit) != 0) {
            MIDIStrumTransition tr = it->second.setQwertyKeyDown(bit, false, _shiftDown);
            [self applyTransition:tr toRow:row velocity:vel];
            handled = YES;
        }
    }
    if (!handled && _focusedSlotID && ![self isEditingText]) {
        return YES;
    }
    return handled;
}

- (void)handleModifierFlagsChanged:(NSEvent *)event {
    BOOL newShift = (event.modifierFlags & NSEventModifierFlagShift) != 0;
    if (newShift == _shiftDown) {
        return;
    }
    _shiftDown = newShift;
    uint8_t vel = localMIDIVelocityForModifiers(event.modifierFlags);
    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        auto it = _slotStates.find(key);
        if (it != _slotStates.end()) {
            MIDIStrumTransition tr = it->second.setShiftDown(_shiftDown);
            [self applyTransition:tr toRow:row velocity:vel];
        }
    }
}

#pragma mark - Cleanup

- (void)releaseNotesForSlot:(SynthSlot *)slot {
    if (!slot) {
        return;
    }
    if (_focusedSlotID && [_focusedSlotID isEqual:slot.slotID]) {
        _focusedSlotID = nil;
    }
    std::string key = slot.slotID.UUIDString.UTF8String;
    auto it = _slotStates.find(key);
    if (it == _slotStates.end()) {
        return;
    }
    MIDIStrumTransition tr = it->second.releaseAll();
    _slotStates.erase(it);
    SynthSlotRowView *row = [self rowForSlotID:slot.slotID];
    if (row) {
        [self applyTransition:tr toRow:row velocity:kMIDIStrumDefaultVelocity];
    }
}

- (void)releaseAllNotes {
    for (SynthSlotRowView *row in _rowViews) {
        if (!row.slot) {
            continue;
        }
        std::string key = row.slot.slotID.UUIDString.UTF8String;
        auto it = _slotStates.find(key);
        if (it != _slotStates.end()) {
            MIDIStrumTransition tr = it->second.releaseAll();
            [self applyTransition:tr toRow:row velocity:kMIDIStrumDefaultVelocity];
        }
    }
}

- (void)endAllInteraction {
    _strumDragActive = NO;
    _shiftDown = NO;
    [self popStrumNoteCursor];
    [self releaseAllNotes];
}

@end
