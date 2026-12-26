#import "RackDocument.h"

static NSErrorDomain const OminoAuRackDocumentErrorDomain = @"com.omino.OminoAuRack.RackDocument";

static NSString *const kKeyVersion = @"version";
static NSString *const kKeyOutputDeviceUID = @"outputDeviceUID";
static NSString *const kKeyHogMode = @"hogMode";
static NSString *const kKeyMasterGain = @"masterGain";
static NSString *const kKeySlots = @"slots";

static NSString *const kSlotUUID = @"uuid";
static NSString *const kSlotName = @"name";
static NSString *const kSlotComponentType = @"componentType";
static NSString *const kSlotComponentSubType = @"componentSubType";
static NSString *const kSlotComponentManufacturer = @"componentManufacturer";
static NSString *const kSlotVolume = @"volume";
static NSString *const kSlotFullState = @"fullState";
static NSString *const kSlotIndex = @"slotIndex"; // on synthSlot and document top

@implementation RackDocument {
    NSTimer *_autoSaveTimer;
    __weak AudioGraphEngine *_pendingAutoSaveEngine;
    BOOL _isRestoring;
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
    }
    return self;
}

- (void)dealloc {
    [_autoSaveTimer invalidate];
}

- (BOOL)isRestoring {
    return _isRestoring;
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
        [slotDicts addObject:d];
    }

    NSMutableDictionary<NSString *, id> *root = [NSMutableDictionary dictionary];
    root[kKeyVersion] = @(1);
    root[kKeyMasterGain] = @(engine.masterGain);
    root[kKeyHogMode] = @(engine.hogModeEnabled);
    if (engine.currentOutputDeviceUID.length > 0) {
        root[kKeyOutputDeviceUID] = engine.currentOutputDeviceUID;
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

    NSArray *slotEntries = [root[kKeySlots] isKindOfClass:[NSArray class]] ? root[kKeySlots] : @[];
    [self restoreSlots:slotEntries
                 index:0
            intoEngine:engine
            completion:^{
        self->_isRestoring = NO;
        if (engine.onEngineStateChanged) {
            engine.onEngineStateChanged();
        }
        if (completion) {
            completion(nil);
        }
    }];
}

- (void)restoreSlots:(NSArray *)entries
               index:(NSUInteger)index
          intoEngine:(AudioGraphEngine *)engine
          completion:(void (^)(void))completion {
    if (index >= entries.count) {
        if (completion) {
            completion();
        }
        return;
    }

    id raw = entries[index];
    if (![raw isKindOfClass:[NSDictionary class]]) {
        [self restoreSlots:entries index:index + 1 intoEngine:engine completion:completion];
        return;
    }

    NSDictionary *entry = (NSDictionary *)raw;
    NSNumber *typeNum = entry[kSlotComponentType];
    NSNumber *subTypeNum = entry[kSlotComponentSubType];
    NSNumber *mfgNum = entry[kSlotComponentManufacturer];
    if (![typeNum isKindOfClass:[NSNumber class]] ||
        ![subTypeNum isKindOfClass:[NSNumber class]] ||
        ![mfgNum isKindOfClass:[NSNumber class]]) {
        [self restoreSlots:entries index:index + 1 intoEngine:engine completion:completion];
        return;
    }

    AudioComponentDescription desc = {};
    desc.componentType = typeNum.unsignedIntValue;
    desc.componentSubType = subTypeNum.unsignedIntValue;
    desc.componentManufacturer = mfgNum.unsignedIntValue;

    NSString *uuidStr = [entry[kSlotUUID] isKindOfClass:[NSString class]] ? entry[kSlotUUID] : nil;
    NSUUID *slotID = uuidStr ? [[NSUUID alloc] initWithUUIDString:uuidStr] : nil;
    NSString *name = [entry[kSlotName] isKindOfClass:[NSString class]] ? entry[kSlotName] : nil;
    float volume = [entry[kSlotVolume] isKindOfClass:[NSNumber class]] ? [entry[kSlotVolume] floatValue] : 1.0f;
    NSDictionary *fullState = [entry[kSlotFullState] isKindOfClass:[NSDictionary class]] ? entry[kSlotFullState] : nil;
    int slotIndex = [entry[kSlotIndex] isKindOfClass:[NSNumber  class]] ? [entry[kSlotIndex] intValue] : 0;

    __weak RackDocument *weakSelf = self;
    __weak AudioGraphEngine *weakEngine = engine;
    [engine addSynthWithComponentDescription:desc
                                      slotID:slotID
                                 displayName:name
                                      volume:volume
                                   fullState:fullState
                                   slotIndex:slotIndex
                                  completion:^(SynthSlot * _Nullable slot, NSError * _Nullable error) {
        if (!slot) {
            NSLog(@"[RackDocument] Skipping missing/failed synth '%@': %@", name ?: @"Unknown", error.localizedDescription);
        }
        AudioGraphEngine *strongEngine = weakEngine;
        if (strongEngine) {
            [weakSelf restoreSlots:entries index:index + 1 intoEngine:strongEngine completion:completion];
        } else if (completion) {
            completion();
        }
    }];
}

- (void)scheduleAutoSaveForEngine:(AudioGraphEngine *)engine {
    if (_isRestoring || !engine) {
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

- (void)flushAutoSaveForEngine:(AudioGraphEngine *)engine {
    [_autoSaveTimer invalidate];
    _autoSaveTimer = nil;
    _pendingAutoSaveEngine = nil;

    if (_isRestoring || !engine || !self.currentDocumentURL) {
        return;
    }

    NSError *err = nil;
    if (![self saveEngine:engine toURL:self.currentDocumentURL error:&err]) {
        NSLog(@"[RackDocument] Auto-save failed for %@: %@", self.currentDocumentURL.path, err.localizedDescription);
    }
}

@end
