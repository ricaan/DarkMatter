import SwiftUI
import UniformTypeIdentifiers

/// Cards, practice exam, tutor, plan and essay review of one class.
struct StudySection: View {
    @ObservedObject var store: AgentStore
    @ObservedObject var study: StudyStore
    let cls: ClassFolder
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable { case cards, quiz, plan, essay; var id: String { rawValue } }

    private var data: StudyData { study.data(cls) }

    var body: some View {
        let due = study.due(cls).count
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("Study", "Estudiar")).font(DMFont.demi(13)).foregroundStyle(DMTheme.textPrimary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons(due) }
                VStack(alignment: .leading, spacing: 8) { buttons(due) }
            }
            if data.cards.isEmpty {
                Text(cls.materials.isEmpty
                     ? L10n.t("Add documents to make cards, exams and a study plan from them.", "Agrega documentos para crear tarjetas, exámenes y un plan de estudio.")
                     : L10n.t("Every card keeps the sentence and the page it comes from.", "Cada tarjeta guarda la frase y la página de donde sale."))
                    .font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted)
            }
            if let plan = data.plan { today(plan) }
        }
        .onAppear { study.load([cls]) }
        .onChange(of: cls.id) { _, _ in study.load([cls]) }
        .sheet(item: $sheet) { which in
            switch which {
            case .cards: CardReviewSheet(study: study, cls: cls)
            case .quiz: QuizSheet(study: study, cls: cls)
            case .plan: StudyPlanSheet(study: study, cls: cls)
            case .essay: EssaySheet(store: store, cls: cls)
            }
        }
    }

    @ViewBuilder private func buttons(_ due: Int) -> some View {
        if data.cards.isEmpty {
            Button(L10n.t("Make cards", "Crear tarjetas"), action: makeCards).buttonStyle(.borderedProminent).tint(DMTheme.actionBlue).disabled(cls.materials.isEmpty)
        } else {
            Button(due == 0 ? L10n.t("Cards (\(data.cards.count))", "Tarjetas (\(data.cards.count))") : L10n.t("Review \(due) cards", "Repasar \(due) tarjetas")) { sheet = .cards }
                .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue)
            Button(L10n.t("Practice exam", "Examen de práctica")) { sheet = .quiz }.disabled(data.cards.count < 2)
            Button(L10n.t("More cards", "Más tarjetas"), action: makeCards).disabled(cls.materials.isEmpty)
        }
        Button(L10n.t("Tutor", "Tutor")) { store.startTutor(cls, subfolder: store.selectedClassSubfolder) }
            .help(L10n.t("A chat that guides you with questions instead of giving the answer", "Un chat que te guía con preguntas en vez de dar la respuesta"))
        Button(data.plan == nil ? L10n.t("Study plan…", "Plan de estudio…") : L10n.t("Plan…", "Plan…")) { sheet = .plan }.disabled(cls.materials.isEmpty)
        Button(L10n.t("Review an essay…", "Revisar un ensayo…")) { sheet = .essay }
    }

    private func makeCards() {
        let sub = store.selectedClassSubfolder
        store.startStudyChat(cls, subfolder: sub, prompt: StudyPrompts.cards(sub.isEmpty ? cls.name : sub))
    }

    @ViewBuilder private func today(_ plan: StudyPlan) -> some View {
        let cal = Calendar.current
        let day = plan.days.first { cal.isDateInToday($0.date) }
        let late = plan.days.filter { $0.date < cal.startOfDay(for: Date()) }.flatMap(\.items).filter { !$0.done }.count
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.t("Today", "Hoy") + " · " + L10n.t("exam on ", "examen el ") + plan.exam.formatted(.dateTime.day().month(.wide).year().locale(L10n.locale)))
                .font(DMFont.medium(12)).foregroundStyle(DMTheme.textSecondary)
            ForEach(day?.items ?? []) { PlanItemRow(study: study, cls: cls, item: $0) }
            if late > 0 {
                Text(L10n.t("\(late) things left from earlier days", "\(late) pendientes de días anteriores")).font(DMFont.regular(12)).foregroundStyle(DMTheme.warning)
            }
        }
        .padding(.top, 4)
    }
}

private struct PlanItemRow: View {
    @ObservedObject var study: StudyStore
    let cls: ClassFolder
    let item: StudyPlan.Item

    var body: some View {
        Toggle(isOn: .init(get: { item.done }, set: { on in
            study.update(cls) { d in
                for day in d.plan?.days.indices ?? 0..<0 {
                    if let i = d.plan?.days[day].items.firstIndex(where: { $0.id == item.id }) { d.plan?.days[day].items[i].done = on }
                }
            }
        })) {
            HStack {
                Text(item.title).strikethrough(item.done).foregroundStyle(item.done ? DMTheme.textMuted : DMTheme.textPrimary)
                Spacer(minLength: 12)
                Text("\(item.minutes) min").foregroundStyle(DMTheme.textMuted)
            }
            .font(DMFont.regular(13))
        }
        .toggleStyle(.checkbox)
    }
}

/// Title, close button and the same frame for every study sheet.
private struct StudySheet<Content: View>: View {
    let title: String
    var detail = ""
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(title).font(DMFont.demi(16)).foregroundStyle(DMTheme.textPrimary)
                Spacer()
                Text(detail).font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted).monospacedDigit()
                Button(L10n.t("Close", "Cerrar")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            content
        }
        .padding(22)
        .frame(width: 560, height: 460, alignment: .top)
        .background(DMTheme.canvas)
    }
}

private struct SourceLine: View {
    let card: StudyCard
    let cls: ClassFolder

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("«\(card.quote)»").font(DMFont.regular(12.5)).italic().foregroundStyle(DMTheme.textSecondary).lineLimit(4)
            Button(card.file + (card.page > 0 ? L10n.t(", page \(card.page)", ", página \(card.page)") : "")) {
                if let m = cls.materials.first(where: { $0.displayPath == card.file }) { NSWorkspace.shared.open(URL(fileURLWithPath: m.storedPath)) }
            }
            .buttonStyle(.plain)
            .font(DMFont.medium(12))
            .foregroundStyle(DMTheme.accentBlue)
        }
    }
}

struct CardReviewSheet: View {
    @ObservedObject var study: StudyStore
    let cls: ClassFolder
    @State private var queue: [StudyCard] = []
    @State private var total = 0
    @State var showsAnswer = false

    var body: some View {
        StudySheet(title: cls.name, detail: queue.isEmpty ? "" : "\(total - queue.count + 1) / \(total)") {
            if let card = queue.first {
                VStack(alignment: .leading, spacing: 14) {
                    Text(card.question).font(DMFont.demi(19)).foregroundStyle(DMTheme.textPrimary).textSelection(.enabled)
                    if showsAnswer {
                        Rectangle().fill(DMTheme.divider).frame(height: 1)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(card.answer).font(DMFont.regular(15)).foregroundStyle(DMTheme.textPrimary).textSelection(.enabled)
                                SourceLine(card: card, cls: cls)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button(L10n.t("Delete card", "Eliminar tarjeta")) {
                        study.update(cls) { $0.cards.removeAll { $0.id == card.id } }
                        next()
                    }
                    .buttonStyle(.plain).foregroundStyle(DMTheme.textSecondary)
                    Spacer()
                    if showsAnswer {
                        ForEach(StudyGrade.allCases, id: \.self) { g in
                            Button { study.grade(card, g, in: cls); next() } label: {
                                VStack(spacing: 1) {
                                    Text(name(g)).font(DMFont.medium(13))
                                    Text(StudySchedule.wait(card, g)).font(DMFont.regular(11)).foregroundStyle(DMTheme.textSecondary)
                                }
                                .frame(width: 62, height: 34)
                            }
                            .keyboardShortcut(KeyEquivalent(Character("\((StudyGrade.allCases.firstIndex(of: g) ?? 0) + 1)")), modifiers: [])
                        }
                    } else {
                        Button(L10n.t("Show answer", "Ver respuesta")) { showsAnswer = true }
                            .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue)
                            .keyboardShortcut(.space, modifiers: [])
                    }
                }
            } else {
                Text(total == 0 ? L10n.t("Nothing to review today", "Nada que repasar hoy") : L10n.t("Done for today", "Listo por hoy"))
                    .font(DMFont.demi(19)).foregroundStyle(DMTheme.textPrimary)
                let next = study.data(cls).cards.map(\.due).min()
                if let next {
                    Text(L10n.t("Next review: ", "Próximo repaso: ") + next.formatted(.dateTime.day().month().hour().minute().locale(L10n.locale))).font(DMFont.regular(13)).foregroundStyle(DMTheme.textSecondary)
                }
                if !study.data(cls).cards.isEmpty {
                    Button(L10n.t("Review all now", "Repasar todas ahora")) { start(study.data(cls).cards) }
                }
            }
        }
        .onAppear { study.load([cls]); start(study.due(cls)) }
    }

    private func start(_ cards: [StudyCard]) { queue = cards; total = cards.count }
    private func next() { queue.removeFirst(); showsAnswer = false }

    private func name(_ g: StudyGrade) -> String {
        switch g {
        case .again: return L10n.t("Again", "Otra vez")
        case .hard: return L10n.t("Hard", "Difícil")
        case .good: return L10n.t("Good", "Bien")
        case .easy: return L10n.t("Easy", "Fácil")
        }
    }
}

struct QuizSheet: View {
    @ObservedObject var study: StudyStore
    let cls: ClassFolder
    @State private var questions: [QuizQuestion] = []
    @State private var at = 0
    @State private var chosen: String?
    @State private var missed: [StudyCard] = []

    var body: some View {
        StudySheet(title: L10n.t("Practice exam", "Examen de práctica"), detail: at < questions.count ? "\(at + 1) / \(questions.count)" : "") {
            if at < questions.count {
                let q = questions[at]
                Text(q.card.question).font(DMFont.demi(17)).foregroundStyle(DMTheme.textPrimary)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(q.options, id: \.self) { option in
                            Button { choose(option, q) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Image(systemName: icon(option, q)).foregroundStyle(color(option, q))
                                    Text(option).font(DMFont.regular(14)).foregroundStyle(DMTheme.textPrimary).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(chosen != nil && option == q.card.answer ? DMTheme.success : DMTheme.borderStrong))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(chosen != nil)
                            .accessibilityValue(chosen == nil ? "" : option == q.card.answer ? L10n.t("Correct answer", "Respuesta correcta") : option == chosen ? L10n.t("Your answer, wrong", "Tu respuesta, incorrecta") : "")
                        }
                        if chosen != nil { SourceLine(card: q.card, cls: cls).padding(.top, 6) }
                    }
                }
                HStack {
                    Spacer()
                    Button(L10n.t("Next", "Siguiente")) { at += 1; chosen = nil }
                        .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue)
                        .keyboardShortcut(.defaultAction).disabled(chosen == nil)
                }
            } else {
                Text(L10n.t("\(questions.count - missed.count) of \(questions.count) right", "\(questions.count - missed.count) de \(questions.count) correctas"))
                    .font(DMFont.demi(21)).foregroundStyle(DMTheme.textPrimary)
                if !missed.isEmpty {
                    Text(L10n.t("The ones you missed come back in your next review:", "Las que fallaste vuelven en tu próximo repaso:")).font(DMFont.regular(13)).foregroundStyle(DMTheme.textSecondary)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(missed) { card in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(card.question).font(DMFont.medium(13)).foregroundStyle(DMTheme.textPrimary)
                                    Text(card.answer).font(DMFont.regular(13)).foregroundStyle(DMTheme.textSecondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                Button(L10n.t("Another exam", "Otro examen"), action: start)
            }
        }
        .onAppear { study.load([cls]); start() }
    }

    private func start() {
        questions = QuizQuestion.make(study.data(cls).cards)
        at = 0
        chosen = nil
        missed = []
    }

    private func choose(_ option: String, _ q: QuizQuestion) {
        chosen = option
        if option != q.card.answer {
            missed.append(q.card)
            study.grade(q.card, .again, in: cls)
        }
    }

    private func icon(_ option: String, _ q: QuizQuestion) -> String {
        guard let chosen else { return "circle" }
        return option == q.card.answer ? "checkmark.circle.fill" : option == chosen ? "xmark.circle.fill" : "circle"
    }
    private func color(_ option: String, _ q: QuizQuestion) -> Color {
        guard let chosen else { return DMTheme.textMuted }
        return option == q.card.answer ? DMTheme.success : option == chosen ? DMTheme.danger : DMTheme.textMuted
    }
}

struct StudyPlanSheet: View {
    @ObservedObject var study: StudyStore
    let cls: ClassFolder
    @State private var exam = Calendar.current.date(byAdding: .day, value: 14, to: Date()) ?? Date()
    @State private var minutes = 45

    var body: some View {
        StudySheet(title: L10n.t("Study plan", "Plan de estudio")) {
            HStack(spacing: 16) {
                DatePicker(L10n.t("Exam", "Examen"), selection: $exam, in: (Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date())..., displayedComponents: .date)
                    .fixedSize()
                    .environment(\.locale, L10n.locale)
                Stepper(L10n.t("\(minutes) min a day", "\(minutes) min al día"), value: $minutes, in: 15...240, step: 15).fixedSize()
                Spacer()
                Button(study.data(cls).plan == nil ? L10n.t("Make plan", "Crear plan") : L10n.t("Make again", "Rehacer")) {
                    let plan = StudyPlanner.make(materials: cls.materials, exam: exam, minutesPerDay: minutes)
                    if let plan { study.update(cls) { $0.plan = plan } }
                }
                .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue)
            }
            if let plan = study.data(cls).plan {
                if plan.neededPerDay > plan.minutesPerDay {
                    Text(L10n.t("It does not fit in \(plan.minutesPerDay) min: reading everything takes about \(plan.neededPerDay) min a day.",
                                "No cabe en \(plan.minutesPerDay) min: leerlo todo toma unos \(plan.neededPerDay) min al día."))
                        .font(DMFont.medium(12.5)).foregroundStyle(DMTheme.warning)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(plan.days) { day in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(L10n.locale)))
                                    .font(DMFont.medium(12.5)).foregroundStyle(Calendar.current.isDateInToday(day.date) ? DMTheme.accentBlue : DMTheme.textSecondary)
                                ForEach(day.items) { PlanItemRow(study: study, cls: cls, item: $0) }
                            }
                        }
                    }
                }
            } else {
                Text(L10n.t("It divides the reading of this class among the days you have and leaves the last ones for review. It is calculated on this Mac, from the length of each document.",
                            "Reparte la lectura de esta clase entre los días que tienes y deja los últimos para repasar. Se calcula en esta Mac, con el largo de cada documento."))
                    .font(DMFont.regular(13)).foregroundStyle(DMTheme.textSecondary)
            }
        }
        .onAppear {
            study.load([cls])
            if let plan = study.data(cls).plan { exam = max(plan.exam, exam.addingTimeInterval(-13 * 86_400)); minutes = plan.minutesPerDay }
        }
    }
}

private struct EssaySheet: View {
    @ObservedObject var store: AgentStore
    let cls: ClassFolder
    @State private var essay: URL?
    @State private var rubricFile: URL?
    @State private var rubric = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        StudySheet(title: L10n.t("Review an essay", "Revisar un ensayo")) {
            file(L10n.t("Your essay", "Tu ensayo"), $essay)
            file(L10n.t("Rubric (file)", "Rúbrica (archivo)"), $rubricFile)
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Or paste the rubric", "O pega la rúbrica")).font(DMFont.medium(13)).foregroundStyle(DMTheme.textPrimary)
                TextEditor(text: $rubric)
                    .font(DMFont.regular(13)).scrollContentBackground(.hidden).padding(6)
                    .background(DMTheme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DMTheme.borderStrong))
            }
            HStack {
                Text(L10n.t("It tells you what to improve. It does not write it for you.", "Te dice qué mejorar. No lo escribe por ti.")).font(DMFont.regular(12)).foregroundStyle(DMTheme.textMuted)
                Spacer()
                Button(L10n.t("Review", "Revisar")) {
                    guard let essay else { return }
                    dismiss()
                    store.startStudyChat(cls, prompt: StudyPrompts.essay(rubric: rubric), files: [essay] + (rubricFile.map { [$0] } ?? []))
                }
                .buttonStyle(.borderedProminent).tint(DMTheme.actionBlue)
                .keyboardShortcut(.defaultAction)
                .disabled(essay == nil || (rubricFile == nil && rubric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }
    }

    private func file(_ title: String, _ url: Binding<URL?>) -> some View {
        HStack {
            Text(title).font(DMFont.medium(13)).foregroundStyle(DMTheme.textPrimary)
            Spacer()
            Text(url.wrappedValue?.lastPathComponent ?? "").font(DMFont.regular(12.5)).foregroundStyle(DMTheme.textSecondary).lineLimit(1)
            Button(L10n.t("Choose…", "Elegir…")) {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = false
                if panel.runModal() == .OK { url.wrappedValue = panel.url }
            }
            .accessibilityLabel(L10n.t("Choose: ", "Elegir: ") + title)
        }
    }
}
