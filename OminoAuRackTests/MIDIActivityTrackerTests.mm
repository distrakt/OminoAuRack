// Motivation (from user):
// Show MIDI activity in the rack per slot: a 4x4 active-channels grid (0x00 top-left .. 0x0F
// bottom-right), a 16x4 active-keys grid (bottom-right = pitch 32 upward and walking left like a
// right hand on an ASCII keyboard, Middle C marked, pitches outside 32..95 folded into the right/left
// 8 columns), and updated MIDI In/Out LEDs using green (bright flash -> lower sustain while held),
// amber (fast-fading controls), and blue (fast-fading SysEx). Notes stack across pitches and
// channels, orphaned Note-Ons time out after 30 s, channel-less messages map to channel 0x0, and
// Clock (0xF8) / Active Sensing (0xFE) are tracked with timeouts internally without displaying yet.

#import <XCTest/XCTest.h>
#import <CoreMIDI/CoreMIDI.h>
#import "MIDIActivityTracker.h"

@interface MIDIActivityTrackerTests : XCTestCase
@end

@implementation MIDIActivityTrackerTests

- (void)testInitialSnapshotIsIdle {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];
    MIDIActivitySnapshot snap = [tracker snapshotAtTime:1.0];

    XCTAssertEqual(snap.summary.kind, MIDIActivityKindNone);
    XCTAssertEqual(snap.summary.intensity, 0.0f);
    XCTAssertFalse(snap.clockActive);
    XCTAssertFalse(snap.activeSensingActive);

    for (int ch = 0; ch < 16; ++ch) {
        XCTAssertEqual(snap.channels[ch].kind, MIDIActivityKindNone);
        XCTAssertEqual(snap.channels[ch].intensity, 0.0f);
    }
    for (int k = 0; k < 64; ++k) {
        XCTAssertEqual(snap.keys[k], 0.0f);
    }
}

- (void)testKeyGridGeometryAndOutOfRangeFolding {
    // Bottom-right column bottom-to-top: pitches 32, 33, 34, 35.
    int col = -1, row = -1;
    MIDIActivityGridCoordsForKeyCell(MIDIActivityKeyCellForPitch(32), &col, &row);
    XCTAssertEqual(col, 15);
    XCTAssertEqual(row, 0);
    XCTAssertEqual(MIDIActivityPitchForGridCoords(15, 0), 32);

    MIDIActivityGridCoordsForKeyCell(MIDIActivityKeyCellForPitch(35), &col, &row);
    XCTAssertEqual(col, 15);
    XCTAssertEqual(row, 3);
    XCTAssertEqual(MIDIActivityPitchForGridCoords(15, 3), 35);

    // Middle C (pitch 60): cell 28 -> col 8 from left (7 from right), bottom row.
    XCTAssertEqual(MIDIActivityKeyCellForPitch(60), kMIDIActivityMiddleCCellIndex);
    MIDIActivityGridCoordsForKeyCell(kMIDIActivityMiddleCCellIndex, &col, &row);
    XCTAssertEqual(col, 8);
    XCTAssertEqual(row, 0);
    XCTAssertEqual(MIDIActivityPitchForGridCoords(8, 0), 60);

    // Top-left cell: pitch 95.
    MIDIActivityGridCoordsForKeyCell(MIDIActivityKeyCellForPitch(95), &col, &row);
    XCTAssertEqual(col, 0);
    XCTAssertEqual(row, 3);
    XCTAssertEqual(MIDIActivityPitchForGridCoords(0, 3), 95);

    // Out-of-range folding: <32 folds into right 8 columns (cells 0..31);
    // >95 folds into left 8 columns (cells 32..63).
    XCTAssertEqual(MIDIActivityKeyCellForPitch(0),  MIDIActivityKeyCellForPitch(32));
    XCTAssertEqual(MIDIActivityKeyCellForPitch(31), MIDIActivityKeyCellForPitch(63));
    XCTAssertEqual(MIDIActivityKeyCellForPitch(96), MIDIActivityKeyCellForPitch(64));
    XCTAssertEqual(MIDIActivityKeyCellForPitch(127), MIDIActivityKeyCellForPitch(95));

    // Channel 4x4 grid: top row 0x00..0x03, bottom-right 0x0F.
    XCTAssertEqual(MIDIActivityChannelForGridCoords(0, 0), 0x00);
    XCTAssertEqual(MIDIActivityChannelForGridCoords(3, 0), 0x03);
    XCTAssertEqual(MIDIActivityChannelForGridCoords(3, 3), 0x0F);
}

- (void)testNoteAttackDecaysToSustainAndClearsOnNoteOff {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];
    [tracker recordMIDI1Status:0x92 data1:60 data2:100 atTime:10.0]; // Ch 2, Middle C

    // Immediate attack flash is bright green (1.0).
    MIDIActivitySnapshot s0 = [tracker snapshotAtTime:10.0];
    XCTAssertEqual(s0.summary.kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s0.summary.intensity, 1.0f, 0.001f);
    XCTAssertEqual(s0.channels[2].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s0.channels[2].intensity, 1.0f, 0.001f);
    XCTAssertEqualWithAccuracy(s0.keys[kMIDIActivityMiddleCCellIndex], 1.0f, 0.001f);

    // After flash decay while still held, settles to lower sustain green.
    MIDIActivitySnapshot s1 = [tracker snapshotAtTime:(10.0 + kMIDIActivityFlashDecaySeconds + 0.1)];
    XCTAssertEqual(s1.summary.kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s1.summary.intensity, kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s1.channels[2].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s1.channels[2].intensity, kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqualWithAccuracy(s1.keys[kMIDIActivityMiddleCCellIndex], kMIDIActivitySustainIntensity, 0.001f);

    // Note-Off (including Note-On velocity 0) turns off sustained green.
    [tracker recordMIDI1Status:0x92 data1:60 data2:0 atTime:12.0];
    MIDIActivitySnapshot s2 = [tracker snapshotAtTime:12.0];
    XCTAssertEqual(s2.summary.kind, MIDIActivityKindNone);
    XCTAssertEqual(s2.channels[2].kind, MIDIActivityKindNone);
    XCTAssertEqual(s2.keys[kMIDIActivityMiddleCCellIndex], 0.0f);
}

- (void)testStackedNotesSameChannelAndAcrossChannels {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];

    // Same channel: play C (60), play D (62), release C -> D stays live + Ch 1 & summary stay sustained.
    const double settledDelta = kMIDIActivityFlashDecaySeconds + 0.1;
    [tracker recordMIDI1Status:0x91 data1:60 data2:90 atTime:1.0];
    [tracker recordMIDI1Status:0x91 data1:62 data2:90 atTime:1.5];
    [tracker recordMIDI1Status:0x81 data1:60 data2:0  atTime:2.0];

    MIDIActivitySnapshot s1 = [tracker snapshotAtTime:(2.0 + settledDelta)];
    XCTAssertEqual(s1.keys[MIDIActivityKeyCellForPitch(60)], 0.0f);
    XCTAssertEqualWithAccuracy(s1.keys[MIDIActivityKeyCellForPitch(62)], kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s1.channels[1].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s1.channels[1].intensity, kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s1.summary.kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s1.summary.intensity, kMIDIActivitySustainIntensity, 0.001f);

    // Release D -> everything clears.
    [tracker recordMIDI1Status:0x81 data1:62 data2:0 atTime:4.0];
    XCTAssertEqual([tracker snapshotAtTime:4.0].summary.kind, MIDIActivityKindNone);

    // Across channels: Ch 1 play C, Ch 2 play C, Ch 1 release C -> C stays sustained, Ch 2 sustained, Ch 1 off.
    [tracker recordMIDI1Status:0x91 data1:60 data2:90 atTime:5.0];
    [tracker recordMIDI1Status:0x92 data1:60 data2:90 atTime:5.5];
    [tracker recordMIDI1Status:0x81 data1:60 data2:0  atTime:6.0];

    MIDIActivitySnapshot s2 = [tracker snapshotAtTime:(6.0 + settledDelta)];
    XCTAssertEqualWithAccuracy(s2.keys[MIDIActivityKeyCellForPitch(60)], kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s2.channels[1].kind, MIDIActivityKindNone);
    XCTAssertEqual(s2.channels[2].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s2.channels[2].intensity, kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s2.summary.kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(s2.summary.intensity, kMIDIActivitySustainIntensity, 0.001f);

    // Folded pitch stacking: pitch 28 folds onto cell 28 (same as Middle C 60).
    [tracker recordMIDI1Status:0x93 data1:28 data2:90 atTime:8.0];
    [tracker recordMIDI1Status:0x82 data1:60 data2:0  atTime:8.5];
    MIDIActivitySnapshot s3 = [tracker snapshotAtTime:(8.5 + settledDelta)];
    XCTAssertEqualWithAccuracy(s3.keys[MIDIActivityKeyCellForPitch(60)], kMIDIActivitySustainIntensity, 0.001f);
    XCTAssertEqual(s3.channels[3].kind, MIDIActivityKindNote);
}

- (void)testOrphanNoteExpiresAfter30Seconds {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];
    XCTAssertEqualWithAccuracy(tracker.orphanNoteTimeoutSeconds, 30.0, 0.001);

    [tracker recordMIDI1Status:0x90 data1:64 data2:100 atTime:100.0];

    // Still sustained at 29.5 s.
    MIDIActivitySnapshot before = [tracker snapshotAtTime:129.5];
    XCTAssertEqual(before.summary.kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(before.keys[MIDIActivityKeyCellForPitch(64)], kMIDIActivitySustainIntensity, 0.001f);

    // Expired at 30.0 s.
    MIDIActivitySnapshot after = [tracker snapshotAtTime:130.0];
    XCTAssertEqual(after.summary.kind, MIDIActivityKindNone);
    XCTAssertEqual(after.channels[0].kind, MIDIActivityKindNone);
    XCTAssertEqual(after.keys[MIDIActivityKeyCellForPitch(64)], 0.0f);
}

- (void)testControlAmberSysExBlueAndSustainHandback {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];

    const double afterFade = kMIDIActivityFlashDecaySeconds + 0.05;

    // Control message on ch 5 -> amber fast fade.
    [tracker recordMIDI1Status:0xB5 data1:74 data2:64 atTime:1.0];
    MIDIActivitySnapshot sc0 = [tracker snapshotAtTime:1.0];
    XCTAssertEqual(sc0.channels[5].kind, MIDIActivityKindControl);
    XCTAssertEqualWithAccuracy(sc0.channels[5].intensity, 1.0f, 0.001f);
    XCTAssertEqual(sc0.summary.kind, MIDIActivityKindControl);

    // Fast fade finishes after kMIDIActivityFlashDecaySeconds.
    MIDIActivitySnapshot sc1 = [tracker snapshotAtTime:(1.0 + afterFade)];
    XCTAssertEqual(sc1.channels[5].kind, MIDIActivityKindNone);
    XCTAssertEqual(sc1.summary.kind, MIDIActivityKindNone);

    // SysEx (channel-less) maps to channel 0x0 as blue and fades fast.
    [tracker recordSysExAtTime:3.0];
    MIDIActivitySnapshot sx0 = [tracker snapshotAtTime:3.0];
    XCTAssertEqual(sx0.channels[0].kind, MIDIActivityKindSysEx);
    XCTAssertEqualWithAccuracy(sx0.channels[0].intensity, 1.0f, 0.001f);
    XCTAssertEqual(sx0.summary.kind, MIDIActivityKindSysEx);

    MIDIActivitySnapshot sx1 = [tracker snapshotAtTime:(3.0 + afterFade)];
    XCTAssertEqual(sx1.channels[0].kind, MIDIActivityKindNone);

    // While a note is sustained on ch 0, a CC flashes amber then hands back to sustain green.
    [tracker recordMIDI1Status:0x90 data1:60 data2:100 atTime:5.0];
    [tracker recordMIDI1Status:0xB0 data1:1  data2:80  atTime:6.0];
    MIDIActivitySnapshot sFlash = [tracker snapshotAtTime:6.02];
    XCTAssertEqual(sFlash.channels[0].kind, MIDIActivityKindControl);
    MIDIActivitySnapshot sAfter = [tracker snapshotAtTime:(6.0 + afterFade)];
    XCTAssertEqual(sAfter.channels[0].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(sAfter.channels[0].intensity, kMIDIActivitySustainIntensity, 0.001f);

    // All Notes Off (CC 123) clears held notes on that channel.
    [tracker recordMIDI1Status:0xB0 data1:123 data2:0 atTime:8.0];
    MIDIActivitySnapshot sCleared = [tracker snapshotAtTime:(8.0 + afterFade)];
    XCTAssertEqual(sCleared.channels[0].kind, MIDIActivityKindNone);
    XCTAssertEqual(sCleared.keys[MIDIActivityKeyCellForPitch(60)], 0.0f);
}

- (void)testClockAndActiveSensingTrackedWithoutDisplay {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];

    [tracker recordMIDI1Status:0xF8 data1:0 data2:0 atTime:10.0]; // MIDI Clock
    [tracker recordMIDI1Status:0xFE data1:0 data2:0 atTime:10.1]; // Active Sensing

    MIDIActivitySnapshot active = [tracker snapshotAtTime:10.2];
    XCTAssertTrue(active.clockActive);
    XCTAssertTrue(active.activeSensingActive);
    // Neither lights channel 0 or summary LED.
    XCTAssertEqual(active.channels[0].kind, MIDIActivityKindNone);
    XCTAssertEqual(active.summary.kind, MIDIActivityKindNone);

    // Both time out cleanly.
    MIDIActivitySnapshot expired = [tracker snapshotAtTime:11.0];
    XCTAssertFalse(expired.clockActive);
    XCTAssertFalse(expired.activeSensingActive);
}

- (void)testUMPDecodingInEventList {
    MIDIActivityTracker *tracker = [[MIDIActivityTracker alloc] init];

    uint8_t buf[256] = {};
    MIDIEventList *list = reinterpret_cast<MIDIEventList *>(buf);
    MIDIEventPacket *pkt = MIDIEventListInit(list, kMIDIProtocol_1_0);

    // UMP MIDI 1.0 Note On ch 3, pitch 67, vel 110; plus SysEx7 64-bit packet.
    const UInt32 noteOnWord = (0x2u << 28) | (0x93u << 16) | (67u << 8) | 110u;
    const UInt32 sysexWords[2] = {(0x3u << 28) | (0x0u << 20) | (2u << 16) | (0x7Eu << 8) | 0x7Fu, 0u};
    pkt = MIDIEventListAdd(list, sizeof(buf), pkt, 0, 1, &noteOnWord);
    MIDIEventListAdd(list, sizeof(buf), pkt, 0, 2, sysexWords);

    [tracker recordEventList:list atTime:20.0];
    MIDIActivitySnapshot snap = [tracker snapshotAtTime:20.0];

    XCTAssertEqual(snap.channels[3].kind, MIDIActivityKindNote);
    XCTAssertEqualWithAccuracy(snap.keys[MIDIActivityKeyCellForPitch(67)], 1.0f, 0.001f);
    XCTAssertEqual(snap.channels[0].kind, MIDIActivityKindSysEx);
    XCTAssertEqual(snap.summary.kind, MIDIActivityKindSysEx); // Tie-breaker: SysEx > Note at same timestamp
}

@end
