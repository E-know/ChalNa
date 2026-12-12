import CoreGraphics
import CoreImage

public enum FilmPrint: String, CaseIterable, Sendable {
    case original, sunset, tide, silver
}

public struct FilmGrade: Equatable, Sendable {
    public var style: FilmPrint = .original
    public var intensity: Int = 100

    public init(style: FilmPrint = .original, intensity: Int = 100) {
        self.style = style
        self.intensity = intensity
    }

    /// 모든 처리는 Core Image의 선형 RGB에서 한 번만 적용한다. 알파와 이미지 크기는 유지한다.
    public func apply(to source: CIImage) -> CIImage {
        let amount = CGFloat(min(max(intensity, 0), 100)) / 100
        guard amount > 0 else { return source }
        switch style {
        case .original:
            return source
        case .sunset, .tide:
            // x + k·x·(1−x)는 검정과 흰색을 고정하고 중간톤을 움직인다.
            // 계수에 강도를 곱하면 원본과 처리 결과를 선형으로 섞은 것과 같다.
            func curve(_ offset: CGFloat) -> CIVector {
                let k = offset * amount
                return CIVector(x: 0, y: 1 + k, z: -k, w: 0)
            }
            let warm = style == .sunset
            return source.applyingFilter("CIColorPolynomial", parameters: [
                "inputRedCoefficients": curve(warm ? 0.48 : -0.46),
                "inputGreenCoefficients": curve(warm ? 0.06 : 0.12),
                "inputBlueCoefficients": curve(warm ? -0.48 : 0.52),
            ])
        case .silver:
            // Rec.709 휘도에 가깝게 채도를 낮추고 암부와 하이라이트에 여유를 둔다.
            let gray = amount * 0.95
            let keep = 1 - amount
            let lift = amount * 0.006
            let red = gray * 0.2126
            let green = gray * 0.7152
            let blue = gray * 0.0722
            return source.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: red + keep, y: green, z: blue, w: 0),
                "inputGVector": CIVector(x: red, y: green + keep, z: blue, w: 0),
                "inputBVector": CIVector(x: red, y: green, z: blue + keep, w: 0),
                "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0),
            ])
        }
    }
}
