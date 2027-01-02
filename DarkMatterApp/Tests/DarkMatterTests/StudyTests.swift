import XCTest
@testable import DarkMatter

/// Pure logic: nothing here touches the store or the preferences.
final class StudyTests: XCTestCase {
    private let cal = Calendar(identifier: .gregorian)
    private func day(_ n: Int, hour: Int = 0) -> Date { cal.date(from: DateComponents(year: 2027, month: 3, day: n, hour: hour))! }

    private func material(_ name: String, units: Int, chars: Int, kind: String = "pdf", index: String = "") -> ClassMaterial {
        ClassMaterial(filename: name, storedPath: "", indexPath: index, kind: kind, sizeBytes: 1, unitCount: units, charCount: chars, addedAt: Date())
    }

    private func biology() throws -> ClassFolder {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("study-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let index = url.appendingPathComponent("bio.txt")
        try "[Page 1]\nLa célula es la unidad básica.\n[Page 2]\nLa mitocon-\ndria produce la mayor parte del ATP.".write(to: index, atomically: true, encoding: .utf8)
        return ClassFolder(id: "bio", name: "Biología", code: "", colorHex: 0xFF8A3D, folderPath: url.path,
                           materials: [material("bio.pdf", units: 2, chars: 80, index: index.path)], createdAt: Date())
    }

    func testEachGoodAnswerWaitsLonger() {
        var c = StudyCard(question: "q", answer: "a", file: "f", page: 1, quote: "", due: day(1))
        var waits: [Double] = []
        for _ in 0..<4 { c = StudySchedule.review(c, .good, now: day(1, hour: 10), calendar: cal); waits.append(c.interval) }
        XCTAssertEqual(waits, [1, 3, 8, 20])
        let forgotten = StudySchedule.review(c, .again, now: day(1, hour: 10), calendar: cal)
        XCTAssertEqual(forgotten.due, day(1, hour: 10).addingTimeInterval(600))
        XCTAssertEqual(StudySchedule.review(forgotten, .good, now: day(1), calendar: cal).due, day(2))
        XCTAssertLessThan(StudySchedule.review(c, .hard, now: day(1)).interval, StudySchedule.review(c, .good, now: day(1)).interval)
        XCTAssertLessThan(StudySchedule.review(c, .good, now: day(1)).interval, StudySchedule.review(c, .easy, now: day(1)).interval)
    }

    @MainActor
    func testOnlyCardsWithARealQuoteAreSaved() throws {
        let cls = try biology()
        let study = StudyStore()
        func card(_ q: String, page: Int, quote: String, file: String = "bio.pdf") -> [String: Any] {
            ["question": q, "answer": "ATP", "wrong_options": ["ADN", "atp", "Agua"], "file": file, "page": page, "quote": quote]
        }
        let result = study.save(["cards": [
            card("¿Qué produce la mitocondria?", page: 2, quote: "La mitocondria produce la mayor parte"),
            card("Página equivocada", page: 1, quote: "produce la mayor parte del ATP"),
            card("Inventada", page: 2, quote: "El ribosoma fabrica proteínas"),
            card("Otro archivo", page: 1, quote: "La célula es la unidad", file: "otro.pdf"),
            card("¿que produce la MITOCONDRIA", page: 2, quote: "La mitocondria produce la mayor parte")
        ]], in: cls)
        XCTAssertTrue(result.ok)
        XCTAssertTrue(result.contentJSON.contains("is on page 2, not 1"))
        let saved = study.data(cls).cards
        XCTAssertEqual(saved.map(\.question), ["¿Qué produce la mitocondria?"])
        XCTAssertEqual(saved[0].wrong, ["ADN", "Agua"], "An option equal to the answer is not wrong")
        XCTAssertEqual(study.due(cls).count, 1)
        study.grade(saved[0], .good, in: cls)
        XCTAssertEqual(study.due(cls).count, 0)
        let reopened = StudyStore()
        reopened.load([cls])
        XCTAssertEqual(reopened.data(cls).cards.first?.reps, 1)
    }

    func testPlanCoversEveryPageOnceAndKeepsDaysToReview() throws {
        let mats = [material("a.pdf", units: 100, chars: 140_000), material("b.pptx", units: 40, chars: 28_000, kind: "pptx"), material("c.docx", units: 900, chars: 14_000, kind: "docx")]
        let plan = try XCTUnwrap(StudyPlanner.make(materials: mats, exam: day(11), minutesPerDay: 60, today: day(1), calendar: cal))
        XCTAssertEqual(plan.days.count, 10)
        XCTAssertLessThanOrEqual(plan.neededPerDay, 60)
        let titles = plan.days.flatMap(\.items).map(\.title)
        func pages(_ file: String) -> [Int] {
            titles.filter { $0.contains(file) }.flatMap { t -> [Int] in
                let n = t.components(separatedBy: file).last!.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }
                return n.count == 2 ? Array(n[0]...n[1]) : Array(1...(mats.first { $0.filename == file }?.unitCount ?? 0))
            }
        }
        XCTAssertEqual(pages("a.pdf"), Array(1...100))
        XCTAssertEqual(pages("b.pptx"), Array(1...40))
        XCTAssertEqual(titles.filter { $0.contains("c.docx") }.count, 1)
        XCTAssertFalse(plan.days.suffix(2).flatMap(\.items).contains { $0.title.contains("a.pdf") || $0.title.contains("b.pptx") || $0.title.contains("c.docx") })

        let tight = try XCTUnwrap(StudyPlanner.make(materials: mats, exam: day(3), minutesPerDay: 30, today: day(1), calendar: cal))
        XCTAssertGreaterThan(tight.neededPerDay, 30)
        XCTAssertNil(StudyPlanner.make(materials: mats, exam: day(1), minutesPerDay: 30, today: day(1), calendar: cal))
    }

    func testQuizAlwaysOffersTheRightAnswer() {
        let cards = (0..<4).map { StudyCard(question: "q\($0)", answer: "a\($0)", wrong: $0 == 0 ? ["x", "y", "z"] : [], file: "f", page: 1, quote: "", due: Date()) }
        let quiz = QuizQuestion.make(cards)
        XCTAssertEqual(quiz.count, 4)
        for q in quiz {
            XCTAssertEqual(q.options.filter { $0 == q.card.answer }.count, 1)
            XCTAssertEqual(Set(q.options).count, 4)
        }
    }

    func testScheduleRunsOncePerDayAndCatchesUpToday() {
        var t = ScheduledTask(prompt: "p", folder: "/", hour: 9, minute: 0, createdAt: day(1))
        XCTAssertFalse(t.isDue(day(2, hour: 8), calendar: cal))
        XCTAssertTrue(t.isDue(day(2, hour: 17), calendar: cal), "Missed while closed, still the same day")
        t.lastRun = day(2, hour: 17)
        XCTAssertFalse(t.isDue(day(2, hour: 18), calendar: cal))
        XCTAssertTrue(t.isDue(day(3, hour: 9), calendar: cal))
        t.createdAt = day(3, hour: 10)
        XCTAssertFalse(t.isDue(day(3, hour: 11), calendar: cal), "Created after that time")
        t.days = .weekdays // 2027-03-06 is a Saturday
        XCTAssertFalse(t.isDue(day(6, hour: 10), calendar: cal))
        t.days = .weekly
        t.weekday = 7
        XCTAssertTrue(t.isDue(day(6, hour: 10), calendar: cal))
        t.enabled = false
        XCTAssertFalse(t.isDue(day(6, hour: 10), calendar: cal))
    }

    func testTextColorsReachTheContrastOfTheGuidelines() {
        // Over the grayest light background and the lightest dark one.
        for text: UInt32 in [0x52525B, 0x62626B, 0xA85A00, 0xC62828, 0x04704F] {
            XCTAssertGreaterThanOrEqual(DMTheme.contrast(text, 0xF3F3F5), 4.5, String(text, radix: 16))
        }
        XCTAssertGreaterThanOrEqual(DMTheme.contrast(0xFFFFFF, 0xC62828), 4.5)
        for accent in [DMTheme.Palette.blue, .orange] {
            XCTAssertGreaterThanOrEqual(DMTheme.contrast(accent.lineLightHex, 0xF3F3F5), 4.5)
            XCTAssertGreaterThanOrEqual(DMTheme.contrast(accent.lineDarkHex, 0x3A3A3A), 4.5)
            XCTAssertGreaterThanOrEqual(DMTheme.contrast(accent.inkHex, accent.fillHex), 7)
        }
        for color: UInt32 in [0xFF8A3D, 0x38BDF8, 0x34D399, 0xA78BFA, 0xF472B6, 0xFBBF24] {
            XCTAssertGreaterThanOrEqual(DMTheme.contrast(DMTheme.readable(color), 0xF3F3F5), 4.5)
        }
    }

    func testWhatFitsAtEachWidth() {
        XCTAssertTrue(WindowLayout(width: 1100, sidebarHidden: false).showsSidebar)
        XCTAssertFalse(WindowLayout(width: 1100, sidebarHidden: true).showsSidebar)
        XCTAssertFalse(WindowLayout(width: 700, sidebarHidden: false).showsSidebar)
        XCTAssertFalse(WindowLayout(width: 1000, sidebarHidden: false).fitsInspector)
        XCTAssertTrue(WindowLayout(width: 900, sidebarHidden: true).fitsInspector)
    }

    func testReadModeBlocksToolsThatWereNotOffered() {
        func allowed(_ n: String, _ m: PermissionMode) -> Bool { ToolEngine.isAllowed(n, mode: m, files: true, shell: true, web: true) }
        for n in ["write_file", "run_command", "generate_image", "remember", "propose_skill", "save_flashcards", "invented"] { XCTAssertFalse(allowed(n, .readonly), n) }
        for n in ["read_file", "web_search", "delegate", "search_chats", "update_plan", MCPManager.findTool] { XCTAssertTrue(allowed(n, .readonly), n) }
        XCTAssertFalse(ToolEngine.isAllowed("run_command", mode: .auto, files: true, shell: false, web: true))
        XCTAssertTrue(ToolEngine.alwaysAsks("propose_skill"))
        XCTAssertTrue(ToolEngine.needsApproval("remember", mode: .ask))
    }
}
