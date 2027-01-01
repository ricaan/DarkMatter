import AppKit
import XCTest
@testable import DarkMatter

final class EnergyTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 1) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
    }

    private func task(_ hour: Int, _ days: ScheduledTask.Days = .daily, weekday: Int = 2, created: Date) -> ScheduledTask {
        var t = ScheduledTask(prompt: "x", folder: "/", hour: hour, minute: 0)
        t.days = days
        t.weekday = weekday
        t.createdAt = created
        return t
    }

    // MARK: Scheduled tasks

    func testNextRun() {
        // 1 January 2027 is a Friday.
        let now = date(1, 10)
        XCTAssertEqual(task(12, created: now).nextRun(after: now, calendar: calendar), date(1, 12))
        XCTAssertEqual(task(9, created: now).nextRun(after: now, calendar: calendar), date(2, 9), "Today's time has passed")
        XCTAssertEqual(task(9, .weekdays, created: now).nextRun(after: now, calendar: calendar), date(4, 9), "Skips the weekend")
        XCTAssertEqual(task(9, .weekly, weekday: 6, created: now).nextRun(after: now, calendar: calendar), date(8, 9), "A whole week later")
        XCTAssertEqual(task(9, .weekly, weekday: 5, created: now).nextRun(after: now, calendar: calendar), date(7, 9))
        var off = task(12, created: now)
        off.enabled = false
        XCTAssertNil(off.nextRun(after: now, calendar: calendar))
        // The clock goes forward on 14 March: 2:00 does not exist that day.
        let march = date(13, 10, month: 3)
        XCTAssertEqual(task(9, created: march).nextRun(after: march, calendar: calendar), date(14, 9, month: 3))
        let missing = task(2, created: march).nextRun(after: march, calendar: calendar)
        XCTAssertNotNil(missing)
        XCTAssertLessThan(missing ?? .distantFuture, date(15, 2, month: 3))
    }

    /// Nothing to do means no wake-ups at all.
    @MainActor func testTheScheduleWakesOnlyForATask() {
        let schedule = TaskSchedule()
        let saved = schedule.tasks
        defer { schedule.tasks = saved }
        let now = date(1, 10)
        schedule.tasks = []
        XCTAssertNil(schedule.nextCheck(after: now, calendar: calendar))
        schedule.tasks = [task(15, created: now), task(12, created: now)]
        XCTAssertEqual(schedule.nextCheck(after: now, calendar: calendar), date(1, 12), "The closest one")
        schedule.tasks = [task(9, created: date(1, 8))]
        XCTAssertEqual(schedule.nextCheck(after: now, calendar: calendar), now.addingTimeInterval(30), "Due but not started yet")
    }

    /// The real wait: a task a moment away runs by itself, and a schedule without tasks still notices a new one.
    @MainActor func testATaskAddedLaterRunsAtItsTime() async throws {
        let store = AgentStore()
        defer { store.engine.shutdown() }
        let schedule = store.schedule
        let saved = schedule.tasks
        defer { schedule.tasks = saved }
        schedule.tasks = []
        schedule.start(store)
        // A folder that does not exist marks the task as run without calling a model.
        var t = ScheduledTask(prompt: "x", folder: "/does/not/exist", hour: 0, minute: 0)
        // The next whole minute, seen from two seconds before.
        let start = Date()
        let next = Calendar.current.dateInterval(of: .minute, for: start.addingTimeInterval(120))!.start
        let ahead = next.addingTimeInterval(-2).timeIntervalSince(start)
        schedule.clock = { Date().addingTimeInterval(ahead) }
        t.hour = Calendar.current.component(.hour, from: next)
        t.minute = Calendar.current.component(.minute, from: next)
        schedule.tasks = [t]
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNil(schedule.tasks[0].lastRun, "Not before its time")
        let limit = Date().addingTimeInterval(10)
        while schedule.tasks[0].lastRun == nil, Date() < limit { try await Task.sleep(nanoseconds: 200_000_000) }
        XCTAssertNotNil(schedule.tasks[0].lastRun)
        XCTAssertNotNil(schedule.tasks[0].problem)
    }

    // MARK: Energy

    func testConditions() {
        XCTAssertFalse(EnergyConditions(thermal: .fair).shouldSave, "Normal while a model runs")
        XCTAssertTrue(EnergyConditions(thermal: .serious).isHot)
        XCTAssertTrue(EnergyConditions(thermal: .critical).shouldSave)
        XCTAssertTrue(EnergyConditions(lowPower: true).shouldSave)
        XCTAssertFalse(EnergyConditions(lowPower: true).isHot)

        let fine = EnergyConditions()
        XCTAssertTrue(QuietMoment.allows(expensive: false, constrained: false, online: true, energy: fine))
        XCTAssertFalse(QuietMoment.allows(expensive: true, constrained: false, online: true, energy: fine))
        XCTAssertFalse(QuietMoment.allows(expensive: false, constrained: true, online: true, energy: fine))
        XCTAssertFalse(QuietMoment.allows(expensive: false, constrained: false, online: false, energy: fine))
        XCTAssertFalse(QuietMoment.allows(expensive: false, constrained: false, online: true, energy: EnergyConditions(lowPower: true)))
    }

    @MainActor func testOnlyDecorationStopsToSaveEnergy() {
        let monitor = EnergyMonitor.shared
        defer { monitor.update(.current) }
        monitor.update(EnergyConditions())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let light = UnderglowView(), spinner = FourDotSpinnerView(frame: NSRect(x: 0, y: 0, width: 11, height: 11))
        light.frame = NSRect(x: 0, y: 0, width: 300, height: 84)
        window.contentView?.addSubview(light)
        window.contentView?.addSubview(spinner)
        light.layoutSubtreeIfNeeded()
        light.mood = .thinking
        defer { window.contentView = nil }
        func moves(_ view: NSView) -> Bool { view.layer?.sublayers?.contains { !($0.animationKeys() ?? []).isEmpty } ?? false }
        XCTAssertTrue(moves(light))
        monitor.update(EnergyConditions(lowPower: true))
        XCTAssertFalse(moves(light))
        XCTAssertTrue(moves(spinner), "It shows that the model is working")
        monitor.update(EnergyConditions())
        XCTAssertTrue(moves(light), "It moves again")
    }

    // MARK: Pictures

    @MainActor func testAPictureIsReadOnceAndAgainWhenItChanges() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("dm-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        func write(_ side: Int) throws {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: file)
        }
        try write(20)
        let first = try XCTUnwrap(ChatImageCache.image(at: file.path))
        XCTAssertTrue(ChatImageCache.image(at: file.path) === first)
        try write(40)
        XCTAssertEqual(ChatImageCache.image(at: file.path)?.representations.first?.pixelsWide, 40)
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(ChatImageCache.image(at: file.path))
    }
}
