import Foundation
import CoreMedia
import Models
import Testing

struct ClipTrimRangeTests {
    private func clip(kind: ClipKind = .video, duration: Double? = 10, file: Bool = true) -> Clip {
        Clip(kind: kind, capturedAt: Date(), duration: duration, preset: .cafe,
             videoURL: file ? URL(fileURLWithPath: "/video.mov") : nil)
    }

    @Test func videoRangeIsTheIntersectionWithTheActualFile() throws {
        func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: 1_000) }
        func clipRange(_ start: Int64, _ duration: Int64) -> CMTimeRange? {
            Clip.playableVideoRange(fileDuration: time(1_250),
                                    trackRange: CMTimeRange(start: time(start), duration: time(duration)))
        }
        let late = try #require(clipRange(20, 1_000))
        #expect(late.start == time(20) && late.end == time(1_020))
        let before = try #require(clipRange(-200, 1_000))
        #expect(before.start == .zero && before.duration == time(800))
        let beyond = try #require(clipRange(20, 2_000))
        #expect(beyond.start == time(20) && beyond.duration == time(1_230))
        #expect(clipRange(-500, 250) == nil)
        #expect(clipRange(1_250, 100) == nil)
        #expect(clipRange(0, 0) == nil)
        #expect(Clip.playableVideoRange(fileDuration: .indefinite, trackRange: late) == nil)
        #expect(Clip.playableVideoRange(fileDuration: time(1_250), trackRange: .invalid) == nil)
    }

    @Test(arguments: [ClipKind.video, .live])
    func editingIsRelativeAndTheFileOffsetIsAppliedExactlyOnce(kind: ClipKind) {
        var clip = Clip(kind: kind, capturedAt: .now, duration: 1, preset: .cafe,
                        videoURL: URL(fileURLWithPath: "/arbitrary.mov"), sourceStart: 0.02)
        #expect(clip.sourceDuration == 1 && clip.duration == 1 && clip.sourceStart == 0.02)
        #expect(clip.trimRange == 0...1)
        #expect(clip.fileTrimRange == 0.02...1.02)
        clip.setTrimRange(0.2...0.8)
        #expect(abs(clip.duration - 0.6) < 0.000001)
        #expect(abs(clip.fileTrimRange.lowerBound - 0.22) < 0.000001)
        #expect(abs(clip.fileTrimRange.upperBound - 0.82) < 0.000001)
        clip.setTrimStart(-1)
        clip.setTrimEnd(5)
        #expect(clip.fileTrimRange == 0.02...1.02)
        #expect(clip.fileTime(for: 0.5) == 0.52)
    }

    @Test func invalidOffsetsNeverSelectAReplacementStartFrame() {
        for start in [-0.1, .nan, .infinity] {
            let clip = Clip(kind: .video, capturedAt: .now, duration: 1, preset: .cafe,
                            videoURL: URL(fileURLWithPath: "/arbitrary.mov"), sourceStart: start)
            #expect(!clip.canTrim && clip.duration == 0)
        }
    }

    @Test func endpointsKeepTheOppositeHandleAndCanRestoreOriginalDuration() {
        var clip = clip()
        #expect(clip.canTrim)
        #expect(clip.trimRange == 0...10)
        clip.setTrimStart(2)
        clip.setTrimEnd(7.5)
        #expect(clip.duration == 5.5)
        #expect(clip.sourceDuration == 10)
        clip.setTrimStart(11)
        #expect(clip.trimRange == 7...7.5)
        clip.setTrimStart(-1)
        clip.setTrimEnd(-4)
        #expect(clip.trimRange == 0...0.5)
        clip.setTrimEnd(12)
        #expect(clip.trimRange == 0...10)
    }

    @Test func shortVideosKeepTheirEntirePlayableRange() {
        var clip = clip(duration: 0.32)
        #expect(clip.canTrim)
        clip.setTrimStart(0.1)
        clip.setTrimEnd(0.2)
        clip.setTrimRange(0.1...0.2)
        #expect(clip.trimRange == 0...0.32)
    }

    @Test func livePhotoPairedVideoCanBeTrimmed() {
        var clip = clip(kind: .live, duration: 3)
        #expect(clip.canTrim)
        clip.setTrimStart(0.5)
        clip.setTrimEnd(2)
        #expect(clip.trimRange == 0.5...2)
        #expect(clip.sourceDuration == 3)
    }

    @Test(arguments: [ClipKind.video, .live])
    func unsupportedClipsKeepTheirOriginalRange(kind: ClipKind) {
        for var clip in [clip(kind: kind, file: false), clip(kind: kind, duration: .nan), clip(kind: kind, duration: 0)] {
            let original = clip
            #expect(!clip.canTrim)
            clip.setTrimRange(2...7.5)
            clip.setTrimStart(1)
            clip.setTrimEnd(3)
            #expect(clip == original)
        }
    }

    @Test(arguments: [ClipKind.video, .live])
    func missingDurationKeepsPlaybackFallbackAndDisablesTrimming(kind: ClipKind) {
        var clip = clip(kind: kind, duration: nil)
        #expect(clip.videoURL != nil)
        #expect(!clip.canTrim)
        #expect(clip.sourceDuration == 0)
        clip.setTrimRange(1...2)
        #expect(clip.duration == 3)
        #expect(clip.trimRange == 0...3)
    }
}
