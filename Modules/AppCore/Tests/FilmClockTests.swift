import Foundation
import Testing
@testable import AppCore

struct FilmClockTests {
    @Test(arguments: [
        (0.5, "00:00.5"), (3.0, "00:03"), (4.5, "00:04.5"), (9.999, "00:10"),
        (59.949, "00:59.9"), (59.96, "01:00"), (60.06, "01:00.1"), (6001, "100:01")
    ])
    func filmLengthIncludesOnlyMeaningfulTenths(_ duration: TimeInterval, _ clock: String) {
        #expect(ArchivedFilm.clock(duration) == clock)
        let film = ArchivedFilm(id: UUID(), title: "Seaside", createdAt: .now, thumbnailData: nil,
                                clipCount: 3, liveCount: 0, totalDurationSeconds: duration, photoCount: 3)
        #expect(film.metaLabel.contains(clock))
        #expect(film.metaLabel == ArchivedFilm.metaLabel(clipCount: 3, duration: duration))
    }

    @Test(arguments: [0.0, -1.0, .infinity, .nan, .greatestFiniteMagnitude])
    func invalidLibraryDurationNeverTraps(_ duration: TimeInterval) {
        #expect(ArchivedFilm.clock(duration) == "00:00")
    }
}
