import AVFoundation
import Foundation
import Photos
@testable import PhotosService
import Testing
import os

@MainActor
struct CancellablePlayerItemTests {
    @Test func cancellationBeforeStartingDoesNotContactPhotos() async {
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await requestCancellablePlayerItem(start: { _ in
                Issue.record("A cancelled task must not start a request")
                return 7
            }, cancel: { _ in Issue.record("No request ID was issued") })
        }
        let item = await request.value
        #expect(item == nil)
    }

    @Test func synchronousReplyBeforeReturningIDWinsOnce() async {
        let expected = AVPlayerItem(asset: AVMutableComposition())
        let result = await requestCancellablePlayerItem(start: { reply in
            reply(expected, nil)
            reply(nil, [PHImageCancelledKey: true])
            return 8
        }, cancel: { _ in Issue.record("An already delivered request was cancelled") })
        #expect(result === expected)
    }

    @Test func invalidRequestIDWithoutCallbackDoesNotWaitForPhotos() async {
        let result = await requestCancellablePlayerItem(start: { _ in
            PHInvalidImageRequestID
        }, cancel: { _ in Issue.record("An invalid ID is not cancellable") })
        #expect(result == nil)
    }

    @Test func missingPlayerItemCompletesWithoutASecondCallback() async {
        let result = await requestCancellablePlayerItem(start: { reply in
            reply(nil, nil)
            return 12
        }, cancel: { _ in Issue.record("A missing item was already delivered") })
        #expect(result == nil)
    }

    @Test(arguments: [false, true])
    func cancelledOrFailedResponseMustNotReturnAnItem(cancelled: Bool) async {
        let expected = AVPlayerItem(asset: AVMutableComposition())
        let result = await requestCancellablePlayerItem(start: { reply in
            if cancelled {
                reply(expected, [PHImageCancelledKey: true])
            } else {
                reply(expected, [PHImageErrorKey: CocoaError(.fileReadUnknown)])
            }
            reply(expected, nil)
            return 9
        }, cancel: { _ in Issue.record("Photos already ended the request") })
        #expect(result == nil)
    }

    @Test(arguments: [false, true])
    func cancellationInsideStartOnlyCancelsAnUnfinishedID(completed: Bool) async {
        let cancelled = OSAllocatedUnfairLock(initialState: [PHImageRequestID]())
        let expected = AVPlayerItem(asset: AVMutableComposition())
        let request = Task {
            await requestCancellablePlayerItem(start: { reply in
                if completed { reply(expected, nil) }
                // 아직 Photos가 ID를 돌려주지 않은 시점을 결정적으로 재현한다.
                withUnsafeCurrentTask { $0?.cancel() }
                reply(expected, nil)
                return 17
            }, cancel: { id in cancelled.withLock { $0.append(id) } })
        }
        let item = await request.value
        #expect(item == nil)
        let expectedIDs: [PHImageRequestID] = completed ? [] : [17]
        #expect(cancelled.withLock { $0 } == expectedIDs)
    }

    @Test(arguments: [false, true])
    func cancellationDoesNotRequireAReplyAndRetryHasItsOwnID(reentrant: Bool) async throws {
        let first = FakePlayerRequest(id: 25, repliesOnCancel: reentrant)
        let request = Task { await first.load() }
        defer { request.cancel() }
        try await first.waitForReplyHandler()
        request.cancel()
        request.cancel()
        let item = await request.value
        #expect(item == nil)
        #expect(first.cancellations == [25])

        let second = FakePlayerRequest(id: 26)
        let retry = Task { await second.load() }
        defer { retry.cancel() }
        try await second.waitForReplyHandler()
        first.reply(AVPlayerItem(asset: AVMutableComposition()))
        let expected = AVPlayerItem(asset: AVMutableComposition())
        second.reply(expected)
        second.reply(nil)
        let received = await retry.value
        #expect(received === expected)
        #expect(first.cancellations == [25] && second.cancellations.isEmpty)
    }

    @Test func simultaneousReplyAndCancellationSettleAtMostOnce() async throws {
        let expected = AVPlayerItem(asset: AVMutableComposition())
        for id: PHImageRequestID in 1...32 {
            let fake = FakePlayerRequest(id: id, repliesOnCancel: true)
            let request = Task { await fake.load() }
            defer { request.cancel() }
            try await fake.waitForReplyHandler()
            await withTaskGroup(of: Void.self) { group in
                group.addTask { request.cancel() }
                group.addTask { fake.reply(expected) }
                group.addTask { request.cancel() }
            }
            let item = await request.value
            let cancelled = fake.cancellations
            #expect(cancelled.isEmpty || cancelled == [id])
            #expect(item == nil || (item === expected && cancelled.isEmpty))
        }
    }
}

private final class FakePlayerRequest: Sendable {
    private let id: PHImageRequestID
    private let repliesOnCancel: Bool
    private let handler = OSAllocatedUnfairLock<PlayerItemReply?>(initialState: nil)
    private let stops = OSAllocatedUnfairLock(initialState: [PHImageRequestID]())
    var cancellations: [PHImageRequestID] { stops.withLock { $0 } }

    init(id: PHImageRequestID, repliesOnCancel: Bool = false) {
        self.id = id
        self.repliesOnCancel = repliesOnCancel
    }

    func load() async -> AVPlayerItem? {
        await requestCancellablePlayerItem(start: { [self] reply in
            handler.withLock { $0 = reply }
            return id
        }, cancel: { [self] id in
            stops.withLock { $0.append(id) }
            if repliesOnCancel { reply(nil) }
        })
    }

    func reply(_ item: AVPlayerItem?) {
        let callback = handler.withLock { $0 }
        callback?(item, nil)
    }

    func waitForReplyHandler() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !handler.withLock({ $0 != nil }), ContinuousClock.now < deadline { await Task.yield() }
        try #require(handler.withLock { $0 != nil })
    }
}
