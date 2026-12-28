import SwiftUI
import UIKit

struct BehaviorJournalView: View {
    let log: RunLog
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var day: Date
    @State private var zone = TimeZone.current
    @State private var journal: BehaviorJournal?
    @State private var rows: [HabitRow] = []
    @State private var calendarOpen = false
    @State private var editing: QuestionDraft?
    @State private var discard = false
    @State private var failed = false

    init(log: RunLog, initialDate: Date) {
        self.log = log
        _day = State(initialValue: Calendar.current.startOfDay(for: min(initialDate, .now)))
    }

    private var changed: Bool { rows.contains(where: \.changed) }

    var body: some View {
        NavigationStack {
            Group {
                if let journal {
                    Form {
                        daySection(journal)
                        Section {
                            ForEach($rows) { $row in
                                let current = journal.questions.first { $0.id == row.question.id }
                                HabitControl(row: $row, current: current, locked: changed) {
                                    editing = QuestionDraft(current)
                                }
                            }
                            Button("Add a question", systemImage: "plus") { editing = QuestionDraft(nil) }
                                .disabled(changed)
                        } footer: {
                            Text("Skipping a question clears its answer for this day when you save.")
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .scrollContentBackground(.hidden)
                    .background { LifeBackdrop() }
                } else {
                    ContentUnavailableView("Journal unavailable", systemImage: "lock",
                        description: Text("Unlock this iPhone and reopen the journal."))
                }
            }
            .navigationTitle("Habit journal")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $calendarOpen) {
                if let journal { calendar(journal) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(changed ? "Cancel" : "Done") {
                        if changed { discard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard this day’s changes?", isPresented: $discard, titleVisibility: .visible) {
                        Button("Discard changes", role: .destructive) { dismiss() }
                    }
                }
                if changed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save", action: saveDay).disabled(rows.contains(where: \.invalid))
                    }
                }
            }
            .alert("Couldn’t save. Your changes are still here. Check the date and try again or reopen the journal.",
                   isPresented: $failed) {}
            .sheet(item: $editing) { draft in
                QuestionEditor(draft: draft, save: saveQuestion)
            }
        }
        .onAppear {
            if journal == nil, let loaded = try? log.journal() { show(day, in: loaded) }
        }
        .interactiveDismissDisabled(changed)
        .environment(\.timeZone, zone)
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
    }

    private func daySection(_ book: BehaviorJournal) -> some View {
        Section {
            Button { calendarOpen = true } label: {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "calendar").font(.title2).accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(day, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
                            .font(.headline).foregroundStyle(.primary)
                        Text("\(rows.filter { $0.yes != nil }.count) of \(rows.count) answered")
                            .font(.subheadline).foregroundStyle(Palette.sleep)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").accessibilityHidden(true)
                }
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Review the calendar and saved days")
            .accessibilityIdentifier("journal.calendar")
            let controls = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            controls {
                if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date.now) {
                    Button("Yesterday") { show(yesterday, in: book) }
                        .frame(minHeight: 44)
                        .disabled(Calendar.current.isDateInYesterday(day))
                }
                if !typeSize.isAccessibilitySize { Spacer() }
                Button("Today") { show(.now, in: book) }
                    .frame(minHeight: 44)
                    .disabled(Calendar.current.isDateInToday(day))
            }
            .buttonStyle(.borderless)
        } footer: {
            Text(changed ? "Save or discard changes before switching days or editing questions."
                 : "Choose the day the habit happened. Your answers stay on this iPhone.")
        }
        .listRowBackground(Palette.forest)
        .disabled(changed)
    }

    private func calendar(_ book: BehaviorJournal) -> some View {
        let dates = book.loggedDays.filter { $0 <= .now }
        return List {
            Section {
                MarkedDayCalendar(day: day, logged: Set(dates)) { show($0, in: book) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Palette.forest)
            } footer: {
                Text("A dot marks a day with saved answers.")
            }
            if !dates.isEmpty {
                Section("Saved days") {
                    ForEach(dates, id: \.self) { date in
                        Button { show(date, in: book) } label: { Text(date, style: .date) }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { LifeBackdrop() }
        .listStyle(.plain)
        .navigationTitle("Journal calendar")
    }

    private func show(_ date: Date, in book: BehaviorJournal) {
        let selected = Calendar.current.startOfDay(for: date)
        guard zone == .current, selected <= .now else { failed = true; return }
        day = selected
        journal = book
        rows = book.questions(on: selected).map { HabitRow($0, saved: book.answer(for: $0, on: selected)) }
        calendarOpen = false
    }

    private func saveDay() {
        guard let journal, !rows.contains(where: \.invalid) else { return }
        do {
            var copy = journal
            for row in rows where row.changed {
                try copy.set(row.yes.map { .init(yes: $0, amount: $0 ? row.amount : nil) }, for: row.question, on: day)
            }
            try commit(copy, replacing: journal)
        } catch { failed = true }
    }

    private func saveQuestion(_ draft: QuestionDraft, archive: Bool) throws {
        guard let journal, !changed else { throw BehaviorJournal.Failure.stale }
        var copy = journal
        if archive, let original = draft.original {
            try copy.archive(original)
        } else {
            let unit = draft.unit.trimmingCharacters(in: .whitespacesAndNewlines)
            try copy.define(prompt: draft.prompt, unit: unit, requiresAmount: !unit.isEmpty && draft.required,
                            replacing: draft.original)
        }
        try commit(copy, replacing: journal)
    }

    private func commit(_ copy: BehaviorJournal, replacing original: BehaviorJournal) throws {
        guard phase == .active, zone == .current else { throw BehaviorJournal.Failure.stale }
        try log.saveJournal(copy, replacing: original)
        show(day, in: copy)
    }
}

private struct HabitRow: Identifiable {
    let question: BehaviorJournal.Question
    let saved: BehaviorJournal.Answer?
    let originalAmount: String
    var yes: Bool?
    var text: String
    var id: UUID { question.id }

    init(_ question: BehaviorJournal.Question, saved: BehaviorJournal.Answer?) {
        self.question = question
        self.saved = saved
        yes = saved?.yes
        originalAmount = saved?.amount?.formatted(.number.grouping(.never).precision(.significantDigits(1...17))) ?? ""
        text = originalAmount
    }

    var changed: Bool { yes != saved?.yes || (yes == true && text != originalAmount) }
    var invalid: Bool { yes == true && (question.requiresAmount || !text.isEmpty) && amount == nil }

    // Keep unparseable input visible. A failed conversion must never save a previous number or silently clear it.
    var amount: Double? {
        if text == originalAmount { return saved?.amount }
        let parts = text.components(separatedBy: Locale.current.decimalSeparator ?? ".")
        guard parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains) })
        else { return nil }
        let number = parts.map { $0.compactMap(\.wholeNumberValue).map(String.init).joined() }.joined(separator: ".")
        guard let value = Double(number), value > 0, value <= 1_000_000 else { return nil }
        return value
    }
}

private struct HabitControl: View {
    @Binding var row: HabitRow
    let current: BehaviorJournal.Question?
    let locked: Bool
    let edit: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(row.question.prompt).font(.headline)
                Spacer()
                if let current {
                    Button(action: edit) {
                        Image(systemName: "pencil").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).disabled(locked)
                    .accessibilityLabel("Edit current question, \(current.prompt)")
                }
            }
            if current != row.question {
                Text(current == nil ? "Archived question" : "Saved version · \(row.question.revision)")
                    .font(.caption).foregroundStyle(Palette.sleep)
            }
            let picker = Picker(row.question.prompt, selection: $row.yes) {
                Text("Skip").tag(nil as Bool?)
                Text("No").tag(false as Bool?)
                Text("Yes").tag(true as Bool?)
            }
            .labelsHidden()
            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
            if let unit = row.question.unit, row.yes == true {
                TextField(row.question.requiresAmount ? "Amount" : "Amount (optional)", text: $row.text)
                    .keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Amount in \(unit) for \(row.question.prompt)")
                Text(row.invalid ? "Enter a positive amount up to 1,000,000 \(unit)." : unit)
                    .font(.footnote).foregroundStyle(row.invalid ? Color.orange : .secondary)
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(Palette.forest)
    }
}

private struct QuestionDraft: Identifiable {
    let id = UUID()
    let original: BehaviorJournal.Question?
    var prompt, unit: String
    var required: Bool

    var changed: Bool {
        let label = unit.trimmingCharacters(in: .whitespacesAndNewlines)
        return prompt.trimmingCharacters(in: .whitespacesAndNewlines) != (original?.prompt ?? "")
            || label != (original?.unit ?? "") || (!label.isEmpty && required) != (original?.requiresAmount ?? false)
    }

    init(_ original: BehaviorJournal.Question?) {
        self.original = original
        prompt = original?.prompt ?? ""
        unit = original?.unit ?? ""
        required = original?.requiresAmount ?? false
    }
}

private struct QuestionEditor: View {
    @State var draft: QuestionDraft
    let save: (QuestionDraft, Bool) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var archive = false
    @State private var issue = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") {
                    TextField("What do you want to track?", text: $draft.prompt, axis: .vertical)
                    TextField("Optional unit, e.g. minutes", text: $draft.unit)
                        .textInputAutocapitalization(.never)
                    if !draft.unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Toggle("Require an amount for Yes", isOn: $draft.required).tint(Palette.green)
                    }
                }
                Section {
                    Text("Leave the unit blank for a yes or no question. Saved answers keep their original question and unit.")
                        .foregroundStyle(.secondary)
                    if draft.original != nil {
                        Button("Archive question", role: .destructive) { archive = true }
                            .confirmationDialog("Remove from unanswered days?", isPresented: $archive, titleVisibility: .visible) {
                                Button("Archive", role: .destructive) { apply(archive: true) }
                            }
                    }
                }
                if !issue.isEmpty { Text(issue).foregroundStyle(.orange) }
            }
            .scrollContentBackground(.hidden)
            .background { LifeBackdrop() }
            .navigationTitle(draft.original == nil ? "New question" : "Edit question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { apply(archive: false) }.disabled(!draft.changed)
                }
            }
        }
        .interactiveDismissDisabled()
        .privacySensitive()
        .opacity(phase == .active ? 1 : 0)
        .accessibilityHidden(phase != .active)
    }

    private func apply(archive: Bool) {
        do {
            try save(draft, archive)
            dismiss()
        } catch BehaviorJournal.Failure.duplicate {
            issue = "This question has already been used."
        } catch BehaviorJournal.Failure.invalid {
            issue = "Use 1–100 characters for the question and up to 20 for the unit. Keep each on one line."
        } catch {
            issue = "Couldn’t save. Check that the iPhone is unlocked or reopen the journal."
        }
    }
}

struct MarkedDayCalendar: UIViewRepresentable {
    let day: Date
    let logged: Set<Date>
    let select: (Date) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICalendarView {
        let view = UICalendarView()
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.calendar = .current
        view.availableDateRange = DateInterval(start: view.availableDateRange.start, end: .now)
        view.delegate = context.coordinator
        let selection = UICalendarSelectionSingleDate(delegate: context.coordinator)
        view.selectionBehavior = selection
        let date = view.calendar.dateComponents([.year, .month, .day], from: day)
        view.setVisibleDateComponents(date, animated: false)
        selection.setSelected(date, animated: false)
        return view
    }

    func updateUIView(_ uiView: UICalendarView, context: Context) {
        let changed = logged.symmetricDifference(context.coordinator.parent.logged)
        context.coordinator.parent = self
        if !changed.isEmpty {
            uiView.reloadDecorations(forDateComponents: changed.map {
                uiView.calendar.dateComponents([.year, .month, .day], from: $0)
            }, animated: false)
        }
    }

    @MainActor final class Coordinator: NSObject, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate {
        var parent: MarkedDayCalendar
        init(_ parent: MarkedDayCalendar) { self.parent = parent }

        func calendarView(_ calendarView: UICalendarView, decorationFor dateComponents: DateComponents) -> UICalendarView.Decoration? {
            guard let date = calendarView.calendar.date(from: dateComponents),
                  parent.logged.contains(calendarView.calendar.startOfDay(for: date)) else { return nil }
            return .default(color: UIColor(Palette.action), size: .medium)
        }

        func dateSelection(_ selection: UICalendarSelectionSingleDate, didSelectDate dateComponents: DateComponents?) {
            if let dateComponents, let date = Calendar.current.date(from: dateComponents) { parent.select(date) }
        }
    }
}
