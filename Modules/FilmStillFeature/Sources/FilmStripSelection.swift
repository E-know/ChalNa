import CoreGraphics
import Models
import DesignSystem
import SwiftUI

struct FilmStripFrame: Equatable, Sendable {
    /// 영상에서는 재생 시점, 사진에서는 선택 목록의 0부터 시작하는 인덱스다.
    var seconds: Double
    /// 넘치는 축에서 0은 왼쪽 또는 위, 1은 오른쪽 또는 아래 끝이다. 필름 합본에서만 쓴다.
    var position: Double = 0.5
    /// 라이브 포토카드 합본의 칸 구도(확대·두 축 이동).
    var cell = PrintCellFraming()
    /// 이 사진만의 색감. nil이면 모든 사진의 색감을 따른다.
    var grade: FilmGrade?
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
    /// 라이브 포토카드 합본의 배치. nil이면 칸을 위에서 아래로 쌓는다(필름 합본).
    var layout: PrintLayout?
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
    private let count: Int

    init(format: FilmStillFormat, paper: PrintPaper = .none, count: Int = 3) {
        self.format = format
        self.count = min(3, max(1, count))
        let cover = PrintCoverGeometry(format: format, paper: paper)
        photo = paper == .none ? cover.canvas.insetBy(dx: 40, dy: 40) : cover.photo
    }

    func rect(for index: Int) -> CGRect {
        let height = (photo.height - spacing * CGFloat(count - 1)) / CGFloat(count)
        return CGRect(x: photo.minX, y: photo.minY + CGFloat(index) * (height + spacing),
                      width: photo.width, height: height)
    }

    func isHorizontal(aspect: CGFloat) -> Bool {
        let rect = rect(for: 0)
        return aspect.isFinite && aspect > rect.width / rect.height
    }

    func position(from initial: Double, translation: CGFloat, scale: CGFloat, aspect: CGFloat = 9.0 / 16) -> Double {
        let rect = rect(for: 0)
        guard aspect.isFinite, aspect > 0, aspect != rect.width / rect.height,
              translation.isFinite, scale.isFinite, scale > 0 else { return initial }
        let overflow = isHorizontal(aspect: aspect)
            ? rect.height * aspect - rect.width
            : rect.width / aspect - rect.height
        let travel = overflow * scale
        guard travel.isFinite, travel > 0 else { return initial }
        return min(1, max(0, initial - Double(translation / travel)))
    }
}
