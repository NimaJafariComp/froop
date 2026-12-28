import SwiftUI

struct DayReview {
    struct Event: Identifiable {
        let id: Date
        let title: String
        let symbol: String
        let source: String
        let duration: TimeInterval?
    }
    var events: [Event] = []
    var bedtime: Date?
    var workoutDays: Int?
    var suggested: Date?

    #if DEBUG && targetEnvironment(simulator)
    static func example(_ context: FeatureContext) -> Self {
        func time(_ hour: Int, _ minute: Int = 0) -> Date {
            Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: context.day) ?? context.day
        }
        guard context.sample else { return Self() }
        return Self(events: [
            Event(id: time(6), title: "Wake up", symbol: "moon.fill", source: "Sleep review", duration: context.stages?.asleep),
            Event(id: time(8, 15), title: "Check-in", symbol: "book.closed", source: "Journal", duration: nil),
            Event(id: time(16, 30), title: "Walk", symbol: "figure.walk", source: "Workout timer", duration: 1800)
        ], bedtime: time(22, 30), workoutDays: context.gaps ? nil : 3, suggested: time(16, 30))
    }
    #endif
}

struct TodayFeatures: View {
    let context: FeatureContext
    var review = DayReview()
    @State private var showCoach = false

    var body: some View {
        #if DEBUG && targetEnvironment(simulator)
        let day = context.sample ? DayReview.example(context) : review
        #else
        let day = review
        #endif
        VStack(alignment: .leading, spacing: 4) {
            Text("Check in").lifeCaption().foregroundStyle(Palette.action)
            FeatureRow(65, "Journal by voice or text", "text.bubble", "Review answers before adding them") {
                FeaturePage("Journal entry", context: context) { JournalTranscript() }
            }
            FeatureRow(66, "Nutrition", "fork.knife", "Meals, amounts and sources") {
                FeaturePage("Nutrition", context: context) { MealReview() }
            }
            FeatureRow(69, "Coach", "bubble.left.and.bubble.right", "Ask about the day") {
                FeaturePage("Coach", context: context) {
                    if !context.sample {
                        Button("Ask Froop Coach", systemImage: "sparkles") { showCoach = true }
                            .sheet(isPresented: $showCoach) { CoachView() }
                    }
                    CheckIn(day: day)
                }
            }
            Divider()
            Text("Plan & reflect").lifeCaption().foregroundStyle(Palette.action).padding(.top, 12)
            FeatureRow(68, "Weekly plan", "calendar", "Set a workout goal") {
                FeaturePage("Weekly plan", context: context) { WeekGoal(day: context.day, completed: day.workoutDays) }
            }
            FeatureRow(107, "Daily outlook", "sunrise", "Plan an activity and match a session") {
                FeaturePage("Daily outlook", context: context) { Commitment(date: context.day, day: day) }
            }
            FeatureRow(109, "Day in review", "moon.stars", "Revisit your day and reflect") {
                FeaturePage("Day in review", context: context) { EveningReview(day: day) }
            }
        }
    }
}

private struct JournalTranscript: View {
    @State private var text = ""
    @State private var answers: [String: String] = [:]
    @State private var reviewed = false

    var body: some View {
        Label("What did you do today?", systemImage: "text.bubble").font(.headline)
        TextField("Type or use keyboard dictation", text: $text, axis: .vertical)
            .lineLimit(4...8).precisionPanel()
            .onChange(of: text) { _, _ in answers.removeAll(); reviewed = false }
        Text("Mention coffee, alcohol, reading or exercise. Review each match, including anything you didn’t do.")
            .font(.footnote).foregroundStyle(Palette.secondaryText)
        let matches = ["Coffee", "Alcohol", "Reading", "Exercise"].filter { text.localizedCaseInsensitiveContains($0) }
        if !matches.isEmpty {
            ForEach(matches, id: \.self) { item in
                Text(item).font(.headline)
                Picker(item, selection: Binding(get: { answers[item] ?? "Skip" }, set: { answers[item] = $0; reviewed = false })) {
                    ForEach(["Skip", "Yes", "No"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
            }
            Button("Review answers") { reviewed = true }.buttonStyle(.bordered)
            if reviewed {
                VStack(spacing: 12) {
                    ForEach(matches, id: \.self) { item in LabeledContent(item, value: answers[item] ?? "Skip") }
                }.precisionPanel()
            }
        } else if !text.isEmpty {
            Text("No questions matched. You can answer directly in Habit journal.").font(.subheadline)
        }
    }
}

private struct MealReview: View {
    private struct Entry: Identifiable {
        let id = UUID()
        let name: String
        let meal: String
        let kcal: Int
        let protein: Int
    }
    @State private var entries: [Entry] = []
    @State private var meal = "Breakfast"
    @State private var name = ""
    @State private var energy = ""
    @State private var protein = ""
    @State private var duplicate: Entry?

    var body: some View {
        if !entries.isEmpty {
            HStack {
                PrecisionValue(value: String(entries.reduce(0) { $0 + $1.kcal }), unit: "kcal", size: 30)
                Spacer()
                PrecisionValue(value: String(entries.reduce(0) { $0 + $1.protein }), unit: "g protein", size: 24)
            }.precisionPanel()
        }
        Text("Partial diary · Manual entries only").font(.footnote).foregroundStyle(Palette.secondaryText)
        Picker("Meal", selection: $meal) {
            ForEach(["Breakfast","Lunch","Dinner","Snack"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented)
        VStack(spacing: 14) {
            TextField("Food or drink", text: $name)
            Divider()
            TextField("Energy in kcal", text: $energy).keyboardType(.numberPad)
            Divider()
            TextField("Protein in grams", text: $protein).keyboardType(.numberPad)
        }.precisionPanel()
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let kcal = Int(energy) ?? -1
        let grams = Int(protein) ?? -1
        Button("Add to preview", systemImage: "plus") {
            let item = Entry(name: clean, meal: meal, kcal: kcal, protein: grams)
            if entries.contains(where: { $0.name.caseInsensitiveCompare(clean) == .orderedSame && $0.meal == meal }) {
                duplicate = item
            } else { add(item) }
        }
        .buttonStyle(.bordered)
        .disabled(clean.isEmpty || !(0...100000).contains(kcal) || !(0...10000).contains(grams))
        .confirmationDialog("Already in this meal. Add another serving?", isPresented: Binding(get: { duplicate != nil }, set: { if !$0 { duplicate = nil } }), presenting: duplicate) { item in
            Button("Add another serving") { add(item) }
            Button("Cancel", role: .cancel) {}
        }
        ForEach(entries) { item in
            HStack {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).font(.headline)
                    Text("\(item.meal) · \(item.kcal) kcal · \(item.protein) g protein").font(.footnote)
                }
                Spacer()
                Button("Remove", systemImage: "minus.circle") { entries.removeAll { $0.id == item.id } }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }.precisionPanel()
        }
    }

    private func add(_ item: Entry) {
        entries.append(item)
        name = ""
        energy = ""
        protein = ""
    }
}

private struct CheckIn: View {
    let day: DayReview
    @State private var topic = "Activity"

    var body: some View {
        Label("What would you like to review?", systemImage: "sparkles").font(.title3.bold())
        Picker("Check-in", selection: $topic) {
            ForEach(["Activity", "Bedtime", "Coverage"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented)
        VStack(alignment: .leading, spacing: 12) {
            if topic == "Bedtime" {
                Text(day.bedtime.map { "Your plan puts bedtime at \($0.formatted(date: .omitted, time: .shortened))." }
                     ?? "Choose a wake time and a time-in-bed goal under Tonight’s plan.")
                Text("Source · Sleep plan")
            } else if topic == "Activity" {
                Text(day.workoutDays.map { "You have workouts on \($0) days this week. Review their duration in Activity." }
                     ?? "I don’t have a full week to compare. Open Activity to review your saved sessions.")
                Text("Source · Activity history")
            } else {
                Text("Check the gaps in Band data before comparing two days. A blank period can mean the connection dropped.")
                Text("Source · Recording guide")
            }
        }.font(.subheadline).precisionPanel()
    }
}

private struct WeekGoal: View {
    let day: Date
    let completed: Int?
    @State private var target = 4

    var body: some View {
        if let week = Calendar.current.dateInterval(of: .weekOfYear, for: day),
           let count = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: day), to: week.end).day {
            Text("\(count) days left including the selected day").font(.subheadline).foregroundStyle(Palette.secondaryText)
        }
        VStack(alignment: .leading, spacing: 14) {
            Label("Workout days", systemImage: "figure.run").font(.headline)
            PrecisionValue(value: completed.map(String.init) ?? "—", unit: "of \(target) days", size: 38)
            HStack(spacing: 6) {
                ForEach(0..<target, id: \.self) { index in
                    Capsule().fill(index < (completed ?? 0) ? Palette.action : Palette.upper).frame(height: 8)
                }
            }
            Text(completed.map { $0 >= target ? "Goal reached" : "\(target - $0) more workout days to reach your goal." }
                 ?? "Weekly history is incomplete. Progress is unknown.").font(.subheadline)
        }.precisionPanel()
        Stepper("Weekly goal · \(target) days", value: $target, in: 1...7)
        Text("To save a workout goal, use Customize Today.").font(.footnote).foregroundStyle(Palette.secondaryText)
    }
}

private struct Commitment: View {
    let date: Date
    let day: DayReview
    @State private var chosen: Date?
    @State private var activity = "Walk"
    @State private var planned = false
    @State private var linked = false

    var body: some View {
        let suggested = day.suggested ?? Calendar.current.date(bySettingHour: 17, minute: 0, second: 0, of: date) ?? date
        let start = chosen ?? suggested
        Text(day.suggested == nil ? "Choose a time that works for you." : "Suggested window · 30 minutes").font(.headline)
        VStack(spacing: 12) {
            Picker("Activity", selection: $activity) { ForEach(["Walk", "Run", "Ride", "Strength"], id: \.self) { Text($0) } }
                .pickerStyle(.segmented)
            DatePicker("Start", selection: Binding(get: { start }, set: { chosen = $0 }), displayedComponents: .hourAndMinute)
        }.precisionPanel().disabled(planned)
        Button(planned ? "Edit commitment" : "Plan this activity") { planned.toggle(); linked = false }.buttonStyle(.bordered)
        if planned {
            if let session = day.events.first(where: { $0.title == activity && $0.duration != nil && abs($0.id.timeIntervalSince(start)) <= 1800 }) {
                Toggle("Match \(session.title) at \(session.id.formatted(date: .omitted, time: .shortened))", isOn: $linked)
                if linked { Label("Complete · Matched session", systemImage: "checkmark.circle.fill").foregroundStyle(Palette.action) }
            } else { Text("No matching workout. The commitment stays open.").font(.subheadline) }
        }
    }
}

private struct EveningReview: View {
    let day: DayReview
    @State private var reflection = ""

    var body: some View {
        if day.events.isEmpty {
            Text("No events to recap. A missing recording doesn’t mean you were inactive.").font(.subheadline)
        }
        ForEach(day.events) { event in
            DisclosureGroup {
                LabeledContent("Source", value: event.source)
                if let duration = event.duration { LabeledContent("Duration", value: NightWindow.displayTime(duration)) }
            } label: {
                Label(event.title, systemImage: event.symbol).font(.headline)
                Spacer()
                Text(event.id, format: .dateTime.hour().minute()).monospacedDigit()
            }.precisionPanel()
        }
        if let target = day.bedtime {
            LabeledContent("Planned bedtime", value: target.formatted(date: .omitted, time: .shortened))
                .foregroundStyle(Palette.sleep)
        }
        Text("Evening reflection").font(.headline)
        TextField("What helped today?", text: $reflection, axis: .vertical).lineLimit(3...6).precisionPanel()
    }
}
