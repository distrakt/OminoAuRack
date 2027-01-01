#import <XCTest/XCTest.h>
#import "RackDocument.h"

#pragma mark - Lightweight Fakes for Hardware-Free Unit Testing

@interface FakeSynthSlot : NSObject
@property (nonatomic, strong) NSUUID *slotID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, assign) AudioComponentDescription componentDescription;
@property (nonatomic, assign) float volume;
@property (nonatomic, assign) int slotIndex;
@property (nonatomic, assign) NSRect savedUIWindowFrame;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *fullState;
- (nullable NSDictionary<NSString *, id> *)sanitizedFullState;
@end

@implementation FakeSynthSlot
- (nullable NSDictionary<NSString *, id> *)sanitizedFullState {
    return self.fullState;
}
@end

@interface FakeRackEngine : NSObject
@property (nonatomic, strong) NSMutableArray<FakeSynthSlot *> *mutableSlots;
@property (nonatomic, copy, nullable) NSString *currentOutputDeviceUID;
@property (nonatomic, assign) BOOL hogModeEnabled;
@property (nonatomic, assign) float masterGain;
@property (nonatomic, assign) int slotIndex;
@property (nonatomic, copy, nullable) void (^onEngineStateChanged)(void);

// Verification hooks
@property (nonatomic, assign) NSInteger removeAllSlotsCallCount;
@property (nonatomic, copy, nullable) NSString *requestedDeviceUID;
@property (nonatomic, assign) BOOL shouldFailDeviceSelect;
@property (nonatomic, assign) BOOL shouldFailHogMode;
@property (nonatomic, copy, nullable) void (^onBeforeAddSynthComplete)(void);
@end

@implementation FakeRackEngine

- (instancetype)init {
    self = [super init];
    if (self) {
        _mutableSlots = [NSMutableArray array];
        _masterGain = 1.0f;
    }
    return self;
}

- (NSArray *)slots {
    return [_mutableSlots copy];
}

- (void)removeAllSlots {
    _removeAllSlotsCallCount++;
    [_mutableSlots removeAllObjects];
    _slotIndex = 0;
}

- (BOOL)selectOutputDeviceWithUID:(NSString *)deviceUID error:(NSError * _Nullable * _Nullable)error {
    _requestedDeviceUID = [deviceUID copy];
    if (_shouldFailDeviceSelect) {
        if (error) {
            *error = [NSError errorWithDomain:@"FakeRackEngine" code:-1 userInfo:@{NSLocalizedDescriptionKey: @"Unavailable device"}];
        }
        return NO;
    }
    _currentOutputDeviceUID = [deviceUID copy];
    return YES;
}

- (BOOL)setHogMode:(BOOL)enabled error:(NSError * _Nullable * _Nullable)error {
    if (_shouldFailHogMode) {
        if (error) {
            *error = [NSError errorWithDomain:@"FakeRackEngine" code:-2 userInfo:@{NSLocalizedDescriptionKey: @"Hog Mode unavailable"}];
        }
        return NO;
    }
    _hogModeEnabled = enabled;
    return YES;
}

- (void)addSynthWithComponentDescription:(AudioComponentDescription)desc
                                  slotID:(nullable NSUUID *)slotID
                             displayName:(nullable NSString *)customName
                                  volume:(float)volume
                               fullState:(nullable NSDictionary<NSString *, id> *)fullState
                               slotIndex:(int)slotIndex
                              completion:(void (^)(SynthSlot * _Nullable slot, NSError * _Nullable error))completion {
    if (_onBeforeAddSynthComplete) {
        _onBeforeAddSynthComplete();
    }

    FakeSynthSlot *slot = [[FakeSynthSlot alloc] init];
    slot.slotID = slotID ?: [NSUUID UUID];
    slot.displayName = customName ?: @"Synth";
    slot.componentDescription = desc;
    slot.volume = volume;
    slot.slotIndex = slotIndex;
    slot.fullState = fullState;
    [_mutableSlots addObject:slot];

    if (completion) {
        completion((SynthSlot *)slot, nil);
    }
}

@end

#pragma mark - RackDocumentTests

@interface RackDocumentTests : XCTestCase
@end

@implementation RackDocumentTests {
    NSURL *_tempDir;
}

- (void)setUp {
    [super setUp];
    NSString *unique = [NSString stringWithFormat:@"OminoAuRackTests-%@", [NSUUID UUID].UUIDString];
    _tempDir = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                URLByAppendingPathComponent:unique isDirectory:YES];
    NSError *err = nil;
    BOOL ok = [[NSFileManager defaultManager] createDirectoryAtURL:_tempDir
                                       withIntermediateDirectories:YES
                                                        attributes:nil
                                                             error:&err];
    XCTAssertTrue(ok, @"Failed to create temp dir: %@", err);
}

- (void)tearDown {
    if (_tempDir) {
        [[NSFileManager defaultManager] removeItemAtURL:_tempDir error:nil];
        _tempDir = nil;
    }
    [super tearDown];
}

- (void)testDefaultDocumentURLPath {
    NSURL *url = [RackDocument defaultDocumentURL];
    XCTAssertNotNil(url);
    XCTAssertTrue([url.path hasSuffix:@"Application Support/OminoAuRack/DefaultRack.aurack"],
                  @"Unexpected default document path: %@", url.path);
}

- (void)testSaveAndLoadRoundTripPreservesAllFields {
    FakeRackEngine *source = [[FakeRackEngine alloc] init];
    source.masterGain = 0.72f;
    source.hogModeEnabled = YES;
    source.currentOutputDeviceUID = @"AppleUSBAudioEngine:TestDAC:01";
    source.slotIndex = 5;

    NSUUID *uuid1 = [NSUUID UUID];
    FakeSynthSlot *slot1 = [[FakeSynthSlot alloc] init];
    slot1.slotID = uuid1;
    slot1.displayName = @"Lead Synth";
    slot1.componentDescription = (AudioComponentDescription){
        .componentType = kAudioUnitType_MusicDevice,
        .componentSubType = 'dls ',
        .componentManufacturer = 'appl',
        .componentFlags = 0,
        .componentFlagsMask = 0,
    };
    slot1.volume = 0.85f;
    slot1.slotIndex = 1;
    slot1.fullState = @{
        @"presetName": @"Warm Pad",
        @"cutoff": @(0.42),
        @"blob": [NSData dataWithBytes:"ABCD" length:4],
        @"nested": @{ @"voices": @(8), @"tags": @[@"analog", @"pad"] },
    };

    NSUUID *uuid2 = [NSUUID UUID];
    FakeSynthSlot *slot2 = [[FakeSynthSlot alloc] init];
    slot2.slotID = uuid2;
    slot2.displayName = @"Bass #3";
    slot2.componentDescription = (AudioComponentDescription){
        .componentType = kAudioUnitType_MusicDevice,
        .componentSubType = 'samp',
        .componentManufacturer = 'appl',
        .componentFlags = 0,
        .componentFlagsMask = 0,
    };
    slot2.volume = 1.25f;
    slot2.slotIndex = 3; // Intentional gap (slot 2 deleted)
    slot2.fullState = nil;

    [source.mutableSlots addObjectsFromArray:@[slot1, slot2]];

    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"RoundTrip.aurack"];
    RackDocument *doc = [[RackDocument alloc] initWithURL:fileURL];

    NSError *saveErr = nil;
    BOOL saved = [doc saveEngine:(AudioGraphEngine *)source toURL:fileURL error:&saveErr];
    XCTAssertTrue(saved, @"Save failed: %@", saveErr);
    XCTAssertNil(saveErr);

    // Verify raw XML plist on disk
    NSData *rawData = [NSData dataWithContentsOfURL:fileURL];
    XCTAssertNotNil(rawData);
    NSPropertyListFormat format = NSPropertyListBinaryFormat_v1_0;
    NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:rawData
                                                                    options:NSPropertyListImmutable
                                                                     format:&format
                                                                      error:nil];
    XCTAssertEqual(format, NSPropertyListXMLFormat_v1_0);
    XCTAssertEqualObjects(plist[@"version"], @(1));
    XCTAssertEqualObjects(plist[@"slotIndex"], @(5));
    XCTAssertEqual([(NSArray *)plist[@"slots"] count], 2u);

    // Load back into a fresh engine
    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    __block BOOL engineStateChangedFired = NO;
    dest.onEngineStateChanged = ^{
        engineStateChangedFired = YES;
    };

    XCTestExpectation *loadedExp = [self expectationWithDescription:@"loadFromURL completed"];
    __block NSError *loadErr = nil;
    [doc loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        loadErr = error;
        [loadedExp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertNil(loadErr);
    XCTAssertFalse(doc.isRestoring);
    XCTAssertEqualObjects(doc.currentDocumentURL, fileURL);
    XCTAssertTrue(engineStateChangedFired);
    XCTAssertEqual(dest.removeAllSlotsCallCount, 1);
    XCTAssertEqualWithAccuracy(dest.masterGain, 0.72f, 0.0001f);
    XCTAssertTrue(dest.hogModeEnabled);
    XCTAssertEqualObjects(dest.currentOutputDeviceUID, @"AppleUSBAudioEngine:TestDAC:01");
    XCTAssertEqual(dest.slotIndex, 5);
    XCTAssertEqual(dest.mutableSlots.count, 2u);

    FakeSynthSlot *r1 = dest.mutableSlots[0];
    XCTAssertEqualObjects(r1.slotID, uuid1);
    XCTAssertEqualObjects(r1.displayName, @"Lead Synth");
    XCTAssertEqual(r1.componentDescription.componentType, kAudioUnitType_MusicDevice);
    XCTAssertEqual(r1.componentDescription.componentSubType, (OSType)'dls ');
    XCTAssertEqual(r1.componentDescription.componentManufacturer, (OSType)'appl');
    XCTAssertEqualWithAccuracy(r1.volume, 0.85f, 0.0001f);
    XCTAssertEqual(r1.slotIndex, 1);
    XCTAssertEqualObjects(r1.fullState, slot1.fullState);

    FakeSynthSlot *r2 = dest.mutableSlots[1];
    XCTAssertEqualObjects(r2.slotID, uuid2);
    XCTAssertEqualObjects(r2.displayName, @"Bass #3");
    XCTAssertEqualWithAccuracy(r2.volume, 1.25f, 0.0001f);
    XCTAssertEqual(r2.slotIndex, 3);
    XCTAssertNil(r2.fullState);
}

- (void)testSaveCreatesMissingParentDirectories {
    NSURL *nestedURL = [[_tempDir URLByAppendingPathComponent:@"nested/sub/dir" isDirectory:YES]
                        URLByAppendingPathComponent:@"AutoCreated.aurack"];
    FakeRackEngine *engine = [[FakeRackEngine alloc] init];
    RackDocument *doc = [[RackDocument alloc] initWithURL:nestedURL];

    NSError *err = nil;
    BOOL saved = [doc saveEngine:(AudioGraphEngine *)engine toURL:nestedURL error:&err];
    XCTAssertTrue(saved, @"Expected nested save to succeed: %@", err);
    XCTAssertTrue([[NSFileManager defaultManager] fileExistsAtPath:nestedURL.path]);
}

- (void)testLoadLegacyDocumentWithoutSlotIndexOrMasterDefaults {
    // Older .aurack format before slotIndex, masterGain, or hogMode were added
    NSDictionary *legacyPlist = @{
        @"version": @(1),
        @"slots": @[
            @{
                @"name": @"Legacy Synth",
                @"componentType": @(kAudioUnitType_MusicDevice),
                @"componentSubType": @((UInt32)'dls '),
                @"componentManufacturer": @((UInt32)'appl'),
            },
        ],
    };
    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"Legacy.aurack"];
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:legacyPlist
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:nil];
    XCTAssertTrue([xml writeToURL:fileURL atomically:YES]);

    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    dest.masterGain = 0.25f;
    dest.hogModeEnabled = YES;
    dest.slotIndex = 99;

    RackDocument *doc = [[RackDocument alloc] initWithURL:fileURL];
    XCTestExpectation *exp = [self expectationWithDescription:@"legacy load"];
    [doc loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        XCTAssertNil(error);
        [exp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertEqual(dest.slotIndex, 0);
    XCTAssertEqualWithAccuracy(dest.masterGain, 1.0f, 0.0001f);
    XCTAssertFalse(dest.hogModeEnabled);
    XCTAssertEqual(dest.mutableSlots.count, 1u);
    XCTAssertEqualObjects(dest.mutableSlots[0].displayName, @"Legacy Synth");
    XCTAssertEqualWithAccuracy(dest.mutableSlots[0].volume, 1.0f, 0.0001f);
    XCTAssertEqual(dest.mutableSlots[0].slotIndex, 0);
}

- (void)testLoadSkipsCorruptSlotEntriesAndRestoresValidOnes {
    NSDictionary *plist = @{
        @"version": @(1),
        @"slotIndex": @(4),
        @"slots": @[
            @"not-a-dictionary",
            @{ @"name": @"Missing Component Description" },
            @{
                @"name": @"Valid Synth",
                @"componentType": @(kAudioUnitType_MusicDevice),
                @"componentSubType": @((UInt32)'dls '),
                @"componentManufacturer": @((UInt32)'appl'),
                @"volume": @(0.5),
                @"slotIndex": @(4),
            },
        ],
    };
    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"PartialCorrupt.aurack"];
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plist
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:nil];
    XCTAssertTrue([xml writeToURL:fileURL atomically:YES]);

    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    RackDocument *doc = [[RackDocument alloc] initWithURL:fileURL];
    XCTestExpectation *exp = [self expectationWithDescription:@"partial corrupt load"];
    [doc loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        XCTAssertNil(error);
        [exp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertEqual(dest.mutableSlots.count, 1u);
    XCTAssertEqualObjects(dest.mutableSlots[0].displayName, @"Valid Synth");
    XCTAssertEqual(dest.mutableSlots[0].slotIndex, 4);
}

- (void)testLoadMalformedAndMissingFilesReturnErrors {
    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    RackDocument *doc = [[RackDocument alloc] initWithURL:[_tempDir URLByAppendingPathComponent:@"Unused.aurack"]];

    // 1. Missing file
    {
        NSURL *missing = [_tempDir URLByAppendingPathComponent:@"DoesNotExist.aurack"];
        XCTestExpectation *exp = [self expectationWithDescription:@"missing file"];
        __block NSError *receivedError = nil;
        [doc loadFromURL:missing intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
            receivedError = error;
            [exp fulfill];
        }];
        [self waitForExpectationsWithTimeout:2.0 handler:nil];
        XCTAssertNotNil(receivedError);
    }

    // 2. Garbage non-plist bytes
    {
        NSURL *garbage = [_tempDir URLByAppendingPathComponent:@"Garbage.aurack"];
        [@"<<< not a valid plist >>>" writeToURL:garbage atomically:YES encoding:NSUTF8StringEncoding error:nil];
        XCTestExpectation *exp = [self expectationWithDescription:@"garbage plist"];
        __block NSError *receivedError = nil;
        [doc loadFromURL:garbage intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
            receivedError = error;
            [exp fulfill];
        }];
        [self waitForExpectationsWithTimeout:2.0 handler:nil];
        XCTAssertNotNil(receivedError);
    }

    // 3. Valid plist, but root is an NSArray instead of NSDictionary
    {
        NSURL *arrayRoot = [_tempDir URLByAppendingPathComponent:@"ArrayRoot.aurack"];
        NSData *xml = [NSPropertyListSerialization dataWithPropertyList:@[@"wrong", @"root"]
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:nil];
        [xml writeToURL:arrayRoot atomically:YES];
        XCTestExpectation *exp = [self expectationWithDescription:@"array root plist"];
        __block NSError *receivedError = nil;
        [doc loadFromURL:arrayRoot intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
            receivedError = error;
            [exp fulfill];
        }];
        [self waitForExpectationsWithTimeout:2.0 handler:nil];
        XCTAssertNotNil(receivedError);
    }
}

- (void)testAutoSaveSuppressedDuringRestoreAndFlushesOtherwise {
    NSDictionary *initialPlist = @{
        @"version": @(1),
        @"masterGain": @(0.9),
        @"slotIndex": @(2),
        @"slots": @[
            @{
                @"name": @"Keep Me",
                @"componentType": @(kAudioUnitType_MusicDevice),
                @"componentSubType": @((UInt32)'dls '),
                @"componentManufacturer": @((UInt32)'appl'),
                @"slotIndex": @(2),
            },
        ],
    };
    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"AutoSave.aurack"];
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:initialPlist
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:nil];
    XCTAssertTrue([xml writeToURL:fileURL atomically:YES]);

    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    RackDocument *doc = [[RackDocument alloc] initWithURL:fileURL];

    __weak RackDocument *weakDoc = doc;
    __weak FakeRackEngine *weakDest = dest;
    __block BOOL observedRestoringFlag = NO;
    dest.onBeforeAddSynthComplete = ^{
        observedRestoringFlag = weakDoc.isRestoring;
        // Attempt flush during restore — must be ignored so partial state doesn't overwrite disk.
        [weakDoc flushAutoSaveForEngine:(AudioGraphEngine *)weakDest];
    };

    XCTestExpectation *exp = [self expectationWithDescription:@"restore with autosave guard"];
    [doc loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        XCTAssertNil(error);
        [exp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertTrue(observedRestoringFlag);
    XCTAssertFalse(doc.isRestoring);

    // File on disk must still have the original slot (was not overwritten with 0 slots mid-restore).
    NSDictionary *afterRestore = [NSDictionary dictionaryWithContentsOfURL:fileURL];
    XCTAssertEqual([(NSArray *)afterRestore[@"slots"] count], 1u);

    // Now flush normally after modifying masterGain — must write to disk.
    dest.masterGain = 0.33f;
    [doc scheduleAutoSaveForEngine:(AudioGraphEngine *)dest];
    [doc flushAutoSaveForEngine:(AudioGraphEngine *)dest];

    NSDictionary *afterFlush = [NSDictionary dictionaryWithContentsOfURL:fileURL];
    XCTAssertEqualWithAccuracy([afterFlush[@"masterGain"] floatValue], 0.33f, 0.0001f);
}

// Motivation (from user):
// At document open time AUs can take a while to load; showing fully drawn slot placeholders in
// a "still loading" cyan-tinted background that flip to live color from top to bottom makes
// loading progress self-explanatory.
- (void)testPendingRestoreSlotsDrainTopToBottomDuringLoad {
    NSUUID *id1 = [NSUUID UUID];
    NSUUID *id2 = [NSUUID UUID];
    NSDictionary *plist = @{
        @"version": @(1),
        @"masterGain": @(0.8),
        @"slotIndex": @(3),
        @"slots": @[
            @{
                @"uuid": id1.UUIDString,
                @"name": @"First Synth",
                @"componentType": @(kAudioUnitType_MusicDevice),
                @"componentSubType": @((UInt32)'syn1'),
                @"componentManufacturer": @((UInt32)'test'),
                @"volume": @(0.6),
                @"slotIndex": @(1),
            },
            @"corrupt-entry-ignored",
            @{
                @"uuid": id2.UUIDString,
                @"name": @"Second Synth",
                @"componentType": @(kAudioUnitType_MusicDevice),
                @"componentSubType": @((UInt32)'syn2'),
                @"componentManufacturer": @((UInt32)'test'),
                @"volume": @(0.9),
                @"slotIndex": @(3),
            },
        ],
    };

    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"PendingDrain.aurack"];
    NSData *xml = [NSPropertyListSerialization dataWithPropertyList:plist
                                                             format:NSPropertyListXMLFormat_v1_0
                                                            options:0
                                                              error:nil];
    XCTAssertTrue([xml writeToURL:fileURL atomically:YES]);

    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    RackDocument *doc = [[RackDocument alloc] initWithURL:fileURL];

    NSMutableArray<NSNumber *> *pendingCountsDuringLoad = [NSMutableArray array];
    NSMutableArray<NSString *> *firstPendingNames = [NSMutableArray array];
    __block NSUInteger observedTotal = 0;

    __weak RackDocument *weakDoc = doc;
    dest.onBeforeAddSynthComplete = ^{
        RackDocument *strongDoc = weakDoc;
        if (!strongDoc) return;
        observedTotal = strongDoc.totalRestoreSlotCount;
        [pendingCountsDuringLoad addObject:@(strongDoc.pendingRestoreSlots.count)];
        if (strongDoc.pendingRestoreSlots.count > 0) {
            [firstPendingNames addObject:strongDoc.pendingRestoreSlots.firstObject.displayName];
        }
    };

    XCTestExpectation *exp = [self expectationWithDescription:@"load pending drain"];
    [doc loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        XCTAssertNil(error);
        [exp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    // Corrupt entry was filtered out; 2 valid slots drained top-to-bottom: 2 -> 1 -> 0.
    XCTAssertEqual(observedTotal, 2u);
    XCTAssertEqualObjects(pendingCountsDuringLoad, (@[@(2), @(1)]));
    XCTAssertEqualObjects(firstPendingNames, (@[@"First Synth", @"Second Synth"]));
    XCTAssertEqual(doc.pendingRestoreSlots.count, 0u);
    XCTAssertEqual(doc.totalRestoreSlotCount, 0u);
    XCTAssertFalse(doc.isRestoring);
    XCTAssertEqual(dest.mutableSlots.count, 2u);
    XCTAssertEqualObjects(dest.mutableSlots[0].slotID, id1);
    XCTAssertEqualObjects(dest.mutableSlots[1].slotID, id2);
}

// Motivation (from user):
// Preserve main rack window and per-slot plugin UI window size/placement in the rack document;
// on open, restore the document window where it last was, clamped cleanly to connected screens.
- (void)testSanitizedWindowFrameMultiMonitorAndClamping {
    NSRect primary = NSMakeRect(0, 0, 1440, 875);
    NSRect secondary = NSMakeRect(1440, 0, 2560, 1415);
    NSArray<NSValue *> *twoScreens = @[
        [NSValue valueWithRect:primary],
        [NSValue valueWithRect:secondary],
    ];
    NSArray<NSValue *> *oneScreen = @[
        [NSValue valueWithRect:primary],
    ];
    NSSize minSize = NSMakeSize(500, 340);

    // 1. Valid frame fully on secondary monitor is preserved verbatim.
    NSRect onSecond = NSMakeRect(1600, 200, 800, 600);
    XCTAssertTrue(NSEqualRects(OminoSanitizedWindowFrame(onSecond, twoScreens, minSize), onSecond));

    // 2. Partially off right/top edge of primary screen is nudged inside visible bounds.
    NSRect partialOff = NSMakeRect(1100, 600, 700, 500);
    NSRect nudged = OminoSanitizedWindowFrame(partialOff, oneScreen, minSize);
    XCTAssertEqual(nudged.origin.x, 1440 - 700);
    XCTAssertEqual(nudged.origin.y, 875 - 500);
    XCTAssertEqual(nudged.size.width, 700);
    XCTAssertEqual(nudged.size.height, 500);

    // 3. Unplugged secondary monitor relocates window onto primary screen center.
    NSRect unplugged = OminoSanitizedWindowFrame(onSecond, oneScreen, minSize);
    XCTAssertTrue(NSContainsRect(primary, unplugged));
    XCTAssertEqual(unplugged.size.width, 800);
    XCTAssertEqual(unplugged.size.height, 600);

    // 4. Oversized frame clamps to target screen visible bounds.
    NSRect huge = NSMakeRect(10, 10, 2200, 1400);
    NSRect clampedHuge = OminoSanitizedWindowFrame(huge, oneScreen, minSize);
    XCTAssertEqual(clampedHuge.size.width, 1440);
    XCTAssertEqual(clampedHuge.size.height, 875);

    // 5. Undersized frame grows to minSize; empty/invalid rect returns NSZeroRect.
    NSRect tiny = NSMakeRect(100, 100, 200, 100);
    NSRect grown = OminoSanitizedWindowFrame(tiny, oneScreen, minSize);
    XCTAssertEqual(grown.size.width, 500);
    XCTAssertEqual(grown.size.height, 340);
    XCTAssertTrue(NSEqualRects(OminoSanitizedWindowFrame(NSZeroRect, oneScreen, minSize), NSZeroRect));
}

// Motivation (from user):
// Preserve main rack window and per-slot plugin UI window size/placement in .aurack files
// without auto-reopening plugin UIs on document load.
- (void)testWindowFramesRoundTripInRackDocument {
    FakeRackEngine *source = [[FakeRackEngine alloc] init];
    source.masterGain = 0.85f;
    source.slotIndex = 2;

    FakeSynthSlot *slot1 = [[FakeSynthSlot alloc] init];
    slot1.slotID = [NSUUID UUID];
    slot1.displayName = @"PolyWave";
    slot1.componentDescription = (AudioComponentDescription){kAudioUnitType_MusicDevice, 'pwav', 'fglb', 0, 0};
    slot1.volume = 0.75f;
    slot1.slotIndex = 1;
    slot1.savedUIWindowFrame = NSMakeRect(820, 180, 960, 540);

    FakeSynthSlot *slot2 = [[FakeSynthSlot alloc] init];
    slot2.slotID = [NSUUID UUID];
    slot2.displayName = @"K4r";
    slot2.componentDescription = (AudioComponentDescription){kAudioUnitType_MusicDevice, 'kl4v', 'sds ', 0, 0};
    slot2.volume = 1.0f;
    slot2.slotIndex = 2;
    slot2.savedUIWindowFrame = NSZeroRect; // Never opened

    [source.mutableSlots addObjectsFromArray:@[slot1, slot2]];

    NSURL *fileURL = [_tempDir URLByAppendingPathComponent:@"WindowFrames.aurack"];
    RackDocument *saver = [[RackDocument alloc] initWithURL:fileURL];
    saver.mainWindowFrame = NSMakeRect(120, 310, 780, 520);

    NSError *saveErr = nil;
    XCTAssertTrue([saver saveEngine:(AudioGraphEngine *)source toURL:fileURL error:&saveErr]);
    XCTAssertNil(saveErr);

    FakeRackEngine *dest = [[FakeRackEngine alloc] init];
    RackDocument *loader = [[RackDocument alloc] initWithURL:fileURL];
    __block NSRect callbackMainFrame = NSZeroRect;
    loader.onMainWindowFrameLoaded = ^(NSRect frame) {
        callbackMainFrame = frame;
    };

    XCTestExpectation *exp = [self expectationWithDescription:@"load window frames"];
    [loader loadFromURL:fileURL intoEngine:(AudioGraphEngine *)dest completion:^(NSError * _Nullable error) {
        XCTAssertNil(error);
        [exp fulfill];
    }];
    [self waitForExpectationsWithTimeout:2.0 handler:nil];

    XCTAssertTrue(loader.hasMainWindowFrame);
    XCTAssertTrue(NSEqualRects(loader.mainWindowFrame, NSMakeRect(120, 310, 780, 520)));
    XCTAssertTrue(NSEqualRects(callbackMainFrame, NSMakeRect(120, 310, 780, 520)));

    XCTAssertEqual(dest.mutableSlots.count, 2u);
    XCTAssertTrue(NSEqualRects(dest.mutableSlots[0].savedUIWindowFrame, NSMakeRect(820, 180, 960, 540)));
    XCTAssertTrue(NSEqualRects(dest.mutableSlots[1].savedUIWindowFrame, NSZeroRect));
}

// Motivation (from user):
// New Rack should not clobber DefaultRack.aurack; Untitled state uses currentDocumentURL = nil
// so scheduleAutoSaveForEngine: and flushAutoSaveForEngine: are safe no-ops until saved.
- (void)testUntitledNilURLDoesNotAutoSaveOrOverwriteFile {
    NSURL *existingURL = [_tempDir URLByAppendingPathComponent:@"DefaultLike.aurack"];
    FakeRackEngine *engine = [[FakeRackEngine alloc] init];
    engine.masterGain = 0.77f;

    RackDocument *doc = [[RackDocument alloc] initWithURL:existingURL];
    NSError *saveErr = nil;
    XCTAssertTrue([doc saveEngine:(AudioGraphEngine *)engine toURL:existingURL error:&saveErr]);
    XCTAssertNil(saveErr);

    // Switch to Untitled state (nil URL), mutate engine, and schedule/flush autosave.
    doc.currentDocumentURL = nil;
    engine.masterGain = 0.11f;
    [doc scheduleAutoSaveForEngine:(AudioGraphEngine *)engine];
    [doc flushAutoSaveForEngine:(AudioGraphEngine *)engine];

    // Original file must remain untouched.
    NSDictionary *onDisk = [NSDictionary dictionaryWithContentsOfURL:existingURL];
    XCTAssertEqualWithAccuracy([onDisk[@"masterGain"] floatValue], 0.77f, 0.0001f);
}

@end
