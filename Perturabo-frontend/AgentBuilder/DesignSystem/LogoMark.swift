import SwiftUI

/// Знак приложения: мозг сбоку, как на Главной, с дорожками внутри.
/// Нарисован линиями на сетке 24×24. Из него же Tools/generate-icon.sh делает иконку для Dock.
struct LogoMark: Shape {
    /// Чем мельче знак, тем меньше дорожек: иначе они сливаются.
    enum Detail { case silhouette, simple, fine }
    var detail = Detail.simple

    func path(in rect: CGRect) -> Path {
        var p = Self.outline
        p.addLines(Self.cerebellum.map { CGPoint(x: $0.0, y: $0.1) })
        for trace in traces { Self.add(trace, to: &p) }
        let side = min(rect.width, rect.height), scale = side / 24
        return p.applying(CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2).scaledBy(x: scale, y: scale))
    }

    private var traces: [Trace] {
        switch detail {
        case .silhouette: []
        case .simple: Self.simple
        case .fine: Self.fine
        }
    }

    /// Контур вместе с мозжечком и стволом, одной замкнутой линией.
    static let outline: Path = {
        var p = Path()
        func curve(_ x: Double, _ y: Double, _ a: (Double, Double), _ b: (Double, Double)) {
            p.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: a.0, y: a.1), control2: CGPoint(x: b.0, y: b.1))
        }
        p.move(to: CGPoint(x: 4.6, y: 15))
        curve(1.6, 10.6, (2.4, 14.8), (1, 12.8))
        curve(4.6, 5.9, (1.2, 8.4), (2.6, 6.4))
        curve(10.4, 3.4, (5.6, 3.8), (8.2, 2.7))
        curve(17, 4.2, (12.4, 2.2), (15.4, 2.5))
        curve(21.5, 8.4, (19.4, 4.2), (21.3, 6.1))
        curve(20.9, 14.3, (23.1, 10.2), (22.9, 13))
        curve(17, 18.1, (21.6, 16.7), (19.6, 18.6))
        p.addLine(to: CGPoint(x: 17.5, y: 20.5))
        curve(15.5, 21, (17.8, 21.8), (15.9, 22.3))
        p.addLine(to: CGPoint(x: 14.1, y: 16.5))
        curve(7.9, 16.4, (12.2, 17.9), (9.4, 17.9))
        curve(4.6, 15, (6.6, 16.8), (5.2, 16.2))
        p.closeSubpath()
        return p
    }()

    /// Дорожка: ломаная, в конце кружок.
    private typealias Trace = [(Double, Double)]
    /// Граница мозжечка: без неё силуэт не читается.
    private static let cerebellum: Trace = [(14.1, 16.5), (16.3, 14.3), (20.9, 14.3)]
    private static let simple: [Trace] = [
        [(10.4, 3.4), (10.4, 6.4), (7.4, 9.4)],
        [(17, 4.2), (17, 7.8), (12.9, 11.9)],
    ]
    private static let fine: [Trace] = [
        [(10.4, 3.4), (10.4, 5.9), (7.3, 9)],
        [(17, 4.2), (17, 6.8), (13, 10.8)],
        [(1.6, 10.6), (3.8, 10.6), (5.7, 12.5), (8.6, 12.5)],
        [(21.5, 8.4), (19.6, 8.4), (17, 11)],
        [(13.6, 2.6), (13.6, 6.6)],
    ]

    private static func add(_ trace: Trace, to p: inout Path) {
        let points = trace.map { CGPoint(x: $0.0, y: $0.1) }
        guard let end = points.last, points.count > 1 else { return }
        let radius = 0.95
        let from = points[points.count - 2], length = hypot(end.x - from.x, end.y - from.y)
        let edge = CGPoint(x: end.x - (end.x - from.x) / length * radius, y: end.y - (end.y - from.y) / length * radius)
        p.addLines(points.dropLast() + [edge])
        p.addEllipse(in: CGRect(x: end.x - radius, y: end.y - radius, width: radius * 2, height: radius * 2))
    }
}
