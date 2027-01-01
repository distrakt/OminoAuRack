#pragma once

#import <Foundation/Foundation.h>
#import "AudioGraphEngine.h"

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

/// Sanitizes and clamps a saved macOS window frame rect against the currently connected screens'
/// visible frames. Preserves exact position/size when already on-screen, nudges partially off-screen
/// frames back inside their screen, and relocates off-screen frames (e.g. unplugged monitor) onto
/// the primary screen (visibleScreenRects[0]). Returns NSZeroRect if savedFrame is empty or invalid.
NSRect OminoSanitizedWindowFrame(NSRect savedFrame,
                                 NSArray<NSValue *> *visibleScreenRects,
                                 NSSize minSize);

#ifdef __cplusplus
} // extern "C"
#endif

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

@property (nonatomic, strong, nullable) NSURL *currentDocumentURL;
@property (nonatomic, readonly) BOOL isRestoring;
@property (nonatomic, assign) NSRect mainWindowFrame;
@property (nonatomic, readonly) BOOL hasMainWindowFrame;
@property (nonatomic, copy, readonly) NSArray<PendingSlotDescriptor *> *pendingRestoreSlots;
@property (nonatomic, readonly) NSUInteger totalRestoreSlotCount;
@property (nonatomic, copy, nullable) void (^onRestoreProgressChanged)(void);
@property (nonatomic, copy, nullable) void (^onMainWindowFrameLoaded)(NSRect frame);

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
- (void)cancelPendingAutoSave;

@end

NS_ASSUME_NONNULL_END
