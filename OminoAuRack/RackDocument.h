#pragma once

#import <Foundation/Foundation.h>
#import "AudioGraphEngine.h"

NS_ASSUME_NONNULL_BEGIN

@interface RackDocument : NSObject

@property (nonatomic, strong) NSURL *currentDocumentURL;
@property (nonatomic, readonly) BOOL isRestoring;

+ (NSURL *)defaultDocumentURL;

- (instancetype)initWithURL:(nullable NSURL *)url;

- (BOOL)saveEngine:(AudioGraphEngine *)engine
             toURL:(NSURL *)url
             error:(NSError * _Nullable * _Nullable)error;

- (void)loadFromURL:(NSURL *)url
         intoEngine:(AudioGraphEngine *)engine
         completion:(void (^ _Nullable)(NSError * _Nullable error))completion;

- (void)scheduleAutoSaveForEngine:(AudioGraphEngine *)engine;
- (void)flushAutoSaveForEngine:(AudioGraphEngine *)engine;

@end

NS_ASSUME_NONNULL_END
