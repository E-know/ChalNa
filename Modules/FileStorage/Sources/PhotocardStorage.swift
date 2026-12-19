import Foundation

/// 앱에 보관하는 라이브 포토카드 파일(`photocards/<id>.jpg|mp4`)을 관리한다.
public enum PhotocardStorage {
    private static let directory = "photocards"

    public static func filename(id: UUID, isVideo: Bool) -> String {
        "\(directory)/\(id.uuidString).\(isVideo ? "mp4" : "jpg")"
    }

    /// 보관한 파일. 경로가 이 보관함의 것이 아니거나 파일이 없으면 nil이다.
    public static func fileURL(filename: String, in documents: URL) -> URL? {
        guard filename.hasPrefix(directory + "/"), !filename.contains("..") else { return nil }
        let url = documents.appendingPathComponent(filename)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return nil
        }
        return url
    }

    /// 사진 카드를 쓴다. 다 쓴 뒤에만 제자리에 옮겨 반쯤 쓴 파일이 보이지 않게 한다.
    public static func store(_ data: Data, filename: String, in documents: URL) throws {
        try place(filename: filename, in: documents) { try data.write(to: $0) }
    }

    /// 영상 카드를 복사한다. 원본은 편집기의 임시 파일이라 그대로 둔다.
    public static func storeCopy(of source: URL, filename: String, in documents: URL) throws {
        try place(filename: filename, in: documents) { try FileManager.default.copyItem(at: source, to: $0) }
    }

    public static func remove(filename: String, in documents: URL) {
        guard let url = fileURL(filename: filename, in: documents) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func place(filename: String, in documents: URL, write: (URL) throws -> Void) throws {
        let manager = FileManager.default
        let destination = documents.appendingPathComponent(filename)
        let folder = destination.deletingLastPathComponent()
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let staged = folder.appendingPathComponent(".\(UUID().uuidString).partial")
        defer { try? manager.removeItem(at: staged) }
        try write(staged)
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.moveItem(at: staged, to: destination)
    }
}
