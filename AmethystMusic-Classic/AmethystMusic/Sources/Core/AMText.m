#import "AMText.h"
#import "AMCompat.h"

NSString *AMHtmlDecode(NSString *raw) {
    if (!raw.length || [raw rangeOfString:@"&"].location == NSNotFound) return raw ?: @"";
    NSString *s = [raw stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    s = [s stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    s = [s stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    s = [s stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    return [s stringByReplacingOccurrencesOfString:@"&#039;" withString:@"'"];
}

#pragma mark - Search

NSString *AMSearchPrepare(NSString *raw) {
    return [AMTrim(raw) lowercaseString];
}

static unichar AMCanonical(unichar c) {
    switch (c) {
        case '\'': case 0x2019: case 0x2018: case 0x02BC: case '`': case 0x00B4: return '\'';
        default: return c;
    }
}

static BOOL AMSkippable(unichar c) {
    static NSCharacterSet *alnum, *space;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        alnum = [NSCharacterSet alphanumericCharacterSet];
        space = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    });
    return ![alnum characterIsMember:c] && ![space characterIsMember:c];
}

BOOL AMSearchMatches(NSString *text, NSString *query) {
    if (query.length == 0) return YES;
    NSString *t = [text lowercaseString];
    NSUInteger tl = t.length, ql = query.length;
    if (tl == 0) return NO;
    unichar *tb = malloc(sizeof(unichar) * tl), *qb = malloc(sizeof(unichar) * ql);
    [t getCharacters:tb range:NSMakeRange(0, tl)];
    [query getCharacters:qb range:NSMakeRange(0, ql)];
    for (NSUInteger i = 0; i < ql; i++) qb[i] = AMCanonical(qb[i]);
    for (NSUInteger i = 0; i < tl; i++) tb[i] = AMCanonical(tb[i]);
    BOOL found = NO;
    for (NSUInteger start = 0; start < tl && !found; start++) {
        NSUInteger qi = 0, ti = start;
        BOOL ok = YES;
        while (qi < ql) {
            if (ti >= tl) { ok = NO; break; }
            if (qb[qi] == tb[ti]) { qi++; ti++; }
            else if (AMSkippable(tb[ti])) { ti++; }
            else { ok = NO; break; }
        }
        found = ok;
    }
    free(tb); free(qb);
    return found;
}

#pragma mark - Artists

static NSDictionary *AMAndWords(void) {
    return @{@"en": @"and", @"fr": @"et", @"de": @"und", @"it": @"e", @"es": @"y", @"rm": @"e",
             @"ru": @"и", @"zh": @"和", @"ja": @"と", @"hi": @"और", @"mn": @"ба"};
}

NSString *AMAndWord(NSString *lang) {
    NSString *code = [(lang.length >= 2 ? [lang substringToIndex:2] : lang) lowercaseString];
    return AMAndWords()[code] ?: @"and";
}

NSString *AMFixEntities(NSString *raw, NSString *lang) {
    NSString *s = [raw stringByReplacingOccurrencesOfString:@"&#039;" withString:@"'"];
    return [s stringByReplacingOccurrencesOfString:@"&amp;" withString:AMAndWord(lang)];
}

/// The separators of the iOS 7+ app's regex, matched by hand (NSRegularExpression is iOS 4+):
///   \s*,\s*  |  \s*&amp;\s*  |  \s*&\s*  |  \s+feat\.?\s+  |  \s+ft\.?\s+  |  \s+featuring\s+
///   \s+vs\.?\s+  |  \s+x\s+  |  \s+(and-word)\s+          (case-insensitive, leftmost match first)
static NSArray *AMSeparatorWords(void) {
    static NSArray *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // {word, optional trailing dot}
        NSMutableArray *w = [NSMutableArray arrayWithObjects:@[@"feat", @YES], @[@"ft", @YES], @[@"featuring", @NO],
                             @[@"vs", @YES], @[@"x", @NO], nil];
        NSArray *ands = [[[NSSet setWithArray:AMAndWords().allValues] allObjects] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *a in ands) [w addObject:@[a, @NO]];
        words = w;
    });
    return words;
}

static BOOL AMIsSpace(NSString *s, NSUInteger i) {
    static NSCharacterSet *ws;
    if (!ws) ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    return i < s.length && [ws characterIsMember:[s characterAtIndex:i]];
}

static NSUInteger AMSkipSpaces(NSString *s, NSUInteger i) {
    while (AMIsSpace(s, i)) i++;
    return i;
}

static BOOL AMHasWordAt(NSString *s, NSUInteger i, NSString *word) {
    if (i + word.length > s.length) return NO;
    return [s compare:word options:NSCaseInsensitiveSearch range:NSMakeRange(i, word.length)] == NSOrderedSame;
}

/// Length of a separator starting exactly at `i`, or 0.
static NSUInteger AMSeparatorAt(NSString *s, NSUInteger i) {
    NSUInteger j = AMSkipSpaces(s, i);
    if (j < s.length) {
        if ([s characterAtIndex:j] == ',') return AMSkipSpaces(s, j + 1) - i;
        if (AMHasWordAt(s, j, @"&amp;")) return AMSkipSpaces(s, j + 5) - i;
        if ([s characterAtIndex:j] == '&') return AMSkipSpaces(s, j + 1) - i;
    }
    if (j == i) return 0; // the word separators need leading whitespace
    for (NSArray *w in AMSeparatorWords()) {
        NSString *word = w[0];
        if (!AMHasWordAt(s, j, word)) continue;
        NSUInteger k = j + word.length;
        if ([w[1] boolValue] && k < s.length && [s characterAtIndex:k] == '.') {
            if (AMIsSpace(s, k + 1)) return AMSkipSpaces(s, k + 1) - i;
        }
        if (AMIsSpace(s, k)) return AMSkipSpaces(s, k) - i;
    }
    return 0;
}

NSArray<NSString *> *AMSplitArtistNames(NSString *raw) {
    if (!AMNonBlank(raw)) return @[];
    NSMutableArray *parts = [NSMutableArray array];
    NSUInteger last = 0, i = 0;
    while (i < raw.length) {
        NSUInteger len = AMSeparatorAt(raw, i);
        if (len == 0) { i++; continue; }
        [parts addObject:[raw substringWithRange:NSMakeRange(last, i - last)]];
        i += len;
        last = i;
    }
    [parts addObject:[raw substringFromIndex:last]];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in parts) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (t.length) [out addObject:t];
    }
    return out;
}

BOOL AMTrackBelongsToArtist(NSString *trackArtist, NSString *artistName, NSString *lang) {
    NSString *target = [[artistName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
    for (NSString *n in AMSplitArtistNames(AMFixEntities(trackArtist, lang))) {
        if ([[n lowercaseString] isEqualToString:target]) return YES;
    }
    return NO;
}

#pragma mark - Formatting

NSString *AMFormatTime(NSInteger ms) {
    NSInteger total = MAX(0, ms / 1000);
    return [NSString stringWithFormat:@"%ld:%02ld", (long)(total / 60), (long)(total % 60)];
}

NSString *AMFormatSpeed(float speed) {
    if (speed == (float)(int)speed) return [NSString stringWithFormat:@"%dx", (int)speed];
    return [NSString stringWithFormat:@"%gx", speed];
}

NSArray<NSNumber *> *AMPlaybackSpeeds(void) {
    return @[@0.5f, @0.75f, @1.0f, @1.25f, @1.5f, @1.75f, @2.0f];
}

#pragma mark - Localization

static NSBundle *gBundle, *gEnglish;
static NSString *gCode = @"en";

@implementation AMLocalization

+ (NSArray *)supported {
    return @[@[@"en", @"language_english"], @[@"fr", @"language_french"], @[@"de", @"language_german"],
             @[@"it", @"language_italian"], @[@"es", @"language_spanish"], @[@"rm", @"language_romansh"],
             @[@"ru", @"language_russian"], @[@"zh", @"language_chinese"], @[@"ja", @"language_japanese"],
             @[@"hi", @"language_hindi"], @[@"mn", @"language_mongolian"]];
}

+ (NSBundle *)bundleFor:(NSString *)code {
    NSString *path = [[NSBundle mainBundle] pathForResource:code ofType:@"lproj"];
    return path ? [NSBundle bundleWithPath:path] : nil;
}

+ (void)applyLanguage:(NSString *)language {
    if (!gEnglish) gEnglish = [self bundleFor:@"en"] ?: [NSBundle mainBundle];
    NSString *code = language;
    if (!code.length) {
        NSString *preferred = [NSLocale preferredLanguages].firstObject ?: @"en";
        NSString *prefix = [(preferred.length >= 2 ? [preferred substringToIndex:2] : preferred) lowercaseString];
        code = @"en";
        for (NSArray *l in [self supported]) if ([l[0] isEqualToString:prefix]) code = prefix;
    }
    gCode = code;
    gBundle = [self bundleFor:code] ?: gEnglish;
}

+ (NSString *)effectiveCode { return gCode; }

+ (NSString *)string:(NSString *)key {
    if (!gBundle) [self applyLanguage:@""];
    static NSString *missing = @"\x01missing";
    NSString *v = [gBundle localizedStringForKey:key value:missing table:nil];
    if (![v isEqualToString:missing]) return v;
    NSString *en = [gEnglish localizedStringForKey:key value:missing table:nil];
    return [en isEqualToString:missing] ? key : en;
}

@end

NSString *AMTr(NSString *key) { return [AMLocalization string:key]; }

NSString *AMTrf(NSString *key, ...) {
    va_list args;
    va_start(args, key);
    NSString *s = [[NSString alloc] initWithFormat:AMTr(key) arguments:args];
    va_end(args);
    return s;
}

NSString *AMTracksCount(NSInteger count) { return AMTrf(@"tracks_count", (int)count); }
