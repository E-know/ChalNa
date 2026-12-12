import CoreGraphics

public enum FilmOutputResolution: String, CaseIterable, Sendable {
    case fourK
    case fullHD
    case hd

    public var title: String {
        switch self {
        case .fourK: "4K"
        case .fullHD: "Full HD"
        case .hd: "HD"
        }
    }

    public var width: Int {
        switch self {
        case .fourK: 2160
        case .fullHD: 1080
        case .hd: 720
        }
    }

    public var height: Int { width * 16 / 9 }

    public var renderSize: CGSize { CGSize(width: width, height: height) }
}

/// 타임라인의 기준 좌표는 9:16으로 고정하고 최종 프레임의 비율만 선택한다.
public enum FilmOutputAspect: String, CaseIterable, Sendable {
    case story, feed

    public var ratio: CGFloat { self == .story ? 9.0 / 16 : 4.0 / 5 }
}

public extension FilmOutputResolution {
    func outputSize(for aspect: FilmOutputAspect) -> CGSize {
        CGSize(width: width, height: aspect == .story ? height : width * 5 / 4)
    }
}
