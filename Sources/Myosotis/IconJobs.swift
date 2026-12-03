import AppKit
import ImageIO
import CoreGraphics

/// App icons and favicons.
///
/// Two paths, because they are not equal. ImageIO writes .icns directly, but
/// measured on this machine its writer silently drops the 64 px and 1024 px
/// slots and keeps only 16, 32, 128, 256 and 512 -- so a modern app icon, whose
/// largest face is 1024, cannot be produced that way. `iconutil` builds the
/// whole set from an .iconset folder, retina faces included, so that is the
/// first choice; ImageIO is the fallback when iconutil is not installed.
/// .ico has no such problem and always goes through ImageIO.
enum IconJobs {

    /// The faces iconutil writes: each base size and its @2x.
    static let icnsSizes = [16, 32, 64, 128, 256, 512, 1024]
    /// What ImageIO's own icns writer accepts, measured.
    static let icnsFallbackSizes = [16, 32, 128, 256, 512]
    /// What Windows and browsers expect.
    static let icoSizes = [16, 32, 48, 64, 128, 256]

    /// base size → the two file names iconutil wants for it.
    private static let iconsetFaces: [(base: Int, pixels: Int, name: String)] = [
        (16, 16, "icon_16x16.png"),
        (16, 32, "icon_16x16@2x.png"),
        (32, 32, "icon_32x32.png"),
        (32, 64, "icon_32x32@2x.png"),
        (128, 128, "icon_128x128.png"),
        (128, 256, "icon_128x128@2x.png"),
        (256, 256, "icon_256x256.png"),
        (256, 512, "icon_256x256@2x.png"),
        (512, 512, "icon_512x512.png"),
        (512, 1024, "icon_512x512@2x.png"),
    ]

    private static let iconutil = "/usr/bin/iconutil"

    private static let writable: Set<String> = {
        guard let ids = CGImageDestinationCopyTypeIdentifiers() as? [String] else { return [] }
        return Set(ids)
    }()

    static func canWrite(ico: Bool) -> Bool {
        if ico { return writable.contains("com.microsoft.ico") }
        return FileManager.default.isExecutableFile(atPath: iconutil)
            || writable.contains("com.apple.icns")
    }

    static func run(_ url: URL, ico: Bool) -> URL? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }

        if ico {
            return writeWithImageIO(image, sizes: icoSizes,
                                    type: "com.microsoft.ico",
                                    to: Converter.output(for: url, ext: "ico"))
        }
        let output = Converter.output(for: url, ext: "icns")
        if FileManager.default.isExecutableFile(atPath: iconutil),
           let built = writeWithIconutil(image, to: output) {
            return built
        }
        return writeWithImageIO(image, sizes: icnsFallbackSizes,
                                type: "com.apple.icns", to: output)
    }

    // MARK: - iconutil

    private static func writeWithIconutil(_ image: CGImage, to output: URL) -> URL? {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("myosotis-icon-\(UUID().uuidString)")
        let iconset = staging.appendingPathComponent("icon.iconset")
        defer { try? FileManager.default.removeItem(at: staging) }
        guard (try? FileManager.default.createDirectory(
            at: iconset, withIntermediateDirectories: true)) != nil else { return nil }

        for face in iconsetFaces {
            guard let square = square(image, side: face.pixels),
                  let destination = CGImageDestinationCreateWithURL(
                    iconset.appendingPathComponent(face.name) as CFURL,
                    "public.png" as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, square, nil)
            guard CGImageDestinationFinalize(destination) else { return nil }
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: iconutil)
        process.arguments = ["--convert", "icns", "--output", output.path, iconset.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              FileManager.default.fileExists(atPath: output.path) else { return nil }
        return output
    }

    // MARK: - ImageIO

    private static func writeWithImageIO(_ image: CGImage, sizes: [Int],
                                         type: String, to output: URL) -> URL? {
        guard let destination = CGImageDestinationCreateWithURL(
            output as CFURL, type as CFString, sizes.count, nil) else { return nil }
        for size in sizes {
            guard let square = square(image, side: size) else { continue }
            CGImageDestinationAddImage(destination, square, nil)
        }
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            return nil
        }
        return output
    }

    // MARK: - Squaring

    /// An icon is square. A picture that is not gets centred on transparency
    /// rather than stretched, because a framed icon beats a squashed one.
    private static func square(_ image: CGImage, side: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: side, height: side,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high

        let scale = min(CGFloat(side) / CGFloat(image.width),
                        CGFloat(side) / CGFloat(image.height))
        let width = CGFloat(image.width) * scale
        let height = CGFloat(image.height) * scale
        context.draw(image, in: CGRect(x: (CGFloat(side) - width) / 2,
                                       y: (CGFloat(side) - height) / 2,
                                       width: width, height: height))
        return context.makeImage()
    }
}
