import CoreGraphics
import Foundation
import ImageIO
import Models
import os
import Testing
import UniformTypeIdentifiers
@testable import PhotosService

@Suite(.serialized)
struct PhotoBatchTests {
    @Test(arguments: [1350, 1920])
    func savesThreeNumberedAssetsInOneTransactionKeepingRepeatedFrames(height: Int) async throws {
        let first = try image(height: height, red: 1)
        let second = try image(height: height, red: 0)
        let images = [second, first, second]
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let result = await PhotoBatchWriter.save(images, hasAccess: { true }) { batch in
            calls.withLock { $0 += 1 }
            #expect(batch.map(\.filename) == ["ChalNa-01.jpg", "ChalNa-02.jpg", "ChalNa-03.jpg"])
            #expect(batch.map(\.data) == images)
        }
        #expect(result == .saved)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func twoPrintsAreAddedTogetherInSelectionOrder() async throws {
        let images = [try image(red: 0), try image(red: 1)]
        let result = await PhotoBatchWriter.save(images, hasAccess: { true }) { batch in
            #expect(batch.map(\.filename) == ["ChalNa-01.jpg", "ChalNa-02.jpg"])
            #expect(batch.map(\.data) == images)
        }
        #expect(result == .saved)
    }

    @Test func invalidBatchNeverRequestsPermissionOrWrites() async throws {
        let feed = try image()
        let story = try image(height: 1920)
        let wrongWidth = try image(width: 720)
        let wrongHeight = try image(height: 1080)
        let png = try image(type: .png)
        let truncated = Data(feed.dropLast(2))
        let invalid: [[Data]] = [
            [], [feed], [feed, feed, feed, feed], [feed, story], [feed, truncated],
            [Data(), feed, feed], [feed, truncated, feed], [feed, feed, Data([0xff, 0xd9])],
            [feed, png, feed], [feed, story, feed],
            [wrongWidth, wrongWidth, wrongWidth], [wrongHeight, wrongHeight, wrongHeight],
        ]
        for images in invalid {
            let result = await PhotoBatchWriter.save(images, hasAccess: {
                Issue.record("Unexpected permission request")
                return true
            }) { _ in
                Issue.record("Unexpected Photos transaction")
            }
            #expect(result == .failed)
        }
    }

    @Test func deniedAndFailedBatchesCanBeRetriedWithoutPartialWrites() async throws {
        let images = Array(repeating: try image(), count: 3)
        let denied = await PhotoBatchWriter.save(images, hasAccess: { false }) { _ in
            Issue.record("Cannot add photos without permission")
        }
        #expect(denied == .denied)

        let attempts = OSAllocatedUnfairLock(initialState: 0)
        let commit: @Sendable ([PhotoBatchWriter.Photo]) async throws -> Void = { photos in
            #expect(photos.count == 3)
            let attempt = attempts.withLock { $0 += 1; return $0 }
            if attempt == 1 { throw CocoaError(.fileWriteOutOfSpace) }
        }
        let failed = await PhotoBatchWriter.save(images, hasAccess: { true }, commit: commit)
        #expect(failed == .failed)
        #expect(attempts.withLock { $0 } == 1)
        let retry = await PhotoBatchWriter.save(images, hasAccess: { true }, commit: commit)
        #expect(retry == .saved)
        #expect(attempts.withLock { $0 } == 2)
    }

    @Test func cancellationBeforeCommitSkipsWritingButCompletedWritesStaySaved() async throws {
        let images = Array(repeating: try image(), count: 3)
        let cancelledBeforeCommit = Task {
            await PhotoBatchWriter.save(images, hasAccess: {
                withUnsafeCurrentTask { $0?.cancel() }
                return true
            }) { _ in
                Issue.record("Cancelled batch should not begin a transaction")
            }
        }
        #expect(await cancelledBeforeCommit.value == .failed)

        let completed = Task {
            await PhotoBatchWriter.save(images, hasAccess: { true }) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        #expect(await completed.value == .saved)
    }

    private func image(width: Int = 1080, height: Int = 1350, red: CGFloat = 0.4, type: UTType = .jpeg) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: red, green: 0.4, blue: 0.2, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let output = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, nil)
        try #require(CGImageDestinationFinalize(output))
        return data as Data
    }
}
