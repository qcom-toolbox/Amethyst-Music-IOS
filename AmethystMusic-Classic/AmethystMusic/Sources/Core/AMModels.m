#import "AMModels.h"
#import "AMText.h"

NSString *const AMUntaggedGenre = @"Autre";

NSError *AMError(NSString *message) {
    return [NSError errorWithDomain:@"AmethystMusic" code:1 userInfo:@{NSLocalizedDescriptionKey: message ?: @"Error"}];
}

static id AMNotNull(id v) { return (v == nil || v == [NSNull null]) ? nil : v; }

NSNumber *AMJSONNumber(id value) {
    value = AMNotNull(value);
    if ([value isKindOfClass:[NSNumber class]]) return @([value integerValue]);
    if ([value isKindOfClass:[NSString class]]) {
        NSString *s = AMTrim(value);
        NSScanner *sc = [NSScanner scannerWithString:s];
        long long n;
        if ([sc scanLongLong:&n] && sc.isAtEnd) return @((NSInteger)n);
        double d;
        sc = [NSScanner scannerWithString:s];
        if ([sc scanDouble:&d] && sc.isAtEnd) return @((NSInteger)d);
    }
    return nil;
}

NSInteger AMJSONInt(id value, NSInteger fallback) {
    NSNumber *n = AMJSONNumber(value);
    return n ? n.integerValue : fallback;
}

NSString *AMJSONString(id value) {
    value = AMNotNull(value);
    if ([value isKindOfClass:[NSString class]]) return value;
    if ([value isKindOfClass:[NSNumber class]]) return [value stringValue];
    return nil;
}

BOOL AMJSONFlag(id value) {
    value = AMNotNull(value);
    if ([value isKindOfClass:[NSNumber class]]) return [value integerValue] == 1;
    if ([value isKindOfClass:[NSString class]]) return [value isEqualToString:@"1"] || [[value lowercaseString] isEqualToString:@"true"];
    return NO;
}

NSString *AMSearchScopeLabelKey(AMSearchScope scope) {
    switch (scope) {
        case AMSearchScopeAll: return @"search_scope_all";
        case AMSearchScopeSongs: return @"search_songs_header";
        case AMSearchScopeArtists: return @"search_artists_header";
        case AMSearchScopeAlbums: return @"search_albums_header";
        case AMSearchScopePlaylists: return @"tab_playlists";
    }
    return @"search_scope_all";
}

@implementation AMTrack

+ (instancetype)trackWithJSON:(id)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = json;
    AMTrack *t = [AMTrack new];
    t.trackId = AMJSONInt(d[@"id"], 0);
    t.filename = AMJSONString(d[@"filename"]) ?: @"";
    t.title = AMNonBlank(AMHtmlDecode(AMJSONString(d[@"title"]) ?: @"")) ?: @"Unknown";
    t.artist = AMNonBlank(AMHtmlDecode(AMJSONString(d[@"artist"]) ?: @"")) ?: @"Unknown";
    t.cover = AMNonBlank(AMJSONString(d[@"cover"])) ?: @"default.png";
    t.genre = AMNonBlank(AMHtmlDecode(AMJSONString(d[@"genre"]) ?: @"")) ?: AMUntaggedGenre;
    t.playCount = AMJSONInt(d[@"play_count"], 0);
    t.duration = AMJSONInt(d[@"duration"], 0);
    t.uploaderId = AMJSONInt(d[@"uploader_id"], 0);
    t.albumId = AMJSONNumber(d[@"album_id"]);
    NSString *album = AMJSONString(d[@"album"]);
    t.album = album ? AMNonBlank(AMHtmlDecode(album)) : nil;
    return t;
}

+ (NSArray<AMTrack *> *)tracksWithJSONArray:(id)json {
    if (![json isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id item in json) { AMTrack *t = [self trackWithJSON:item]; if (t) [out addObject:t]; }
    return out;
}

- (NSDictionary *)JSONObject {
    NSMutableDictionary *d = [@{@"id": @(self.trackId), @"filename": self.filename, @"title": self.title,
                                @"artist": self.artist, @"cover": self.cover, @"genre": self.genre,
                                @"play_count": @(self.playCount), @"duration": @(self.duration),
                                @"uploader_id": @(self.uploaderId)} mutableCopy];
    d[@"album_id"] = self.albumId ?: [NSNull null];
    d[@"album"] = self.album ?: [NSNull null];
    return d;
}

- (NSString *)fileExtension {
    NSString *ext = self.filename.pathExtension;
    return ext.length ? ext : @"mp3";
}

- (NSString *)coverExtension {
    NSString *ext = self.cover.pathExtension;
    return ext.length ? ext : @"png";
}

- (id)copyWithZone:(NSZone *)zone {
    AMTrack *t = [AMTrack new];
    t.trackId = self.trackId; t.filename = self.filename; t.title = self.title; t.artist = self.artist;
    t.cover = self.cover; t.genre = self.genre; t.playCount = self.playCount; t.duration = self.duration;
    t.uploaderId = self.uploaderId; t.albumId = self.albumId; t.album = self.album;
    return t;
}

@end

@implementation AMPlaylist

+ (instancetype)playlistWithJSON:(id)json {
    if (![json isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *d = json;
    AMPlaylist *p = [AMPlaylist new];
    p.playlistId = AMJSONInt(d[@"id"], 0);
    p.name = AMHtmlDecode(AMJSONString(d[@"name"]) ?: @"");
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *part in [(AMJSONString(d[@"song_ids"]) ?: @"") componentsSeparatedByString:@","]) {
        NSNumber *n = AMJSONNumber(part);
        if (n && AMTrim(part).length) [ids addObject:n];
    }
    p.songIds = ids;
    NSString *creator = AMNonBlank(AMJSONString(d[@"creator"])) ?: (AMJSONString(d[@"username"]) ?: @"");
    p.creatorName = AMHtmlDecode(creator);
    // MySQL returns TINYINT(1) as an integer over JSON, not a JSON boolean.
    id pub = d[@"is_public"];
    p.isPublic = (pub == nil || pub == [NSNull null]) ? YES : AMJSONFlag(pub);
    return p;
}

- (BOOL)containsTrackId:(NSInteger)trackId { return [self.songIds containsObject:@(trackId)]; }

- (id)copyWithZone:(NSZone *)zone {
    AMPlaylist *p = [AMPlaylist new];
    p.playlistId = self.playlistId; p.name = self.name; p.songIds = self.songIds;
    p.creatorName = self.creatorName; p.isPublic = self.isPublic;
    return p;
}

@end

@implementation AMSummary
@end

@implementation AMUserAffinity

+ (instancetype)empty {
    AMUserAffinity *a = [AMUserAffinity new];
    a.genre = @{}; a.artist = @{}; a.album = @{};
    return a;
}

static NSDictionary *AMDoubles(id any) {
    if (![any isKindOfClass:[NSDictionary class]]) return @{};
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    [any enumerateKeysAndObjectsUsingBlock:^(id k, id v, BOOL *stop) {
        if ([v isKindOfClass:[NSNumber class]]) out[[k description]] = @([v doubleValue]);
        else if ([v isKindOfClass:[NSString class]]) {
            double d; NSScanner *sc = [NSScanner scannerWithString:v];
            if ([sc scanDouble:&d]) out[[k description]] = @(d);
        }
    }];
    return out;
}

+ (instancetype)affinityWithJSON:(NSDictionary *)json {
    AMUserAffinity *a = [AMUserAffinity new];
    a.genre = AMDoubles(json[@"genre"]);
    a.artist = AMDoubles(json[@"artist"]);
    NSMutableDictionary *album = [NSMutableDictionary dictionary];
    [AMDoubles(json[@"album"]) enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSNumber *v, BOOL *stop) {
        NSNumber *i = AMJSONNumber(k);
        if (i) album[i] = v;
    }];
    a.album = album;
    return a;
}

@end

@implementation AMLyricLine
@end

@implementation AMArtistBio
@end
