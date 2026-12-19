import Foundation
import SwiftData

/// 완성한 라이브 포토카드의 보관함 항목. 사진 앱에 저장하거나 공유한 카드를 앱 안에도 한 부 남겨 홈에 보인다.
/// 필름(`Film`)과 같은 저장소에 있는 별도 항목이다 — 필름의 이름과 속성은 그대로 둔다.
@Model
public final class Photocard {
    @Attribute(.unique) public var id: UUID
    public var createdAt: Date
    /// 앱에 보관한 카드 파일(JPEG 또는 MP4)의 Documents 기준 상대 경로.
    public var filename: String
    /// 움직이는 카드(MP4)인지.
    public var isVideo: Bool
    public var photoCount: Int
    /// 홈 목록의 작은 표지. 카드 전체가 들어간 축소 JPEG이다.
    @Attribute(.externalStorage) public var thumbnailData: Data?

    public init(id: UUID = UUID(), createdAt: Date = .now, filename: String, isVideo: Bool, photoCount: Int,
                thumbnailData: Data?) {
        self.id = id
        self.createdAt = createdAt
        self.filename = filename
        self.isVideo = isVideo
        self.photoCount = photoCount
        self.thumbnailData = thumbnailData
    }
}
