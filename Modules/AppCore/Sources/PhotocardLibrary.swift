import ComposableArchitecture
import Foundation

/// 홈에 보이는 라이브 포토카드 한 장.
public struct ArchivedPhotocard: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let createdAt: Date
    /// 앱에 보관한 카드 파일. 지워졌으면 nil이다.
    public let fileURL: URL?
    public let isVideo: Bool
    public let photoCount: Int
    public let thumbnailData: Data?

    public init(id: UUID, createdAt: Date, fileURL: URL?, isVideo: Bool, photoCount: Int, thumbnailData: Data?) {
        self.id = id
        self.createdAt = createdAt
        self.fileURL = fileURL
        self.isVideo = isVideo
        self.photoCount = photoCount
        self.thumbnailData = thumbnailData
    }
}

/// 보관할 카드 파일. 정지 카드는 JPEG, 움직이는 카드는 만든 MP4다.
public enum PhotocardFile: Equatable, Sendable {
    case photo(Data)
    case video(URL)
}

/// 완성한 라이브 포토카드를 앱 보관함에 남긴다. 화면이 닫혀도 파일 복사와 기록은 끝까지 진행한다.
public protocol PhotocardArchiving: Sendable {
    func archive(_ file: PhotocardFile, photoCount: Int) async throws
}

public protocol PhotocardLibraryReading: Sendable {
    /// 최초 목록과 이후 변경을 최신 생성순으로 전달한다.
    func photocards() -> AsyncThrowingStream<[ArchivedPhotocard], Error>
}

public protocol PhotocardRemoving: Sendable {
    /// 앱 보관본만 지운다. 사진 앱에 저장한 카드는 그대로다.
    func removePhotocard(id: UUID) async throws
}

/// 저장소를 주입하지 않은 테스트·미리보기에서는 아무것도 남기지 않고 빈 목록을 보인다.
private struct NoPhotocardLibrary: PhotocardArchiving, PhotocardLibraryReading, PhotocardRemoving {
    func archive(_ file: PhotocardFile, photoCount: Int) async throws {}
    func photocards() -> AsyncThrowingStream<[ArchivedPhotocard], Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func removePhotocard(id: UUID) async throws {}
}

private enum PhotocardArchiveKey: DependencyKey {
    static let liveValue: any PhotocardArchiving = NoPhotocardLibrary()
    static let testValue: any PhotocardArchiving = NoPhotocardLibrary()
}

private enum PhotocardReaderKey: DependencyKey {
    static let liveValue: any PhotocardLibraryReading = NoPhotocardLibrary()
    static let testValue: any PhotocardLibraryReading = NoPhotocardLibrary()
}

private enum PhotocardRemovalKey: DependencyKey {
    static let liveValue: any PhotocardRemoving = NoPhotocardLibrary()
    static let testValue: any PhotocardRemoving = NoPhotocardLibrary()
}

public extension DependencyValues {
    var photocardArchive: any PhotocardArchiving {
        get { self[PhotocardArchiveKey.self] }
        set { self[PhotocardArchiveKey.self] = newValue }
    }

    var photocardReader: any PhotocardLibraryReading {
        get { self[PhotocardReaderKey.self] }
        set { self[PhotocardReaderKey.self] = newValue }
    }

    var photocardRemoval: any PhotocardRemoving {
        get { self[PhotocardRemovalKey.self] }
        set { self[PhotocardRemovalKey.self] = newValue }
    }
}
