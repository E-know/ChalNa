import UIKit
import AVFoundation

/// 필름 **표지**의 단일 출처 — 표지는 "재료(첫 클립 원본)"가 아니라
/// **"결과물(합성 mp4)"의 첫 프레임**이다.
///
/// 보관함에서도 제작할 때 선택한 스토리(9:16)와 피드(4:5)의 화면 비율을 구분한다.
///
/// 실제 결과물에서 얻은 4:5 표지만 가로로 넓게 열고 예전 표지는 기존 크기를 유지한다.
public enum FilmCover {

    public static func aspect(for thumbnail: Data?) -> FilmOutputAspect {
        guard let thumbnail, let size = UIImage(data: thumbnail)?.size, size.height > 0 else { return .story }
        return abs(size.width / size.height - FilmOutputAspect.feed.ratio) < 0.002 ? .feed : .story
    }

    /// 표지 JPEG 상한 픽셀 크기. 가장 큰 소비자가 FilmDetail 포스터(240pt, @3x = 720px).
    private static let maxPixelSize = CGSize(width: 720, height: 1280)

    /// 영상 첫 프레임을 표지 JPEG 로 추출한다. 파일이 없거나 추출 실패면 nil —
    /// 폴백(기존 썸네일 유지 등) 판단은 호출처가 한다.
    public static func firstFrameJPEG(fromMovieAt url: URL) async -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maxPixelSize
        guard let result = try? await generator.image(at: .zero) else { return nil }
        return UIImage(cgImage: result.image).jpegData(compressionQuality: 0.75)
    }
}
