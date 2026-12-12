import AVFoundation
import Photos
import os

func requestCancellablePlayerItem(for asset: PHAsset) async -> AVPlayerItem? {
    let manager = PHImageManager.default()
    return await requestCancellablePlayerItem(start: { reply in
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        return manager.requestPlayerItem(forVideo: asset, options: options) { item, info in
            reply(item, info)
        }
    }, cancel: { manager.cancelImageRequest($0) })
}

typealias PlayerItemReply = @Sendable (AVPlayerItem?, [AnyHashable: Any]?) -> Void

/// Photos는 요청 ID를 반환하기 전에 결과를 주거나, 취소 중에 다시 콜백할 수 있다.
func requestCancellablePlayerItem(
    start: @Sendable (@escaping PlayerItemReply) -> PHImageRequestID,
    cancel: @escaping @Sendable (PHImageRequestID) -> Void
) async -> AVPlayerItem? {
    guard !Task.isCancelled else { return nil }
    let request = PlayerItemRequest()
    let item = await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<AVPlayerItem?, Never>) in
            guard request.begin(continuation) else {
                continuation.resume(returning: nil)
                return
            }
            let id = start { item, info in
                let failed = info?[PHImageErrorKey] != nil || (info?[PHImageCancelledKey] as? Bool) == true
                request.finish(failed ? nil : item)
            }
            if id == PHInvalidImageRequestID {
                request.finish(nil)
            } else if request.register(id) {
                cancel(id)
            }
        }
    } onCancel: {
        request.cancel(using: cancel)
    }
    return Task.isCancelled ? nil : item
}

private final class PlayerItemRequest: Sendable {
    typealias Continuation = CheckedContinuation<AVPlayerItem?, Never>

    private enum State: Sendable {
        case ready
        case waiting(Continuation, PHImageRequestID?)
        case cancelled
        case finished
    }

    private let state = OSAllocatedUnfairLock(initialState: State.ready)

    func begin(_ continuation: Continuation) -> Bool {
        state.withLock { value in
            guard case .ready = value else { return false }
            value = .waiting(continuation, nil)
            return true
        }
    }

    /// ID가 없는 동안 취소된 경우에만 호출자가 이 ID로 취소를 전달한다.
    func register(_ id: PHImageRequestID) -> Bool {
        state.withLock { value in
            if case .cancelled = value { return true }
            if case let .waiting(continuation, _) = value {
                value = .waiting(continuation, id)
            }
            return false
        }
    }

    func finish(_ item: AVPlayerItem?) {
        let continuation = state.withLock { value -> Continuation? in
            guard case let .waiting(continuation, _) = value else { return nil }
            value = .finished
            return continuation
        }
        continuation?.resume(returning: item)
    }

    func cancel(using cancelRequest: @Sendable (PHImageRequestID) -> Void) {
        let (continuation, id) = state.withLock { value -> (Continuation?, PHImageRequestID?) in
            switch value {
            case .ready:
                value = .cancelled
                return (nil, nil)
            case let .waiting(continuation, id):
                value = .cancelled
                return (continuation, id)
            case .cancelled, .finished:
                return (nil, nil)
            }
        }
        // 취소가 즉시 콜백을 불러도 재진입하지 않도록 잠금을 먼저 해제한다.
        if let id { cancelRequest(id) }
        continuation?.resume(returning: nil)
    }
}
