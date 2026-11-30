import AppKit
import CoreGraphics
import Foundation
import Metal
import simd

@MainActor
public final class TextAtlasRenderer {
    public enum TextStyle: Hashable {
        case titleLogo
        case display
        case heading
        case hudLabel
        case hudNumber
        case body
    }

    public struct CachedText {
        public let texture: MTLTexture
        public let logicalSize: SIMD2<Float>
    }

    private struct CacheKey: Hashable {
        let text: String
        let fontSizeTenths: Int
        let style: TextStyle
    }

    private let device: MTLDevice
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private let retinaScale: CGFloat = 2.5
    private var cache: [CacheKey: CachedText] = [:]
    private var order: [CacheKey] = []
    private let maxEntries = 320

    public init(device: MTLDevice) {
        self.device = device
    }

    public func entry(for text: String, fontSize: Float, style: TextStyle) -> CachedText? {
        let clean = text.isEmpty ? " " : text
        let key = CacheKey(text: clean, fontSizeTenths: max(60, Int((fontSize * 10.0).rounded())), style: style)
        if let hit = cache[key] {
            return hit
        }
        guard let built = rasterize(text: clean, fontSize: CGFloat(fontSize), style: style) else {
            return nil
        }
        cache[key] = built
        order.append(key)
        if order.count > maxEntries {
            let oldest = order.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        return built
    }

    private func makeFont(size: CGFloat, style: TextStyle) -> NSFont {
        let descriptorName: String
        let weight: NSFont.Weight
        switch style {
        case .titleLogo, .display:
            descriptorName = "AvenirNext-Heavy"
            weight = .heavy
        case .heading:
            descriptorName = "AvenirNext-Bold"
            weight = .bold
        case .hudLabel:
            descriptorName = "AvenirNext-DemiBold"
            weight = .semibold
        case .hudNumber:
            return NSFont(name: "Menlo-Bold", size: size) ?? NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        case .body:
            descriptorName = "AvenirNext-Medium"
            weight = .medium
        }
        return NSFont(name: descriptorName, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
    }

    private func tracking(for size: CGFloat, style: TextStyle) -> CGFloat {
        switch style {
        case .titleLogo: return size * 0.11
        case .display:   return size * 0.06
        case .heading:   return size * 0.08
        case .hudLabel:  return size * 0.11
        case .hudNumber: return size * 0.02
        case .body:      return size * 0.03
        }
    }

    private func rasterize(text: String, fontSize: CGFloat, style: TextStyle) -> CachedText? {
        let font = makeFont(size: fontSize, style: style)
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.92)
        shadow.shadowOffset = NSSize(width: 0, height: -max(1.2, fontSize * 0.08))
        shadow.shadowBlurRadius = max(2.0, fontSize * 0.16)

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .kern: tracking(for: fontSize, style: style),
            .shadow: shadow
        ]
        let attrStr = NSAttributedString(string: text, attributes: attrs)
        let measured = attrStr.size()

        let padX: CGFloat = ceil(fontSize * 0.35 + 4.0)
        let padY: CGFloat = ceil(fontSize * 0.30 + 4.0)
        let logicalW = ceil(measured.width + padX * 2.0)
        let logicalH = ceil(measured.height + padY * 2.0)

        let pxW = max(4, Int(ceil(logicalW * retinaScale)))
        let pxH = max(4, Int(ceil(logicalH * retinaScale)))
        var bytes = [UInt8](repeating: 0, count: pxW * pxH * 4)

        let drawn: Bool = bytes.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: pxW,
                height: pxH,
                bitsPerComponent: 8,
                bytesPerRow: pxW * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }

            // Unflipped CGContext + NSGraphicsContext(flipped: false):
            // Quartz row 0 in memory is visual top, matching Metal v = 0 -> right-side-up text.
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setAllowsFontSmoothing(true)
            ctx.setShouldSmoothFonts(true)
            ctx.scaleBy(x: retinaScale, y: retinaScale)

            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = nsCtx
            attrStr.draw(at: NSPoint(x: padX, y: padY))

            // For .titleLogo add a subtle luminous top-highlight sheen pass so big titles look sculpted
            if style == .titleLogo {
                let topAttrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.40),
                    .kern: tracking(for: fontSize, style: style)
                ]
                NSAttributedString(string: text, attributes: topAttrs).draw(at: NSPoint(x: padX, y: padY + 0.8))
            }
            NSGraphicsContext.restoreGraphicsState()
            return true
        }

        guard drawn else { return nil }

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm,
            width: pxW,
            height: pxH,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        bytes.withUnsafeBytes { raw in
            if let base = raw.baseAddress {
                tex.replace(
                    region: MTLRegionMake2D(0, 0, pxW, pxH),
                    mipmapLevel: 0,
                    withBytes: base,
                    bytesPerRow: pxW * 4
                )
            }
        }

        return CachedText(
            texture: tex,
            logicalSize: SIMD2<Float>(Float(logicalW), Float(logicalH))
        )
    }
}
