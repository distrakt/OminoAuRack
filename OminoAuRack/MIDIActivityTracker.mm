#import "MIDIActivityTracker.h"

#include <algorithm>
#include <cmath>
#include <time.h>

extern "C" int MIDIActivityKeyCellForPitch(uint8_t pitch) {
    if (pitch < kMIDIActivityKeyRangeLow) {
        return static_cast<int>(pitch); // 0..31 -> right 8 columns (same cells as 32..63)
    }
    if (pitch <= kMIDIActivityKeyRangeHigh) {
        return static_cast<int>(pitch) - kMIDIActivityKeyRangeLow; // 32..95 -> 0..63
    }
    return static_cast<int>(pitch) - 64; // 96..127 -> 32..63 (left 8 columns, same cells as 64..95)
}

extern "C" void MIDIActivityGridCoordsForKeyCell(int cellIndex, int *outColFromLeft, int *outRowFromBottom) {
    int clamped = std::max(0, std::min(63, cellIndex));
    int colFromRight = clamped / kMIDIActivityKeyGridRows;
    int rowFromBottom = clamped % kMIDIActivityKeyGridRows;
    if (outColFromLeft) {
        *outColFromLeft = (kMIDIActivityKeyGridCols - 1) - colFromRight;
    }
    if (outRowFromBottom) {
        *outRowFromBottom = rowFromBottom;
    }
}

extern "C" uint8_t MIDIActivityPitchForGridCoords(int colFromLeft, int rowFromBottom) {
    if (colFromLeft < 0 || colFromLeft >= kMIDIActivityKeyGridCols ||
        rowFromBottom < 0 || rowFromBottom >= kMIDIActivityKeyGridRows) {
        return 0xFFu;
    }
    int colFromRight = (kMIDIActivityKeyGridCols - 1) - colFromLeft;
    return static_cast<uint8_t>(kMIDIActivityKeyRangeLow + colFromRight * kMIDIActivityKeyGridRows + rowFromBottom);
}

extern "C" int MIDIActivityChannelForGridCoords(int colFromLeft, int rowFromTop) {
    if (colFromLeft < 0 || colFromLeft >= 4 || rowFromTop < 0 || rowFromTop >= 4) {
        return -1;
    }
    return rowFromTop * 4 + colFromLeft;
}

extern "C" uint64_t MIDIActivityHitTestKeyMask(double x,
                                               double y,
                                               double cellSize,
                                               double cellGap,
                                               double overlapPoints) {
    const double stride = cellSize + cellGap;
    if (stride <= 0.0) {
        return 0;
    }
    const double halfExtent = (stride + std::max(0.0, overlapPoints)) * 0.5;
    const double totalW = (kMIDIActivityKeyGridCols - 1) * stride + cellSize;
    const double totalH = (kMIDIActivityKeyGridRows - 1) * stride + cellSize;
    const double outerPad = halfExtent - (cellSize * 0.5);

    if (x < -outerPad || x > totalW + outerPad || y < -outerPad || y > totalH + outerPad) {
        return 0;
    }

    uint64_t mask = 0;
    for (int col = 0; col < kMIDIActivityKeyGridCols; ++col) {
        const double cx = col * stride + cellSize * 0.5;
        if (std::fabs(x - cx) > halfExtent) {
            continue;
        }
        for (int row = 0; row < kMIDIActivityKeyGridRows; ++row) {
            const double cy = row * stride + cellSize * 0.5;
            if (std::fabs(y - cy) <= halfExtent) {
                const uint8_t pitch = MIDIActivityPitchForGridCoords(col, row);
                const int cellIndex = MIDIActivityKeyCellForPitch(pitch);
                if (cellIndex >= 0 && cellIndex < 64) {
                    mask |= (uint64_t{1} << cellIndex);
                }
            }
        }
    }
    return mask;
}

MIDIStrumTransition MIDIStrumSlotState::updateDragMask(uint64_t newDragMask, bool shiftDown) {
    MIDIStrumTransition out{0, 0};
    if (shiftDown) {
        const uint64_t entered = newDragMask & ~dragMask;
        // Re-strike any newly entered key that was already sustained (Note Off before Note On).
        out.noteOffMask = entered & sustainedMask;
        out.noteOnMask  = entered;
        sustainedMask |= newDragMask;
        dragMask = newDragMask;
    } else {
        const uint64_t prevPlaying = dragMask | sustainedMask;
        out.noteOffMask = prevPlaying & ~newDragMask;
        out.noteOnMask  = newDragMask & ~prevPlaying;
        sustainedMask = 0;
        dragMask = newDragMask;
    }
    return out;
}

MIDIStrumTransition MIDIStrumSlotState::setShiftDown(bool shiftDown) {
    MIDIStrumTransition out{0, 0};
    if (shiftDown) {
        // Latch any currently held drag keys without re-triggering them.
        sustainedMask |= dragMask;
    } else {
        // Release sustained notes that aren't still held under the pointer.
        out.noteOffMask = sustainedMask & ~dragMask;
        sustainedMask = 0;
    }
    return out;
}

MIDIStrumTransition MIDIStrumSlotState::releaseAll() {
    MIDIStrumTransition out{dragMask | sustainedMask, 0};
    dragMask = 0;
    sustainedMask = 0;
    return out;
}

namespace {

inline float computeFlashLevel(double eventTime, double nowSeconds, double decaySeconds) {
    if (eventTime < 0.0 || decaySeconds <= 0.0) {
        return 0.0f;
    }
    if (nowSeconds <= eventTime) {
        return 1.0f;
    }
    const double elapsed = nowSeconds - eventTime;
    if (elapsed >= decaySeconds) {
        return 0.0f;
    }
    return static_cast<float>(1.0 - (elapsed / decaySeconds));
}

inline MIDIActivityCellState resolveChannelCell(double lastNoteOn,
                                                double lastControl,
                                                double lastSysEx,
                                                bool hasHeldNote,
                                                double nowSeconds) {
    const float noteFlash  = computeFlashLevel(lastNoteOn, nowSeconds, kMIDIActivityFlashDecaySeconds);
    const float ctrlFlash  = computeFlashLevel(lastControl, nowSeconds, kMIDIActivityFlashDecaySeconds);
    const float sysexFlash = computeFlashLevel(lastSysEx, nowSeconds, kMIDIActivityFlashDecaySeconds);

    // Pick the most recent active flash (tie-breaker: SysEx > Control > Note).
    MIDIActivityKind winnerKind = MIDIActivityKindNone;
    double winnerTime = -1.0;
    float winnerFlash = 0.0f;

    if (noteFlash > 0.0f) {
        winnerKind = MIDIActivityKindNote;
        winnerTime = lastNoteOn;
        winnerFlash = noteFlash;
    }
    if (ctrlFlash > 0.0f && (winnerKind == MIDIActivityKindNone || lastControl >= winnerTime)) {
        winnerKind = MIDIActivityKindControl;
        winnerTime = lastControl;
        winnerFlash = ctrlFlash;
    }
    if (sysexFlash > 0.0f && (winnerKind == MIDIActivityKindNone || lastSysEx >= winnerTime)) {
        winnerKind = MIDIActivityKindSysEx;
        winnerTime = lastSysEx;
        winnerFlash = sysexFlash;
    }

    if (winnerKind == MIDIActivityKindNote) {
        float level = hasHeldNote
            ? (kMIDIActivitySustainIntensity + (1.0f - kMIDIActivitySustainIntensity) * winnerFlash)
            : winnerFlash;
        return {MIDIActivityKindNote, level};
    }

    if (winnerKind == MIDIActivityKindControl || winnerKind == MIDIActivityKindSysEx) {
        // When a note is sustained underneath, hand back to sustain green once the brief
        // amber/blue flash fades below sustain brightness so the LED never dips dark.
        if (hasHeldNote && winnerFlash < kMIDIActivitySustainIntensity) {
            return {MIDIActivityKindNote, kMIDIActivitySustainIntensity};
        }
        return {winnerKind, winnerFlash};
    }

    if (hasHeldNote) {
        return {MIDIActivityKindNote, kMIDIActivitySustainIntensity};
    }
    return {MIDIActivityKindNone, 0.0f};
}

} // namespace

MIDIActivityCore::MIDIActivityCore() {
    reset();
}

void MIDIActivityCore::setOrphanNoteTimeoutSeconds(double seconds) {
    os_unfair_lock_lock(&_lock);
    _orphanNoteTimeout = std::max(0.1, seconds);
    os_unfair_lock_unlock(&_lock);
}

void MIDIActivityCore::reset() {
    os_unfair_lock_lock(&_lock);
    clearAllNotesLocked();
    _chanLastNoteOn.fill(-1.0);
    _chanLastControl.fill(-1.0);
    _chanLastSysEx.fill(-1.0);
    _keyLastAttack.fill(-1.0);
    _lastClockTime = -1.0;
    _lastActiveSensingTime = -1.0;
    os_unfair_lock_unlock(&_lock);
}

void MIDIActivityCore::clearChannelNotesLocked(uint8_t channel) {
    if (channel >= 16) {
        return;
    }
    for (auto &note : _notes[channel]) {
        note.held = false;
        note.heldSince = 0.0;
    }
}

void MIDIActivityCore::clearAllNotesLocked() {
    for (uint8_t ch = 0; ch < 16; ++ch) {
        clearChannelNotesLocked(ch);
    }
}

void MIDIActivityCore::recordMIDI1Message(uint8_t status, uint8_t data1, uint8_t data2, double nowSeconds, bool tryLock) {
    if (tryLock) {
        if (!os_unfair_lock_trylock(&_lock)) {
            return;
        }
    } else {
        os_unfair_lock_lock(&_lock);
    }
    recordMIDI1Locked(status, data1, data2, nowSeconds);
    os_unfair_lock_unlock(&_lock);
}

void MIDIActivityCore::recordSysEx(double nowSeconds, bool tryLock) {
    if (tryLock) {
        if (!os_unfair_lock_trylock(&_lock)) {
            return;
        }
    } else {
        os_unfair_lock_lock(&_lock);
    }
    recordSysExLocked(nowSeconds);
    os_unfair_lock_unlock(&_lock);
}

void MIDIActivityCore::recordEventList(const MIDIEventList *evtlist, double nowSeconds, bool tryLock) {
    if (!evtlist || evtlist->numPackets == 0) {
        return;
    }
    if (tryLock) {
        if (!os_unfair_lock_trylock(&_lock)) {
            return;
        }
    } else {
        os_unfair_lock_lock(&_lock);
    }
    recordEventListLocked(evtlist, nowSeconds);
    os_unfair_lock_unlock(&_lock);
}

void MIDIActivityCore::recordSysExLocked(double nowSeconds) {
    // Channel-less messages map to channel 0x0.
    _chanLastSysEx[0] = nowSeconds;
}

void MIDIActivityCore::recordMIDI1Locked(uint8_t status, uint8_t data1, uint8_t data2, double nowSeconds) {
    if (status < 0x80u) {
        return;
    }

    if (status >= 0xF0u) {
        switch (status) {
            case 0xF0u: // SysEx Start
                recordSysExLocked(nowSeconds);
                break;
            case 0xF8u: // MIDI Clock (tracked with timeout, not displayed on channel 0)
                _lastClockTime = nowSeconds;
                break;
            case 0xFEu: // Active Sensing (tracked with timeout, not displayed on channel 0)
                _lastActiveSensingTime = nowSeconds;
                break;
            case 0xFFu: // System Reset
                clearAllNotesLocked();
                _chanLastControl[0] = nowSeconds;
                break;
            case 0xF1u: // MTC Quarter Frame
            case 0xF2u: // Song Position Pointer
            case 0xF3u: // Song Select
            case 0xF6u: // Tune Request
            case 0xFAu: // Start
            case 0xFBu: // Continue
            case 0xFCu: // Stop
                _chanLastControl[0] = nowSeconds;
                break;
            default:
                break;
        }
        return;
    }

    const uint8_t hi = status & 0xF0u;
    const uint8_t ch = status & 0x0Fu;
    const uint8_t d1 = data1 & 0x7Fu;
    const uint8_t d2 = data2 & 0x7Fu;

    switch (hi) {
        case 0x90u: { // Note On (velocity 0 == Note Off)
            if (d2 > 0) {
                _notes[ch][d1].held = true;
                _notes[ch][d1].heldSince = nowSeconds;
                _chanLastNoteOn[ch] = nowSeconds;
                _keyLastAttack[MIDIActivityKeyCellForPitch(d1)] = nowSeconds;
            } else {
                _notes[ch][d1].held = false;
            }
            break;
        }
        case 0x80u: { // Note Off
            _notes[ch][d1].held = false;
            break;
        }
        case 0xB0u: { // Control Change
            if (d1 == 120u || d1 == 123u) { // All Sound Off / All Notes Off
                clearChannelNotesLocked(ch);
            }
            _chanLastControl[ch] = nowSeconds;
            break;
        }
        case 0xA0u: // Polyphonic Key Pressure
        case 0xC0u: // Program Change
        case 0xD0u: // Channel Pressure
        case 0xE0u: // Pitch Bend
            _chanLastControl[ch] = nowSeconds;
            break;
        default:
            break;
    }
}

void MIDIActivityCore::recordEventListLocked(const MIDIEventList *evtlist, double nowSeconds) {
    const MIDIEventPacket *packet = &evtlist->packet[0];
    for (UInt32 p = 0; p < evtlist->numPackets; ++p) {
        const UInt32 wordCount = packet->wordCount;
        for (UInt32 w = 0; w < wordCount; ++w) {
            const uint32_t word0 = packet->words[w];
            const uint8_t mt = (word0 >> 28) & 0x0Fu;

            switch (mt) {
                case 0x1:   // System Common & System Real Time (32-bit)
                case 0x2: { // MIDI 1.0 Channel Voice (32-bit)
                    const uint8_t status = (word0 >> 16) & 0xFFu;
                    const uint8_t d1 = (word0 >> 8) & 0xFFu;
                    const uint8_t d2 = word0 & 0xFFu;
                    recordMIDI1Locked(status, d1, d2, nowSeconds);
                    break;
                }
                case 0x3: { // Data Messages 64-bit / SysEx7 (2 words)
                    if (w + 1 < wordCount) {
                        w += 1;
                    }
                    recordSysExLocked(nowSeconds);
                    break;
                }
                case 0x4: { // MIDI 2.0 Channel Voice (64-bit = 2 words)
                    if (w + 1 >= wordCount) {
                        break;
                    }
                    const uint32_t word1 = packet->words[w + 1];
                    w += 1;

                    const uint8_t status = (word0 >> 16) & 0xFFu;
                    const uint8_t hi = status & 0xF0u;
                    const uint8_t ch = status & 0x0Fu;
                    const uint8_t idx = (word0 >> 8) & 0x7Fu;
                    if (hi == 0x90u) {
                        // In MIDI 2.0, velocity 0 is treated as velocity 1 (softest Note On).
                        recordMIDI1Locked(static_cast<uint8_t>(0x90u | ch), idx, 64u, nowSeconds);
                    } else if (hi == 0x80u) {
                        recordMIDI1Locked(static_cast<uint8_t>(0x80u | ch), idx, 0u, nowSeconds);
                    } else if (hi == 0xB0u) {
                        recordMIDI1Locked(static_cast<uint8_t>(0xB0u | ch), idx, static_cast<uint8_t>((word1 >> 25) & 0x7Fu), nowSeconds);
                    } else if (hi >= 0xA0u && hi <= 0xE0u) {
                        _chanLastControl[ch] = nowSeconds;
                    }
                    break;
                }
                case 0x5: { // Data Messages 128-bit / SysEx8 (4 words)
                    if (w + 3 < wordCount) {
                        w += 3;
                    }
                    recordSysExLocked(nowSeconds);
                    break;
                }
                case 0x8:
                case 0x9:
                case 0xA: // Reserved 64-bit UMP
                    if (w + 1 < wordCount) {
                        w += 1;
                    }
                    break;
                case 0xD:
                case 0xE:
                case 0xF: // Reserved 128-bit UMP
                    if (w + 3 < wordCount) {
                        w += 3;
                    }
                    break;
                default: // 0x0 Utility, 0x6, 0x7 (32-bit)
                    break;
            }
        }
        packet = MIDIEventPacketNext(packet);
    }
}

MIDIActivitySnapshot MIDIActivityCore::snapshotAtTime(double nowSeconds) {
    MIDIActivitySnapshot snap{};

    os_unfair_lock_lock(&_lock);

    bool chanHasHeld[16] = {};
    bool keyHasHeld[64] = {};
    bool anyHeld = false;

    for (int ch = 0; ch < 16; ++ch) {
        for (int pitch = 0; pitch < 128; ++pitch) {
            NoteState &ns = _notes[ch][pitch];
            if (ns.held) {
                if (nowSeconds - ns.heldSince >= _orphanNoteTimeout) {
                    ns.held = false;
                    ns.heldSince = 0.0;
                } else {
                    chanHasHeld[ch] = true;
                    keyHasHeld[MIDIActivityKeyCellForPitch(static_cast<uint8_t>(pitch))] = true;
                    anyHeld = true;
                }
            }
        }
    }

    double maxNoteOn = -1.0;
    double maxControl = -1.0;
    double maxSysEx = -1.0;

    for (int ch = 0; ch < 16; ++ch) {
        snap.channels[ch] = resolveChannelCell(_chanLastNoteOn[ch],
                                               _chanLastControl[ch],
                                               _chanLastSysEx[ch],
                                               chanHasHeld[ch],
                                               nowSeconds);
        maxNoteOn  = std::max(maxNoteOn, _chanLastNoteOn[ch]);
        maxControl = std::max(maxControl, _chanLastControl[ch]);
        maxSysEx   = std::max(maxSysEx, _chanLastSysEx[ch]);
    }

    snap.summary = resolveChannelCell(maxNoteOn, maxControl, maxSysEx, anyHeld, nowSeconds);

    for (int k = 0; k < 64; ++k) {
        float flash = computeFlashLevel(_keyLastAttack[k], nowSeconds, kMIDIActivityFlashDecaySeconds);
        if (keyHasHeld[k]) {
            snap.keys[k] = kMIDIActivitySustainIntensity + (1.0f - kMIDIActivitySustainIntensity) * flash;
        } else {
            snap.keys[k] = flash;
        }
    }

    snap.clockActive = (_lastClockTime >= 0.0 &&
                        nowSeconds >= _lastClockTime &&
                        (nowSeconds - _lastClockTime) < kMIDIActivityClockTimeoutSeconds) ? YES : NO;
    snap.activeSensingActive = (_lastActiveSensingTime >= 0.0 &&
                                nowSeconds >= _lastActiveSensingTime &&
                                (nowSeconds - _lastActiveSensingTime) < kMIDIActivityActiveSensingTimeoutSeconds) ? YES : NO;

    os_unfair_lock_unlock(&_lock);

    return snap;
}

@implementation MIDIActivityTracker {
    std::shared_ptr<MIDIActivityCore> _core;
}

+ (double)currentTimestampSeconds {
    return static_cast<double>(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) * 1e-9;
}

- (instancetype)init {
    return [self initWithCore:std::make_shared<MIDIActivityCore>()];
}

- (instancetype)initWithCore:(std::shared_ptr<MIDIActivityCore>)core {
    self = [super init];
    if (self) {
        _core = core ? std::move(core) : std::make_shared<MIDIActivityCore>();
    }
    return self;
}

- (std::shared_ptr<MIDIActivityCore>)core {
    return _core;
}

- (double)orphanNoteTimeoutSeconds {
    return _core->orphanNoteTimeoutSeconds();
}

- (void)setOrphanNoteTimeoutSeconds:(double)orphanNoteTimeoutSeconds {
    _core->setOrphanNoteTimeoutSeconds(orphanNoteTimeoutSeconds);
}

- (void)recordMIDI1Status:(uint8_t)status data1:(uint8_t)data1 data2:(uint8_t)data2 atTime:(double)nowSeconds {
    _core->recordMIDI1Message(status, data1, data2, nowSeconds, false);
}

- (void)recordSysExAtTime:(double)nowSeconds {
    _core->recordSysEx(nowSeconds, false);
}

- (void)recordEventList:(const MIDIEventList *)evtlist atTime:(double)nowSeconds {
    _core->recordEventList(evtlist, nowSeconds, false);
}

- (MIDIActivitySnapshot)snapshotAtTime:(double)nowSeconds {
    return _core->snapshotAtTime(nowSeconds);
}

- (MIDIActivitySnapshot)currentSnapshot {
    return _core->snapshotAtTime([MIDIActivityTracker currentTimestampSeconds]);
}

- (void)reset {
    _core->reset();
}

@end
