#pragma once

#import <Foundation/Foundation.h>
#import "AudioGraphEngine.h"

NS_ASSUME_NONNULL_BEGIN

/// Lightweight metadata for a synth slot still being instantiated during rack load.
@interface PendingSlotDescriptor : NSObject

@property (nonatomic, readonly) NSUUID *slotID;
@property (nonatomic, copy, readonly) NSString *displayName;
@property (nonatomic, assign, readonly) float volume;

- (instancetype)initWithSlotID:(NSUUID *)slotID
                   displayName:(NSString *)displayName
                        volume:(float)volume;

@end

@interface RackDocument : NSObject

@property (nonatomic, strong) NSURL *currentDocumentURL;
@property (nonatomic, readonly) BOOL isRestoring;
@property (nonatomic, copy, readonly) NSArray<PendingSlotDescriptor *> *pendingRestoreSlots;
@property (nonatomic, readonly) NSUInteger totalRestoreSlotCount;
@property (nonatomic, copy, nullable) void (^onRestoreProgressChanged)(void);

+ (NSURL *)defaultDocumentURL;

- (instancetype)initWithURL:(nullable NSURL *)url;

- (BOOL)saveEngine:(AudioGraphEngine *)engine
             toURL:(NSURL *)url
             error:(NSError * _Nullable * _Nullable)error;

- (void)loadFromURL:(NSURL *)url
         intoEngine:(AudioGraphEngine *)engine
         completion:(void (^ _Nullable)(NSError * _Nullable error))completion;

- (void)cancelPendingRestore;

- (void)scheduleAutoSaveForEngine:(AudioGraphEngine *)engine;
- (void)flushAutoSaveForEngine:(AudioGraphEngine *)engine;

@end

NS_ASSUME_NONNULL_END
