#import "AMQueueGenerator.h"
#import <math.h>

static const double kArtistShare = 0.30, kGenreShare = 0.30, kDiscoveryShare = 0.28;
static const double kArtistBonus = 40, kGenreBonus = 15, kAlbumBonus = 8;
static const double kAffGenre = 5, kAffArtist = 8, kAffAlbum = 6, kPopularity = 1.5, kJitter = 6;

static NSString *AMArtistKey(AMTrack *t) {
    return [[t.artist stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
}

@implementation AMQueueGenerator

+ (double)score:(AMTrack *)t seed:(AMTrack *)seed affinity:(AMUserAffinity *)a {
    double s = 0;
    if ([AMArtistKey(t) isEqualToString:AMArtistKey(seed)]) s += kArtistBonus;
    if ([t.genre isEqualToString:seed.genre]) s += kGenreBonus;
    if (seed.albumId && [t.albumId isEqual:seed.albumId]) s += kAlbumBonus;
    s += [a.genre[t.genre] doubleValue] * kAffGenre;
    s += [a.artist[t.artist] doubleValue] * kAffArtist;
    if (t.albumId) s += [a.album[t.albumId] doubleValue] * kAffAlbum;
    s += log(1.0 + (double)t.playCount) * kPopularity;
    s += AMRandom01() * kJitter;
    return MAX(s, 0.01);
}

/// Efraimidis–Spirakis weighted sampling without replacement.
+ (NSArray *)weighted:(NSArray<AMTrack *> *)candidates count:(NSInteger)n seed:(AMTrack *)seed affinity:(AMUserAffinity *)a {
    if (n <= 0 || !candidates.count) return @[];
    NSMutableArray *keyed = [NSMutableArray array];
    for (AMTrack *t in candidates) {
        double key = -log(MAX(AMRandom01(), 1e-12)) / [self score:t seed:seed affinity:a];
        [keyed addObject:@[@(key), t]];
    }
    [keyed sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) { return [x[0] compare:y[0]]; }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSInteger i = 0; i < MIN(n, (NSInteger)keyed.count); i++) [out addObject:keyed[i][1]];
    return out;
}

+ (NSArray *)uniform:(NSArray *)candidates count:(NSInteger)n {
    if (n <= 0 || !candidates.count) return @[];
    NSArray *s = AMShuffled(candidates);
    return [s subarrayWithRange:NSMakeRange(0, MIN(n, (NSInteger)s.count))];
}

+ (NSArray *)threadByArtist:(NSArray<AMTrack *> *)picked recent:(NSArray<NSString *> *)recent {
    NSMutableArray *pool = [AMShuffled(picked) mutableCopy];
    NSMutableArray *result = [NSMutableArray array];
    NSMutableArray *history = [recent mutableCopy];
    while (pool.count) {
        NSSet *avoid = [NSSet setWithArray:[history subarrayWithRange:NSMakeRange(history.count > 3 ? history.count - 3 : 0, MIN(3, history.count))]];
        NSUInteger idx = [pool indexOfObjectPassingTest:^BOOL(AMTrack *t, NSUInteger i, BOOL *stop) { return ![avoid containsObject:t.artist]; }];
        if (idx == NSNotFound) {
            NSString *last = history.lastObject;
            idx = [pool indexOfObjectPassingTest:^BOOL(AMTrack *t, NSUInteger i, BOOL *stop) { return ![t.artist isEqualToString:last]; }];
        }
        if (idx == NSNotFound) idx = 0;
        AMTrack *next = pool[idx];
        [pool removeObjectAtIndex:idx];
        [result addObject:next];
        [history addObject:next.artist];
    }
    return result;
}

+ (NSArray<AMTrack *> *)batchForSeed:(AMTrack *)seed pool:(NSArray<AMTrack *> *)pool exclude:(NSSet<NSNumber *> *)exclude
                            affinity:(AMUserAffinity *)affinity recentArtists:(NSArray<NSString *> *)recent size:(NSInteger)size {
    NSMutableArray *candidates = [NSMutableArray array];
    for (AMTrack *t in pool) if (t.trackId != seed.trackId && ![exclude containsObject:@(t.trackId)]) [candidates addObject:t];
    if (!candidates.count) return @[];

    NSString *seedArtist = AMArtistKey(seed);
    NSMutableArray *artistPool = [NSMutableArray array], *genrePool = [NSMutableArray array], *restPool = [NSMutableArray array];
    for (AMTrack *t in candidates) {
        if ([AMArtistKey(t) isEqualToString:seedArtist]) [artistPool addObject:t];
        else if ([t.genre isEqualToString:seed.genre]) [genrePool addObject:t];
        else [restPool addObject:t];
    }
    NSInteger artistCount = (NSInteger)(size * kArtistShare), genreCount = (NSInteger)(size * kGenreShare);
    NSInteger discoveryCount = (NSInteger)(size * kDiscoveryShare);
    NSInteger randomCount = size - artistCount - genreCount - discoveryCount;

    NSMutableArray *picked = [NSMutableArray array];
    NSMutableSet *pickedIds = [NSMutableSet set];
    void (^take)(NSArray *) = ^(NSArray *list) {
        [picked addObjectsFromArray:list];
        for (AMTrack *t in list) [pickedIds addObject:@(t.trackId)];
    };
    NSArray *(^notPicked)(NSArray *) = ^NSArray *(NSArray *list) {
        NSMutableArray *out = [NSMutableArray array];
        for (AMTrack *t in list) if (![pickedIds containsObject:@(t.trackId)]) [out addObject:t];
        return out;
    };
    take([self weighted:artistPool count:artistCount seed:seed affinity:affinity]);
    take([self weighted:genrePool count:genreCount seed:seed affinity:affinity]);
    take([self weighted:notPicked(restPool) count:discoveryCount seed:seed affinity:affinity]);
    take([self uniform:notPicked(restPool) count:randomCount]);
    NSInteger shortfall = size - (NSInteger)picked.count;
    if (shortfall > 0) take([self uniform:notPicked(candidates) count:shortfall]);
    return [self threadByArtist:picked recent:recent ?: @[]];
}

@end
