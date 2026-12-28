import SwiftUI
import SafariServices

@MainActor @Observable
final class CoachSession {
    struct Turn: Identifiable {
        let id = UUID()
        let question, reply: String
    }
    struct Browser: Identifiable {
        let id = UUID()
        let url: URL
    }
    @ObservationIgnored private let account = CoachAccount()
    @ObservationIgnored private let callback = CoachCallback()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var opened = false

    private(set) var connected = false
    private(set) var accountName: String?
    private(set) var turns = [Turn]()
    private(set) var briefing: String?
    private(set) var briefingDate: Date?
    private(set) var busy = false
    private(set) var pending = ""
    private(set) var failure: String?
    private(set) var preview: String?
    var browser: Browser?
    var welcome = false
    var automatic = UserDefaults.standard.bool(forKey: "coach.auto") {
        didSet { UserDefaults.standard.set(automatic, forKey: "coach.auto") }
    }
    var journal = UserDefaults.standard.bool(forKey: "coach.habits") {
        didSet {
            UserDefaults.standard.set(journal, forKey: "coach.habits")
            if oldValue != journal { clear() }
        }
    }
    var days = 7 { didSet { if oldValue != days { clear() } } }
    var endDay: Date? { didSet { if oldValue != endDay { clear() } } }
    var preference = ""

    init() { restore() }
    private func restore() {
        connected = account.connected
        accountName = connected ? account.label : nil
    }

    func unlocked(_ receiver: Receiver) {
        restore()
        if !opened { foreground(receiver) }
    }

    func foreground(_ receiver: Receiver) {
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        guard !opened else { return }
        opened = true
        restore()
        if let date = briefingDate, !Calendar.current.isDateInToday(date) { briefing = nil; briefingDate = nil }
        guard automatic, connected, !busy, permitted(receiver) else { return }
        ask(receiver, daily: true)
    }

    private func permitted(_ receiver: Receiver) -> Bool {
        UIApplication.shared.applicationState == .active && UIApplication.shared.isProtectedDataAvailable &&
        !receiver.relaying && !FeatureContext(day: .now).sample &&
        (try? HomeLayout.read(from: RunLog()).hideMetrics) == false
    }

    func background() {
        opened = false
        cancel()
        preview = nil
    }

    func cancel() {
        generation = UUID()
        work?.cancel()
        work = nil
        callback.stop()
        if browser != nil { account.cancel() }
        browser = nil
        busy = false
        pending = ""
    }

    func clear() {
        cancel()
        turns = []
        failure = nil
        preview = nil
        briefing = nil
        briefingDate = nil
    }

    func signIn() {
        guard !busy else { return }
        clear()
        busy = true
        let attempt = generation
        do {
            try callback.start { [weak self] redirect in
                guard let self, self.generation == attempt else { return nil }
                do {
                    let url = try self.account.begin(redirect: redirect)
                    self.browser = Browser(url: url)
                    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "state" }?.value
                } catch { self.failure = error.localizedDescription; return nil }
            } completed: { [weak self] url in
                guard let self, self.generation == attempt else { return }
                self.browser = nil
                guard let url else {
                    self.failure = self.failure ?? "Sign-in expired. Please try again."
                    self.cancel()
                    return
                }
                self.work = Task {
                    do {
                        try await self.account.finish(callback: url)
                        guard self.generation == attempt else { return }
                        self.restore()
                        self.welcome = !UserDefaults.standard.bool(forKey: "coach.welcomed")
                    } catch {
                        guard self.generation == attempt else { return }
                        self.failure = (error as? CoachAccount.Failure)?.localizedDescription ?? "Couldn’t finish sign-in."
                    }
                    self.busy = false
                }
            }
        } catch { cancel(); failure = "Couldn’t open sign-in on this iPhone." }
    }

    func signOut() {
        clear()
        automatic = false
        journal = false
        preference = ""
        busy = true
        let attempt = generation
        work = Task {
            do { try await account.signOut() }
            catch {
                guard generation == attempt else { return }
                failure = (error as? CoachAccount.Failure)?.localizedDescription ?? "Check access in ChatGPT settings."
            }
            guard generation == attempt else { return }
            restore()
            busy = false
        }
    }

    func ask(_ receiver: Receiver, text: String = "", daily: Bool = false, previewOnly: Bool = false) {
        guard !busy, connected || previewOnly else { return }
        guard permitted(receiver) else {
            failure = "Unlock your iPhone and show metrics on Today to use Coach."
            return
        }
        let question = daily ? "Give me a short daily briefing for today in at most 80 words. What stands out, what is uncertain, and what is one useful next step?" : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard previewOnly || !question.isEmpty else { return }
        failure = nil
        preview = nil
        busy = true
        pending = previewOnly ? "" : daily ? "Preparing today’s briefing" : question
        let attempt = generation
        let include = journal
        let goal = preference.trimmingCharacters(in: .whitespacesAndNewlines)
        let ending = daily ? nil : endDay
        let span = daily ? 7 : days
        work = Task {
            defer { if generation == attempt { busy = false; pending = "" } }
            do {
                var facts = try await CoachContext.read(receiver: receiver, days: span, includeJournal: include, ending: ending, query: daily || question.isEmpty ? "today sleep recovery strain workout heart peak" : question)
                if !goal.isEmpty { facts += "\nCoaching preference: " + String(goal.prefix(500)) }
                guard generation == attempt, permitted(receiver), journal == include else { return }
                if previewOnly { preview = facts; return }
                let token = try await account.token()
                guard generation == attempt, permitted(receiver), journal == include else { return }
                var history: [(role: String, text: String)] = []
                if !daily {
                    if let briefing, ending == nil { history.append(("assistant", briefing)) }
                    for turn in turns.suffix(5) {
                        history.append(("user", turn.question))
                        history.append(("assistant", turn.reply))
                    }
                }
                let answer: String
                do {
                    answer = try await CoachTransport.answer(token: token, context: facts, history: history, question: question)
                } catch CoachTransport.Failure.signIn {
                    guard generation == attempt, permitted(receiver), journal == include else { return }
                    let fresh = try await account.token(rejected: token)
                    guard generation == attempt, permitted(receiver), journal == include else { return }
                    answer = try await CoachTransport.answer(token: fresh, context: facts, history: history, question: question)
                }
                guard generation == attempt, permitted(receiver) else { return }
                if daily { briefing = answer; briefingDate = .now }
                else { turns.append(Turn(question: question, reply: answer)) }
            } catch {
                guard generation == attempt, !Task.isCancelled else { return }
                if let problem = error as? CoachTransport.Failure {
                    failure = problem.localizedDescription
                    if [.usageLimit, .planUnavailable, .signIn].contains(problem) { automatic = false }
                } else if let problem = error as? CoachAccount.Failure {
                    if problem == .reconnect || problem == .denied {
                        automatic = false
                        connected = false
                    }
                    failure = problem.localizedDescription
                } else { failure = "Couldn’t prepare your readings. Check your recording and try again." }
            }
        }
    }
}

private struct CoachBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

struct CoachTodayCard: View {
    @Environment(CoachSession.self) private var coach
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                CoachMark(engaged: coach.busy)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Froop Coach").font(.headline)
                        Spacer()
                        if coach.busy { ProgressView() }
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    if let date = coach.briefingDate, Calendar.current.isDateInToday(date), let summary = coach.briefing {
                        Text(summary).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        Text("Updated " + date.formatted(date: .omitted, time: .shortened) + " · Ask a follow-up").font(.caption)
                            .foregroundStyle(Palette.secondaryText)
                    } else {
                        Text(coach.failure ?? (coach.connected ? (coach.busy ? "Reviewing your day…" : "Get today’s briefing or ask about your week.") : "Ask about today’s readings."))
                            .foregroundStyle(Palette.secondaryText).font(.subheadline)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .precisionSurface(tint: Palette.sleep)
        }.buttonStyle(.plain).privacySensitive().accessibilityIdentifier("coach.today")
    }
}

struct CoachView: View {
    @Environment(CoachSession.self) private var coach
    @Environment(Receiver.self) private var receiver
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var settings = false
    @State private var confirming = false
    @FocusState private var writing: Bool
    private let usage = URL(string: "https://chatgpt.com/settings/usage")!

    var body: some View {
        @Bindable var session = coach
        VStack(spacing: 0) {
            LifeHeader(title: "Froop Coach", close: { dismiss() })
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
                        if coach.connected { conversation } else { introduction }
                        if let message = coach.failure {
                            Label(message, systemImage: "exclamationmark.circle").font(.callout)
                        }
                        if coach.busy {
                            HStack {
                                ProgressView()
                                Text(coach.pending.isEmpty ? "One moment…" : coach.pending).lineLimit(3)
                                Spacer()
                                Button("Cancel") { coach.cancel() }
                            }
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(20)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: coach.turns.count) { _, _ in reader.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: coach.failure) { _, text in if text != nil { reader.scrollTo("bottom") } }
            }
            if coach.connected { composer }
        }
        .background { LifeBackdrop() }
        .privacySensitive()
        .presentationDetents([.large])
        .sheet(item: Binding(get: { coach.browser }, set: { newValue in
            if newValue == nil && coach.browser != nil { coach.cancel() }
        })) { item in
            CoachBrowser(url: item.url).ignoresSafeArea()
        }
        .alert("You’re using your ChatGPT plan", isPresented: $session.welcome) {
            Button("Got it") { UserDefaults.standard.set(true, forKey: "coach.welcomed") }
        } message: {
            Text("Eligible requests use your plan or available credits. Manage usage in ChatGPT settings. Sending health summaries is optional.")
        }
        .confirmationDialog("Send a summary each time Froop opens?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Enable automatic briefings") {
                coach.automatic = true
                coach.ask(receiver, daily: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each foreground opening uses your ChatGPT plan and sends seven days of summaries, including any enabled habits and coaching preference. Turn this off here anytime.")
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: PrecisionLayout.sectionGap) {
            CoachMark(engaged: coach.busy)
            Text("What stands out today?").font(.title.bold())
            Text("Get a short briefing, compare nights or ask how to plan your next workout.")
            Text("Connect an eligible ChatGPT plan. Your questions and briefings use your plan or available credits. Signing in alone sends no health readings.")
                .foregroundStyle(Palette.secondaryText)
            sharing
            Button { coach.signIn() } label: {
                Text("Continue with ChatGPT").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .background(.black, in: Capsule()).foregroundStyle(.white).overlay(Capsule().stroke(.white.opacity(0.3)))
            }.disabled(coach.busy || receiver.relaying || FeatureContext(day: .now).sample).accessibilityIdentifier("coach.signIn")
            Link("ChatGPT terms of use", destination: URL(string: "https://openai.com/policies/terms-of-use/")!)
            Link("Privacy policy", destination: URL(string: "https://openai.com/policies/privacy-policy/")!)
        }
    }

    private var sharing: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What you share").font(.headline)
            Text("Froop searches recordings on this iPhone. OpenAI gets summaries, matching time ranges and sensor counts, including experimental readings. Chat includes your question and recent replies. Raw waveforms, routes and private journal text stay here.")
            Text("Coach can make mistakes. Use it for general wellness, never diagnosis or treatment.")
            Button("Preview summary on this iPhone") { coach.ask(receiver, text: draft, previewOnly: true) }
                .disabled(coach.busy)
            if let preview = coach.preview { Text(preview).font(.caption).textSelection(.enabled) }
        }.font(.subheadline).precisionPanel()
    }

    @ViewBuilder private var conversation: some View {
        DisclosureGroup("ChatGPT & data sharing", isExpanded: $settings) {
            VStack(alignment: .leading, spacing: 14) {
                if let name = coach.accountName { Text(name).font(.footnote) }
                Toggle("Brief me whenever Froop opens", isOn: Binding(get: { coach.automatic }, set: { enabled in
                    if enabled { confirming = true } else { coach.automatic = false; coach.cancel() }
                }))
                Text("Automatic briefings use seven days through today. Chat can look further back.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
                CoachPreferences()
                sharing
                Button("Clear conversation and briefing") { coach.clear() }
                Button("Sign out of ChatGPT", role: .destructive) { coach.signOut() }
            }.padding(.top, 10)
        }
        if coach.endDay == nil {
            if let text = coach.briefing, let date = coach.briefingDate {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Your briefing", systemImage: "sparkles").font(.headline).foregroundStyle(Palette.action)
                    Text(text).textSelection(.enabled)
                    Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                }.precisionPanel()
            }
            Button(coach.briefing == nil ? "Get today’s briefing" : "Refresh briefing", systemImage: "sun.max") {
                coach.ask(receiver, daily: true)
            }.buttonStyle(.bordered).disabled(coach.busy)
        }
        if coach.turns.isEmpty {
            Text("Ask about your readings").font(.headline)
            ForEach(["How did I sleep?", "What changed in my recovery?", "How hard should I train?"], id: \.self) { topic in
                Button(topic) { draft = topic; writing = true }.frame(minHeight: 44)
            }
        }
        ForEach(coach.turns) { turn in
            Text(turn.question).padding(14).background(Palette.upper, in: RoundedRectangle(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing).textSelection(.enabled)
            Text(turn.reply).textSelection(.enabled)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Using ChatGPT plan")
                Spacer()
                Link("Manage usage", destination: usage)
            }.font(.caption)
            HStack(alignment: .bottom) {
                TextField("Ask about your day", text: $draft, axis: .vertical)
                    .lineLimit(1...5).focused($writing).padding(12)
                    .background(Palette.upper, in: RoundedRectangle(cornerRadius: 20))
                Button {
                    let question = draft
                    coach.ask(receiver, text: question)
                    if coach.busy { draft = ""; writing = false }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.largeTitle).frame(width: 44, height: 44)
                }.accessibilityLabel("Send message").disabled(coach.busy || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(.horizontal, 18).padding(.vertical, 10).background(Palette.forest)
    }
}

struct CoachPreferences: View {
    @Environment(CoachSession.self) private var coach
    var body: some View {
        @Bindable var session = coach
        VStack(alignment: .leading, spacing: 10) {
            Picker("Chat history window", selection: $session.days) {
                ForEach([1, 7, 28], id: \.self) { Text($0 == 1 ? "1 day" : "\($0) days").tag($0) }
            }.pickerStyle(.segmented)
            Toggle("Review earlier dates", isOn: Binding(get: { coach.endDay != nil }, set: {
                coach.endDay = $0 ? Calendar.current.date(byAdding: .day, value: -1, to: .now) : nil
            }))
            if let day = coach.endDay {
                DatePicker("Through", selection: Binding(get: { day }, set: { coach.endDay = $0 }),
                           in: ...Date.now, displayedComponents: .date)
            }
            Toggle("Include standard journal answers", isOn: $session.journal)
            TextField("Optional coaching preference", text: Binding(get: { coach.preference }, set: {
                coach.clear(); coach.preference = String($0.prefix(500))
            }), axis: .vertical).textFieldStyle(.roundedBorder)
            Text("Changing these choices clears the conversation. Messages and your preference last until you clear them or close the app. Only standard habit answers are shared when enabled.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
    }
}
