import Testing
@testable import FilmStillFeature

struct StillScrubberTests {
    @MainActor
    @Test func timestampRoundsAcrossMinuteAndShowsFrameChanges() {
        #expect(StillScrubber.timestamp(59.998) == "01:00.00")
        #expect(StillScrubber.timestamp(0) == "00:00.00")
        #expect(StillScrubber.timestamp(1.0 / 30) == "00:00.03")
        #expect(StillScrubber.timestamp(-0.1) == "00:00.00")
    }
}
