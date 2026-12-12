import Foundation
import Testing
import os
@testable import PhotosService

@Suite(.timeLimit(.minutes(1)))
struct PhotoResourceWriterTests {
    private struct Output: Sendable {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var file: URL { directory.appendingPathComponent("film.mov") }

        init() throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }

        func entries() throws -> [URL] {
            try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    /// Photos 없이 요청 번호 반환 전후의 콜백 순서와 취소 동작을 제어한다.
    private final class Request: Sendable {
        private struct State: Sendable {
            var receive: PhotoResourceWriter.Receive?
            var complete: PhotoResourceWriter.Complete?
            var cancellations: [Int32] = []
        }
        private let state = OSAllocatedUnfairLock(initialState: State())
        var cancellations: [Int32] { state.withLock { $0.cancellations } }

        func register(_ receive: @escaping PhotoResourceWriter.Receive, _ complete: @escaping PhotoResourceWriter.Complete) {
            state.withLock {
                $0.receive = receive
                $0.complete = complete
            }
        }

        func send(_ bytes: [UInt8]) {
            let receive = state.withLock { $0.receive }
            receive?(Data(bytes))
        }

        func finish(_ error: Error? = nil) {
            let complete = state.withLock { $0.complete }
            complete?(error)
        }

        func cancel(_ id: Int32) { state.withLock { $0.cancellations.append(id) } }

        func begin(_ output: Output) async throws -> Task<Void, Error> {
            let task = Task {
                try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
                    self.register(receive, complete)
                    return 41
                }, cancel: { self.cancel($0) })
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while state.withLock({ $0.receive == nil }), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            let started = state.withLock { $0.receive != nil }
            if !started { task.cancel() }
            try #require(started)
            return task
        }
    }

    @Test func streamsChunksInOrderAndTransfersOwnershipOnlyAfterCompletion() async throws {
        let output = try Output()
        defer { output.remove() }
        let request = Request()
        let task = try await request.begin(output)
        defer { task.cancel() }
        request.send([1, 2])
        request.send([])
        request.send([3, 4, 5])
        let partial = try #require(try output.entries().first)
        #expect(partial != output.file)
        #expect(try Data(contentsOf: partial) == Data([1, 2, 3, 4, 5]))
        #expect(!FileManager.default.fileExists(atPath: output.file.path))
        request.finish()
        try await task.value
        task.cancel()
        request.send([9])
        request.finish(CocoaError(.fileReadUnknown))
        #expect(request.cancellations.isEmpty)
        #expect(try output.entries() == [output.file])
        #expect(try Data(contentsOf: output.file) == Data([1, 2, 3, 4, 5]))
    }

    @Test func cancellationWithoutCompletionAllowsImmediateRetryAndIgnoresLateCallbacks() async throws {
        let output = try Output()
        defer { output.remove() }
        let request = Request()
        let task = try await request.begin(output)
        request.send([1])
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(request.cancellations == [41])
        #expect(try output.entries().isEmpty)
        try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
            receive(Data([7, 8]))
            complete(nil)
            return 42
        }, cancel: { request.cancel($0) })
        request.send([1, 2])
        request.finish()
        #expect(try Data(contentsOf: output.file) == Data([7, 8]))
        #expect(request.cancellations == [41])
    }

    @Test(arguments: [false, true])
    func cancellationBeforeRequestIDIncludingSynchronousCompletion(completeFirst: Bool) async throws {
        let output = try Output()
        defer { output.remove() }
        let request = Request()
        let task = Task {
            try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
                request.register(receive, complete)
                receive(Data([2, 3]))
                if completeFirst { complete(nil) }
                withUnsafeCurrentTask { $0?.cancel() }
                receive(Data([4]))
                complete(nil)
                return 51
            }, cancel: { id in
                request.cancel(id)
                request.finish(CancellationError())
            })
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(request.cancellations == (completeFirst ? [] : [51]))
        #expect(try output.entries().isEmpty)
    }

    @Test func cancelledTaskDoesNotStartRequest() async throws {
        let output = try Output()
        defer { output.remove() }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await PhotoResourceWriter.write(to: output.file, start: { _, _ in
                Issue.record("취소된 전송이 시작되었습니다.")
                return 11
            }, cancel: { _ in Issue.record("시작하지 않은 요청을 취소했습니다.") })
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try output.entries().isEmpty)
    }

    @Test(arguments: [false, true])
    func emptyOrFailedResourceLeavesNoFile(empty: Bool) async throws {
        let output = try Output()
        defer { output.remove() }
        await #expect(throws: CocoaError.self) {
            try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
                receive(empty ? Data() : Data([1, 2]))
                complete(empty ? nil : CocoaError(.fileReadUnknown))
                receive(Data([3]))
                complete(nil)
                return 12
            }, cancel: { _ in Issue.record("이미 끝난 요청을 취소했습니다.") })
        }
        #expect(try output.entries().isEmpty)
    }

    @Test func invalidRequestIDWithoutCallbacksDoesNotHang() async throws {
        let output = try Output()
        defer { output.remove() }
        await #expect(throws: CocoaError.self) {
            try await PhotoResourceWriter.write(to: output.file, start: { _, _ in 0 },
                                                 cancel: { _ in Issue.record("잘못된 요청 번호입니다.") })
        }
        #expect(try output.entries().isEmpty)
    }

    @Test func writeFailureCancelsOnceEvenBeforeRequestID() async throws {
        let output = try Output()
        defer { output.remove() }
        let request = Request()
        do {
            try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
                request.register(receive, complete)
                receive(Data([1]))
                receive(Data([2]))
                complete(nil)
                return 52
            }, cancel: { id in
                request.cancel(id)
                request.finish(CancellationError())
            }, append: { file, data in
                if data == Data([2]) { throw CocoaError(.fileWriteOutOfSpace) }
                try file.write(contentsOf: data)
            })
            Issue.record("쓰기 실패를 성공으로 보고했습니다.")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteOutOfSpace)
        }
        #expect(request.cancellations == [52])
        #expect(try output.entries().isEmpty)
    }

    @Test(arguments: [false, true])
    func existingDestinationIsPreservedIncludingPublicationRace(existingAtStart: Bool) async throws {
        let output = try Output()
        defer { output.remove() }
        let existing = Data([8, 6, 4])
        if existingAtStart { try existing.write(to: output.file) }
        await #expect(throws: (any Error).self) {
            try await PhotoResourceWriter.write(to: output.file, start: { receive, complete in
                #expect(!existingAtStart)
                receive(Data([1, 2, 3]))
                try? existing.write(to: output.file, options: .withoutOverwriting)
                complete(nil)
                return 13
            }, cancel: { _ in })
        }
        #expect(try output.entries() == [output.file])
        #expect(try Data(contentsOf: output.file) == existing)
    }

    @Test func cancellationAndCompletionRaceReturnsOnlyCompleteFiles() async throws {
        let output = try Output()
        defer { output.remove() }
        for _ in 0..<12 {
            let request = Request()
            let task = try await request.begin(output)
            request.send([3, 4])
            await withTaskGroup(of: Void.self) { group in
                group.addTask { task.cancel() }
                group.addTask { request.finish() }
            }
            request.send([99])
            request.finish()
            do {
                try await task.value
                #expect(try Data(contentsOf: output.file) == Data([3, 4]))
                try FileManager.default.removeItem(at: output.file)
            } catch is CancellationError {}
            #expect(request.cancellations.count <= 1)
            #expect(try output.entries().isEmpty)
        }
    }
}
