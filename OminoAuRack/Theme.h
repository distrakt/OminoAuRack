#pragma once

#import <AppKit/AppKit.h>

#ifdef __cplusplus
#include <cstdint>
#include <map>
#include <string>

struct OminoThemeSpec {
    std::string displayName;
    bool preferDarkAppearance = true;
    std::string fontRegular;
    std::string fontMedium;
    std::string fontBold;
    /// Colors stored as 0xRRGGBBAA hex values for effortless editing.
    std::map<std::string, uint32_t> colors;
    /// Layout / shape metrics (corner radii, border widths, etc.).
    std::map<std::string, float> metrics;
};
#endif

NS_ASSUME_NONNULL_BEGIN

extern NSNotificationName const OminoThemeDidChangeNotification;

/// Central color/font/metric theme registry backed by std::map<std::string, ...>.
/// Edit palettes in Theme.mm or call -selectThemeNamed: to switch themes at runtime.
@interface ThemeManager : NSObject

+ (instancetype)shared;

@property (nonatomic, copy, readonly) NSString *currentThemeName;
@property (nonatomic, copy, readonly) NSArray<NSString *> *availableThemeNames;
@property (nonatomic, readonly) BOOL preferDarkAppearance;

- (BOOL)selectThemeNamed:(NSString *)themeName;

- (NSColor *)colorForKey:(NSString *)key;
- (CGFloat)metricForKey:(NSString *)key defaultValue:(CGFloat)defaultValue;
- (NSFont *)fontOfSize:(CGFloat)size weight:(NSFontWeight)weight;
- (NSFont *)monoDigitsFontOfSize:(CGFloat)size weight:(NSFontWeight)weight;

@end

/// Flat geometric push button styled from ThemeManager (resembling F1 / i controls).
@interface ThemedFlatButton : NSButton
@property (nonatomic, assign) BOOL activeState;
@property (nonatomic, assign) BOOL isDangerButton;
@end

/// Flat recessed slider cell styled from ThemeManager.
@interface ThemedSliderCell : NSSliderCell
@end

NS_ASSUME_NONNULL_END
