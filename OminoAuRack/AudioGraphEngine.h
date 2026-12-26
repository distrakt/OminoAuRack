#pragma once

#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreAudio/CoreAudio.h>

#import "AudioDeviceManager.h"
#import "AudioLevelMeter.h"
#import "MIDIHub.h"
#import "SynthSlot.h"

NS_ASSUME_NONNULL_BEGIN

@interface AudioGraphEngine : NSObject

@property (nonatomic, readonly) AudioDeviceManager *deviceManager;
@property (nonatomic, readonly) MIDIHub *midiHub;
@property (nonatomic, readonly) NSArray<SynthSlot *> *slots;
@property (nonatomic, readonly) AudioLevelMeter *masterPreLimiterMeter;
@property (nonatomic, readonly) AudioLevelMeter *masterPostLimiterMeter;

@property (nonatomic, readonly) AudioDeviceID currentOutputDeviceID;
@property (nonatomic, readonly, nullable) NSString *currentOutputDeviceUID;
@property (nonatomic, readonly) BOOL hogModeEnabled;
@property (nonatomic, assign) float masterGain;
@property (nonatomic, readonly) BOOL isRunning;

@property (nonatomic, copy, nullable) void (^onSlotsChanged)(void);
@property (nonatomic, copy, nullable) void (^onAudioDevicesChanged)(void);
@property (nonatomic, copy, nullable) void (^onEngineStateChanged)(void);

@property (nonatomic, assign) int slotIndex; // is the number of slots _ever_ made on this doc, only goes up.

- (NSArray<AVAudioUnitComponent *> *)availableSynthComponents;

- (BOOL)startEngine:(NSError * _Nullable * _Nullable)error;
- (void)stopEngine;

- (void)addSynthWithComponentDescription:(AudioComponentDescription)desc
                                  slotID:(nullable NSUUID *)slotID
                             displayName:(nullable NSString *)customName
                                  volume:(float)volume
                               fullState:(nullable NSDictionary<NSString *, id> *)fullState
                               slotIndex:(int) slotIndex
                              completion:(void (^)(SynthSlot * _Nullable slot, NSError * _Nullable error))completion;

- (void)removeSlot:(SynthSlot *)slot;
- (void)removeAllSlots;
- (void)renameSlot:(SynthSlot *)slot toName:(NSString *)newName;

- (BOOL)selectOutputDeviceWithID:(AudioDeviceID)deviceID error:(NSError * _Nullable * _Nullable)error;
- (BOOL)selectOutputDeviceWithUID:(NSString *)deviceUID error:(NSError * _Nullable * _Nullable)error;
- (BOOL)setHogMode:(BOOL)enabled error:(NSError * _Nullable * _Nullable)error;

- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
