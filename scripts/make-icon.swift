import AppKit

/// Render at the exact pixel size, independent of the host display's backing scale.
@main
struct MakeIcon {
    static func drawIcon(pixel: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixel, pixelsHigh: pixel,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: rep)!
        let context = graphics.cgContext
        let side = CGFloat(pixel)
        context.translateBy(x: 0, y: side)
        context.scaleBy(x: side / 1024, y: -side / 1024)
        let inset: CGFloat = pixel < 32 ? 64 : 100
        let box = CGRect(x: 0, y: 0, width: 1024, height: 1024).insetBy(dx: inset, dy: inset)
        let bg = CGPath(roundedRect: box, cornerWidth: 190, cornerHeight: 190, transform: nil)
        context.saveGState()
        if pixel >= 32 {
            context.setShadow(offset: CGSize(width: 0, height: -14), blur: 27,
                              color: NSColor.black.withAlphaComponent(0.25).cgColor)
        }
        context.setFillColor(NSColor.black.cgColor)
        context.addPath(bg)
        context.fillPath()
        context.restoreGState()
        context.saveGState()
        context.addPath(bg)
        context.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
            colors: [NSColor(srgbRed: 0.22, green: 0.24, blue: 0.28, alpha: 1).cgColor,
                     NSColor(srgbRed: 0.072, green: 0.078, blue: 0.096, alpha: 1).cgColor] as CFArray, locations: nil)!
        context.drawLinearGradient(gradient, start: CGPoint(x: 392, y: 100),
                                   end: CGPoint(x: 610, y: 900), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        if pixel >= 32 {
            context.addPath(bg)
            context.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
            context.setLineWidth(9)
            context.strokePath()
        }
        context.restoreGState()
        let padding: CGFloat = pixel < 64 ? 178 : 226
        let mark = DockMark().path(in: CGRect(x: 0, y: 0, width: 1024, height: 1024).insetBy(dx: padding, dy: padding))
        context.setFillColor(NSColor.white.cgColor)
        context.addPath(mark.cgPath)
        context.fillPath()
        if pixel >= 64 {
            context.saveGState()
            context.translateBy(x: padding, y: padding)
            let unit = (1024 - padding * 2) / 100
            context.scaleBy(x: unit, y: unit)
            context.addPath(CGPath(roundedRect: CGRect(x: 4, y: 8, width: 92, height: 65),
                                   cornerWidth: 12, cornerHeight: 12, transform: nil))
            context.clip()
            let colors = [NSColor(white: 1, alpha: 0.16).cgColor, NSColor(white: 1, alpha: 0.045).cgColor]
            let shine = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: nil)!
            context.drawLinearGradient(shine, start: CGPoint(x: 42, y: 32), end: CGPoint(x: 72, y: 73),
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            context.setFillColor(NSColor.white.withAlphaComponent(0.13).cgColor)
            context.fill(CGRect(x: 4, y: 32, width: 21, height: 41))
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 4, y: 7, width: 92, height: 25))
            let lights = [
                NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1),
                NSColor(srgbRed: 1, green: 0.74, blue: 0.24, alpha: 1),
                NSColor(srgbRed: 0.22, green: 0.78, blue: 0.34, alpha: 1)
            ]
            for (index, light) in lights.enumerated() {
                context.setFillColor(light.cgColor)
                context.fillEllipse(in: CGRect(x: 13.6 + Double(index) * 10, y: 17.6, width: 6.8, height: 6.8))
            }
            context.restoreGState()
        }
        return rep
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 2 else { exit(1) }
        let outputDir = args[1]
        let sizes: [(points: Int, pixels: Int)] = [
            (16, 16), (16, 32), (32, 32), (32, 64),
            (128, 128), (128, 256), (256, 256), (256, 512),
            (512, 512), (512, 1024)
        ]

        var pngByName: [String: Data] = [:]
        for entry in sizes {
            let rep = drawIcon(pixel: entry.pixels)
            guard let png = rep.representation(using: .png, properties: [:]) else {
                FileHandle.standardError.write("PNG 编码失败: \(entry)\n".data(using: .utf8)!)
                exit(1)
            }
            let name = entry.points == entry.pixels
                ? "icon_\(entry.points)x\(entry.points).png"
                : "icon_\(entry.points)x\(entry.points)@2x.png"
            let url = URL(fileURLWithPath: outputDir).appendingPathComponent(name)
            try! png.write(to: url)
            pngByName[name] = png
        }

        // macOS 预览版上的 iconutil 偶尔会把完整 iconset 误判为无效。
        // 直接按公开 ICNS 容器格式封装 PNG，保证构建过程稳定且可复现。
        if args.count >= 3 {
            let chunks: [(type: String, file: String)] = [
                ("icp4", "icon_16x16.png"),
                ("icp5", "icon_32x32.png"),
                ("icp6", "icon_32x32@2x.png"),
                ("ic07", "icon_128x128.png"),
                ("ic08", "icon_256x256.png"),
                ("ic09", "icon_512x512.png"),
                ("ic10", "icon_512x512@2x.png"),
                ("ic11", "icon_16x16@2x.png"),
                ("ic12", "icon_32x32@2x.png"),
                ("ic13", "icon_128x128@2x.png"),
                ("ic14", "icon_256x256@2x.png"),
            ]

            func appendUInt32BE(_ value: UInt32, to data: inout Data) {
                var bigEndian = value.bigEndian
                Swift.withUnsafeBytes(of: &bigEndian) { data.append(contentsOf: $0) }
            }

            var payload = Data()
            for chunk in chunks {
                guard let png = pngByName[chunk.file] else { fatalError("缺少图标尺寸: \(chunk.file)") }
                payload.append(chunk.type.data(using: .ascii)!)
                appendUInt32BE(UInt32(png.count + 8), to: &payload)
                payload.append(png)
            }

            var icns = Data("icns".utf8)
            appendUInt32BE(UInt32(payload.count + 8), to: &icns)
            icns.append(payload)
            try! icns.write(to: URL(fileURLWithPath: args[2]))
            print("ICNS 已生成: \(args[2])")
        }
        print("图标已生成: \(outputDir)")
    }
}
