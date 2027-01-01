import SwiftUI
import simd

/// Цвет с каналами 0...255. Из одного выбранного цвета считаются все оттенки акцента (ТЗ, раздел 4).
struct RGBColor: Equatable, Hashable {
    var r: Double
    var g: Double
    var b: Double

    static let defaultAccent = RGBColor(r: 225, g: 29, b: 38)
    static let background = RGBColor(r: 10, g: 10, b: 12)
    static let card = RGBColor(r: 20, g: 20, b: 23)
    static let cardHover = RGBColor(r: 27, g: 27, b: 32)
    static let white = RGBColor(r: 255, g: 255, b: 255)
    static let black = RGBColor(r: 0, g: 0, b: 0)

    static let presets: [RGBColor] = [
        .defaultAccent,
        RGBColor(r: 255, g: 122, b: 26),
        RGBColor(r: 46, g: 204, b: 113),
        RGBColor(r: 30, g: 190, b: 230),
        RGBColor(r: 64, g: 112, b: 255),
        RGBColor(r: 168, g: 85, b: 247),
    ]

    // MARK: HEX

    var hex: String { String(format: "#%02X%02X%02X", Int(r.rounded()), Int(g.rounded()), Int(b.rounded())) }

    init(r: Double, g: Double, b: Double) { (self.r, self.g, self.b) = (r, g, b) }

    init?(hex: String) {
        let s = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Double(v >> 16 & 255), g: Double(v >> 8 & 255), b: Double(v & 255))
    }

    // MARK: Оттенки

    var hover: RGBColor { mixed(with: .white, 0.14) }
    /// Осветлён до контраста 4.5:1 с самым светлым фоном, карточкой при наведении.
    var text: RGBColor { lightened(toContrast: 4.5, on: .cardHover) }
    /// Текст на подложке, подкрашенной самим акцентом.
    var onSoft: RGBColor { lightened(toContrast: 4.5, on: RGBColor.card.mixed(with: self, 0.16)) }
    var onAccent: RGBColor { contrast(with: .white) >= contrast(with: .black) ? .white : .black }
    /// Почти чёрный цвет осветляем, чтобы мозг не исчез.
    var brainAccent: RGBColor { lightened(toContrast: 2.4, on: .background) }

    func mixed(with other: RGBColor, _ t: Double) -> RGBColor {
        RGBColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    private func lightened(toContrast target: Double, on surface: RGBColor) -> RGBColor {
        var t = 0.0
        while t < 1, mixed(with: .white, t).contrast(with: surface) < target { t += 0.02 }
        return mixed(with: .white, min(t, 1))
    }

    // MARK: Яркость

    var linear: SIMD3<Float> {
        func f(_ v: Double) -> Float {
            let c = v / 255
            return Float(c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4))
        }
        return SIMD3(f(r), f(g), f(b))
    }

    private var luminance: Double { Double(simd_dot(linear, SIMD3(0.2126, 0.7152, 0.0722))) }

    func contrast(with other: RGBColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
