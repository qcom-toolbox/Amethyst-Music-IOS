import SwiftUI
import UIKit
import ImageIO

/// Small replacement for Coil: memory + disk-cached image loading that also handles local
/// file URLs (downloaded covers) and the server's cookie session.
actor ImageLoader {
    static let shared = ImageLoader()

    nonisolated(unsafe) private let memory = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 30 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpCookieStorage = .shared
        return URLSession(configuration: config)
    }()

    init() {
        memory.countLimit = 300
        memory.totalCostLimit = 48 * 1024 * 1024 // decoded bytes; an A9 has little RAM to spare
    }

    nonisolated func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(for url: URL) async -> UIImage? {
        if let img = memory.object(forKey: url as NSURL) { return img }
        if let task = inFlight[url] { return await task.value }
        let session = self.session
        // Detached so downloads and decodes run in parallel off the actor (and off the main
        // thread); before, every cover was decoded one after another inside the actor.
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                data = try? await session.data(from: url).0
            }
            guard let data else { return nil }
            return Self.decode(data, maxPixel: 600)
        }
        inFlight[url] = task
        let result = await task.value
        inFlight[url] = nil
        if let result {
            let cost = Int(result.size.width * result.size.height * result.scale * result.scale * 4)
            memory.setObject(result, forKey: url as NSURL, cost: cost)
        }
        return result
    }

    /// Decodes straight to a bitmap no bigger than [maxPixel] with ImageIO, without first
    /// inflating the full-size image, and forces the decode here so the main thread doesn't
    /// pay for it the first time the cover is drawn. Smaller images are never upscaled.
    nonisolated static func decode(_ data: Data, maxPixel: Int) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cg)
    }

    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }
}

/// AsyncImage-like view backed by [ImageLoader], with a placeholder SF Symbol.
struct CoverImage: View {
    let url: URL?
    var placeholder: String = "music.note"
    @State private var image: UIImage?
    @Environment(\.theme) private var theme

    var body: some View {
        // The rectangle alone decides the size; the picture is an overlay so an aspect-filled
        // image can never make the view bigger than its frame. In a ZStack it could on iOS 15:
        // large covers widened the whole full-screen player and shifted playlist mosaics.
        Rectangle()
            .fill(theme.border)
            .overlay {
                if let image = image ?? url.flatMap(ImageLoader.shared.cached) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: placeholder)
                        .font(.title3)
                        .foregroundStyle(theme.textMuted)
                }
            }
            .clipped()
        .task(id: url) {
            guard let url else { image = nil; return }
            if let c = ImageLoader.shared.cached(url) { image = c; return }
            image = nil
            image = await ImageLoader.shared.image(for: url)
        }
    }
}
