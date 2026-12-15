import CoreGraphics

/// `위치 조정` 화면의 기하. 칸 크기와 사진 비율만으로 정하므로 출력 픽셀과 화면 포인트에서 같은 답을 낸다.
/// 변환 식은 렌더러가 쓰는 `PrintCellFraming.transform`과 같다 — 화면에 보이는 대로 저장된다.
enum PrintPhotoAdjust {
    /// 가운데에 붙은 축. 붙으면 그 축의 가운데 선을 강조한다.
    struct Snap: Equatable {
        var horizontal = false
        var vertical = false

        var any: Bool { horizontal || vertical }
    }

    /// 칸 비율을 `area` 안에 꼭 맞춘 창. 가운데에 놓는다.
    static func window(aspect: CGFloat, in area: CGSize) -> CGRect {
        guard aspect.isFinite, aspect > 0, area.width > 0, area.height > 0 else { return .zero }
        let width = min(area.width, area.height * aspect)
        let size = CGSize(width: width, height: width / aspect)
        return CGRect(x: (area.width - size.width) / 2, y: (area.height - size.height) / 2,
                      width: size.width, height: size.height)
    }

    /// 창 좌상단을 원점으로(아래가 +y) 사진이 놓이는 사각형. 창을 벗어난 부분이 잘려 나갈 부분이다.
    static func photoRect(_ framing: PrintCellFraming, aspect: CGFloat, window: CGSize) -> CGRect {
        guard aspect.isFinite, aspect > 0, window.width > 0, window.height > 0 else {
            return CGRect(origin: .zero, size: window)
        }
        let scale = max(window.width / aspect, window.height) * CGFloat(framing.zoom)
        let size = CGSize(width: aspect * scale, height: scale)
        return CGRect(x: -(size.width - window.width) * CGFloat(framing.x),
                      y: -(size.height - window.height) * CGFloat(framing.y),
                      width: size.width, height: size.height)
    }

    /// 제스처를 시작할 때의 구도에 손가락 이동(창과 같은 단위)과 벌린 배율을 더한다.
    /// 시작 구도에 매번 새로 더하므로 가운데에 붙었다가도 손가락을 계속 움직이면 떨어진다.
    /// 칸 가운데에서 `tolerance` 안이면 가운데에 붙인다. 가장자리는 구도가 넘치는 양 안에 머물러 저절로 멈춘다.
    static func adjusted(_ start: PrintCellFraming, translation: CGSize, magnification: CGFloat,
                         aspect: CGFloat, window: CGSize, tolerance: CGFloat = 8) -> (framing: PrintCellFraming, snap: Snap) {
        let source = CGSize(width: aspect, height: 1)
        var framing = start.zoomed(by: magnification).moved(by: translation, source: source, cell: window)
        let extra = framing.overflow(source: source, cell: window)
        var snap = Snap()
        if extra.width > 0.5, abs(framing.x - 0.5) * extra.width < tolerance {
            framing.x = 0.5
            snap.horizontal = true
        }
        if extra.height > 0.5, abs(framing.y - 0.5) * extra.height < tolerance {
            framing.y = 0.5
            snap.vertical = true
        }
        return (framing, snap)
    }

    /// 보이스오버의 `옮기기` 동작. 사진을 그 방향으로 옮긴다 — 왼쪽으로 옮기면 오른쪽이 더 보인다.
    static func nudged(_ framing: PrintCellFraming, dx: Double, dy: Double) -> PrintCellFraming {
        var result = framing
        result.x += dx
        result.y += dy
        return result.clamped()
    }
}
