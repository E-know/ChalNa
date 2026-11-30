import CoreGraphics
import Models

struct FramingSnap {
    enum Edge: Equatable {
        case leading, trailing, both
    }

    let horizontalEdge: Edge?
    let verticalEdge: Edge?
    let transform: ClipTransform

    // 화면 포인트 기준. 나갈 때 여유를 더 줘 미세하게 움직여도 스냅이 유지된다.
    private static let captureDistance: CGFloat = 7
    private static let releaseDistance: CGFloat = 12

    static func resolve(
        _ raw: ClipTransform, rect: CGRect, canvas: CGSize,
        isScaling: Bool, translation: CGSize, retaining previous: Self?
    ) -> Self? {
        let horizontal = Axis(center: rect.midX, length: rect.width, canvasLength: canvas.width)
        let vertical = Axis(center: rect.midY, length: rect.height, canvasLength: canvas.height)
        let widthFit = horizontal.fitScale(raw.scale, isScaling: isScaling, retaining: previous?.horizontalEdge)
        let heightFit = vertical.fitScale(raw.scale, isScaling: isScaling, retaining: previous?.verticalEdge)

        // 두 축은 같은 배율을 공유한다. 유지 중인 맞춤을 우선하고, 새로 맞출 때는 배율 변화가 작은 쪽을 고른다.
        let fitWidth: Bool
        switch (widthFit, heightFit) {
        case let (width?, height?):
            if previous?.horizontalEdge == .both {
                fitWidth = true
            } else if previous?.verticalEdge == .both {
                fitWidth = false
            } else {
                fitWidth = abs(width - raw.scale) <= abs(height - raw.scale)
            }
        case (.some, nil): fitWidth = true
        default: fitWidth = false
        }

        let scale = (fitWidth ? widthFit : heightFit) ?? raw.scale
        let ratio = scale / raw.scale
        let fittingWidth = widthFit.map { abs($0 - scale) <= 4 * scale.ulp } ?? false
        let fittingHeight = heightFit.map { abs($0 - scale) <= 4 * scale.ulp } ?? false
        // 한 축을 맞추는 핀치만으로 다른 축의 새 위치 스냅을 발동시키지 않는다.
        let x = horizontal.snap(at: ratio, fitting: fittingWidth,
                                isMoving: translation.width != 0 || (isScaling && !fittingHeight),
                                retaining: previous?.horizontalEdge)
        let y = vertical.snap(at: ratio, fitting: fittingHeight,
                              isMoving: translation.height != 0 || (isScaling && !fittingWidth),
                              retaining: previous?.verticalEdge)
        guard x != nil || y != nil else { return nil }

        let offset = CGPoint(
            x: fittingWidth ? 0 : raw.offset.x + (x?.offsetDelta ?? 0),
            y: fittingHeight ? 0 : raw.offset.y + (y?.offsetDelta ?? 0)
        )
        return Self(horizontalEdge: x?.edge, verticalEdge: y?.edge,
                    transform: ClipTransform(scale: scale, offset: offset))
    }

    private struct Axis {
        let center: CGFloat
        let length: CGFloat
        let canvasLength: CGFloat

        func fitScale(_ scale: CGFloat, isScaling: Bool, retaining edge: Edge?) -> CGFloat? {
            guard length > 0, canvasLength > 0, isScaling || edge == .both else { return nil }
            let offsets = edgeOffsets(at: 1)
            let tolerance = edge == .both ? releaseDistance : captureDistance
            let fit = scale * (canvasLength / length)
            guard max(abs(offsets.leading), abs(offsets.trailing)) <= tolerance,
                  (ClipTransform.minScale...ClipTransform.maxScale).contains(fit) else { return nil }
            // 기본 구도에 맞춘 경우 배율도 정확히 저장해 편집 여부 비교에 미세 오차가 남지 않게 한다.
            return abs(fit - 1) <= 4 * CGFloat.ulpOfOne ? 1 : fit
        }

        func snap(at ratio: CGFloat, fitting: Bool, isMoving: Bool, retaining edge: Edge?)
            -> (edge: Edge, offsetDelta: CGFloat)? {
            guard length > 0, canvasLength > 0 else { return nil }
            if fitting { return (.both, 0) }
            guard isMoving || edge != nil else { return nil }

            let (leading, trailing) = edgeOffsets(at: ratio)
            if edge == .leading, abs(leading) <= releaseDistance {
                return (.leading, leading / canvasLength)
            }
            if edge == .trailing, abs(trailing) <= releaseDistance {
                return (.trailing, trailing / canvasLength)
            }
            guard min(abs(leading), abs(trailing)) <= captureDistance else { return nil }
            return abs(leading) <= abs(trailing) ? (.leading, leading / canvasLength) : (.trailing, trailing / canvasLength)
        }

        private func edgeOffsets(at ratio: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
            let halfLength = length * ratio / 2
            return (halfLength - center, canvasLength - center - halfLength)
        }
    }
}
