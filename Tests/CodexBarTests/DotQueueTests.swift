import Foundation
import Testing
@testable import CodexBar

struct DotQueueTests {
    private func fixture(lease: String = "null", state: String = "queued", paused: Bool = false) -> Data {
        Data("""
        {"version":2,"paused":\(paused),"lease":\(lease),"updated_at":"2026-12-04T01:20:00.901Z",
         "checkpoint":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
         "last":{"id":"prior","at":"2026-12-04T01:19:00Z","result":"PASS"},
         "tasks":[{"id":"prior","route":"cloud","state":"done","deps":[]},
                  {"id":"next","route":"cloud","state":"\(state)","deps":["prior"],"execution":"dot_direct"}]}
        """.utf8)
    }

    @Test func snapshotsDoNotTreatScheduleAsRunning() throws {
        let snapshot = try DotQueueSnapshot.decode(self.fixture())
        let now = snapshot.updatedAt
        #expect(snapshot.status(now: now, fetchedAt: now, lastRequestFailed: false) == .ready)
        let idle = try DotQueueSnapshot.decode(self.fixture(state: "done"))
        #expect(idle.status(now: now, fetchedAt: now, lastRequestFailed: false) == .idle)
        let waiting = try DotQueueSnapshot.decode(self.fixture(state: "blocked"))
        #expect(waiting.status(now: now, fetchedAt: now, lastRequestFailed: false) == .waiting)
        let paused = try DotQueueSnapshot.decode(self.fixture(paused: true))
        #expect(paused.status(now: now, fetchedAt: now, lastRequestFailed: false) == .paused)
    }

    @Test func liveExpiredAndStaleReservationsDiffer() throws {
        let s = try DotQueueSnapshot.decode(self.fixture(lease: #"{"id":"next","until":"2026-12-04T01:21:00Z"}"#))
        let now = s.updatedAt
        #expect(s.status(now: now, fetchedAt: now, lastRequestFailed: false) == .reserved)
        let later = now.addingTimeInterval(65)
        #expect(s.status(now: later, fetchedAt: now, lastRequestFailed: false) == .reconcile)
        #expect(s.status(now: now, fetchedAt: now, lastRequestFailed: true) == .stale)
        #expect(s.status(now: now.addingTimeInterval(95), fetchedAt: now, lastRequestFailed: false) == .stale)
        #expect(throws: DotQueueSnapshot.SnapshotError.self) {
            try DotQueueSnapshot.decode(self.fixture(lease: #"{"id":"wrong","until":"2026-12-04T01:21:00Z"}"#))
        }
    }

    @Test func onlyPinnedServiceLinksAndSafeArgumentsAreAccepted() throws {
        let s = try #require(DotQueueSource(
            repository: "owner/project",
            branch: "dot/queue",
            path: "queue/sample.json",
            hourlyMinute: 42,
            scheduleLink: nil))
        #expect(s.endpoint == "repos/owner/project/contents/queue/sample.json?ref=dot%2Fqueue")
        #expect(s.commitURL("unexpected/path") == nil)
        #expect(DotQueueSource(
            repository: "owner/project",
            branch: "--x?ref=no",
            path: "queue.json",
            hourlyMinute: nil,
            scheduleLink: nil) == nil)
        #expect(DotQueueSource(
            repository: "owner/project",
            branch: "main",
            path: "../queue.json",
            hourlyMinute: nil,
            scheduleLink: nil) == nil)
        #expect(DotQueueSource
            .scheduleURL(for: "https://chatgpt.com.evil.test/scheduled/automation/0000000000000000") == nil)
        #expect(DotQueueSource.scheduleURL(for: "https://chatgpt.com/scheduled/automation/0000000000000000") != nil)
    }

    @Test func estimatedCheckIsDistinctFromActualRead() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let s = try #require(DotQueueSource(
            repository: "owner/project",
            branch: "main",
            path: "queue.json",
            hourlyMinute: 42,
            scheduleLink: nil))
        let now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 1, minute: 45)))
        let due = try #require(s.nextScheduledEstimate(after: now, calendar: cal))
        #expect(cal.component(.hour, from: due) == 2)
        #expect(cal.component(.minute, from: due) == 42)
    }
}
