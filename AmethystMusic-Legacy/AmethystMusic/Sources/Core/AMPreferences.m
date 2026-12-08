#import "AMPreferences.h"
#import "AMCompat.h"
#import <Security/Security.h>

static NSString *const kService = @"com.amethyst-music.ios";

static NSMutableDictionary *AMKeychainQuery(NSString *key) {
    return [@{(__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
              (__bridge id)kSecAttrService: kService,
              (__bridge id)kSecAttrAccount: key} mutableCopy];
}

static void AMKeychainDelete(NSString *key) {
    SecItemDelete((__bridge CFDictionaryRef)AMKeychainQuery(key));
}

static OSStatus AMKeychainSet(NSString *key, NSString *value) {
    AMKeychainDelete(key);
    NSMutableDictionary *q = AMKeychainQuery(key);
    q[(__bridge id)kSecValueData] = [value dataUsingEncoding:NSUTF8StringEncoding];
    q[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleAfterFirstUnlock;
    return SecItemAdd((__bridge CFDictionaryRef)q, NULL);
}

static NSString *AMKeychainGet(NSString *key) {
    NSMutableDictionary *q = AMKeychainQuery(key);
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef out = NULL;
    OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)q, &out);
    if (status != errSecSuccess || !out) {
        if (status != errSecItemNotFound) NSLog(@"[AMPreferences] keychain read failed: %d", (int)status);
        return nil;
    }
    NSData *data = (__bridge_transfer NSData *)out;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

// Fallback for builds whose signature carries no keychain entitlement (some sideloaders, ldid,
// AppSync installs): SecItemAdd then fails, typically with -34018, and nothing would persist.
// The password then goes to a file in Application Support that is excluded from backups and
// readable only once the device has been unlocked after boot.
static NSString *AMCredentialFile(NSString *key) {
    NSString *dir = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
                     stringByAppendingPathComponent:@"Credentials"];
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:dir]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        [[NSURL fileURLWithPath:dir] setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:NULL];
    }
    return [dir stringByAppendingPathComponent:key];
}

static BOOL AMFileSet(NSString *key, NSString *value) {
    NSString *path = AMCredentialFile(key);
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    NSError *error = nil;
    BOOL ok = [data writeToFile:path options:NSDataWritingAtomic | NSDataWritingFileProtectionCompleteUntilFirstUserAuthentication
                          error:&error];
    if (!ok) NSLog(@"[AMPreferences] credential file write failed: %@", error);
    return ok;
}

static NSString *AMFileGet(NSString *key) {
    NSData *data = [NSData dataWithContentsOfFile:AMCredentialFile(key)];
    return data.length ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
}

static void AMFileDelete(NSString *key) {
    [[NSFileManager defaultManager] removeItemAtPath:AMCredentialFile(key) error:NULL];
}

static void AMSecretSet(NSString *key, NSString *value) {
    OSStatus status = AMKeychainSet(key, value);
    // Read back too: a write can report success and still not be readable under some signatures.
    if (status == errSecSuccess && [AMKeychainGet(key) isEqualToString:value]) {
        AMFileDelete(key);
        return;
    }
    NSLog(@"[AMPreferences] keychain unavailable (%d), saving %@ to a protected file", (int)status, key);
    AMFileSet(key, value);
}

static NSString *AMSecretGet(NSString *key) { return AMKeychainGet(key) ?: AMFileGet(key); }

static void AMSecretDelete(NSString *key) {
    AMKeychainDelete(key);
    AMFileDelete(key);
}

@implementation AMPreferences {
    NSUserDefaults *_d;
}

- (instancetype)init {
    if ((self = [super init])) _d = [NSUserDefaults standardUserDefaults];
    return self;
}

- (BOOL)boolForKey:(NSString *)key fallback:(BOOL)fallback {
    id v = [_d objectForKey:key];
    return v ? [v boolValue] : fallback;
}

- (NSString *)serverUrl { return AMNonBlank([_d stringForKey:@"server_url"]); }
- (void)setServerUrl:(NSString *)serverUrl {
    [_d setObject:serverUrl ? [AMPreferences normalizeServerUrl:serverUrl] : nil forKey:@"server_url"];
}
- (NSString *)savedUsername { return [_d stringForKey:@"username"]; }
- (void)setSavedUsername:(NSString *)v { [_d setObject:v forKey:@"username"]; }
- (NSString *)savedPassword { return AMSecretGet(@"password"); }
- (void)setSavedPassword:(NSString *)v { if (v.length) AMSecretSet(@"password", v); else AMSecretDelete(@"password"); }
- (BOOL)isAdmin { return [_d boolForKey:@"is_admin"]; }
- (void)setIsAdmin:(BOOL)v { [_d setBool:v forKey:@"is_admin"]; }
- (BOOL)adminModeEnabled { return [_d boolForKey:@"admin_mode_enabled"]; }
- (void)setAdminModeEnabled:(BOOL)v { [_d setBool:v forKey:@"admin_mode_enabled"]; }
- (BOOL)artistLinksEnabled { return [self boolForKey:@"artist_links_enabled" fallback:YES]; }
- (void)setArtistLinksEnabled:(BOOL)v { [_d setBool:v forKey:@"artist_links_enabled"]; }
- (BOOL)artistLinksInListsEnabled { return [self boolForKey:@"artist_links_in_lists_enabled" fallback:YES]; }
- (void)setArtistLinksInListsEnabled:(BOOL)v { [_d setBool:v forKey:@"artist_links_in_lists_enabled"]; }
- (uint32_t)backgroundColor { id v = [_d objectForKey:@"bg_color"]; return v ? (uint32_t)[v unsignedIntValue] : 0xFF0F0C1D; }
- (void)setBackgroundColor:(uint32_t)v { [_d setObject:@(v) forKey:@"bg_color"]; }
- (BOOL)useHarmony { return [self boolForKey:@"use_harmony" fallback:NO]; }
- (void)setUseHarmony:(BOOL)v { [_d setBool:v forKey:@"use_harmony"]; }
- (BOOL)dynamicThemeEnabled { return [_d boolForKey:@"dynamic_theme_enabled"]; }
- (void)setDynamicThemeEnabled:(BOOL)v { [_d setBool:v forKey:@"dynamic_theme_enabled"]; }
- (BOOL)dynamicThemeFullPlayerOnly { return [_d boolForKey:@"dynamic_theme_full_player_only"]; }
- (void)setDynamicThemeFullPlayerOnly:(BOOL)v { [_d setBool:v forKey:@"dynamic_theme_full_player_only"]; }
- (uint32_t)dynamicFallbackColor { id v = [_d objectForKey:@"dynamic_fallback_color"]; return v ? (uint32_t)[v unsignedIntValue] : 0xFF0F0C1D; }
- (void)setDynamicFallbackColor:(uint32_t)v { [_d setObject:@(v) forKey:@"dynamic_fallback_color"]; }
- (BOOL)dynamicFallbackHarmony { return [self boolForKey:@"dynamic_fallback_harmony" fallback:YES]; }
- (void)setDynamicFallbackHarmony:(BOOL)v { [_d setBool:v forKey:@"dynamic_fallback_harmony"]; }
- (float)defaultPlaybackSpeed { id v = [_d objectForKey:@"default_playback_speed"]; return v ? [v floatValue] : 1.0f; }
- (void)setDefaultPlaybackSpeed:(float)v { [_d setFloat:v forKey:@"default_playback_speed"]; }
- (NSString *)language { return [_d stringForKey:@"language"] ?: @""; }
- (void)setLanguage:(NSString *)v { [_d setObject:v forKey:@"language"]; }
- (NSSet *)ignoredGenres { return [NSSet setWithArray:[_d stringArrayForKey:@"ignored_genres"] ?: @[]]; }
- (void)setIgnoredGenres:(NSSet *)v { [_d setObject:v.allObjects forKey:@"ignored_genres"]; }
- (NSDictionary *)recentGenrePlays {
    NSDictionary *d = [_d dictionaryForKey:@"genre_plays"];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}
- (void)setRecentGenrePlays:(NSDictionary *)v { [_d setObject:v forKey:@"genre_plays"]; }

- (void)recordGenrePlay:(NSString *)genre {
    NSMutableDictionary *m = [self.recentGenrePlays mutableCopy];
    m[genre] = @([m[genre] integerValue] + 1);
    self.recentGenrePlays = m;
}

- (BOOL)hasServer { return self.serverUrl != nil; }

- (void)saveUsername:(NSString *)username password:(NSString *)password {
    self.savedUsername = username;
    self.savedPassword = password;
    [_d synchronize]; // iOS 7–11 can lose unsynced defaults when the app is killed from the switcher.
}

- (void)clearCredentials {
    self.savedUsername = nil;
    self.savedPassword = nil;
    [_d synchronize];
}

+ (NSString *)normalizeServerUrl:(NSString *)raw {
    NSString *url = AMTrim(raw);
    if (![url hasPrefix:@"http://"] && ![url hasPrefix:@"https://"]) url = [@"https://" stringByAppendingString:url];
    while ([url hasSuffix:@"/"]) url = [url substringToIndex:url.length - 1];
    return url;
}

@end
