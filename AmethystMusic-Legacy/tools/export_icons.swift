// Exports the SF Symbols the legacy app uses as template PNGs (@2x and @3x), because SF Symbols
// only exist on iOS 13+. Run on a Mac: swift tools/export_icons.swift AmethystMusic/Resources/Icons
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Icons"

// file name -> (symbol, point size, weight)
let icons: [(String, String, CGFloat, NSFont.Weight)] = [
    ("tab_home", "music.note", 22, .regular),
    ("tab_library", "music.note.square.stack", 22, .regular),
    ("tab_playlists", "music.note.list", 22, .regular),
    ("tab_offline", "arrow.down.circle", 22, .regular),
    ("tab_settings", "gearshape", 22, .regular),
    ("ellipsis", "ellipsis", 17, .semibold),
    ("more", "ellipsis.circle", 22, .regular),
    ("play", "play.fill", 22, .regular),
    ("pause", "pause.fill", 22, .regular),
    ("play_big", "play.fill", 30, .bold),
    ("pause_big", "pause.fill", 30, .bold),
    ("previous", "backward.fill", 26, .regular),
    ("next", "forward.fill", 26, .regular),
    ("previous_small", "backward.fill", 17, .regular),
    ("next_small", "forward.fill", 17, .regular),
    ("shuffle", "shuffle", 20, .regular),
    ("repeat", "repeat", 20, .regular),
    ("repeat_one", "repeat.1", 20, .regular),
    ("chevron_down", "chevron.down", 22, .semibold),
    ("chevron_up", "chevron.up", 13, .bold),
    ("chevron_right", "chevron.right", 13, .semibold),
    ("lyrics", "quote.bubble", 20, .regular),
    ("collapse", "arrow.down.right.and.arrow.up.left", 20, .regular),
    ("check_circle", "checkmark.circle.fill", 20, .regular),
    ("circle", "circle", 20, .regular),
    ("check", "checkmark", 17, .bold),
    ("lock", "lock.fill", 12, .regular),
    ("lock_open", "lock", 17, .regular),
    ("globe", "globe", 17, .regular),
    ("plus", "plus", 20, .regular),
    ("plus_circle", "plus.circle.fill", 17, .regular),
    ("pencil", "pencil", 17, .regular),
    ("waveform", "waveform", 20, .semibold),
    ("person", "person.fill", 40, .regular),
    ("album", "square.stack", 40, .regular),
    ("playlist_big", "music.note.list", 40, .regular),
    ("note_big", "music.note", 40, .regular),
    ("wifi", "wifi", 17, .regular),
    ("wifi_off", "wifi.slash", 17, .regular),
    ("cloud_off", "icloud.slash", 15, .regular),
    ("filter", "line.3.horizontal.decrease.circle", 22, .regular),
    ("filter_on", "line.3.horizontal.decrease.circle.fill", 22, .regular),
    ("trash", "trash", 17, .regular),
    ("refresh", "arrow.clockwise", 17, .regular),
    ("upload", "square.and.arrow.up", 17, .regular),
    ("equalizer", "slider.vertical.3", 17, .regular),
    ("history", "clock.arrow.circlepath", 17, .regular),
    ("eye_slash", "eye.slash", 11, .regular),
    ("xmark", "xmark", 15, .regular),
    ("speed", "gauge.with.dots.needle.67percent", 17, .regular),
    ("add_queue", "text.badge.plus", 17, .regular),
    ("play_next", "text.line.first.and.arrowtriangle.forward", 17, .regular),
    ("minus_circle", "minus.circle", 17, .regular),
    ("server", "music.note.house.fill", 56, .regular),
    ("reset", "arrow.counterclockwise", 17, .regular),
    ("bulk", "square.and.arrow.down.on.square", 17, .regular),
    ("download", "arrow.down.circle", 20, .regular),
    ("logout", "rectangle.portrait.and.arrow.right", 17, .regular),
    ("airplay", "airplayaudio", 22, .regular),
    ("play_small", "play.fill", 15, .regular),
    ("shuffle_small", "shuffle", 15, .regular),
]

try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

for (name, symbol, size, weight) in icons {
    guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else {
        print("missing symbol \(symbol)"); continue
    }
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
    let img = base.withSymbolConfiguration(config)!
    let ptSize = img.size
    for scale in [2, 3] {
        let w = Int(ceil(ptSize.width)) * scale, h = Int(ceil(ptSize.height)) * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = NSSize(width: ceil(ptSize.width), height: ceil(ptSize.height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let rect = NSRect(x: (rep.size.width - ptSize.width) / 2, y: (rep.size.height - ptSize.height) / 2,
                          width: ptSize.width, height: ptSize.height)
        img.draw(in: rect)
        // Template images: solid black where the symbol is.
        NSColor.black.set()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        let data = rep.representation(using: .png, properties: [:])!
        try! data.write(to: URL(fileURLWithPath: "\(out)/\(name)@\(scale)x.png"))
    }
}
print("exported \(icons.count) icons")
