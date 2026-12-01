import CoreGraphics
import Models

struct FramingSnap {
    enum Alignment: Equatable {
        case center, leading, trailing, both
    }

    let horizontal: Alignment?
    let vertical: Alignment?
    let transform: ClipTransform

    // 화면 포인트 기준. 나갈 때 여유를 더 줘 미세하게 움직여도 스냅이 유지된다.
    private static let captureDistance: CGFloat = 10
    private static let releaseDistance: CGFloat = 16

    func enteredAlignment(after previous: Self?) -> Bool {
        (horizontal != nil && horizontal != previous?.horizontal && previous?.horizontal != .both)
            || (vertical != nil && vertical != previous?.vertical && previous?.vertical != .both)
    }

    static func resolve(
        _ raw: ClipTransform, rect: CGRect, canvas: CGSize,
        isScaling: Bool, translation: CGSize, retaining previous: Self?
    ) -> Self? {
        let horizontal = Axis(center: rect.midX, length: rect.width, canvasLength: canvas.width)
        let vertical = Axis(center: rect.midY, length: rect.height, canvasLength: canvas.height)
        let widthFit = horizontal.fitScale(raw.scale, isScaling: isScaling, retaining: previous?.horizontal)
        let heightFit = vertical.fitScale(raw.scale, isScaling: isScaling, retaining: previous?.vertical)

        // 두 축은 같은 배율을 공유한다. 유지 중인 맞춤을 우선하고, 새로 맞출 때는 배율 변화가 작은 쪽을 고른다.
        let fitWidth: Bool
        switch (widthFit, heightFit) {
        case let (width?, height?):
            if previous?.horizontal == .both {
                fitWidth = true
            } else if previous?.vertical == .both {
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
                                translation: translation.width, isScaling: isScaling && !fittingHeight,
                                retaining: previous?.horizontal)
        let y = vertical.snap(at: ratio, fitting: fittingHeight,
                              translation: translation.height, isScaling: isScaling && !fittingWidth,
                              retaining: previous?.vertical)
        guard x != nil || y != nil else { return nil }

        let offset = CGPoint(
            x: x?.alignment == .center || fittingWidth ? 0 : raw.offset.x + (x?.offsetDelta ?? 0),
            y: y?.alignment == .center || fittingHeight ? 0 : raw.offset.y + (y?.offsetDelta ?? 0)
        )
        return Self(horizontal: x?.alignment, vertical: y?.alignment,
                    transform: ClipTransform(scale: scale, offset: offset))
    }

    private struct Axis {
        let center: CGFloat
        let length: CGFloat
        let canvasLength: CGFloat

        func fitScale(_ scale: CGFloat, isScaling: Bool, retaining edge: Alignment?) -> CGFloat? {
            guard length > 0, canvasLength > 0, isScaling || edge == .both else { return nil }
            let offsets = edgeOffsets(at: 1)
            let tolerance = edge == .both ? releaseDistance : captureDistance
            let fit = scale * (canvasLength / length)
            guard max(abs(offsets.leading), abs(offsets.trailing)) <= tolerance,
                  (ClipTransform.minScale...ClipTransform.maxScale).contains(fit) else { return nil }
            // 기본 구도에 맞춘 경우 배율도 정확히 저장해 편집 여부 비교에 미세 오차가 남지 않게 한다.
            return abs(fit - 1) <= 4 * CGFloat.ulpOfOne ? 1 : fit
        }

        func snap(at ratio: CGFloat, fitting: Bool, translation: CGFloat, isScaling: Bool, retaining previous: Alignment?)
            -> (alignment: Alignment, offsetDelta: CGFloat)? {
            guard length > 0, canvasLength > 0 else { return nil }
            if fitting { return (.both, 0) }
            guard translation != 0 || isScaling || previous != nil else { return nil }

            let (leading, trailing) = edgeOffsets(at: ratio)
            let candidates: [(Alignment, CGFloat)] = [(.center, canvasLength / 2 - center),
                                                       (.leading, leading), (.trailing, trailing)]
            if let retained = candidates.first(where: { $0.0 == previous }), abs(retained.1) <= releaseDistance {
                return (retained.0, retained.1 / canvasLength)
            }

            var nearest: (Alignment, CGFloat)?
            for (alignment, distance) in candidates {
                if alignment == .center && translation == 0 { continue }
                let previousDistance = distance + translation
                let crossed = abs(previousDistance) > captureDistance && previousDistance * distance < 0
                // 이미 맞춘 위치에서 새 팬으로 벗어날 때 같은 스냅을 다시 잡지 않는다.
                guard isScaling || crossed || abs(distance) < abs(previousDistance) else { continue }
                let tolerance = crossed ? releaseDistance : captureDistance
                if abs(distance) <= tolerance, abs(distance) < abs(nearest?.1 ?? .infinity) {
                    nearest = (alignment, distance)
                }
            }
            return nearest.map { ($0.0, $0.1 / canvasLength) }
        }

        private func edgeOffsets(at ratio: CGFloat) -> (leading: CGFloat, trailing: CGFloat) {
            let halfLength = length * ratio / 2
            return (halfLength - center, canvasLength - center - halfLength)
        }
    }
}
