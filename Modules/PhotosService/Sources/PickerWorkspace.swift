import Darwin
import Foundation
import UniformTypeIdentifiers

/// 새 선택기를 열기 전에 한 번 호출한다. 이후 가져온 장면은 ClipSourceLease가 정리한다.
public enum PickerWorkspace {
    public static func cleanPreviousImports() {
        _ = startup
    }

    // static let 초기화는 여러 스레드가 동시에 진입해도 한 번만 실행된다.
    // 후보 목록은 호출 중에 닫고, 실제 삭제만 작업 큐로 보낸다.
    private static let startup: Void = {
        let cleanup = prepareCleanup(in: FileManager.default.temporaryDirectory)
        DispatchQueue.global(qos: .utility).async(execute: cleanup)
    }()

    static func prepareCleanup(in root: URL) -> @Sendable () -> Void {
        guard let parent = Directory(root), let names = parent.names() else { return {} }
        let candidates = names.compactMap { name -> Candidate? in
            guard name.hasPrefix("picked-"), generatedUUID(String(name.dropFirst(7))),
                  let folder = Directory(parent, name), let id = folder.identity,
                  let files = folder.importedFiles() else { return nil }
            return Candidate(name: name, id: id, files: files)
        }
        guard !candidates.isEmpty else { return {} }
        return {
            // 임시 루트가 교체되거나 다른 디렉터리를 가리키면 아무것도 지우지 않는다.
            guard let current = Directory(root), let before = parent.identity,
                  let now = current.identity, now.sameObject(as: before) else { return }
            for candidate in candidates {
                candidate.remove(from: parent)
            }
        }
    }

    private static func generatedUUID(_ name: String) -> Bool {
        name.utf8.count == 36 && UUID(uuidString: name)?.uuidString == name
    }

    private static func generatedFile(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, generatedUUID(String(parts[0])), !parts[1].isEmpty,
              parts[1].utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) }),
              let type = UTType(filenameExtension: String(parts[1]).lowercased()) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .movie) || type.conforms(to: .video)
    }

    private struct Candidate: Sendable {
        let name: String
        let id: Identity
        let files: [String: Identity]

        func remove(from parent: Directory) {
            // 새로 생긴 파일, 바뀐 파일, 링크가 하나라도 있으면 폴더 전체를 보존한다.
            guard let folder = Directory(parent, name), folder.identity == id,
                  folder.importedFiles() == files, parent.entry(name, directory: true) == id else { return }
            for (file, expected) in files {
                guard folder.entry(file, directory: false) == expected,
                      unlinkat(folder.fd, file, 0) == 0 else { return }
            }
            // 알려진 파일만 지운다. 그 사이에 다른 자료가 들어오면 rmdir 자체가 실패한다.
            guard let remaining = parent.entry(name, directory: true), remaining.sameObject(as: id) else { return }
            _ = unlinkat(parent.fd, name, AT_REMOVEDIR)
        }
    }

    /// 디렉터리의 파일이 추가되거나 같은 이름으로 교체된 경우도 구별한다.
    private struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let changed: time_t
        let nanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            changed = info.st_ctimespec.tv_sec
            nanoseconds = info.st_ctimespec.tv_nsec
        }

        func sameObject(as other: Identity) -> Bool {
            device == other.device && inode == other.inode
        }
    }

    // URL을 재귀 삭제하지 않는다. 한 단계씩 링크를 거부하며 연 디렉터리 안에서만 조회·삭제한다.
    private final class Directory: Sendable {
        private static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let fd: Int32

        init?(_ root: URL) {
            guard root.isFileURL else { return nil }
            var path = root.path
            while path.hasSuffix("/") { path.removeLast() }
            guard !path.isEmpty else { return nil }
            let opened = open(path, Self.flags)
            guard opened >= 0 else { return nil }
            fd = opened
        }

        init?(_ parent: Directory, _ name: String) {
            let opened = openat(parent.fd, name, Self.flags)
            guard opened >= 0 else { return nil }
            fd = opened
        }

        deinit { close(fd) }

        var identity: Identity? {
            var info = stat()
            guard fstat(fd, &info) == 0 else { return nil }
            return Identity(info)
        }

        func entry(_ name: String, directory: Bool) -> Identity? {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                  info.st_mode & mode_t(S_IFMT) == mode_t(directory ? S_IFDIR : S_IFREG),
                  directory || info.st_nlink == 1 else { return nil }
            return Identity(info)
        }

        func importedFiles() -> [String: Identity]? {
            // 한 번의 시도에는 영상 한 개와 처리 중인 사진 또는 Live Photo 스틸 한 개까지만 생긴다.
            guard let names = names(limit: 2) else { return nil }
            var files: [String: Identity] = [:]
            for name in names {
                guard PickerWorkspace.generatedFile(name), let file = entry(name, directory: false) else { return nil }
                files[name] = file
            }
            return files
        }

        func names(limit: Int = .max) -> [String]? {
            let reader = openat(fd, ".", Self.flags)
            guard reader >= 0 else { return nil }
            guard let stream = fdopendir(reader) else { close(reader); return nil }
            defer { closedir(stream) }
            var result: [String] = []
            while true {
                errno = 0
                guard let pointer = readdir(stream) else { return errno == 0 ? result : nil }
                let length = Int(pointer.pointee.d_namlen)
                guard let name = withUnsafeBytes(of: &pointer.pointee.d_name, { bytes in
                    String(bytes: bytes.prefix(length), encoding: .utf8)
                }) else { return nil }
                if name == "." || name == ".." { continue }
                guard result.count < limit else { return nil }
                result.append(name)
            }
        }
    }
}
