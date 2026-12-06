#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct { double r, g, b; } AMRGB;
typedef struct { double h, s, l; } AMHSL;

AMRGB AMRGBFromARGB(uint32_t argb);
uint32_t AMRGBToARGB(AMRGB c);
UIColor *AMRGBColor(AMRGB c);
double AMRGBLuminance(AMRGB c);
AMHSL AMRGBToHSL(AMRGB c);
AMRGB AMRGBFromHSL(double h, double s, double l);
double AMRGBContrast(AMRGB a, AMRGB b);

/// The resolved color scheme (port of AmethystMusicTheme in Theme.kt / ThemeUtils.kt).
@interface AMTheme : NSObject
@property (nonatomic, strong) UIColor *background, *panel, *border, *accent, *onAccent, *text, *textMuted, *gradientTop;
@property (nonatomic) BOOL isLight;
@property (nonatomic) AMRGB backgroundRGB, accentRGB;
+ (instancetype)themeWithBackground:(AMRGB)bg harmony:(BOOL)useHarmony;
- (instancetype)themeWithAccent:(AMRGB)accent;
- (BOOL)isEqualToTheme:(AMTheme *)other;
@end

@interface AMThemePreset : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic) uint32_t background;
@property (nonatomic) BOOL useHarmony;
@property (nonatomic) BOOL isDynamic;
+ (NSArray<AMThemePreset *> *)all;
@end

/// Port of AlbumArtColorExtractor.kt. Returns NO when the image can't be read.
BOOL AMExtractAlbumColors(UIImage *image, AMRGB *background, AMRGB *accent);

NS_ASSUME_NONNULL_END
