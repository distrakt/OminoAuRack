#pragma once

#import <Foundation/Foundation.h>
#import <CoreMIDI/CoreMIDI.h>

#ifdef __cplusplus
#include <array>
#include <cstdint>
#include <memory>
#include <os/lock.h>
#endif

NS_ASSUME_NONNULL_BEGIN

/// Semantic activity category for LEDs and channel grid cells.
typedef NS_ENUM(uint8_t, MIDIActivityKind) {
    MIDIActivityKindNone = 0,
    MIDIActivityKindNote,     ///< Green: bright attack flash settling to lower sustain while held.
    MIDIActivityKindControl,  ///< Amber: fast fade out (CC, pitch bend, aftertouch, program change, system common).
    MIDIActivityKindSysEx,    ///< Blue: fast fade out (mapped to channel 0x0).
};

typedef struct {
    MIDIActivityKind kind;
    float intensity;          ///< 0.0 (off) .. 1.0 (peak flash).
} MIDIActivityCellState;

typedef struct {
    MIDIActivityCellState summary;       ///< Aggregate state for a single MIDI In / Out LED.
    MIDIActivityCellState channels[16];  ///< Channels 0x00 .. 0x0F.
    float keys[64];                      ///< Folded key cells 0..63 (green intensity 0.0 .. 1.0).
    BOOL clockActive;                    ///< True while 0xF8 MIDI Clock was seen within timeout.
    BOOL activeSensingActive;            ///< True while 0xFE Active Sensing was seen within timeout.
} MIDIActivitySnapshot;

/// Default timing & visual envelope constants (exposed for easy tuning & deterministic unit tests).
static const double kMIDIActivityFlashDecaySeconds          = 0.66;
static const float  kMIDIActivitySustainIntensity           = 0.55f;
static const double kMIDIActivityOrphanNoteTimeoutSeconds   = 30.0;
static const double kMIDIActivityClockTimeoutSeconds        = 0.50;
static const double kMIDIActivityActiveSensingTimeoutSeconds = 0.50;

/// Grid layout constants (16 cols x 4 rows = 64 key cells; 4 cols x 4 rows = 16 channel cells).
static const int    kMIDIActivityKeyGridCols      = 16;
static const int    kMIDIActivityKeyGridRows      = 4;
static const int    kMIDIActivityKeyRangeLow      = 32;
static const int    kMIDIActivityKeyRangeHigh     = 95;
static const int    kMIDIActivityMiddleCPitch     = 60;
static const int    kMIDIActivityMiddleCCellIndex = 28; // 60 - 32 -> col 7 from right (8 from left), row 0 (bottom)

/// Key grid visual & hit-test geometry constants (in points; adjustable for feel).
static const double kMIDIKeyGridCellSizePoints   = 6.0;
static const double kMIDIKeyGridCellGapPoints    = 2.0;
static const double kMIDIKeyGridHitOverlapPoints = 1.0; // Neighboring cells overlap by 1 pt across gaps

/// Velocity & channel defaults for click/strum play on the Active Keys grid.
static const uint8_t kMIDIStrumDefaultChannel   = 0;
static const uint8_t kMIDIStrumDefaultVelocity  = 70;
static const uint8_t kMIDIStrumOptionVelocity   = 100;

#ifdef __cplusplus
extern "C" {
#endif

/// Maps any MIDI pitch (0..127) to its 0..63 key grid cell index.
///   32..95  -> 0..63 directly (bottom-right = 32, upward by 4 per col, moving right-to-left).
///   0..31   -> folded into right 8 columns (0..31, same cells as 32..63).
///   96..127 -> folded into left 8 columns (32..63, same cells as 64..95).
int MIDIActivityKeyCellForPitch(uint8_t pitch);

/// Converts a key cell index (0..63) to visual grid coordinates:
///   colFromLeft: 0 (leftmost) .. 15 (rightmost)
///   rowFromBottom: 0 (bottom) .. 3 (top)
void MIDIActivityGridCoordsForKeyCell(int cellIndex, int *outColFromLeft, int *outRowFromBottom);

/// Inverse mapping for the primary 32..95 key grid (useful for hit-testing / click-to-play).
/// Returns 32..95 for valid (colFromLeft 0..15, rowFromBottom 0..3), or 0xFF if out of bounds.
uint8_t MIDIActivityPitchForGridCoords(int colFromLeft, int rowFromBottom);

/// Maps channel grid coordinates (colFromLeft 0..3, rowFromTop 0..3) to channel 0x00..0x0F.
int MIDIActivityChannelForGridCoords(int colFromLeft, int rowFromTop);

/// Maps a macOS US-ANSI hardware virtual keyCode to a MIDI pitch (38..91) in the 4-row chromatic
/// layout crawling up & left, anchored at m/j/u/7 = 60/61/62/63 (Middle C).
/// Returns 0xFF if the keyCode is not a playable Qwerty key.
uint8_t MIDIActivityPitchForQwertyKeyCode(uint16_t keyCode);

/// Hit-tests a point (x, y) in MIDIKeyGridView coordinates (bottom-left origin) against all 64 cells.
/// Returns a 64-bit bitmask where bit `cellIndex` (pitch = 32 + cellIndex) is set for every hit cell.
/// Cells tile without dead space and overlap neighbors by `overlapPoints` (so 1, 2, or 4 bits may be set).
/// Outer edge cells use the same hit-box size as interior cells.
uint64_t MIDIActivityHitTestKeyMask(double x,
                                    double y,
                                    double cellSize,
                                    double cellGap,
                                    double overlapPoints);

typedef struct {
    uint64_t noteOffMask; ///< Send Note Off for these cell bits first.
    uint64_t noteOnMask;  ///< Then send Note On for these cell bits (may overlap noteOffMask on re-strike).
} MIDIStrumTransition;

#ifdef __cplusplus
} // extern "C"
#endif

#ifdef __cplusplus

/// Pure per-slot state machine for click/strum & Qwerty playing with Shift-sustain and re-strike.
struct MIDIStrumSlotState {
    uint64_t dragMask = 0;      ///< Keys currently under the mouse pointer during a drag.
    uint64_t qwertyMask = 0;    ///< Keys currently held down on the ASCII keyboard.
    uint64_t sustainedMask = 0; ///< Keys latched by Shift sustain.

    /// Update the set of keys currently under the pointer.
    /// When shiftDown is true, newly entered keys that are already sustained re-strike (Note Off + Note On).
    MIDIStrumTransition updateDragMask(uint64_t newDragMask, bool shiftDown);

    /// Handle a single Qwerty key press (isDown=true) or release (isDown=false) for a 0..63 cell bit.
    /// When shiftDown is true, pressing an already-sustained key re-strikes it cleanly.
    MIDIStrumTransition setQwertyKeyDown(uint64_t keyBit, bool isDown, bool shiftDown);

    /// Release all physically held Qwerty keys (e.g., when keyboard focus leaves this slot).
    /// Any keys still held by dragMask or Shift-sustained remain sounding.
    MIDIStrumTransition releaseQwertyKeys();

    /// Handle Shift modifier changes (pressing Shift latches current dragMask | qwertyMask;
    /// releasing clears sustained notes except any keys still held under mouse or Qwerty).
    MIDIStrumTransition setShiftDown(bool shiftDown);

    /// Release all dragged, Qwerty, and sustained notes (e.g. window resign key or slot removal).
    MIDIStrumTransition releaseAll();

    uint64_t playingMask() const { return dragMask | qwertyMask | sustainedMask; }
};

/// Pure C++ real-time-safe MIDI activity state core.
/// Can be updated directly from CoreMIDI callbacks and audio render threads without ObjC messaging.
class MIDIActivityCore {
public:
    MIDIActivityCore();

    void recordMIDI1Message(uint8_t status, uint8_t data1, uint8_t data2, double nowSeconds, bool tryLock = false);
    void recordSysEx(double nowSeconds, bool tryLock = false);
    void recordEventList(const MIDIEventList *evtlist, double nowSeconds, bool tryLock = false);

    MIDIActivitySnapshot snapshotAtTime(double nowSeconds);
    void reset();

    double orphanNoteTimeoutSeconds() const { return _orphanNoteTimeout; }
    void setOrphanNoteTimeoutSeconds(double seconds);

private:
    struct NoteState {
        bool held = false;
        double heldSince = 0.0;
    };

    void recordMIDI1Locked(uint8_t status, uint8_t data1, uint8_t data2, double nowSeconds);
    void recordSysExLocked(double nowSeconds);
    void recordEventListLocked(const MIDIEventList *evtlist, double nowSeconds);
    void clearChannelNotesLocked(uint8_t channel);
    void clearAllNotesLocked();

    os_unfair_lock _lock = OS_UNFAIR_LOCK_INIT;
    double _orphanNoteTimeout = kMIDIActivityOrphanNoteTimeoutSeconds;

    std::array<std::array<NoteState, 128>, 16> _notes{};
    std::array<double, 16> _chanLastNoteOn{};
    std::array<double, 16> _chanLastControl{};
    std::array<double, 16> _chanLastSysEx{};
    std::array<double, 64> _keyLastAttack{};

    double _lastClockTime = -1.0;
    double _lastActiveSensingTime = -1.0;
};

#endif

/// Objective-C wrapper around MIDIActivityCore for UI polling and unit testing.
@interface MIDIActivityTracker : NSObject

@property (nonatomic, assign) double orphanNoteTimeoutSeconds;

+ (double)currentTimestampSeconds;

- (instancetype)init;
#ifdef __cplusplus
- (instancetype)initWithCore:(std::shared_ptr<MIDIActivityCore>)core NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) std::shared_ptr<MIDIActivityCore> core;
#endif

- (void)recordMIDI1Status:(uint8_t)status data1:(uint8_t)data1 data2:(uint8_t)data2 atTime:(double)nowSeconds;
- (void)recordSysExAtTime:(double)nowSeconds;
- (void)recordEventList:(const MIDIEventList *)evtlist atTime:(double)nowSeconds;

- (MIDIActivitySnapshot)snapshotAtTime:(double)nowSeconds;
- (MIDIActivitySnapshot)currentSnapshot;
- (void)reset;

@end

NS_ASSUME_NONNULL_END
