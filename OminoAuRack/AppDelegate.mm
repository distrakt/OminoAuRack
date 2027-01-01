#import "AppDelegate.h"
#import "AudioGraphEngine.h"
#import "RackDocument.h"
#import "MainWindowController.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cstdio>
#include <unistd.h>

@implementation AppDelegate {
    AudioGraphEngine *_engine;
    RackDocument *_document;
    MainWindowController *_mainWindowController;
    NSURL *_pendingOpenURL;
    BOOL _didFinishLaunching;
}

- (void)openDocumentAtURL:(NSURL *)url {
    if (!url || !_engine || !_document) {
        return;
    }
    [_document flushAutoSaveForEngine:_engine];
    __weak AppDelegate *weakSelf = self;
    [_document loadFromURL:url intoEngine:_engine completion:^(NSError * _Nullable error) {
        AppDelegate *strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if (error) {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Failed to Open Rack";
            alert.informativeText = error.localizedDescription;
            [alert beginSheetModalForWindow:strongSelf->_mainWindowController.window completionHandler:nil];
        }
        [strongSelf->_mainWindowController reloadAllUI];
        [strongSelf->_mainWindowController showWindow:nil];
        [NSApp activateIgnoringOtherApps:YES];
    }];
}

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    NSURL *url = urls.firstObject;
    if (!url) {
        return;
    }
    if (!_didFinishLaunching) {
        _pendingOpenURL = url;
        return;
    }
    [self openDocumentAtURL:url];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;

    [self buildMainMenu];

    _engine = [[AudioGraphEngine alloc] init];
    _document = [[RackDocument alloc] initWithURL:[RackDocument defaultDocumentURL]];
    _mainWindowController = [[MainWindowController alloc] initWithEngine:_engine rackDocument:_document];
    _didFinishLaunching = YES;

    NSError *startError = nil;
    if (![_engine startEngine:&startError]) {
        NSLog(@"[AppDelegate] Initial engine start warning: %@", startError.localizedDescription);
    }

    NSURL *initialURL = _pendingOpenURL;
    _pendingOpenURL = nil;

    if (initialURL) {
        [self openDocumentAtURL:initialURL];
    } else {
        NSURL *defaultURL = [RackDocument defaultDocumentURL];
        if ([[NSFileManager defaultManager] fileExistsAtPath:defaultURL.path]) {
            __weak AppDelegate *weakSelf = self;
            [_document loadFromURL:defaultURL intoEngine:_engine completion:^(NSError * _Nullable error) {
                if (error) {
                    NSLog(@"[AppDelegate] Failed to restore default rack: %@", error.localizedDescription);
                }
                AppDelegate *strongSelf = weakSelf;
                if (strongSelf) {
                    [strongSelf->_mainWindowController reloadAllUI];
                }
            }];
        }
    }

    [_mainWindowController showWindow:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [_document flushAutoSaveForEngine:_engine];
    [_engine shutdown];
    // Bypass __cxa_finalize_ranges so third-party AUv2 plugin static destructors
    // (e.g. Reason Rack Plugin joining background threads) cannot hang exit(0).
    fflush(nullptr);
    _exit(0);
}

#pragma mark - Main Menu & Document Plumbing

- (void)buildMainMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    // App Menu
    NSMenuItem *appMenuItem = [[NSMenuItem alloc] init];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"OminoAuRack"];
    [appMenu addItemWithTitle:@"About OminoAuRack" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Hide OminoAuRack" action:@selector(hide:) keyEquivalent:@"h"];
    NSMenuItem *hideOthers = [appMenu addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit OminoAuRack" action:@selector(terminate:) keyEquivalent:@"q"];
    appMenuItem.submenu = appMenu;
    [mainMenu addItem:appMenuItem];

    // File Menu (Document Management Plumbing)
    NSMenuItem *fileMenuItem = [[NSMenuItem alloc] init];
    NSMenu *fileMenu = [[NSMenu alloc] initWithTitle:@"File"];
    [fileMenu addItemWithTitle:@"New Rack" action:@selector(newRack:) keyEquivalent:@"n"];
    [fileMenu addItemWithTitle:@"Open Rack…" action:@selector(openRack:) keyEquivalent:@"o"];
    [fileMenu addItem:[NSMenuItem separatorItem]];
    [fileMenu addItemWithTitle:@"Save Rack" action:@selector(saveRack:) keyEquivalent:@"s"];
    NSMenuItem *saveAsItem = [fileMenu addItemWithTitle:@"Save Rack As…" action:@selector(saveRackAs:) keyEquivalent:@"S"];
    saveAsItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    [fileMenu addItem:[NSMenuItem separatorItem]];
    [fileMenu addItemWithTitle:@"Open Default Rack" action:@selector(openDefaultRack:) keyEquivalent:@""];
    [fileMenu addItemWithTitle:@"Save as Default Rack" action:@selector(saveAsDefaultRack:) keyEquivalent:@""];
    fileMenuItem.submenu = fileMenu;
    [mainMenu addItem:fileMenuItem];

    // Edit Menu
    NSMenuItem *editMenuItem = [[NSMenuItem alloc] init];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:NSSelectorFromString(@"undo:") keyEquivalent:@"z"];
    [editMenu addItemWithTitle:@"Redo" action:NSSelectorFromString(@"redo:") keyEquivalent:@"Z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editMenuItem.submenu = editMenu;
    [mainMenu addItem:editMenuItem];

    // Window Menu
    NSMenuItem *windowMenuItem = [[NSMenuItem alloc] init];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];
    [windowMenu addItem:[NSMenuItem separatorItem]];
    [windowMenu addItemWithTitle:@"Bring All to Front" action:@selector(arrangeInFront:) keyEquivalent:@""];
    windowMenuItem.submenu = windowMenu;
    [mainMenu addItem:windowMenuItem];

    NSApp.mainMenu = mainMenu;
    NSApp.windowsMenu = windowMenu;
}

- (void)newRack:(id)sender {
    (void)sender;
    [_document flushAutoSaveForEngine:_engine];
    [_document cancelPendingRestore];
    [_engine removeAllSlots];
    _engine.masterGain = 1.0f;
    // Leave currentDocumentURL nil (Untitled) so New Rack never overwrites DefaultRack.aurack.
    _document.currentDocumentURL = nil;
    [_mainWindowController reloadAllUI];
}

- (void)openRack:(id)sender {
    (void)sender;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.allowedContentTypes = @[
        [UTType typeWithFilenameExtension:@"aurack"] ?: UTTypePropertyList,
        UTTypePropertyList,
        UTTypeXML
    ];

    [panel beginSheetModalForWindow:_mainWindowController.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL) {
            return;
        }
        [self openDocumentAtURL:panel.URL];
    }];
}

- (void)saveRack:(id)sender {
    if (!_document.currentDocumentURL) {
        [self saveRackAs:sender];
        return;
    }
    [_document flushAutoSaveForEngine:_engine];
}

- (void)saveRackAs:(id)sender {
    (void)sender;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = _document.currentDocumentURL.lastPathComponent ?: @"Untitled.aurack";
    panel.allowedContentTypes = @[
        [UTType typeWithFilenameExtension:@"aurack"] ?: UTTypePropertyList
    ];

    [panel beginSheetModalForWindow:_mainWindowController.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK || !panel.URL) {
            return;
        }
        [self->_document cancelPendingAutoSave];
        NSError *err = nil;
        if ([self->_document saveEngine:self->_engine toURL:panel.URL error:&err]) {
            self->_document.currentDocumentURL = panel.URL;
            [self->_mainWindowController reloadAllUI];
        } else {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"Failed to Save Rack";
            alert.informativeText = err.localizedDescription ?: @"Could not write rack file.";
            [alert beginSheetModalForWindow:self->_mainWindowController.window completionHandler:nil];
        }
    }];
}

- (void)openDefaultRack:(id)sender {
    NSURL *defaultURL = [RackDocument defaultDocumentURL];
    if ([[NSFileManager defaultManager] fileExistsAtPath:defaultURL.path]) {
        [self openDocumentAtURL:defaultURL];
    } else {
        [self newRack:sender];
    }
}

- (void)saveAsDefaultRack:(id)sender {
    (void)sender;
    NSURL *defaultURL = [RackDocument defaultDocumentURL];
    [_document cancelPendingAutoSave];
    NSError *err = nil;
    if ([_document saveEngine:_engine toURL:defaultURL error:&err]) {
        _document.currentDocumentURL = defaultURL;
        [_mainWindowController reloadAllUI];
    } else {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"Failed to Save Default Rack";
        alert.informativeText = err.localizedDescription ?: @"Could not write default rack file.";
        [alert beginSheetModalForWindow:_mainWindowController.window completionHandler:nil];
    }
}

@end
