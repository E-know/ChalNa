import AppCore
import FileStorage
import Foundation
import ImageIO
import Models
import SwiftData
import UniformTypeIdentifiers

/// 라이브 포토카드 보관함. 필름과 같은 `ModelContainer`를 쓴다.
public struct SwiftDataPhotocardArchive: PhotocardArchiving, PhotocardLibraryReading, PhotocardRemoving {
    let container: ModelContainer
    let documents: URL

    public init(container: ModelContainer, documents: URL = FilmStorage.documentsURL) {
        self.container = container
        self.documents = documents
    }

    public func archive(_ file: PhotocardFile, photoCount: Int) async throws {
        // 부른 쪽이 취소되어도 복사와 기록은 끝까지 한다. 원본 임시 파일은 부른 쪽(편집기)이 끝날 때까지 살려 둔다.
        let job = Task.detached(priority: .utility) { [container, documents] in
            let id = UUID()
            let filename: String
            let thumbnail: Data?
            switch file {
            case let .photo(data):
                filename = PhotocardStorage.filename(id: id, isVideo: false)
                try PhotocardStorage.store(data, filename: filename, in: documents)
                thumbnail = Self.thumbnail(fromImage: data)
            case let .video(source):
                filename = PhotocardStorage.filename(id: id, isVideo: true)
                try PhotocardStorage.storeCopy(of: source, filename: filename, in: documents)
                let copy = documents.appendingPathComponent(filename)
                thumbnail = await FilmCover.firstFrameJPEG(fromMovieAt: copy)
            }
            let isVideo = if case .video = file { true } else { false }
            do {
                try await MainActor.run {
                    let context = container.mainContext
                    context.insert(Photocard(id: id, filename: filename, isVideo: isVideo,
                                             photoCount: photoCount, thumbnailData: thumbnail))
                    do { try context.save() }
                    catch {
                        context.rollback()
                        throw error
                    }
                }
            } catch {
                PhotocardStorage.remove(filename: filename, in: documents)
                throw error
            }
        }
        try await job.value
    }

    public func photocards() -> AsyncThrowingStream<[ArchivedPhotocard], Error> {
        AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
            let observation = Task { @MainActor in
                let context = container.mainContext
                let (updates, invalidate) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
                let token = NotificationCenter.default.addObserver(
                    forName: ModelContext.didSave, object: context, queue: nil
                ) { _ in invalidate.yield(()) }
                defer {
                    NotificationCenter.default.removeObserver(token)
                    invalidate.finish()
                }
                invalidate.yield(())
                do {
                    for await _ in updates {
                        try Task.checkCancellation()
                        let cards = try context.fetch(FetchDescriptor<Photocard>(
                            sortBy: [SortDescriptor(\Photocard.createdAt, order: .reverse)]
                        ))
                        output.yield(cards.map {
                            ArchivedPhotocard(id: $0.id, createdAt: $0.createdAt,
                                              fileURL: PhotocardStorage.fileURL(filename: $0.filename, in: documents),
                                              isVideo: $0.isVideo, photoCount: $0.photoCount,
                                              thumbnailData: $0.thumbnailData)
                        })
                    }
                    output.finish()
                } catch is CancellationError {
                    output.finish()
                } catch {
                    output.finish(throwing: error)
                }
            }
            output.onTermination = { _ in observation.cancel() }
        }
    }

    public func removePhotocard(id: UUID) async throws {
        let filename = try await MainActor.run { () throws -> String? in
            let context = container.mainContext
            var request = FetchDescriptor<Photocard>(predicate: #Predicate { $0.id == id })
            request.fetchLimit = 1
            guard let card = try context.fetch(request).first else { return nil }
            let filename = card.filename
            context.delete(card)
            do { try context.save() }
            catch {
                context.rollback()
                throw error
            }
            return filename
        }
        if let filename { PhotocardStorage.remove(filename: filename, in: documents) }
    }

    /// 홈 목록용 축소 표지. 카드 전체를 긴 변 720px 안에 담는다.
    private static func thumbnail(fromImage data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 720,
              ] as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
