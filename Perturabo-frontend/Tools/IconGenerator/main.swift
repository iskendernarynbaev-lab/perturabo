// Рисует иконку приложения из LogoMark во всех размерах для macOS. Запуск: Tools/generate-icon.sh
import AppKit
import SwiftUI

let folder = URL(fileURLWithPath: CommandLine.arguments[1])

struct Icon: View {
    let pixels: CGFloat
    /// Мелкой иконке нужны линии толще и меньше дорожек.
    private var isSmall: Bool { pixels <= 64 }

    var body: some View {
        // Поля и скругление по сетке Apple: плитка 824 из 1024.
        let tile = pixels * 824 / 1024, shape = RoundedRectangle(cornerRadius: tile * 0.225, style: .continuous)
        let mark = tile * (isSmall ? 0.84 : 0.8), line = mark / 24 * (isSmall ? 1.7 : 0.85)
        let red = Color(.sRGB, red: 0.88, green: 0.22, blue: 0.20), light = Color(.sRGB, red: 1, green: 0.48, blue: 0.42)
        let logo = LogoMark(detail: pixels <= 16 ? .silhouette : isSmall ? .simple : .fine)
        let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(.sRGB, red: 0.13, green: 0.09, blue: 0.10), Color(.sRGB, red: 0.035, green: 0.035, blue: 0.045)],
                                      startPoint: .top, endPoint: .bottom))
            ZStack {
                if !isSmall {
                    LogoMark.outline.applying(.init(scaleX: mark / 24, y: mark / 24)).fill(red.opacity(0.16))
                    logo.stroke(red.opacity(0.75), style: style).blur(radius: mark * 0.035)
                }
                logo.stroke(LinearGradient(colors: [light, red], startPoint: .topLeading, endPoint: .bottomTrailing), style: style)
            }
            .frame(width: mark, height: mark)
            shape.strokeBorder(.white.opacity(0.1), lineWidth: max(pixels / 512, 0.5))
        }
        .frame(width: tile, height: tile)
        .clipShape(shape)
        .frame(width: pixels, height: pixels)
    }
}

@MainActor func write() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var images: [[String: String]] = []
    for size in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let renderer = ImageRenderer(content: Icon(pixels: CGFloat(size * scale)))
            renderer.scale = 1
            guard let image = renderer.cgImage, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                fatalError("Не получилось нарисовать \(size)@\(scale)x")
            }
            let name = "icon_\(size)\(scale == 2 ? "@2x" : "").png"
            try png.write(to: folder.appending(path: name))
            images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
        }
    }
    let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
    try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appending(path: "Contents.json"))
}

try MainActor.assumeIsolated { try write() }
