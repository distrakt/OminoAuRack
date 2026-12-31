#pragma once

#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import <CoreMIDI/CoreMIDI.h>
#import "MIDIActivityTracker.h"

NS_ASSUME_NONNULL_BEGIN

@interface MIDISlotEndpoint : NSObject

@property (nonatomic, readonly) MIDIEndpointRef endpointRef;
@property (nonatomic, readonly) MIDIEndpointRef sourceEndpointRef;
@property (nonatomic, readonly) MIDIUniqueID destinationUniqueID;
@property (nonatomic, readonly) MIDIUniqueID sourceUniqueID;
@property (nonatomic, readonly) BOOL hasMIDIOutput;
@property (nonatomic, copy, readonly) NSString *portName;

- (double)activityIntensity;
- (double)outputActivityIntensity;
- (MIDIActivitySnapshot)inputActivitySnapshot;
- (MIDIActivitySnapshot)outputActivitySnapshot;
- (void)sendNoteOn:(uint8_t)pitch velocity:(uint8_t)velocity channel:(uint8_t)channel;
- (void)sendNoteOff:(uint8_t)pitch channel:(uint8_t)channel;
- (void)refreshMIDIBlocksFromAudioUnit:(AUAudioUnit *)audioUnit;

@end

@interface MIDIHub : NSObject

@property (nonatomic, readonly) BOOL isReady;

- (nullable MIDISlotEndpoint *)createDestinationNamed:(NSString *)portName
                                            slotIndex:(int)slotIndex
                                         forAudioUnit:(AUAudioUnit *)audioUnit
                                                error:(NSError * _Nullable * _Nullable)error;
- (BOOL)renameDestination:(MIDISlotEndpoint *)endpoint toName:(NSString *)newName;
- (void)disposeDestination:(MIDISlotEndpoint *)endpoint;
- (void)shutdown;

@end

NS_ASSUME_NONNULL_END
