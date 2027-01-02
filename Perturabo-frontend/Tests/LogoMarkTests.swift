import SwiftUI
import XCTest

final class LogoMarkTests: XCTestCase {
    /// Вместе с толщиной линии знак не должен обрезаться ни в шапке, ни в строке меню.
    func testFitsItsFrame() {
        for detail in [LogoMark.Detail.silhouette, .simple, .fine] {
            for (side, line) in [(18.0, 1.3), (24, 1.5), (600, 21)] {
                let frame = CGRect(x: 7, y: 3, width: side, height: side)
                let drawn = LogoMark(detail: detail).path(in: frame).strokedPath(.init(lineWidth: line, lineCap: .round, lineJoin: .round)).boundingRect
                XCTAssertTrue(frame.contains(drawn), "\(detail) \(side): \(drawn)")
            }
        }
    }

    func testKeepsProportionsAndCenterInWideFrame() {
        let square = LogoMark().path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).boundingRect
        let wide = LogoMark().path(in: CGRect(x: 0, y: 0, width: 100, height: 24)).boundingRect
        XCTAssertEqual(wide.width, square.width, accuracy: 0.001)
        XCTAssertEqual(wide.minX, square.minX + 38, accuracy: 0.001)
    }

    func testMoreDetailDrawsMoreTraces() {
        func parts(_ detail: LogoMark.Detail) -> Int {
            var count = 0
            LogoMark(detail: detail).path(in: CGRect(x: 0, y: 0, width: 24, height: 24)).forEach { if case .move = $0 { count += 1 } }
            return count
        }
        XCTAssertLessThan(parts(.silhouette), parts(.simple))
        XCTAssertLessThan(parts(.simple), parts(.fine))
    }
}
