#pragma once

#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>

NS_ASSUME_NONNULL_BEGIN

@interface AudioOutputDeviceInfo : NSObject
@property (nonatomic, readonly) AudioDeviceID deviceID;
@property (nonatomic, copy, readonly) NSString *uid;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, readonly) UInt32 outputChannelCount;
@property (nonatomic, readonly) double nominalSampleRate;

- (instancetype)initWithDeviceID:(AudioDeviceID)deviceID
                             uid:(NSString *)uid
                            name:(NSString *)name
              outputChannelCount:(UInt32)outputChannelCount
               nominalSampleRate:(double)nominalSampleRate;
@end

@interface AudioDeviceManager : NSObject

@property (nonatomic, copy, nullable) void (^onDevicesChanged)(void);
@property (nonatomic, copy, nullable) void (^onDefaultOutputDeviceChanged)(void);
@property (nonatomic, readonly) AudioDeviceID hoggedDeviceID;
@property (nonatomic, readonly) BOOL isHogModeActive;

- (NSArray<AudioOutputDeviceInfo *> *)outputDevices;
- (AudioDeviceID)defaultOutputDeviceID;
- (AudioDeviceID)deviceIDForUID:(NSString *)uid;
- (nullable NSString *)uidForDeviceID:(AudioDeviceID)deviceID;
- (nullable AudioOutputDeviceInfo *)deviceInfoForID:(AudioDeviceID)deviceID;

- (BOOL)isHogModeSupportedOnDevice:(AudioDeviceID)deviceID;
- (BOOL)setHogMode:(BOOL)enabled onDevice:(AudioDeviceID)deviceID error:(NSError * _Nullable * _Nullable)error;
- (void)releaseHogMode;

@end

NS_ASSUME_NONNULL_END
