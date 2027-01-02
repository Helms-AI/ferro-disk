import AppKit
import SwiftUI

/// Serialize icon reads and keep NSWorkspace's multi-resolution images out of the view graph.
private actor IconCache {
    static let shared = IconCache()
    private let bitmaps = NSCache<NSString, CGImage>()

    init() {
        bitmaps.countLimit = 256
        bitmaps.totalCostLimit = 16 * 1024 * 1024
    }

    func bitmap(path: String, pixels: Int) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        let key = "\(pixels):\(path)" as NSString
        if let cached = bitmaps.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: path)
        var rect = CGRect(x: 0, y: 0, width: pixels, height: pixels)
        guard let source = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        guard let image = context.makeImage() else { return nil }
        bitmaps.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
    }
}

struct FileIcon: View {
    let path: String
    let size: CGFloat
    @Environment(\.displayScale) private var scale
    @Environment(\.uiTheme) private var theme
    @State private var bitmap: CGImage?
    @State private var renderedPath: String?

    var body: some View {
        let pixels = max(16, Int((size * scale).rounded()))
        Group {
            if let bitmap, renderedPath == path {
                Image(decorative: bitmap, scale: scale).resizable()
            } else {
                Image(systemName: path.hasSuffix(".app") ? "app" : "doc")
                    .resizable().scaledToFit().foregroundStyle(theme.stateFill == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(theme.textSecondary))
            }
        }
        .accessibilityHidden(true)
        .task(id: "\(pixels):\(path)") {
            let result = await IconCache.shared.bitmap(path: path, pixels: pixels)
            guard !Task.isCancelled else { return }
            renderedPath = path
            bitmap = result
        }
    }
}
