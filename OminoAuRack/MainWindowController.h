#pragma once

#import <AppKit/AppKit.h>
#import "AudioGraphEngine.h"
#import "RackDocument.h"

NS_ASSUME_NONNULL_BEGIN

@interface MainWindowController : NSWindowController <NSMenuDelegate, NSWindowDelegate>

@property (nonatomic, readonly) AudioGraphEngine *engine;
@property (nonatomic, readonly) RackDocument *rackDocument;

- (instancetype)initWithEngine:(AudioGraphEngine *)engine rackDocument:(RackDocument *)rackDocument;
- (void)reloadAllUI;

@end

NS_ASSUME_NONNULL_END
