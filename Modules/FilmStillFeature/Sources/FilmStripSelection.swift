import CoreGraphics
import DesignSystem
import SwiftUI

struct FilmStripFrame: Equatable, Sendable {
    var seconds: Double
    /// 가로로 자른 영역의 시작점. 0은 영상의 위쪽 끝, 1은 아래쪽 끝이다.
    var position: Double = 0.5
}

public enum FilmStripPaper: String, CaseIterable, Sendable {
    case light = "white"
    case ink = "black"

    var color: Color {
        self == .light ? ChalNaColor.surfaceRaised : ChalNaColor.textPrimary
    }
}

public struct FilmStripSelection: Equatable, Sendable {
    var frames: [FilmStripFrame]
    var paper: FilmStripPaper
}

extension FilmStripSelection {
    init(duration: Double) {
        let frames = [1.0, 3.0, 5.0].map { FilmStripFrame(seconds: duration * $0 / 6) }
        self.init(frames: frames, paper: .light)
    }
}

/// 출력 왼쪽 위가 원점이다. 인쇄할 영역과 터치할 영역 모두 같은 좌표를 쓴다.
struct FilmStripGeometry {
    let format: FilmStillFormat
    private let photo: CGRect
    private let spacing: CGFloat = 14

    init(format: FilmStillFormat, paper: PrintPaper = .none) {
        self.format = format
        let cover = PrintCoverGeometry(format: format, paper: paper)
        photo = paper == .none ? cover.canvas.insetBy(dx: 40, dy: 40) : cover.photo
    }

    func rect(for index: Int) -> CGRect {
        let height = (photo.height - spacing * 2) / 3
        return CGRect(x: photo.minX, y: photo.minY + CGFloat(index) * (height + spacing),
                      width: photo.width, height: height)
    }

    func position(from initial: Double, translation: CGFloat, scale: CGFloat) -> Double {
        let rect = rect(for: 0)
        let travel = (rect.width * 16 / 9 - rect.height) * scale
        guard travel > 0, translation.isFinite else { return initial }
        return min(1, max(0, initial - translation / travel))
    }
}
