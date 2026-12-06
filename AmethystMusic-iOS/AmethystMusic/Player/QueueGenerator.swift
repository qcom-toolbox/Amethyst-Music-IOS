import Foundation

/// Port of `QueueGenerator.kt` — the client-side "DJ continuation" used to fill a queue after
/// its seed track: same-artist / same-genre / discovery / random picks by weighted sampling,
/// threaded so the same artist never repeats back-to-back.
enum QueueGenerator {
    private static let artistShare = 0.30
    private static let genreShare = 0.30
    private static let discoveryShare = 0.28

    private static let artistBonus = 40.0
    private static let genreBonus = 15.0
    private static let albumBonus = 8.0
    private static let affinityGenreWeight = 5.0
    private static let affinityArtistWeight = 8.0
    private static let affinityAlbumWeight = 6.0
    private static let popularityWeight = 1.5
    private static let jitterWeight = 6.0

    private static func sameArtist(_ a: Track, _ b: Track) -> Bool {
        a.artist.trimmingCharacters(in: .whitespaces).lowercased() == b.artist.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private static func score(_ t: Track, _ seed: Track, _ affinity: UserAffinity) -> Double {
        var s = 0.0
        if sameArtist(t, seed) { s += artistBonus }
        if t.genre == seed.genre { s += genreBonus }
        if let a = seed.albumId, t.albumId == a { s += albumBonus }
        s += (affinity.genre[t.genre] ?? 0) * affinityGenreWeight
        s += (affinity.artist[t.artist] ?? 0) * affinityArtistWeight
        s += (t.albumId.flatMap { affinity.album[$0] } ?? 0) * affinityAlbumWeight
        s += log(1.0 + Double(t.playCount)) * popularityWeight
        s += Double.random(in: 0..<1) * jitterWeight
        return max(s, 0.01)
    }

    /// Efraimidis–Spirakis weighted sampling without replacement.
    private static func weightedSample(_ candidates: [Track], _ n: Int, weight: (Track) -> Double) -> [Track] {
        guard n > 0, !candidates.isEmpty else { return [] }
        return candidates
            .map { ($0, -log(max(Double.random(in: 0..<1), 1e-12)) / weight($0)) }
            .sorted { $0.1 < $1.1 }
            .prefix(n)
            .map(\.0)
    }

    private static func uniformSample(_ candidates: [Track], _ n: Int) -> [Track] {
        guard n > 0, !candidates.isEmpty else { return [] }
        return Array(candidates.shuffled().prefix(n))
    }

    private static func threadByArtist(_ picked: [Track], recentArtists: [String]) -> [Track] {
        var pool = picked.shuffled()
        var result: [Track] = []
        var history = recentArtists
        while !pool.isEmpty {
            let avoid = Set(history.suffix(3))
            var idx = pool.firstIndex { !avoid.contains($0.artist) }
            if idx == nil { idx = pool.firstIndex { $0.artist != history.last } }
            let next = pool.remove(at: idx ?? 0)
            result.append(next)
            history.append(next.artist)
        }
        return result
    }

    static func generateBatch(seed: Track, pool: [Track], exclude: Set<Int>, affinity: UserAffinity,
                              recentArtists: [String] = [], batchSize: Int = 40) -> [Track] {
        let candidates = pool.filter { $0.id != seed.id && !exclude.contains($0.id) }
        if candidates.isEmpty { return [] }

        let sameArtistPool = candidates.filter { sameArtist($0, seed) }
        let sameArtistIds = Set(sameArtistPool.map(\.id))
        let sameGenrePool = candidates.filter { !sameArtistIds.contains($0.id) && $0.genre == seed.genre }
        let sameGenreIds = Set(sameGenrePool.map(\.id))
        let restPool = candidates.filter { !sameArtistIds.contains($0.id) && !sameGenreIds.contains($0.id) }

        let artistCount = Int(Double(batchSize) * artistShare)
        let genreCount = Int(Double(batchSize) * genreShare)
        let discoveryCount = Int(Double(batchSize) * discoveryShare)
        let randomCount = batchSize - artistCount - genreCount - discoveryCount

        var picked: [Track] = []
        var pickedIds = Set<Int>()
        func take(_ list: [Track]) {
            picked += list
            list.forEach { pickedIds.insert($0.id) }
        }
        let w: (Track) -> Double = { score($0, seed, affinity) }
        take(weightedSample(sameArtistPool, artistCount, weight: w))
        take(weightedSample(sameGenrePool, genreCount, weight: w))
        take(weightedSample(restPool.filter { !pickedIds.contains($0.id) }, discoveryCount, weight: w))
        take(uniformSample(restPool.filter { !pickedIds.contains($0.id) }, randomCount))

        let shortfall = batchSize - picked.count
        if shortfall > 0 {
            take(uniformSample(candidates.filter { !pickedIds.contains($0.id) }, shortfall))
        }
        return threadByArtist(picked, recentArtists: recentArtists)
    }
}
