#import "AMTheme.h"
#import <math.h>

static double AMClamp(double v, double lo, double hi) { return MIN(MAX(v, lo), hi); }

AMRGB AMRGBFromARGB(uint32_t argb) {
    AMRGB c = {((argb >> 16) & 0xFF) / 255.0, ((argb >> 8) & 0xFF) / 255.0, (argb & 0xFF) / 255.0};
    return c;
}

uint32_t AMRGBToARGB(AMRGB c) {
    uint32_t r = (uint32_t)round(AMClamp(c.r, 0, 1) * 255), g = (uint32_t)round(AMClamp(c.g, 0, 1) * 255),
             b = (uint32_t)round(AMClamp(c.b, 0, 1) * 255);
    return 0xFF000000u | (r << 16) | (g << 8) | b;
}

UIColor *AMRGBColor(AMRGB c) { return [UIColor colorWithRed:c.r green:c.g blue:c.b alpha:1]; }

double AMRGBLuminance(AMRGB c) {
    double (^lin)(double) = ^double(double v) { return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); };
    return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

AMHSL AMRGBToHSL(AMRGB c) {
    double mx = MAX(c.r, MAX(c.g, c.b)), mn = MIN(c.r, MIN(c.g, c.b));
    double l = (mx + mn) / 2, d = mx - mn;
    AMHSL out = {0, 0, l};
    if (d == 0) return out;
    double s = d / (1 - fabs(2 * l - 1));
    double h;
    if (mx == c.r) h = fmod((c.g - c.b) / d, 6);
    else if (mx == c.g) h = (c.b - c.r) / d + 2;
    else h = (c.r - c.g) / d + 4;
    h *= 60;
    if (h < 0) h += 360;
    out.h = h; out.s = AMClamp(s, 0, 1);
    return out;
}

AMRGB AMRGBFromHSL(double h, double s, double l) {
    double c = (1 - fabs(2 * l - 1)) * s;
    double x = c * (1 - fabs(fmod(h / 60, 2) - 1));
    double m = l - c / 2;
    double r, g, b;
    switch (((int)(h / 60)) % 6) {
        case 0: r = c; g = x; b = 0; break;
        case 1: r = x; g = c; b = 0; break;
        case 2: r = 0; g = c; b = x; break;
        case 3: r = 0; g = x; b = c; break;
        case 4: r = x; g = 0; b = c; break;
        default: r = c; g = 0; b = x; break;
    }
    AMRGB out = {r + m, g + m, b + m};
    return out;
}

double AMRGBContrast(AMRGB a, AMRGB b) {
    double la = AMRGBLuminance(a) + 0.05, lb = AMRGBLuminance(b) + 0.05;
    return MAX(la, lb) / MIN(la, lb);
}

#define P(hex) AMRGBFromARGB(hex)
static const uint32_t kPanel = 0xFF1B1429, kPrimary = 0xFF8E44AD, kText = 0xFFE0E0E0,
    kTextMuted = 0xFFA196B4, kBorder = 0xFF3D2B56, kTextDark = 0xFF1A1A1B, kTextMutedDark = 0xFF666666,
    kPanelLight = 0xFFF5F5F7, kBorderLight = 0xFFE0E0E0, kWhite = 0xFFFFFFFF;

static BOOL AMIsLight(AMRGB c) { return AMRGBLuminance(c) > 0.5; }

static BOOL AMIsAchromatic(AMRGB c) {
    return MAX(c.r, MAX(c.g, c.b)) - MIN(c.r, MIN(c.g, c.b)) < 0.08;
}

static AMRGB AMDeriveAccent(AMRGB base) {
    uint32_t argb = AMRGBToARGB(base);
    if (argb == 0xFF000000) return P(kWhite);
    if (argb == 0xFFFFFFFF) return P(kPrimary);
    BOOL light = AMIsLight(base);
    AMHSL hsl = AMRGBToHSL(base);
    double s, l;
    if (light) {
        s = AMClamp(hsl.s + 0.5, 0.6, 1.0);
        l = AMClamp(hsl.l - 0.4, 0.3, 0.5);
    } else {
        s = AMClamp(hsl.s + 0.4, 0.5, 0.9);
        l = AMClamp(hsl.l + 0.5, 0.6, 0.85);
    }
    if (AMIsAchromatic(base)) return light ? P(kPrimary) : P(kWhite);
    return AMRGBFromHSL(hsl.h, s, l);
}

static AMRGB AMReadableOn(AMRGB bg) {
    return AMRGBContrast(P(kWhite), bg) >= 3.0 ? P(kWhite) : P(kTextDark);
}

static AMRGB AMDeriveGradientTop(AMRGB base) {
    AMHSL h = AMRGBToHSL(base);
    return AMRGBFromHSL(h.h, AMClamp(h.s * 1.1, 0, 1), AMClamp(h.l + 0.15, 0, 0.55));
}

static AMRGB AMDerivePanel(AMRGB base) {
    if (AMRGBToARGB(base) == 0xFFFFFFFF) return P(kPanelLight);
    AMHSL h = AMRGBToHSL(base);
    return AMRGBFromHSL(h.h, h.s, AMClamp(AMIsLight(base) ? h.l - 0.05 : h.l + 0.05, 0, 1));
}

static AMRGB AMDeriveBorder(AMRGB base) {
    if (AMRGBToARGB(base) == 0xFFFFFFFF) return P(kBorderLight);
    AMHSL h = AMRGBToHSL(base);
    return AMRGBFromHSL(h.h, h.s, AMClamp(AMIsLight(base) ? h.l - 0.15 : h.l + 0.15, 0, 1));
}

static AMRGB AMDeriveTextMuted(AMRGB base) {
    AMHSL h = AMRGBToHSL(base);
    return AMRGBFromHSL(h.h, AMClamp(h.s * 0.5, 0, 1), AMIsLight(base) ? 0.4 : 0.7);
}

@implementation AMTheme

+ (instancetype)themeWithBackground:(AMRGB)bg harmony:(BOOL)useHarmony {
    BOOL light = AMIsLight(bg);
    AMRGB accent = useHarmony ? AMDeriveAccent(bg) : P(kPrimary);
    AMRGB panel = useHarmony ? AMDerivePanel(bg) : (light ? P(kPanelLight) : P(kPanel));
    AMRGB border = useHarmony ? AMDeriveBorder(bg) : (light ? P(kBorderLight) : P(kBorder));
    AMRGB muted = useHarmony ? AMDeriveTextMuted(bg) : (light ? P(kTextMutedDark) : P(kTextMuted));
    AMTheme *t = [AMTheme new];
    t.background = AMRGBColor(bg);
    t.panel = AMRGBColor(panel);
    t.border = AMRGBColor(border);
    t.accent = AMRGBColor(accent);
    t.onAccent = AMRGBColor(AMReadableOn(accent));
    t.text = AMRGBColor(light ? P(kTextDark) : P(kText));
    t.textMuted = AMRGBColor(muted);
    t.isLight = light;
    t.gradientTop = AMRGBColor(AMDeriveGradientTop(bg));
    t.backgroundRGB = bg;
    t.accentRGB = accent;
    return t;
}

- (instancetype)themeWithAccent:(AMRGB)accent {
    AMTheme *t = [AMTheme new];
    t.background = self.background; t.panel = self.panel; t.border = self.border; t.text = self.text;
    t.textMuted = self.textMuted; t.isLight = self.isLight; t.gradientTop = self.gradientTop; t.backgroundRGB = self.backgroundRGB;
    t.accent = AMRGBColor(accent);
    t.accentRGB = accent;
    t.onAccent = AMRGBColor(AMReadableOn(accent));
    return t;
}

- (BOOL)isEqualToTheme:(AMTheme *)o {
    return o && AMRGBToARGB(o.backgroundRGB) == AMRGBToARGB(self.backgroundRGB) && AMRGBToARGB(o.accentRGB) == AMRGBToARGB(self.accentRGB)
        && [o.panel isEqual:self.panel] && [o.textMuted isEqual:self.textMuted];
}

@end

@implementation AMThemePreset

+ (instancetype)name:(NSString *)n bg:(uint32_t)bg harmony:(BOOL)h dynamic:(BOOL)d {
    AMThemePreset *p = [AMThemePreset new];
    p.name = n; p.background = bg; p.useHarmony = h; p.isDynamic = d;
    return p;
}

+ (NSArray<AMThemePreset *> *)all {
    static NSArray *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        all = @[[self name:@"Amethyst" bg:0xFF0F0C1D harmony:NO dynamic:NO],
                [self name:@"Dynamic" bg:0xFF0F0C1D harmony:YES dynamic:YES],
                [self name:@"White Mode" bg:0xFFFFFFFF harmony:YES dynamic:NO],
                [self name:@"AMOLED" bg:0xFF000000 harmony:YES dynamic:NO],
                [self name:@"Vibrant Purple" bg:0xFF4A148C harmony:YES dynamic:NO],
                [self name:@"Electric Blue" bg:0xFF0D47A1 harmony:YES dynamic:NO],
                [self name:@"Deep Teal" bg:0xFF004D40 harmony:YES dynamic:NO],
                [self name:@"Cherry" bg:0xFF880E4F harmony:YES dynamic:NO],
                [self name:@"Midnight" bg:0xFF0A0E1A harmony:YES dynamic:NO],
                [self name:@"Forest" bg:0xFF0D140D harmony:YES dynamic:NO],
                [self name:@"Crimson" bg:0xFF140D0D harmony:YES dynamic:NO],
                [self name:@"Slate" bg:0xFF1A1A1B harmony:YES dynamic:NO],
                [self name:@"Jet Black" bg:0xFF0A0A0A harmony:YES dynamic:NO],
                [self name:@"Material" bg:0xFF121212 harmony:YES dynamic:NO]];
    });
    return all;
}

@end

BOOL AMExtractAlbumColors(UIImage *image, AMRGB *background, AMRGB *accent) {
    CGImageRef cg = image.CGImage;
    if (!cg) return NO;
    enum { size = 32 };
    uint8_t pixels[size * size * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, size, size, 8, size * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return NO;
    CGContextDrawImage(ctx, CGRectMake(0, 0, size, size), cg);
    CGContextRelease(ctx);

    // Bucket by hue/saturation/lightness, weighted by population.
    NSMutableDictionary<NSNumber *, NSMutableArray *> *buckets = [NSMutableDictionary dictionary]; // [count, r, g, b]
    for (int i = 0; i < size * size * 4; i += 4) {
        AMRGB c = {pixels[i] / 255.0, pixels[i + 1] / 255.0, pixels[i + 2] / 255.0};
        AMHSL h = AMRGBToHSL(c);
        NSNumber *key = @(((int)(h.h / 30) * 100) + ((int)(h.s * 3) * 10) + (int)(h.l * 5));
        NSMutableArray *e = buckets[key];
        if (!e) { e = [@[@0, @0.0, @0.0, @0.0] mutableCopy]; buckets[key] = e; }
        e[0] = @([e[0] integerValue] + 1);
        e[1] = @([e[1] doubleValue] + c.r); e[2] = @([e[2] doubleValue] + c.g); e[3] = @([e[3] doubleValue] + c.b);
    }
    if (!buckets.count) return NO;
    NSInteger bestCount = -1; AMRGB dominant = {0, 0, 0};
    double bestScore = -INFINITY; AMRGB vivid = {0, 0, 0}; BOOL hasVivid = NO;
    for (NSArray *e in buckets.allValues) {
        NSInteger n = [e[0] integerValue];
        AMRGB avg = {[e[1] doubleValue] / n, [e[2] doubleValue] / n, [e[3] doubleValue] / n};
        if (n > bestCount) { bestCount = n; dominant = avg; }
        if (n >= 8) {
            AMHSL h = AMRGBToHSL(avg);
            double score = h.s * (1 - fabs(h.l - 0.5)) * log((double)n);
            if (score > bestScore) { bestScore = score; vivid = avg; hasVivid = YES; }
        }
    }
    if (!hasVivid) vivid = dominant;
    AMHSL d = AMRGBToHSL(dominant);
    *background = AMRGBFromHSL(d.h, MIN(d.s, 0.6), 0.12);
    AMHSL v = AMRGBToHSL(vivid);
    double s = AMClamp(v.s + 0.2, 0.45, 0.95), l = AMClamp(v.l, 0.6, 0.8);
    *accent = v.s < 0.1 ? P(kWhite) : AMRGBFromHSL(v.h, s, l);
    return YES;
}
