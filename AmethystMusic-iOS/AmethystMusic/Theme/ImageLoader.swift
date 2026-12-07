import SwiftUI
import UIKit
import ImageIO
import CoreImage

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

/// Blurred copies of covers, rendered once with Core Image from a ~120 px version and cached.
/// A SwiftUI `.blur()` re-blurs every frame (while scrolling, animating…), which is very slow
/// on older iPhones; a pre-blurred bitmap costs nothing to draw.
enum CoverBlur {
    nonisolated(unsafe) private static let cache = NSCache<NSURL, UIImage>()
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func cached(_ url: URL) -> UIImage? { cache.object(forKey: url as NSURL) }

    static func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        guard let cover = await ImageLoader.shared.image(for: url) else { return nil }
        let result = await Task.detached(priority: .userInitiated) { blur(cover) }.value
        if let result { cache.setObject(result, forKey: url as NSURL) }
        return result
    }

    private static func blur(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let input = CIImage(cgImage: cg)
        let scale = 120 / max(input.extent.width, input.extent.height, 1)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blurred = small.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 6])
            .cropped(to: small.extent)
        guard let out = context.createCGImage(blurred, from: small.extent) else { return nil }
        return UIImage(cgImage: out)
    }
}

/// A pre-blurred cover that fills its frame without ever changing the layout.
struct BlurredCoverImage: View {
    let url: URL?
    @State private var image: UIImage?

    var body: some View {
        Color.black
            .overlay {
                if let shown = image ?? url.flatMap(CoverBlur.cached) {
                    Image(uiImage: shown).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { image = nil; return }
                image = await CoverBlur.image(for: url)
            }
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
            let loaded = await ImageLoader.shared.image(for: url)
            // Fade in covers that had to load; cached ones are already shown on the first frame.
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        }
    }
}
