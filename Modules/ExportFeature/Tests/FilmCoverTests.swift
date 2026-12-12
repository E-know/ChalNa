import Foundation
import AVFoundation
import UIKit
import Testing
import Models

/// 합성한 MP4의 첫 프레임으로 스토리와 피드 영상의 보관함 표지 비율을 검증한다.
struct FilmCoverTests {

    /// 추출된 커버는 영상(=합성 결과물)과 같은 비율이어야 한다. 9:16 영상 → 9:16 JPEG.
    @Test func testFirstFrameJPEG_PreservesMovieAspect() async throws {
        let movieURL = try await makeSolidVideo(width: 180, height: 320, seconds: 0.2, fps: 10)
        defer { try? FileManager.default.removeItem(at: movieURL) }

        let data = await FilmCover.firstFrameJPEG(fromMovieAt: movieURL)

        let jpeg = try #require(data, "커버 추출이 nil 을 반환")
        let image = try #require(UIImage(data: jpeg))
        let aspect = image.size.width / image.size.height
        #expect(abs(aspect - 9.0 / 16.0) < 0.01, "커버 비율 \(aspect) ≠ 9:16")
    }

    @Test func honorsFeedPosterAndKeepsLegacyFallbackForMissingThumbnails() async throws {
        let url = try await makeSolidVideo(width: 720, height: 900, seconds: 0.2, fps: 30)
        defer { try? FileManager.default.removeItem(at: url) }
        let poster = await FilmCover.firstFrameJPEG(fromMovieAt: url)
        #expect(FilmCover.aspect(for: poster) == .feed)
        #expect(FilmCover.aspect(for: nil) == .story)
        #expect(FilmCover.aspect(for: Data([0])) == .story)
    }

    /// 존재하지 않는 파일이면 nil (크래시·placeholder 없이 폴백 판단은 호출처가 한다).
    @Test func testFirstFrameJPEG_MissingFile_ReturnsNil() async {
        let ghost = FileManager.default.temporaryDirectory
            .appendingPathComponent("filmcover-missing-\(UUID().uuidString).mp4")
        let data = await FilmCover.firstFrameJPEG(fromMovieAt: ghost)
        #expect(data == nil)
    }

    // MARK: - Helpers

    /// 단색 프레임으로 채운 클린 H.264 영상을 temp URL 로 만든다.
    /// (CompositorRenderTests.makeQuadrantVideo 와 같은 writer 패턴의 단색 축약판)
    private func makeSolidVideo(width: Int, height: Int, seconds: Double, fps: Int) async throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("filmcover-test-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: url)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: adaptorAttrs)
        writer.add(input)

        guard writer.startWriting() else {
            throw NSError(domain: "FilmCoverTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "startWriting failed: \(String(describing: writer.error))"])
        }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(1, Int(seconds * Double(fps)))
        for frameIndex in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 1_000_000)
            }
            let buffer = try makeSolidBuffer(pool: adaptor.pixelBufferPool, width: width, height: height)
            let pts = CMTime(value: CMTimeValue(frameIndex), timescale: CMTimeScale(fps))
            if !adaptor.append(buffer, withPresentationTime: pts) {
                throw NSError(domain: "FilmCoverTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "append failed: \(String(describing: writer.error))"])
            }
        }

        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw NSError(domain: "FilmCoverTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "finishWriting failed: \(String(describing: writer.error))"])
        }
        return url
    }

    private func makeSolidBuffer(pool: CVPixelBufferPool?, width: Int, height: Int) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        if let pool {
            CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
        }
        if buffer == nil {
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)]
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer)
        }
        guard let pb = buffer else {
            throw NSError(domain: "FilmCoverTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "pixel buffer create failed"])
        }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else {
            throw NSError(domain: "FilmCoverTests", code: 5, userInfo: [NSLocalizedDescriptionKey: "base address nil"])
        }
        // BGRA 중간 회색으로 전체 채움.
        memset(base, 0x80, CVPixelBufferGetBytesPerRow(pb) * height)
        return pb
    }
}
