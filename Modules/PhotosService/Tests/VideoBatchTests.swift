import AVFoundation
import Foundation
import Models
import os
import Testing
@testable import PhotosService

@Suite(.serialized)
struct VideoBatchTests {
    @Test func savesNumberedVideosInOneTransaction() async throws {
        let first = try await movie(height: 1350)
        let second = try await movie(height: 1350)
        defer { [first, second].forEach { try? FileManager.default.removeItem(at: $0) } }
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let result = await VideoBatchWriter.save([first, second, first], hasAccess: { true }) { batch in
            calls.withLock { $0 += 1 }
            #expect(batch.map(\.filename) == ["ChalNa-01.mp4", "ChalNa-02.mp4", "ChalNa-03.mp4"])
            #expect(batch.map(\.url) == [first, second, first])
        }
        #expect(result == .saved)
        #expect(calls.withLock { $0 } == 1)
    }

    @Test func invalidVideosNeverRequestPermissionOrWrite() async throws {
        let feed = try await movie(height: 1350)
        let story = try await movie(height: 1920)
        let narrow = try await movie(width: 720, height: 1280)
        let rotated = try await movie(height: 1350, transform: CGAffineTransform(rotationAngle: .pi / 2))
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { [feed, story, narrow, rotated].forEach { try? FileManager.default.removeItem(at: $0) } }
        let invalid: [[URL]] = [
            [], [feed], [feed, feed, feed, feed], [feed, story], [feed, missing],
            [narrow, narrow], [feed, rotated],
        ]
        for urls in invalid {
            let result = await VideoBatchWriter.save(urls, hasAccess: {
                Issue.record("Unexpected permission request")
                return true
            }) { _ in
                Issue.record("Unexpected Photos transaction")
            }
            #expect(result == .failed)
        }
    }

    @Test func deniedAndFailedBatchesReportWithoutPartialWrites() async throws {
        let video = try await movie(height: 1920)
        defer { try? FileManager.default.removeItem(at: video) }
        let denied = await VideoBatchWriter.save([video, video], hasAccess: { false }) { _ in
            Issue.record("Denied access must not write")
        }
        #expect(denied == .denied)
        let failed = await VideoBatchWriter.save([video, video], hasAccess: { true }) { _ in
            throw CocoaError(.fileWriteUnknown)
        }
        #expect(failed == .failed)
    }

    /// 검은 화면 두 프레임짜리 H.264 영상.
    private func movie(width: Int = 1080, height: Int, transform: CGAffineTransform = .identity) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        try #require(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try #require(adaptor.pixelBufferPool)
        for index in 0..<2 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let frame = try #require(buffer)
            try #require(adaptor.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 30)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        try #require(writer.status == .completed)
        return url
    }
}
