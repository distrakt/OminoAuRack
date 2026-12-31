#import "AudioGraphEngine.h"

static NSErrorDomain const OminoAuRackEngineErrorDomain = @"com.omino.OminoAuRack.AudioGraphEngine";

@implementation AudioGraphEngine {
    AVAudioEngine *_engine;
    AVAudioUnitEffect *_peakLimiter;
    NSMutableArray<SynthSlot *> *_mutableSlots;
    AudioDeviceID _currentOutputDeviceID;
    BOOL _hogModeEnabled;
    BOOL _isReconfiguring;
    BOOL _isShutDown;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _deviceManager = [[AudioDeviceManager alloc] init];
        _midiHub = [[MIDIHub alloc] init];
        _masterPreLimiterMeter = [[AudioLevelMeter alloc] init];
        _masterPostLimiterMeter = [[AudioLevelMeter alloc] init];
        _mutableSlots = [NSMutableArray array];
        _engine = [[AVAudioEngine alloc] init];
        _masterGain = 1.0f;

        AudioComponentDescription limiterDesc = {};
        limiterDesc.componentType = kAudioUnitType_Effect;
        limiterDesc.componentSubType = kAudioUnitSubType_PeakLimiter;
        limiterDesc.componentManufacturer = kAudioUnitManufacturer_Apple;
        _peakLimiter = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:limiterDesc];

        [_engine attachNode:_peakLimiter];
        // Touch outputNode to initialize AUHAL before device selection.
        (void)_engine.outputNode;

        _currentOutputDeviceID = [_deviceManager defaultOutputDeviceID];
        if (_currentOutputDeviceID != kAudioObjectUnknown) {
            [self applyOutputDeviceIDToAUHAL:_currentOutputDeviceID error:nil];
        }

        [self connectMasterChain];
        _engine.mainMixerNode.outputVolume = _masterGain;

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleEngineConfigurationChange:)
                                                     name:AVAudioEngineConfigurationChangeNotification
                                                   object:_engine];

        __weak AudioGraphEngine *weakSelf = self;
        _deviceManager.onDevicesChanged = ^{
            [weakSelf handleHardwareDeviceListChanged];
        };
        _deviceManager.onDefaultOutputDeviceChanged = ^{
            [weakSelf verifyAndRepinOutputDeviceIfNeeded];
        };
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self shutdown];
}

- (NSArray<SynthSlot *> *)slots {
    return [_mutableSlots copy];
}

- (BOOL)isRunning {
    return _engine.isRunning;
}

- (nullable NSString *)currentOutputDeviceUID {
    return [_deviceManager uidForDeviceID:_currentOutputDeviceID];
}

- (void)setMasterGain:(float)masterGain {
    _masterGain = MAX(0.0f, MIN(masterGain, 1.5f));
    _engine.mainMixerNode.outputVolume = _masterGain;
}

- (NSArray<AVAudioUnitComponent *> *)availableSynthComponents {
    AudioComponentDescription query = {};
    query.componentType = kAudioUnitType_MusicDevice;
    query.componentSubType = 0;
    query.componentManufacturer = 0;

    NSArray<AVAudioUnitComponent *> *components =
        [[AVAudioUnitComponentManager sharedAudioUnitComponentManager] componentsMatchingDescription:query];

    return [components sortedArrayUsingComparator:^NSComparisonResult(AVAudioUnitComponent *a, AVAudioUnitComponent *b) {
        NSComparisonResult mfgCmp = [a.manufacturerName localizedCaseInsensitiveCompare:b.manufacturerName];
        if (mfgCmp != NSOrderedSame) {
            return mfgCmp;
        }
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
}

- (AVAudioFormat *)graphProcessingFormat {
    AVAudioFormat *hwFormat = [_engine.outputNode outputFormatForBus:0];
    double sampleRate = (hwFormat && hwFormat.sampleRate > 0.0) ? hwFormat.sampleRate : 48000.0;
    AVAudioChannelCount channels = (hwFormat && hwFormat.channelCount == 1) ? 1 : 2;
    return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:sampleRate channels:channels];
}

- (void)installMeterTapOnNode:(AVAudioNode *)node meter:(AudioLevelMeter *)meter {
    if (!node || !meter) {
        return;
    }
    [node removeTapOnBus:0];
    @try {
        [node installTapOnBus:0
                   bufferSize:1024
                       format:nil
                        block:^(AVAudioPCMBuffer * _Nonnull buffer, AVAudioTime * _Nonnull when) {
            (void)when;
            [meter recordBuffer:buffer];
        }];
    } @catch (NSException *exception) {
        NSLog(@"[AudioGraphEngine] Warning installing meter tap: %@", exception);
    }
}

- (void)installMasterMeterTaps {
    [self installMeterTapOnNode:_engine.mainMixerNode meter:_masterPreLimiterMeter];
    [self installMeterTapOnNode:_peakLimiter meter:_masterPostLimiterMeter];
}

- (void)installMeterTapForSlot:(SynthSlot *)slot {
    if (!slot) {
        return;
    }
    [self installMeterTapOnNode:slot.mixerNode meter:slot.levelMeter];
}

- (void)removeMeterTapForSlot:(SynthSlot *)slot {
    if (!slot) {
        return;
    }
    [slot.mixerNode removeTapOnBus:0];
    [slot.levelMeter reset];
}

- (void)removeAllMeterTaps {
    [_engine.mainMixerNode removeTapOnBus:0];
    [_peakLimiter removeTapOnBus:0];
    [_masterPreLimiterMeter reset];
    [_masterPostLimiterMeter reset];
    for (SynthSlot *slot in _mutableSlots) {
        [slot.mixerNode removeTapOnBus:0];
        [slot.levelMeter reset];
    }
}

- (void)connectMasterChain {
    AVAudioFormat *format = [self graphProcessingFormat];
    [_engine connect:_engine.mainMixerNode to:_peakLimiter format:format];
    [_engine connect:_peakLimiter to:_engine.outputNode format:format];
    [self installMasterMeterTaps];
}

- (void)reconnectAllNodes {
    [self removeAllMeterTaps];

    AVAudioFormat *format = [self graphProcessingFormat];
    [_engine connect:_engine.mainMixerNode to:_peakLimiter format:format];
    [_engine connect:_peakLimiter to:_engine.outputNode format:format];

    for (SynthSlot *slot in _mutableSlots) {
        [_engine connect:slot.instrument to:slot.mixerNode format:format];
        [_engine connect:slot.mixerNode to:_engine.mainMixerNode format:format];
        slot.mixerNode.outputVolume = slot.volume;
    }
    _engine.mainMixerNode.outputVolume = _masterGain;

    [self installMasterMeterTaps];
    for (SynthSlot *slot in _mutableSlots) {
        [self installMeterTapForSlot:slot];
    }
}

- (AudioDeviceID)currentAUHALDeviceID {
    AudioUnit outputAU = _engine.outputNode.audioUnit;
    if (!outputAU) {
        return kAudioObjectUnknown;
    }
    AudioDeviceID dev = kAudioObjectUnknown;
    UInt32 dataSize = sizeof(dev);
    OSStatus status = AudioUnitGetProperty(outputAU,
                                           kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global,
                                           0,
                                           &dev,
                                           &dataSize);
    return (status == noErr) ? dev : kAudioObjectUnknown;
}

- (BOOL)applyOutputDeviceIDToAUHAL:(AudioDeviceID)deviceID error:(NSError * _Nullable * _Nullable)error {
    AudioUnit outputAU = _engine.outputNode.audioUnit;
    if (!outputAU) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackEngineErrorDomain
                                         code:-10
                                     userInfo:@{NSLocalizedDescriptionKey: @"Output AudioUnit is unavailable."}];
        }
        return NO;
    }

    AudioDeviceID dev = deviceID;
    OSStatus status = AudioUnitSetProperty(outputAU,
                                           kAudioOutputUnitProperty_CurrentDevice,
                                           kAudioUnitScope_Global,
                                           0,
                                           &dev,
                                           sizeof(dev));
    if (status != noErr) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackEngineErrorDomain
                                         code:status
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to set output device (OSStatus %d).", (int)status]}];
        }
        return NO;
    }
    return YES;
}

- (BOOL)startEngine:(NSError * _Nullable * _Nullable)error {
    if (_isShutDown) {
        return NO;
    }
    if (_engine.isRunning) {
        return YES;
    }
    [_engine prepare];
    BOOL ok = [_engine startAndReturnError:error];
    if (ok) {
        // Re-assert mixer output volumes once the engine & AU render resources are live;
        // AVAudioMixerNode can ignore/reset outputVolume set prior to attach/connect/start.
        _engine.mainMixerNode.outputVolume = _masterGain;
        for (SynthSlot *slot in _mutableSlots) {
            slot.mixerNode.outputVolume = slot.volume;
            [slot.midiEndpoint refreshMIDIBlocksFromAudioUnit:slot.instrument.AUAudioUnit];
        }
    }
    if (self.onEngineStateChanged) {
        self.onEngineStateChanged();
    }
    return ok;
}

- (void)stopEngine {
    if (_engine.isRunning) {
        [_engine stop];
    }
    [_masterPreLimiterMeter reset];
    [_masterPostLimiterMeter reset];
    for (SynthSlot *slot in _mutableSlots) {
        [slot.levelMeter reset];
    }
}

- (NSString *)uniqueSlotNameForBaseName:(NSString *)baseName {
    NSMutableSet<NSString *> *existing = [NSMutableSet set];
    for (SynthSlot *slot in _mutableSlots) {
        [existing addObject:slot.displayName];
    }
    if (![existing containsObject:baseName]) {
        return baseName;
    }
    for (NSInteger i = 2; i < 1000; ++i) {
        NSString *candidate = [NSString stringWithFormat:@"%@ #%ld", baseName, (long)i];
        if (![existing containsObject:candidate]) {
            return candidate;
        }
    }
    return [NSString stringWithFormat:@"%@ (%@)", baseName, [[NSUUID UUID].UUIDString substringToIndex:4]];
}

- (NSString *)midiPortNameForSlotName:(NSString *)slotName {
    return [NSString stringWithFormat:@"OminoAuRack - %@", slotName];
}

- (void)addSynthWithComponentDescription:(AudioComponentDescription)desc
                                  slotID:(nullable NSUUID *)slotID
                             displayName:(nullable NSString *)customName
                                  volume:(float)volume
                               fullState:(nullable NSDictionary<NSString *, id> *)fullState
                               slotIndex:(int) slotIndex
                              completion:(void (^)(SynthSlot * _Nullable slot, NSError * _Nullable error))completion
{

    // For safety against corrupt documents (or old ones), make sure slotIndex is unique and >= 1.
    {
        if(slotIndex < 1)
            slotIndex = 1;
        bool aok = true;
        int highestFound = 0;
        for(SynthSlot *ss in self.slots)
        {
            if(slotIndex == ss.slotIndex)
                aok = false;
            if(ss.slotIndex > highestFound)
                highestFound = ss.slotIndex;
        }
        if(!aok)
        {
            // if document slot.slotIndex was bad, give it a good one.
            highestFound++; // will be in a moment, anyways, including this one.
            slotIndex = highestFound; // will be used for this new synth slot.
            self->_slotIndex = slotIndex;
        }
        else
        {
            // if document slot.slotIndex was ok, still raise the highest found.
            if(slotIndex > highestFound)
                highestFound = slotIndex;
        }

        // lastly, ensure the document's "last slot assigned" _slotIndex is plausible.
        if(self->_slotIndex <= highestFound)
        {
            self->_slotIndex = highestFound;
        }
    }

    // Look up metadata from AVAudioUnitComponentManager if available.
    NSString *componentName = @"Synth";
    NSString *manufacturerName = @"Unknown";
    NSArray<AVAudioUnitComponent *> *matches =
        [[AVAudioUnitComponentManager sharedAudioUnitComponentManager] componentsMatchingDescription:desc];
    if (matches.count > 0) {
        componentName = matches.firstObject.name ?: componentName;
        manufacturerName = matches.firstObject.manufacturerName ?: manufacturerName;
    }

    __weak AudioGraphEngine *weakSelf = self;
    [AVAudioUnitMIDIInstrument instantiateWithComponentDescription:desc
                                                           options:0
                                                 completionHandler:^(__kindof AVAudioUnit * _Nullable audioUnit, NSError * _Nullable error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            AudioGraphEngine *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_isShutDown) {
                if (completion) {
                    completion(nil, error);
                }
                return;
            }
            if (error || ![audioUnit isKindOfClass:[AVAudioUnitMIDIInstrument class]]) {
                NSError *err = error ?: [NSError errorWithDomain:OminoAuRackEngineErrorDomain
                                                            code:-20
                                                        userInfo:@{NSLocalizedDescriptionKey: @"Failed to instantiate AU instrument."}];
                if (completion) {
                    completion(nil, err);
                }
                return;
            }

            AVAudioUnitMIDIInstrument *instrument = (AVAudioUnitMIDIInstrument *)audioUnit;
            NSString *resolvedName = (customName.length > 0)
                ? [strongSelf uniqueSlotNameForBaseName:customName]
                : [strongSelf uniqueSlotNameForBaseName:componentName];

            AVAudioMixerNode *slotMixer = [[AVAudioMixerNode alloc] init];

            SynthSlot *slot = [[SynthSlot alloc] initWithSlotID:slotID
                                                    displayName:resolvedName
                                                  componentName:componentName
                                               manufacturerName:manufacturerName
                                           componentDescription:desc
                                                     instrument:instrument
                                                      mixerNode:slotMixer
                                                      slotIndex:slotIndex];
            slot.volume = volume;

            // Create dedicated 1-to-1 virtual CoreMIDI destination before starting render resources.
            NSError *midiError = nil;
            NSString *portName = [strongSelf midiPortNameForSlotName:resolvedName];
            MIDISlotEndpoint *endpoint = [strongSelf->_midiHub createDestinationNamed:portName
                                                                            slotIndex:slot.slotIndex
                                                                         forAudioUnit:instrument.AUAudioUnit
                                                                                error:&midiError];
            if (!endpoint) {
                NSLog(@"[AudioGraphEngine] Warning: failed to create MIDI port %@: %@", portName, midiError);
            }
            slot.midiEndpoint = endpoint;

            strongSelf->_isReconfiguring = YES;
            BOOL wasRunning = strongSelf->_engine.isRunning;
            if (wasRunning) {
                [strongSelf->_engine stop];
            }

            [strongSelf->_engine attachNode:instrument];
            [strongSelf->_engine attachNode:slotMixer];

            AVAudioFormat *format = [strongSelf graphProcessingFormat];
            @try {
                [strongSelf->_engine connect:instrument to:slotMixer format:format];
                [strongSelf->_engine connect:slotMixer to:strongSelf->_engine.mainMixerNode format:format];
            } @catch (NSException *exception) {
                // Fallback to nil format negotiation if the AU rejects explicit format.
                [strongSelf->_engine connect:instrument to:slotMixer format:nil];
                [strongSelf->_engine connect:slotMixer to:strongSelf->_engine.mainMixerNode format:nil];
            }

            [strongSelf->_mutableSlots addObject:slot];
            slotMixer.outputVolume = slot.volume;
            [strongSelf installMeterTapForSlot:slot];
            strongSelf->_isReconfiguring = NO;

            if (fullState) {
                [slot applyFullState:fullState];
            }

            NSError *startError = nil;
            if (![strongSelf startEngine:&startError]) {
                NSLog(@"[AudioGraphEngine] Failed to restart engine after adding %@: %@", resolvedName, startError);
            }

            [slot.midiEndpoint refreshMIDIBlocksFromAudioUnit:instrument.AUAudioUnit];

            if (strongSelf.onSlotsChanged) {
                strongSelf.onSlotsChanged();
            }
            if (completion) {
                completion(slot, nil);
            }
        });
    }];
}

- (void)removeSlot:(SynthSlot *)slot {
    if (!slot || ![_mutableSlots containsObject:slot]) {
        return;
    }

    // 1. Dispose CoreMIDI endpoint first so no in-flight callbacks can reach the AU.
    if (slot.midiEndpoint) {
        [_midiHub disposeDestination:slot.midiEndpoint];
        slot.midiEndpoint = nil;
    }

    // 2. Close plugin UI before tearing down AU.
    [slot closePluginUI];

    // 3. Detach from AVAudioEngine cleanly.
    _isReconfiguring = YES;
    BOOL wasRunning = _engine.isRunning;
    if (wasRunning) {
        [_engine stop];
    }

    [self removeMeterTapForSlot:slot];
    [_engine disconnectNodeInput:slot.mixerNode];
    [_engine disconnectNodeOutput:slot.mixerNode];
    [_engine disconnectNodeOutput:slot.instrument];
    [_engine detachNode:slot.instrument];
    [_engine detachNode:slot.mixerNode];
    [_mutableSlots removeObject:slot];

    [self reconnectAllNodes];
    _isReconfiguring = NO;

    if (wasRunning && !_isShutDown) {
        NSError *startError = nil;
        if (![self startEngine:&startError]) {
            NSLog(@"[AudioGraphEngine] Failed to restart engine after removing slot: %@", startError);
        }
    }

    if (self.onSlotsChanged) {
        self.onSlotsChanged();
    }
}

- (void)removeAllSlots {
    NSArray<SynthSlot *> *snapshot = [_mutableSlots copy];
    if (snapshot.count == 0) {
        return;
    }

    for (SynthSlot *slot in snapshot) {
        if (slot.midiEndpoint) {
            [_midiHub disposeDestination:slot.midiEndpoint];
            slot.midiEndpoint = nil;
        }
        [slot closePluginUI];
    }

    _isReconfiguring = YES;
    BOOL wasRunning = _engine.isRunning;
    if (wasRunning) {
        [_engine stop];
    }

    for (SynthSlot *slot in snapshot) {
        [self removeMeterTapForSlot:slot];
        [_engine disconnectNodeInput:slot.mixerNode];
        [_engine disconnectNodeOutput:slot.mixerNode];
        [_engine disconnectNodeOutput:slot.instrument];
        [_engine detachNode:slot.instrument];
        [_engine detachNode:slot.mixerNode];
    }
    [_mutableSlots removeAllObjects];
    self->_slotIndex = 0;

    [self reconnectAllNodes];
    _isReconfiguring = NO;

    if (wasRunning && !_isShutDown) {
        [self startEngine:nil];
    }

    if (self.onSlotsChanged) {
        self.onSlotsChanged();
    }
}

- (void)renameSlot:(SynthSlot *)slot toName:(NSString *)newName {
    NSString *trimmed = [newName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!slot || trimmed.length == 0 || [trimmed isEqualToString:slot.displayName]) {
        return;
    }
    slot.displayName = trimmed;
    if (slot.midiEndpoint) {
        [_midiHub renameDestination:slot.midiEndpoint toName:[self midiPortNameForSlotName:trimmed]];
    }
    if (self.onSlotsChanged) {
        self.onSlotsChanged();
    }
}

- (BOOL)selectOutputDeviceWithID:(AudioDeviceID)deviceID error:(NSError * _Nullable * _Nullable)error {
    if (deviceID == kAudioObjectUnknown) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackEngineErrorDomain
                                         code:-30
                                     userInfo:@{NSLocalizedDescriptionKey: @"Invalid audio output device."}];
        }
        return NO;
    }

    if (deviceID == _currentOutputDeviceID && _engine.isRunning) {
        return YES;
    }

    BOOL wantHogMode = _hogModeEnabled;
    if (_deviceManager.isHogModeActive) {
        [_deviceManager releaseHogMode];
    }

    _isReconfiguring = YES;
    BOOL wasRunning = _engine.isRunning;
    if (wasRunning) {
        [_engine stop];
    }

    if (wantHogMode) {
        NSError *hogError = nil;
        if (![_deviceManager setHogMode:YES onDevice:deviceID error:&hogError]) {
            _hogModeEnabled = NO;
            NSLog(@"[AudioGraphEngine] Could not re-acquire Hog Mode on new device: %@", hogError.localizedDescription);
        }
    }

    NSError *setDevError = nil;
    BOOL ok = [self applyOutputDeviceIDToAUHAL:deviceID error:&setDevError];
    if (!ok) {
        if (_deviceManager.isHogModeActive) {
            [_deviceManager releaseHogMode];
            _hogModeEnabled = NO;
        }
        _isReconfiguring = NO;
        if (wasRunning) {
            [self startEngine:nil];
        }
        if (error) {
            *error = setDevError;
        }
        return NO;
    }

    _currentOutputDeviceID = deviceID;

    [self reconnectAllNodes];
    _isReconfiguring = NO;

    NSError *startError = nil;
    BOOL started = [self startEngine:&startError];
    if (!started && error) {
        *error = startError;
    }

    [self schedulePostSettleOutputDeviceCheck];

    if (self.onEngineStateChanged) {
        self.onEngineStateChanged();
    }
    return started;
}

- (BOOL)selectOutputDeviceWithUID:(NSString *)deviceUID error:(NSError * _Nullable * _Nullable)error {
    AudioDeviceID deviceID = [_deviceManager deviceIDForUID:deviceUID];
    if (deviceID == kAudioObjectUnknown) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackEngineErrorDomain
                                         code:-31
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Audio device '%@' is not currently connected.", deviceUID]}];
        }
        return NO;
    }
    return [self selectOutputDeviceWithID:deviceID error:error];
}

- (BOOL)setHogMode:(BOOL)enabled error:(NSError * _Nullable * _Nullable)error {
    if (_currentOutputDeviceID == kAudioObjectUnknown) {
        return NO;
    }

    // Stop the engine before changing Hog Mode so AUHAL does not drift to the
    // new system default output device when coreaudiod moves default output away
    // from the hogged device.
    _isReconfiguring = YES;
    BOOL wasRunning = _engine.isRunning;
    if (wasRunning) {
        [_engine stop];
    }

    BOOL ok = YES;
    if (!enabled) {
        [_deviceManager releaseHogMode];
        _hogModeEnabled = NO;
    } else {
        NSError *hogError = nil;
        ok = [_deviceManager setHogMode:YES onDevice:_currentOutputDeviceID error:&hogError];
        _hogModeEnabled = ok;
        if (!ok && error) {
            *error = hogError;
        }
    }

    // Re-bind AUHAL explicitly to the chosen output device after the Hog Mode
    // transition (and re-connect for any exclusive-mode stream format changes).
    NSError *bindError = nil;
    if (![self applyOutputDeviceIDToAUHAL:_currentOutputDeviceID error:&bindError]) {
        NSLog(@"[AudioGraphEngine] Warning re-binding output device %u after Hog Mode toggle: %@",
              (unsigned int)_currentOutputDeviceID, bindError.localizedDescription);
    }

    [self reconnectAllNodes];
    _isReconfiguring = NO;

    if (wasRunning && !_isShutDown) {
        NSError *startError = nil;
        if (![self startEngine:&startError]) {
            NSLog(@"[AudioGraphEngine] Failed to restart engine after Hog Mode toggle: %@", startError.localizedDescription);
        }
    }

    // coreaudiod may asynchronously shift the system default output device a few
    // milliseconds after acquiring/releasing Hog Mode; verify AUHAL stayed pinned.
    [self schedulePostSettleOutputDeviceCheck];

    if (self.onEngineStateChanged) {
        self.onEngineStateChanged();
    }
    return ok;
}

- (void)schedulePostSettleOutputDeviceCheck {
    __weak AudioGraphEngine *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf verifyAndRepinOutputDeviceIfNeeded];
    });
}

- (void)verifyAndRepinOutputDeviceIfNeeded {
    if (_isReconfiguring || _isShutDown || _currentOutputDeviceID == kAudioObjectUnknown) {
        return;
    }
    if ([_deviceManager deviceInfoForID:_currentOutputDeviceID] == nil) {
        return;
    }

    AudioDeviceID actualID = [self currentAUHALDeviceID];
    if (actualID == _currentOutputDeviceID && _engine.isRunning) {
        return;
    }

    _isReconfiguring = YES;
    if (_engine.isRunning) {
        [_engine stop];
    }

    NSError *bindError = nil;
    if (![self applyOutputDeviceIDToAUHAL:_currentOutputDeviceID error:&bindError]) {
        NSLog(@"[AudioGraphEngine] Failed to re-pin AUHAL to device %u (was %u): %@",
              (unsigned int)_currentOutputDeviceID, (unsigned int)actualID, bindError.localizedDescription);
    }
    [self reconnectAllNodes];
    _isReconfiguring = NO;

    NSError *startError = nil;
    if (![self startEngine:&startError]) {
        NSLog(@"[AudioGraphEngine] Engine restart failed after re-pinning device: %@", startError.localizedDescription);
    }
}

- (void)handleEngineConfigurationChange:(NSNotification *)notification {
    (void)notification;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_isReconfiguring || self->_isShutDown) {
            return;
        }
        self->_isReconfiguring = YES;
        if (self->_engine.isRunning) {
            [self->_engine stop];
        }
        if (self->_currentOutputDeviceID != kAudioObjectUnknown &&
            [self->_deviceManager deviceInfoForID:self->_currentOutputDeviceID] != nil) {
            AudioDeviceID actualID = [self currentAUHALDeviceID];
            if (actualID != self->_currentOutputDeviceID) {
                [self applyOutputDeviceIDToAUHAL:self->_currentOutputDeviceID error:nil];
            }
        }
        [self reconnectAllNodes];
        self->_isReconfiguring = NO;

        NSError *startError = nil;
        if (![self startEngine:&startError]) {
            NSLog(@"[AudioGraphEngine] Engine restart failed after configuration change: %@", startError);
        }
    });
}

- (void)handleHardwareDeviceListChanged {
    if (_isShutDown) {
        return;
    }

    // Check if the current output device was unplugged.
    BOOL stillPresent = ([_deviceManager deviceInfoForID:_currentOutputDeviceID] != nil);
    if (!stillPresent) {
        if (_deviceManager.isHogModeActive) {
            [_deviceManager releaseHogMode];
            _hogModeEnabled = NO;
        }
        AudioDeviceID fallbackID = [_deviceManager defaultOutputDeviceID];
        if (fallbackID != kAudioObjectUnknown) {
            [self selectOutputDeviceWithID:fallbackID error:nil];
        }
    }

    if (self.onAudioDevicesChanged) {
        self.onAudioDevicesChanged();
    }
}

- (void)shutdown {
    if (_isShutDown) {
        return;
    }
    _isShutDown = YES;

    [self removeAllSlots];
    [self removeAllMeterTaps];
    [self stopEngine];
    [_deviceManager releaseHogMode];
    _hogModeEnabled = NO;
    [_midiHub shutdown];
}

@end
