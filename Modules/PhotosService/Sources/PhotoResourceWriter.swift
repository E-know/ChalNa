import Darwin
import Foundation
import Photos
import os

func writePHAssetResource(_ resource: PHAssetResource, to url: URL) async throws {
    let manager = PHAssetResourceManager.default()
    try await PhotoResourceWriter.write(to: url, start: { receive, complete in
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        return manager.requestData(for: resource, options: options) { data in
            receive(data)
        } completionHandler: { error in
            complete(error)
        }
    }, cancel: { manager.cancelDataRequest($0) })
}

/// Photos가 전달한 조각은 콜백 안에서 바로 쓴다. 메모리에 대기열을 쌓지 않는다.
enum PhotoResourceWriter {
    typealias Receive = @Sendable (Data) -> Void
    typealias Complete = @Sendable (Error?) -> Void
    typealias Start = (_ receive: @escaping Receive, _ complete: @escaping Complete) -> Int32

    static func write(
        to url: URL,
        start: Start,
        cancel: @escaping @Sendable (Int32) -> Void,
        append: @escaping @Sendable (FileHandle, Data) throws -> Void = { try $0.write(contentsOf: $1) }
    ) async throws {
        try Task.checkCancellation()
        guard url.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        guard !FileManager.default.fileExists(atPath: url.path) else { throw CocoaError(.fileWriteFileExists) }

        // 전송 중에는 완성본 경로에 파일이 없다. 실패 시 자신이 만든 임시 조각만 지운다.
        let partial = url.deletingLastPathComponent().appendingPathComponent(".\(UUID()).partial")
        try Data().write(to: partial, options: .withoutOverwriting)
        var published = false
        defer { if !published { try? FileManager.default.removeItem(at: partial) } }

        let file = try FileHandle(forWritingTo: partial)
        let transfer = Transfer(cancel: cancel, append: { try append(file, $0) })
        do {
            try await transfer.run(start)
        } catch {
            try? file.close()
            throw error
        }
        try file.close()
        try Task.checkCancellation()

        // 검사 후에 다른 요청이 같은 경로를 먼저 사용해도 기존 파일을 교체하지 않는다.
        guard renamex_np(partial.path, url.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        published = true
    }

    private final class Transfer: Sendable {
        private struct End: Sendable {
            let continuation: CheckedContinuation<Void, Error>
            let result: Result<Void, Error>
            let cancelID: Int32?
        }

        private struct State: Sendable {
            var continuation: CheckedContinuation<Void, Error>?
            var requestID: Int32?
            var hasBytes = false
            var ended = false
            var cancelRequested = false

            mutating func end(_ result: Result<Void, Error>, cancel: Bool = false) -> End? {
                guard !ended else { return nil }
                ended = true
                cancelRequested = cancel
                guard let continuation else { return nil }
                self.continuation = nil
                return End(continuation: continuation, result: result, cancelID: cancel ? requestID : nil)
            }
        }

        private let state = OSAllocatedUnfairLock(initialState: State())
        private let writing = OSAllocatedUnfairLock()
        private let cancel: @Sendable (Int32) -> Void
        private let append: @Sendable (Data) throws -> Void

        init(cancel: @escaping @Sendable (Int32) -> Void, append: @escaping @Sendable (Data) throws -> Void) {
            self.cancel = cancel
            self.append = append
        }

        func run(_ start: Start) async throws {
            // 취소는 디스크 쓰기를 기다리지 않고 Photos에 전달한다. 파일을 닫기 전에는
            // 취소 시점에 이미 시작했던 마지막 한 조각의 쓰기만 끝나기를 기다린다.
            defer { writing.withLock {} }
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    let ready = state.withLock { value in
                        guard !value.ended else { return false }
                        value.continuation = continuation
                        return true
                    }
                    guard ready else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    // start가 반환하기 전에도 수신·완료·취소 콜백이 올 수 있다.
                    let request = start({ [weak self] in self?.receive($0) },
                                        { [weak self] in self?.complete($0) })
                    guard request != PHInvalidAssetResourceDataRequestID else {
                        complete(CocoaError(.fileReadUnknown))
                        return
                    }
                    let alreadyCancelled = state.withLock { value in
                        value.requestID = request
                        return value.cancelRequested
                    }
                    if alreadyCancelled { cancel(request) }
                }
            } onCancel: {
                self.deliver(self.state.withLock {
                    $0.end(.failure(CancellationError()), cancel: true)
                })
            }
        }

        private func receive(_ data: Data) {
            guard !data.isEmpty, !state.withLock({ $0.ended }) else { return }
            let end = writing.withLock { () -> End? in
                guard !state.withLock({ $0.ended }) else { return nil }
                do {
                    try append(data)
                    state.withLock { $0.hasBytes = true }
                    return nil
                } catch {
                    return state.withLock { $0.end(.failure(error), cancel: true) }
                }
            }
            deliver(end)
        }

        private func complete(_ error: Error?) {
            // Photos는 마지막 수신 콜백이 반환된 뒤 같은 직렬 큐에서 완료를 알린다.
            let end = state.withLock { value -> End? in
                if let error { return value.end(.failure(error)) }
                guard value.hasBytes else { return value.end(.failure(CocoaError(.fileReadCorruptFile))) }
                return value.end(.success(()))
            }
            deliver(end)
        }

        // Photos가 취소 시 동기적으로 완료 콜백을 재호출해도 잠금이 중첩되지 않는다.
        private func deliver(_ end: End?) {
            guard let end else { return }
            if let id = end.cancelID { cancel(id) }
            end.continuation.resume(with: end.result)
        }
    }
}
