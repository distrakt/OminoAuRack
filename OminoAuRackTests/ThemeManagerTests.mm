#import <XCTest/XCTest.h>
#import "Theme.h"

@interface ThemeManagerTests : XCTestCase
@end

@implementation ThemeManagerTests

- (void)tearDown {
    // Always restore default theme so tests stay order-independent.
    [[ThemeManager shared] selectThemeNamed:@"omino"];
    [super tearDown];
}

- (void)testDefaultOminoThemePaletteAndMetrics {
    ThemeManager *theme = [ThemeManager shared];
    XCTAssertEqualObjects(theme.currentThemeName, @"omino");
    XCTAssertTrue(theme.preferDarkAppearance);
    XCTAssertTrue([theme.availableThemeNames containsObject:@"omino"]);
    XCTAssertTrue([theme.availableThemeNames containsObject:@"dark"]);

    // Verify exact sRGB decoding of windowBg (0x848484FF) and accent (0x36F4F6FF)
    NSColor *windowBg = [[theme colorForKey:@"windowBg"] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    XCTAssertNotNil(windowBg);
    XCTAssertEqualWithAccuracy(windowBg.redComponent,   0x84 / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(windowBg.greenComponent, 0x84 / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(windowBg.blueComponent,  0x84 / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(windowBg.alphaComponent, 1.0,          0.002);

    NSColor *accent = [[theme colorForKey:@"accent"] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    XCTAssertNotNil(accent);
    XCTAssertEqualWithAccuracy(accent.redComponent,   0x36 / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(accent.greenComponent, 0xF4 / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(accent.blueComponent,  0xF6 / 255.0, 0.002);

    // Metrics
    XCTAssertEqualWithAccuracy([theme metricForKey:@"slotCornerRadius" defaultValue:99.0], 1.0, 0.001);
    XCTAssertEqualWithAccuracy([theme metricForKey:@"vuSegmentCorner" defaultValue:99.0], 0.0, 0.001);
    XCTAssertEqualWithAccuracy([theme metricForKey:@"missingMetric" defaultValue:7.5], 7.5, 0.001);
}

- (void)testUnknownColorKeyReturnsMagentaFallback {
    ThemeManager *theme = [ThemeManager shared];
    NSColor *fallback = [theme colorForKey:@"nonexistent_color_key"];
    XCTAssertEqualObjects(fallback, [NSColor magentaColor]);
}

- (void)testSelectThemeSwitchesPaletteAndPostsNotification {
    ThemeManager *theme = [ThemeManager shared];
    __block NSInteger notificationCount = 0;
    id observer = [[NSNotificationCenter defaultCenter] addObserverForName:OminoThemeDidChangeNotification
                                                                    object:theme
                                                                     queue:nil
                                                                usingBlock:^(NSNotification * _Nonnull note) {
        (void)note;
        notificationCount++;
    }];

    // Switch omino -> dark
    XCTAssertTrue([theme selectThemeNamed:@"dark"]);
    XCTAssertEqualObjects(theme.currentThemeName, @"dark");
    XCTAssertEqual(notificationCount, 1);

    NSColor *darkBg = [[theme colorForKey:@"windowBg"] colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
    XCTAssertEqualWithAccuracy(darkBg.redComponent,   0x2A / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(darkBg.greenComponent, 0x2A / 255.0, 0.002);
    XCTAssertEqualWithAccuracy(darkBg.blueComponent,  0x2C / 255.0, 0.002);

    // Re-selecting the active theme should succeed without duplicate notification
    XCTAssertTrue([theme selectThemeNamed:@"dark"]);
    XCTAssertEqual(notificationCount, 1);

    // Selecting an unknown theme fails and preserves current theme
    XCTAssertFalse([theme selectThemeNamed:@"not_a_real_theme"]);
    XCTAssertEqualObjects(theme.currentThemeName, @"dark");
    XCTAssertEqual(notificationCount, 1);

    [[NSNotificationCenter defaultCenter] removeObserver:observer];
}

- (void)testFontsAlwaysResolveToRequestedSize {
    ThemeManager *theme = [ThemeManager shared];
    NSFont *reg = [theme fontOfSize:12.0 weight:NSFontWeightRegular];
    NSFont *med = [theme fontOfSize:13.0 weight:NSFontWeightMedium];
    NSFont *bold = [theme fontOfSize:14.0 weight:NSFontWeightSemibold];
    NSFont *mono = [theme monoDigitsFontOfSize:11.0 weight:NSFontWeightMedium];

    XCTAssertNotNil(reg);
    XCTAssertNotNil(med);
    XCTAssertNotNil(bold);
    XCTAssertNotNil(mono);
    XCTAssertEqualWithAccuracy(reg.pointSize,  12.0, 0.01);
    XCTAssertEqualWithAccuracy(med.pointSize,  13.0, 0.01);
    XCTAssertEqualWithAccuracy(bold.pointSize, 14.0, 0.01);
    XCTAssertEqualWithAccuracy(mono.pointSize, 11.0, 0.01);
}

@end
