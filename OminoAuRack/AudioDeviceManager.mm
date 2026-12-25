#import "AudioDeviceManager.h"

#include <unistd.h>
#include <vector>

static NSErrorDomain const OminoAuRackAudioDeviceErrorDomain = @"com.omino.OminoAuRack.AudioDeviceManager";

@implementation AudioOutputDeviceInfo

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                             uid:(NSString *)uid
                            name:(NSString *)name
              outputChannelCount:(UInt32)outputChannelCount
               nominalSampleRate:(double)nominalSampleRate {
    self = [super init];
    if (self) {
        _deviceID = deviceID;
        _uid = [uid copy];
        _name = [name copy];
        _outputChannelCount = outputChannelCount;
        _nominalSampleRate = nominalSampleRate;
    }
    return self;
}

@end

@implementation AudioDeviceManager {
    AudioObjectPropertyListenerBlock _devicesListenerBlock;
    AudioObjectPropertyListenerBlock _defaultDeviceListenerBlock;
    AudioDeviceID _hoggedDeviceID;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _hoggedDeviceID = kAudioObjectUnknown;
        [self registerDeviceListListener];
    }
    return self;
}

- (void)dealloc {
    [self unregisterDeviceListListener];
    [self releaseHogMode];
}

- (void)registerDeviceListListener {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };

    __weak AudioDeviceManager *weakSelf = self;
    _devicesListenerBlock = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses;
        (void)inAddresses;
        AudioDeviceManager *strongSelf = weakSelf;
        if (strongSelf && strongSelf.onDevicesChanged) {
            strongSelf.onDevicesChanged();
        }
    };

    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,
                                        &addr,
                                        dispatch_get_main_queue(),
                                        _devicesListenerBlock);

    AudioObjectPropertyAddress defaultAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };

    _defaultDeviceListenerBlock = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        (void)inNumberAddresses;
        (void)inAddresses;
        AudioDeviceManager *strongSelf = weakSelf;
        if (strongSelf && strongSelf.onDefaultOutputDeviceChanged) {
            strongSelf.onDefaultOutputDeviceChanged();
        }
    };

    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject,
                                        &defaultAddr,
                                        dispatch_get_main_queue(),
                                        _defaultDeviceListenerBlock);
}

- (void)unregisterDeviceListListener {
    if (_devicesListenerBlock) {
        AudioObjectPropertyAddress addr = {
            kAudioHardwarePropertyDevices,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject,
                                               &addr,
                                               dispatch_get_main_queue(),
                                               _devicesListenerBlock);
        _devicesListenerBlock = nil;
    }
    if (_defaultDeviceListenerBlock) {
        AudioObjectPropertyAddress defaultAddr = {
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject,
                                               &defaultAddr,
                                               dispatch_get_main_queue(),
                                               _defaultDeviceListenerBlock);
        _defaultDeviceListenerBlock = nil;
    }
}

- (BOOL)isHogModeActive {
    return _hoggedDeviceID != kAudioObjectUnknown;
}

- (UInt32)outputChannelCountForDevice:(AudioDeviceID)deviceID {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };

    UInt32 dataSize = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nullptr, &dataSize);
    if (status != noErr || dataSize == 0) {
        return 0;
    }

    std::vector<uint8_t> buffer(dataSize);
    auto *bufferList = reinterpret_cast<AudioBufferList *>(buffer.data());
    status = AudioObjectGetPropertyData(deviceID, &addr, 0, nullptr, &dataSize, bufferList);
    if (status != noErr) {
        return 0;
    }

    UInt32 totalChannels = 0;
    for (UInt32 i = 0; i < bufferList->mNumberBuffers; ++i) {
        totalChannels += bufferList->mBuffers[i].mNumberChannels;
    }
    return totalChannels;
}

- (nullable NSString *)stringProperty:(AudioObjectPropertySelector)selector forDevice:(AudioDeviceID)deviceID {
    AudioObjectPropertyAddress addr = {
        selector,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef value = nullptr;
    UInt32 dataSize = sizeof(value);
    OSStatus status = AudioObjectGetPropertyData(deviceID, &addr, 0, nullptr, &dataSize, &value);
    if (status != noErr || !value) {
        return nil;
    }
    return CFBridgingRelease(value);
}

- (double)nominalSampleRateForDevice:(AudioDeviceID)deviceID {
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyNominalSampleRate,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Float64 rate = 0.0;
    UInt32 dataSize = sizeof(rate);
    OSStatus status = AudioObjectGetPropertyData(deviceID, &addr, 0, nullptr, &dataSize, &rate);
    return (status == noErr && rate > 0.0) ? rate : 48000.0;
}

- (NSArray<AudioOutputDeviceInfo *> *)outputDevices {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };

    UInt32 dataSize = 0;
    OSStatus status = AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, nullptr, &dataSize);
    if (status != noErr || dataSize == 0) {
        return @[];
    }

    const size_t count = dataSize / sizeof(AudioDeviceID);
    std::vector<AudioDeviceID> deviceIDs(count);
    status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &dataSize, deviceIDs.data());
    if (status != noErr) {
        return @[];
    }

    NSMutableArray<AudioOutputDeviceInfo *> *result = [NSMutableArray array];
    for (AudioDeviceID deviceID : deviceIDs) {
        UInt32 outChannels = [self outputChannelCountForDevice:deviceID];
        if (outChannels == 0) {
            continue;
        }
        NSString *uid = [self stringProperty:kAudioDevicePropertyDeviceUID forDevice:deviceID];
        NSString *name = [self stringProperty:kAudioObjectPropertyName forDevice:deviceID];
        if (!uid || !name) {
            continue;
        }
        double sr = [self nominalSampleRateForDevice:deviceID];
        AudioOutputDeviceInfo *info = [[AudioOutputDeviceInfo alloc] initWithDeviceID:deviceID
                                                                                  uid:uid
                                                                                 name:name
                                                                   outputChannelCount:outChannels
                                                                    nominalSampleRate:sr];
        [result addObject:info];
    }

    [result sortUsingComparator:^NSComparisonResult(AudioOutputDeviceInfo *a, AudioOutputDeviceInfo *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];

    return result;
}

- (AudioDeviceID)defaultOutputDeviceID {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID deviceID = kAudioObjectUnknown;
    UInt32 dataSize = sizeof(deviceID);
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, nullptr, &dataSize, &deviceID);
    return (status == noErr) ? deviceID : kAudioObjectUnknown;
}

- (AudioDeviceID)deviceIDForUID:(NSString *)uid {
    if (uid.length == 0) {
        return kAudioObjectUnknown;
    }
    for (AudioOutputDeviceInfo *info in [self outputDevices]) {
        if ([info.uid isEqualToString:uid]) {
            return info.deviceID;
        }
    }
    return kAudioObjectUnknown;
}

- (nullable NSString *)uidForDeviceID:(AudioDeviceID)deviceID {
    if (deviceID == kAudioObjectUnknown) {
        return nil;
    }
    return [self stringProperty:kAudioDevicePropertyDeviceUID forDevice:deviceID];
}

- (nullable AudioOutputDeviceInfo *)deviceInfoForID:(AudioDeviceID)deviceID {
    for (AudioOutputDeviceInfo *info in [self outputDevices]) {
        if (info.deviceID == deviceID) {
            return info;
        }
    }
    return nil;
}

- (BOOL)isHogModeSupportedOnDevice:(AudioDeviceID)deviceID {
    if (deviceID == kAudioObjectUnknown) {
        return NO;
    }
    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyHogMode,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(deviceID, &addr)) {
        return NO;
    }
    Boolean settable = false;
    OSStatus status = AudioObjectIsPropertySettable(deviceID, &addr, &settable);
    return (status == noErr && settable);
}

- (BOOL)setHogMode:(BOOL)enabled onDevice:(AudioDeviceID)deviceID error:(NSError * _Nullable * _Nullable)error {
    if (!enabled) {
        [self releaseHogMode];
        return YES;
    }

    if (deviceID == kAudioObjectUnknown) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackAudioDeviceErrorDomain
                                         code:-1
                                     userInfo:@{NSLocalizedDescriptionKey: @"No valid audio output device selected."}];
        }
        return NO;
    }

    if (_hoggedDeviceID == deviceID) {
        return YES;
    }

    if (_hoggedDeviceID != kAudioObjectUnknown) {
        [self releaseHogMode];
    }

    if (![self isHogModeSupportedOnDevice:deviceID]) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackAudioDeviceErrorDomain
                                         code:-2
                                     userInfo:@{NSLocalizedDescriptionKey: @"The selected output device does not support Hog Mode."}];
        }
        return NO;
    }

    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyHogMode,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };

    pid_t myPid = getpid();
    OSStatus status = AudioObjectSetPropertyData(deviceID, &addr, 0, nullptr, sizeof(myPid), &myPid);
    if (status != noErr) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackAudioDeviceErrorDomain
                                         code:status
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Failed to enable Hog Mode (OSStatus %d). Another app may hold exclusive access.", (int)status]}];
        }
        return NO;
    }

    pid_t actualPid = -1;
    UInt32 dataSize = sizeof(actualPid);
    status = AudioObjectGetPropertyData(deviceID, &addr, 0, nullptr, &dataSize, &actualPid);
    if (status != noErr || actualPid != myPid) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackAudioDeviceErrorDomain
                                         code:status != noErr ? status : -3
                                     userInfo:@{NSLocalizedDescriptionKey: @"Could not acquire exclusive Hog Mode ownership on this device."}];
        }
        return NO;
    }

    _hoggedDeviceID = deviceID;
    return YES;
}

- (void)releaseHogMode {
    if (_hoggedDeviceID == kAudioObjectUnknown) {
        return;
    }

    AudioObjectPropertyAddress addr = {
        kAudioDevicePropertyHogMode,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    pid_t releasePid = -1;
    AudioObjectSetPropertyData(_hoggedDeviceID, &addr, 0, nullptr, sizeof(releasePid), &releasePid);
    _hoggedDeviceID = kAudioObjectUnknown;
}

@end
