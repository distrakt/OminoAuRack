#import "RackDocument.h"
#include <cmath>

static NSErrorDomain const OminoAuRackDocumentErrorDomain = @"com.omino.OminoAuRack.RackDocument";

static NSString *const kKeyVersion = @"version";
static NSString *const kKeyOutputDeviceUID = @"outputDeviceUID";
static NSString *const kKeyHogMode = @"hogMode";
static NSString *const kKeyMasterGain = @"masterGain";
static NSString *const kKeyWindowFrame = @"windowFrame";
static NSString *const kKeySlots = @"slots";

static NSString *const kSlotUUID = @"uuid";
static NSString *const kSlotName = @"name";
static NSString *const kSlotComponentType = @"componentType";
static NSString *const kSlotComponentSubType = @"componentSubType";
static NSString *const kSlotComponentManufacturer = @"componentManufacturer";
static NSString *const kSlotVolume = @"volume";
static NSString *const kSlotFullState = @"fullState";
static NSString *const kSlotIndex = @"slotIndex"; // on synthSlot and document top
static NSString *const kSlotUIWindowFrame = @"uiWindowFrame";

static NSString *const kRectX = @"x";
static NSString *const kRectY = @"y";
static NSString *const kRectW = @"w";
static NSString *const kRectH = @"h";

static BOOL isValidWindowRect(NSRect r) {
    return std::isfinite(r.origin.x) &&
           std::isfinite(r.origin.y) &&
           std::isfinite(r.size.width) &&
           std::isfinite(r.size.height) &&
           r.size.width > 0.0 &&
           r.size.height > 0.0;
}

static NSDictionary<NSString *, NSNumber *> * _Nullable dictFromRect(NSRect r) {
    if (!isValidWindowRect(r)) {
        return nil;
    }
    return @{
        kRectX: @(r.origin.x),
        kRectY: @(r.origin.y),
        kRectW: @(r.size.width),
        kRectH: @(r.size.height),
    };
}

static NSRect rectFromDict(id _Nullable raw) {
    if (![raw isKindOfClass:[NSDictionary class]]) {
        return NSZeroRect;
    }
    NSDictionary *d = (NSDictionary *)raw;
    NSNumber *x = [d[kRectX] isKindOfClass:[NSNumber class]] ? d[kRectX] : nil;
    NSNumber *y = [d[kRectY] isKindOfClass:[NSNumber class]] ? d[kRectY] : nil;
    NSNumber *w = [d[kRectW] isKindOfClass:[NSNumber class]] ? d[kRectW] : nil;
    NSNumber *h = [d[kRectH] isKindOfClass:[NSNumber class]] ? d[kRectH] : nil;
    if (!x || !y || !w || !h) {
        return NSZeroRect;
    }
    NSRect r = NSMakeRect(x.doubleValue, y.doubleValue, w.doubleValue, h.doubleValue);
    return isValidWindowRect(r) ? r : NSZeroRect;
}

extern "C" NSRect OminoSanitizedWindowFrame(NSRect savedFrame,
                                            NSArray<NSValue *> *visibleScreenRects,
                                            NSSize minSize) {
    if (!isValidWindowRect(savedFrame)) {
        return NSZeroRect;
    }

    CGFloat w = MAX(savedFrame.size.width, MAX(0.0, minSize.width));
    CGFloat h = MAX(savedFrame.size.height, MAX(0.0, minSize.height));

    if (visibleScreenRects.count == 0) {
        return NSMakeRect(savedFrame.origin.x, savedFrame.origin.y, w, h);
    }

    // Pick the connected screen with the largest overlap area with the saved frame.
    BOOL foundOverlap = NO;
    CGFloat bestArea = 0.0;
    NSRect targetScreen = visibleScreenRects.firstObject.rectValue;
    for (NSValue *val in visibleScreenRects) {
        NSRect screenRect = val.rectValue;
        NSRect overlap = NSIntersectionRect(savedFrame, screenRect);
        CGFloat area = NSWidth(overlap) * NSHeight(overlap);
        if (area > bestArea) {
            bestArea = area;
            targetScreen = screenRect;
            foundOverlap = YES;
        }
    }

    w = MIN(w, NSWidth(targetScreen));
    h = MIN(h, NSHeight(targetScreen));

    CGFloat x = 0.0;
    CGFloat y = 0.0;
    if (foundOverlap) {
        x = MAX(NSMinX(targetScreen), MIN(savedFrame.origin.x, NSMaxX(targetScreen) - w));
        y = MAX(NSMinY(targetScreen), MIN(savedFrame.origin.y, NSMaxY(targetScreen) - h));
    } else {
        // Previously on a disconnected monitor: relocate cleanly to primary screen center.
        x = std::floor(NSMinX(targetScreen) + (NSWidth(targetScreen) - w) * 0.5);
        y = std::floor(NSMinY(targetScreen) + (NSHeight(targetScreen) - h) * 0.5);
    }

    return NSMakeRect(x, y, w, h);
}

@implementation PendingSlotDescriptor

- (instancetype)initWithSlotID:(NSUUID *)slotID
                   displayName:(NSString *)displayName
                        volume:(float)volume {
    self = [super init];
    if (self) {
        _slotID = slotID;
        _displayName = [displayName copy];
        _volume = volume;
    }
    return self;
}

@end

@implementation RackDocument {
    NSTimer *_autoSaveTimer;
    __weak AudioGraphEngine *_pendingAutoSaveEngine;
    BOOL _isRestoring;
    NSMutableArray<PendingSlotDescriptor *> *_mutablePendingSlots;
    NSUInteger _totalRestoreSlotCount;
    NSUInteger _restoreGeneration;
}

+ (NSURL *)defaultDocumentURL {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *appSupport = [fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *dir = [appSupport URLByAppendingPathComponent:@"OminoAuRack" isDirectory:YES];
    return [dir URLByAppendingPathComponent:@"DefaultRack.aurack" isDirectory:NO];
}

- (instancetype)init {
    return [self initWithURL:[RackDocument defaultDocumentURL]];
}

- (instancetype)initWithURL:(nullable NSURL *)url {
    self = [super init];
    if (self) {
        _currentDocumentURL = url ?: [RackDocument defaultDocumentURL];
        _mutablePendingSlots = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [_autoSaveTimer invalidate];
}

- (BOOL)isRestoring {
    return _isRestoring;
}

- (BOOL)hasMainWindowFrame {
    return isValidWindowRect(_mainWindowFrame);
}

- (NSArray<PendingSlotDescriptor *> *)pendingRestoreSlots {
    return [_mutablePendingSlots copy];
}

- (NSUInteger)totalRestoreSlotCount {
    return _totalRestoreSlotCount;
}

- (void)cancelPendingRestore {
    _restoreGeneration++;
    BOOL hadPending = (_isRestoring || _mutablePendingSlots.count > 0 || _totalRestoreSlotCount > 0);
    _isRestoring = NO;
    [_mutablePendingSlots removeAllObjects];
    _totalRestoreSlotCount = 0;
    if (hadPending && self.onRestoreProgressChanged) {
        self.onRestoreProgressChanged();
    }
}

- (NSDictionary<NSString *, id> *)serializeEngine:(AudioGraphEngine *)engine {
    NSMutableArray<NSDictionary<NSString *, id> *> *slotDicts = [NSMutableArray array];
    for (SynthSlot *slot in engine.slots) {
        NSMutableDictionary<NSString *, id> *d = [NSMutableDictionary dictionary];
        d[kSlotUUID] = slot.slotID.UUIDString;
        d[kSlotName] = slot.displayName;
        d[kSlotComponentType] = @(slot.componentDescription.componentType);
        d[kSlotComponentSubType] = @(slot.componentDescription.componentSubType);
        d[kSlotComponentManufacturer] = @(slot.componentDescription.componentManufacturer);
        d[kSlotVolume] = @(slot.volume);
        d[kSlotIndex] = @(slot.slotIndex);

        NSDictionary<NSString *, id> *fullState = [slot sanitizedFullState];
        if (fullState) {
            d[kSlotFullState] = fullState;
        }
        NSDictionary<NSString *, NSNumber *> *uiFrameDict = dictFromRect(slot.savedUIWindowFrame);
        if (uiFrameDict) {
            d[kSlotUIWindowFrame] = uiFrameDict;
        }
        [slotDicts addObject:d];
    }

    NSMutableDictionary<NSString *, id> *root = [NSMutableDictionary dictionary];
    root[kKeyVersion] = @(1);
    root[kKeyMasterGain] = @(engine.masterGain);
    root[kKeyHogMode] = @(engine.hogModeEnabled);
    if (engine.currentOutputDeviceUID.length > 0) {
        root[kKeyOutputDeviceUID] = engine.currentOutputDeviceUID;
    }
    NSDictionary<NSString *, NSNumber *> *mainFrameDict = dictFromRect(_mainWindowFrame);
    if (mainFrameDict) {
        root[kKeyWindowFrame] = mainFrameDict;
    }
    root[kKeySlots] = slotDicts;
    root[kSlotIndex] = @(engine.slotIndex);
    return root;
}

- (BOOL)saveEngine:(AudioGraphEngine *)engine
             toURL:(NSURL *)url
             error:(NSError * _Nullable * _Nullable)error {
    if (!engine || !url) {
        return NO;
    }

    NSURL *parentDir = [url URLByDeletingLastPathComponent];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:parentDir.path]) {
        if (![fm createDirectoryAtURL:parentDir withIntermediateDirectories:YES attributes:nil error:error]) {
            return NO;
        }
    }

    NSDictionary<NSString *, id> *payload = [self serializeEngine:engine];
    NSData *xmlData = [NSPropertyListSerialization dataWithPropertyList:payload
                                                                 format:NSPropertyListXMLFormat_v1_0
                                                                options:0
                                                                  error:error];
    if (!xmlData) {
        return NO;
    }

    return [xmlData writeToURL:url options:NSDataWritingAtomic error:error];
}

- (void)loadFromURL:(NSURL *)url
         intoEngine:(AudioGraphEngine *)engine
         completion:(void (^ _Nullable)(NSError * _Nullable error))completion {
    if (!url || !engine) {
        if (completion) {
            completion(nil);
        }
        return;
    }

    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&readError];
    if (!data) {
        if (completion) {
            completion(readError);
        }
        return;
    }

    NSError *parseError = nil;
    id plist = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                          format:nil
                                                           error:&parseError];
    if (![plist isKindOfClass:[NSDictionary class]]) {
        NSError *err = parseError ?: [NSError errorWithDomain:OminoAuRackDocumentErrorDomain
                                                         code:-1
                                                     userInfo:@{NSLocalizedDescriptionKey: @"Invalid rack file format."}];
        if (completion) {
            completion(err);
        }
        return;
    }

    NSDictionary<NSString *, id> *root = (NSDictionary<NSString *, id> *)plist;
    NSUInteger generation = ++_restoreGeneration;
    _isRestoring = YES;
    self.currentDocumentURL = url;

    [engine removeAllSlots];
    {
        NSNumber *slotIndexNum = root[kSlotIndex];
        if ([slotIndexNum isKindOfClass:[NSNumber class]]) {
            engine.slotIndex = slotIndexNum.intValue;
        } else {
            engine.slotIndex = 0;
        }
    }

    NSNumber *masterGainNum = root[kKeyMasterGain];
    if ([masterGainNum isKindOfClass:[NSNumber class]]) {
        engine.masterGain = masterGainNum.floatValue;
    } else {
        engine.masterGain = 1.0f;
    }

    NSRect loadedMainFrame = rectFromDict(root[kKeyWindowFrame]);
    if (isValidWindowRect(loadedMainFrame)) {
        _mainWindowFrame = loadedMainFrame;
        if (self.onMainWindowFrameLoaded) {
            self.onMainWindowFrameLoaded(loadedMainFrame);
        }
    }

    NSString *deviceUID = root[kKeyOutputDeviceUID];
    if ([deviceUID isKindOfClass:[NSString class]] && deviceUID.length > 0) {
        NSError *devErr = nil;
        if (![engine selectOutputDeviceWithUID:deviceUID error:&devErr]) {
            NSLog(@"[RackDocument] Saved output device unavailable (%@); keeping current output device.", devErr.localizedDescription);
        }
    }

    NSNumber *hogModeNum = root[kKeyHogMode];
    BOOL wantHog = [hogModeNum isKindOfClass:[NSNumber class]] && hogModeNum.boolValue;
    NSError *hogErr = nil;
    if (![engine setHogMode:wantHog error:&hogErr]) {
        NSLog(@"[RackDocument] Could not restore Hog Mode (%@).", hogErr.localizedDescription);
    }

    // Pre-parse valid slot entries so the UI can show cyan-tinted loading placeholders immediately.
    NSArray *rawSlotEntries = [root[kKeySlots] isKindOfClass:[NSArray class]] ? root[kKeySlots] : @[];
    NSMutableArray<NSDictionary *> *validEntries = [NSMutableArray array];
    NSMutableArray<PendingSlotDescriptor *> *descriptors = [NSMutableArray array];
    for (id raw in rawSlotEntries) {
        if (![raw isKindOfClass:[NSDictionary class]]) {
            continue;
        }
        NSDictionary *entry = (NSDictionary *)raw;
        if (![entry[kSlotComponentType] isKindOfClass:[NSNumber class]] ||
            ![entry[kSlotComponentSubType] isKindOfClass:[NSNumber class]] ||
            ![entry[kSlotComponentManufacturer] isKindOfClass:[NSNumber class]]) {
            continue;
        }
        NSString *uuidStr = [entry[kSlotUUID] isKindOfClass:[NSString class]] ? entry[kSlotUUID] : nil;
        NSUUID *slotID = (uuidStr ? [[NSUUID alloc] initWithUUIDString:uuidStr] : nil) ?: [NSUUID UUID];
        NSString *name = ([entry[kSlotName] isKindOfClass:[NSString class]] && ((NSString *)entry[kSlotName]).length > 0)
            ? entry[kSlotName]
            : @"Synth";
        float volume = [entry[kSlotVolume] isKindOfClass:[NSNumber class]] ? [entry[kSlotVolume] floatValue] : 1.0f;

        [validEntries addObject:entry];
        [descriptors addObject:[[PendingSlotDescriptor alloc] initWithSlotID:slotID displayName:name volume:volume]];
    }

    [_mutablePendingSlots setArray:descriptors];
    _totalRestoreSlotCount = descriptors.count;
    if (self.onRestoreProgressChanged) {
        self.onRestoreProgressChanged();
    }

    __weak RackDocument *weakSelf = self;
    [self restoreSlots:validEntries
           descriptors:descriptors
                 index:0
            generation:generation
            intoEngine:engine
            completion:^{
        RackDocument *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_restoreGeneration != generation) {
            return;
        }
        [strongSelf->_mutablePendingSlots removeAllObjects];
        strongSelf->_totalRestoreSlotCount = 0;
        strongSelf->_isRestoring = NO;
        if (strongSelf.onRestoreProgressChanged) {
            strongSelf.onRestoreProgressChanged();
        }
        if (engine.onEngineStateChanged) {
            engine.onEngineStateChanged();
        }
        if (completion) {
            completion(nil);
        }
    }];
}

- (void)restoreSlots:(NSArray<NSDictionary *> *)entries
         descriptors:(NSArray<PendingSlotDescriptor *> *)descriptors
               index:(NSUInteger)index
          generation:(NSUInteger)generation
          intoEngine:(AudioGraphEngine *)engine
          completion:(void (^)(void))completion {
    if (_restoreGeneration != generation) {
        return;
    }
    if (index >= entries.count) {
        if (completion) {
            completion();
        }
        return;
    }

    NSDictionary *entry = entries[index];
    PendingSlotDescriptor *desc = descriptors[index];

    AudioComponentDescription compDesc = {};
    compDesc.componentType = [entry[kSlotComponentType] unsignedIntValue];
    compDesc.componentSubType = [entry[kSlotComponentSubType] unsignedIntValue];
    compDesc.componentManufacturer = [entry[kSlotComponentManufacturer] unsignedIntValue];

    NSString *name = [entry[kSlotName] isKindOfClass:[NSString class]] ? entry[kSlotName] : nil;
    NSDictionary *fullState = [entry[kSlotFullState] isKindOfClass:[NSDictionary class]] ? entry[kSlotFullState] : nil;
    int slotIndex = [entry[kSlotIndex] isKindOfClass:[NSNumber class]] ? [entry[kSlotIndex] intValue] : 0;
    NSRect savedUIFrame = rectFromDict(entry[kSlotUIWindowFrame]);

    __weak RackDocument *weakSelf = self;
    __weak AudioGraphEngine *weakEngine = engine;
    [engine addSynthWithComponentDescription:compDesc
                                      slotID:desc.slotID
                                 displayName:name
                                      volume:desc.volume
                                   fullState:fullState
                                   slotIndex:slotIndex
                                  completion:^(SynthSlot * _Nullable slot, NSError * _Nullable error) {
        RackDocument *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_restoreGeneration != generation) {
            return;
        }
        if (slot) {
            if (isValidWindowRect(savedUIFrame)) {
                slot.savedUIWindowFrame = savedUIFrame;
            }
        } else {
            NSLog(@"[RackDocument] Skipping missing/failed synth '%@': %@", name ?: @"Unknown", error.localizedDescription);
        }
        if (strongSelf->_mutablePendingSlots.count > 0 &&
            [strongSelf->_mutablePendingSlots.firstObject.slotID isEqual:desc.slotID]) {
            [strongSelf->_mutablePendingSlots removeObjectAtIndex:0];
        } else {
            NSUInteger idx = [strongSelf->_mutablePendingSlots indexOfObjectPassingTest:^BOOL(PendingSlotDescriptor *obj, NSUInteger i, BOOL *stop) {
                (void)i;
                if ([obj.slotID isEqual:desc.slotID]) {
                    *stop = YES;
                    return YES;
                }
                return NO;
            }];
            if (idx != NSNotFound) {
                [strongSelf->_mutablePendingSlots removeObjectAtIndex:idx];
            }
        }
        if (!slot && strongSelf.onRestoreProgressChanged) {
            // Successful slots already triggered engine.onSlotsChanged; notify explicitly on skip/failure.
            strongSelf.onRestoreProgressChanged();
        }
        AudioGraphEngine *strongEngine = weakEngine;
        if (strongEngine) {
            [strongSelf restoreSlots:entries
                         descriptors:descriptors
                               index:index + 1
                          generation:generation
                          intoEngine:strongEngine
                          completion:completion];
        } else if (completion) {
            completion();
        }
    }];
}

- (void)scheduleAutoSaveForEngine:(AudioGraphEngine *)engine {
    if (_isRestoring || !engine || !self.currentDocumentURL) {
        return;
    }
    _pendingAutoSaveEngine = engine;
    [_autoSaveTimer invalidate];

    __weak RackDocument *weakSelf = self;
    _autoSaveTimer = [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        RackDocument *strongSelf = weakSelf;
        if (strongSelf && strongSelf->_pendingAutoSaveEngine) {
            [strongSelf flushAutoSaveForEngine:strongSelf->_pendingAutoSaveEngine];
        }
    }];
}

- (void)cancelPendingAutoSave {
    [_autoSaveTimer invalidate];
    _autoSaveTimer = nil;
    _pendingAutoSaveEngine = nil;
}

- (void)flushAutoSaveForEngine:(AudioGraphEngine *)engine {
    [self cancelPendingAutoSave];

    if (_isRestoring || !engine || !self.currentDocumentURL) {
        return;
    }

    NSError *err = nil;
    if (![self saveEngine:engine toURL:self.currentDocumentURL error:&err]) {
        NSLog(@"[RackDocument] Auto-save failed for %@: %@", self.currentDocumentURL.path, err.localizedDescription);
    }
}

@end
