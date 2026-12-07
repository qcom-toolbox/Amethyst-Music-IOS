import SwiftUI
import UIKit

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

    init() { memory.countLimit = 400 }

    nonisolated func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(for url: URL) async -> UIImage? {
        if let img = memory.object(forKey: url as NSURL) { return img }
        if let task = inFlight[url] { return await task.value }
        let session = self.session
        let task = Task<UIImage?, Never> {
            let data: Data?
            if url.isFileURL {
                data = try? Data(contentsOf: url)
            } else {
                data = try? await session.data(from: url).0
            }
            guard let data, let image = UIImage(data: data) else { return nil }
            return image.preparingThumbnail(of: CGSize(width: 600, height: 600 * image.size.height / max(image.size.width, 1))) ?? image
        }
        inFlight[url] = task
        let result = await task.value
        inFlight[url] = nil
        if let result { memory.setObject(result, forKey: url as NSURL) }
        return result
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
                if let image {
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
