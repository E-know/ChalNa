import Foundation
import Photos

/// 라이브 포토카드의 움직이는 인화에 쓸 Live Photo 쌍 영상을 꺼낸다.
/// 사진 앱 읽기 권한 없이 시스템 선택기의 공급자가 넘겨주는 `PHLivePhoto` 만 쓴다.
public enum PrintLivePhotoMotion {
    /// Live Photo가 아니거나 움직임을 끈 편집본이면 nil. 파일은 `folder` 안에 만든다.
    public static func pairedVideo(from provider: NSItemProvider, in folder: URL) async -> URL? {
        guard !Task.isCancelled, provider.canLoadObject(ofClass: PHLivePhoto.self) else { return nil }
        let loaded: PHLivePhoto? = await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: PHLivePhoto.self) { object, _ in
                continuation.resume(returning: object as? PHLivePhoto)
            }
        }
        guard let live = loaded, !Task.isCancelled else { return nil }
        let resources = PHAssetResource.assetResources(for: live)
        // 사진 앱에서 편집한 Live Photo는 편집된 쌍 영상을 고른다. 움직임을 끈 편집본은 쓰지 않는다.
        let selection = MotionResourceSelection(resources.map(\.type), kind: .livePhoto)
        guard let index = selection.videoIndex, !Task.isCancelled else { return nil }
        let url = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await PHAssetResourceManager.default().writeData(for: resources[index], toFile: url, options: options)
        } catch {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        guard !Task.isCancelled else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return url
    }
}
