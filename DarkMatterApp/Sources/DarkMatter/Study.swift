import Foundation

/// A question made from a class document. The app checked that the quote is really on that page.
struct StudyCard: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var question: String
    var answer: String
    var wrong: [String] = []
    var file: String
    /// Page or slide; 0 when the document has none.
    var page: Int
    var quote: String
    var due: Date
    var interval: Double = 0
    var ease: Double = 2.5
    var reps: Int = 0
}

enum StudyGrade: CaseIterable {
    case again, hard, good, easy
}

struct StudyPlan: Codable, Equatable {
    struct Item: Codable, Identifiable, Equatable {
        var id = UUID().uuidString
        var title: String
        var minutes: Int
        var done = false
    }
    struct Day: Codable, Identifiable, Equatable {
        var date: Date
        var items: [Item]
        var id: Date { date }
    }
    var exam: Date
    var minutesPerDay: Int
    /// What finishing in time really takes.
    var neededPerDay: Int
    var days: [Day]
}

struct StudyData: Codable, Equatable {
    var cards: [StudyCard] = []
    var plan: StudyPlan?
}

/// Spaced repetition, in the style of SM-2: each good answer waits longer than the last.
enum StudySchedule {
    static func review(_ card: StudyCard, _ grade: StudyGrade, now: Date = Date(), calendar: Calendar = .current) -> StudyCard {
        var c = card
        switch grade {
        case .again:
            c.reps = 0
            c.interval = 0
            c.ease = max(1.3, c.ease - 0.2)
            c.due = now.addingTimeInterval(600)
            return c
        case .hard:
            c.ease = max(1.3, c.ease - 0.15)
            c.interval = c.interval < 1 ? 1 : c.interval * 1.2
        case .good:
            c.interval = c.reps == 0 ? 1 : c.reps == 1 ? 3 : c.interval * c.ease
        case .easy:
            c.ease += 0.15
            c.interval = c.reps == 0 ? 4 : max(4, c.interval * c.ease * 1.3)
        }
        c.reps += 1
        c.interval = min(365, c.interval.rounded())
        c.due = calendar.date(byAdding: .day, value: Int(c.interval), to: calendar.startOfDay(for: now)) ?? now
        return c
    }

    /// "10 min", "3 d": when the card comes back.
    static func wait(_ card: StudyCard, _ grade: StudyGrade) -> String {
        let next = review(card, grade)
        return grade == .again ? "10 min" : "\(Int(next.interval)) d"
    }
}

enum StudyPlanner {
    /// Divides the reading among the days before the exam and leaves the last ones for review.
    static func make(materials: [ClassMaterial], exam: Date, minutesPerDay: Int, today: Date = Date(), calendar: Calendar = .current) -> StudyPlan? {
        let first = calendar.startOfDay(for: today), last = calendar.startOfDay(for: exam)
        let count = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        guard count > 0, minutesPerDay > 0, !materials.isEmpty else { return nil }
        let reviewDays = count < 3 ? 0 : max(1, count / 5)
        let readDays = count - reviewDays

        // About 700 characters a minute, reading to learn.
        let chapters = materials.map { (m: $0, minutes: max(5, Double($0.charCount) / 700)) }
        let total = chapters.reduce(0) { $0 + $1.minutes }
        let needed = Int((total / Double(readDays)).rounded(.up))
        let daily = Double(max(minutesPerDay, needed))

        var days = (0..<count).map { StudyPlan.Day(date: calendar.date(byAdding: .day, value: $0, to: first) ?? first, items: []) }
        var day = 0, free = daily
        for (m, minutes) in chapters {
            let paged = ["pdf", "pptx"].contains(m.kind) && m.unitCount > 1
            let units = paged ? m.unitCount : 1
            let perUnit = minutes / Double(units)
            var from = 1
            while from <= units {
                if free < perUnit, free < daily, day < readDays - 1 { day += 1; free = daily }
                let fits = day == readDays - 1 ? units - from + 1 : max(1, min(units - from + 1, Int(free / perUnit)))
                let to = from + fits - 1
                let range = !paged || (from == 1 && to == units) ? "" : m.kind == "pptx"
                    ? L10n.t(", slides \(from)–\(to)", ", diapositivas \(from)–\(to)") : L10n.t(", pages \(from)–\(to)", ", páginas \(from)–\(to)")
                let time = Double(fits) * perUnit
                days[day].items.append(.init(title: L10n.t("Read ", "Leer ") + m.filename + range, minutes: Int(time.rounded(.up))))
                free -= time
                from = to + 1
            }
        }
        for i in days.indices where days[i].items.isEmpty {
            days[i].items = [.init(title: i == count - 1 ? L10n.t("Practice exam and weak cards", "Examen de práctica y tarjetas difíciles")
                                   : L10n.t("Review cards", "Repasar tarjetas"), minutes: minutesPerDay)]
        }
        return StudyPlan(exam: last, minutesPerDay: minutesPerDay, neededPerDay: needed, days: days)
    }
}

/// Cards written by the model, accepted only when the document says what they claim.
enum StudyCardCheck {
    static func plain(_ text: String) -> String {
        let joined = text.replacingOccurrences(of: #"-\s*\n\s*"#, with: "", options: .regularExpression)
        let folded = joined.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        return folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func words(_ text: String) -> Int { text.split(separator: " ").count }

    /// - Parameter text: the extracted text of the document.
    /// - Returns: the page with the quote, or why the card is rejected.
    static func page(of quote: String, claimed: Int, in text: String) -> Result<Int, Problem> {
        let wanted = plain(quote)
        guard words(wanted) >= 3 else { return .failure(.init("The quote is too short: copy at least 3 consecutive words of the page.")) }
        let units = ClassToolRunner.splitIntoUnits(text).map { (Int($0.0.split(separator: " ").last ?? "") ?? 0, " " + plain($0.1) + " ") }
        let found = units.filter { $0.1.contains(" " + wanted + " ") }.map(\.0)
        guard !found.isEmpty else { return .failure(.init("The quote is not in the document. Read the page and copy the words exactly.")) }
        if found.contains(claimed) { return .success(claimed) }
        if found == [0] { return .success(0) }
        return .failure(.init("The quote is on page \(found.map(String.init).joined(separator: ", ")), not \(claimed)."))
    }

    struct Problem: Error { let message: String; init(_ m: String) { message = m } }

    static func card(_ raw: [String: Any], in cls: ClassFolder, existing: [StudyCard], now: Date = Date()) -> Result<StudyCard, Problem> {
        func text(_ key: String) -> String { ((raw[key] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        let question = text("question"), answer = text("answer"), file = text("file"), quote = text("quote")
        guard !question.isEmpty, !answer.isEmpty else { return .failure(.init("question and answer are required.")) }
        guard !existing.contains(where: { plain($0.question) == plain(question) }) else { return .failure(.init("There is already a card with this question.")) }
        guard let m = cls.materials.first(where: { $0.displayPath.lowercased() == file.lowercased() || $0.filename.lowercased() == file.lowercased() }),
              let body = try? String(contentsOfFile: m.indexPath, encoding: .utf8) else { return .failure(.init("File not found in the class: \(file)")) }
        let claimed = (raw["page"] as? Int) ?? Int(text("page")) ?? 0
        switch page(of: quote, claimed: claimed, in: body) {
        case .failure(let problem): return .failure(problem)
        case .success(let page):
            var seen: Set<String> = [plain(answer)]
            let wrong = ((raw["wrong_options"] as? [String]) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert(plain($0)).inserted }
            return .success(StudyCard(question: question, answer: answer, wrong: Array(wrong.prefix(3)), file: m.displayPath, page: page, quote: quote, due: now))
        }
    }
}

struct QuizQuestion: Identifiable, Equatable {
    let card: StudyCard
    let options: [String]
    var id: String { card.id }

    /// Cards without enough wrong options borrow answers from the others.
    static func make(_ cards: [StudyCard], count: Int = 10) -> [QuizQuestion] {
        cards.shuffled().compactMap { card in
            var options = card.wrong
            for other in cards.shuffled() where options.count < 3 && other.id != card.id {
                if other.answer != card.answer, !options.contains(other.answer) { options.append(other.answer) }
            }
            return options.isEmpty ? nil : QuizQuestion(card: card, options: (options + [card.answer]).shuffled())
        }
        .prefix(count).map { $0 }
    }
}

/// Cards and plans, one file inside each class folder, so they go to the Trash with the class.
@MainActor
final class StudyStore: ObservableObject {
    @Published private var byFolder: [String: StudyData] = [:]

    private func url(_ cls: ClassFolder) -> URL { URL(fileURLWithPath: cls.folderPath).appendingPathComponent("study.json") }

    func load(_ classes: [ClassFolder]) {
        for cls in classes where byFolder[cls.folderPath] == nil {
            byFolder[cls.folderPath] = (try? Data(contentsOf: url(cls))).flatMap { try? JSONDecoder().decode(StudyData.self, from: $0) } ?? StudyData()
        }
    }

    func data(_ cls: ClassFolder) -> StudyData { byFolder[cls.folderPath] ?? StudyData() }

    func update(_ cls: ClassFolder, _ change: (inout StudyData) -> Void) {
        load([cls])
        var d = data(cls)
        change(&d)
        byFolder[cls.folderPath] = d
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(d).write(to: url(cls), options: .atomic)
    }

    func due(_ cls: ClassFolder, now: Date = Date()) -> [StudyCard] { data(cls).cards.filter { $0.due <= now }.sorted { $0.due < $1.due } }

    func grade(_ card: StudyCard, _ grade: StudyGrade, in cls: ClassFolder) {
        update(cls) { d in
            if let i = d.cards.firstIndex(where: { $0.id == card.id }) { d.cards[i] = StudySchedule.review(d.cards[i], grade) }
        }
    }

    /// The `save_flashcards` tool.
    func save(_ args: [String: Any], in cls: ClassFolder) -> ToolExecutionResult {
        let raw = (args["cards"] as? [[String: Any]]) ?? []
        load([cls])
        var cards = data(cls).cards
        let before = cards.count
        var rejected: [[String: String]] = []
        for r in raw.prefix(40) {
            switch StudyCardCheck.card(r, in: cls, existing: cards) {
            case .success(let card): cards.append(card)
            case .failure(let problem): rejected.append(["question": (r["question"] as? String) ?? "", "reason": problem.message])
            }
        }
        let saved = cards.count - before
        if saved > 0 { update(cls) { $0.cards = cards } }
        return ToolExecutionResult(
            ok: saved > 0,
            contentJSON: ToolEngine.jsonString(["saved": saved, "rejected": rejected, "total_in_class": cards.count]),
            summary: L10n.t("\(saved) cards saved", "\(saved) tarjetas guardadas") + (rejected.isEmpty ? "" : L10n.t(", \(rejected.count) rejected", ", \(rejected.count) rechazadas"))
        )
    }
}

enum StudyPrompts {
    static func cards(_ scope: String) -> String {
        L10n.t("Make 10 study cards from \(scope).", "Crea 10 tarjetas de estudio de \(scope).")
            + L10n.t(" Read the pages first and save them with their quote and page. Cover the most important ideas.",
                     " Lee primero las páginas y guárdalas con su cita y su página. Cubre las ideas más importantes.")
    }

    static let tutor = """


    Tutor mode is ON for this chat:
    - Do not give the full answer or solution first. Ask one short question at a time that moves the student one step forward.
    - Start by asking what they already know or tried. When they are wrong, point at the exact step and give a hint, not the result.
    - After three failed tries on the same step, explain that step only, then continue with a question.
    - Say clearly when they get it right, and ask them to explain it in their own words.
    - Cite the file and page when class material supports the step.
    """

    static func essay(rubric: String) -> String {
        let typed = rubric.trimmingCharacters(in: .whitespacesAndNewlines)
        return L10n.t("""
            Review my essay with the rubric. For each criterion: the level it reaches, one exact quote from my essay that shows it, and what to improve. \
            Finish with the three changes that would help most and one question for me. Do not rewrite my text or give me sentences to copy: I will write the changes.
            """, """
            Revisa mi ensayo con la rúbrica. Para cada criterio: el nivel que alcanza, una cita exacta de mi ensayo que lo muestre y qué mejorar. \
            Termina con los tres cambios que más ayudarían y una pregunta para mí. No reescribas mi texto ni me des frases para copiar: los cambios los escribo yo.
            """) + (typed.isEmpty ? "" : "\n\n" + L10n.t("Rubric:", "Rúbrica:") + "\n" + typed)
    }
}
