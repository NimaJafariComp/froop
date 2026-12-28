import SwiftUI

extension View {
    @ViewBuilder func lifeDock(tab: Binding<PulseTab>) -> some View {
        if #available(iOS 26, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { LifeDock(tab: tab) }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { LifeDock(tab: tab) }
        }
    }

    @ViewBuilder func glassGroup() -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 6) { self }
        } else { self }
    }

    func pulseGlass(in shape: some InsettableShape, interactive: Bool = false) -> some View {
        modifier(PulseGlass(shape: shape, interactive: interactive))
    }

    @ViewBuilder func pulseSource(_ id: some Hashable, in space: Namespace.ID) -> some View {
        if #available(iOS 18, *) {
            matchedTransitionSource(id: id, in: space)
        } else { self }
    }

    @ViewBuilder func pulseDetail(_ id: some Hashable, in space: Namespace.ID, reduceMotion: Bool) -> some View {
        if #available(iOS 18, *), !reduceMotion {
            navigationTransition(.zoom(sourceID: id, in: space))
        } else { self }
    }
}

private struct PulseGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        if #available(iOS 26, *), !solid {
            content.glassEffect(.regular.interactive(interactive && !reduceMotion), in: shape)
        } else {
            content.background(Palette.forest, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.15)))
        }
    }
}

extension Text {
    func lifeCaption() -> some View {
        self.font(.caption2.bold()).tracking(1.1).textCase(.uppercase)
    }
}

struct LifeBackdrop: View {
    var timeline = false

    var body: some View {
        LinearGradient(stops: [
            .init(color: timeline ? Palette.plum : Palette.upper.opacity(0.45), location: 0),
            .init(color: Palette.night, location: timeline ? 0.40 : 0.56)
        ], startPoint: .top, endPoint: .bottom)
        .background(Palette.night)
        .ignoresSafeArea()
    }
}

struct LifeHeader: View {
    let title: String
    let close: () -> Void
    var info: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: close) {
                Image(systemName: info == nil ? "xmark" : "chevron.left")
                    .font(.headline).frame(width: 44, height: 44)
            }
            .pulseGlass(in: Circle(), interactive: true)
            .accessibilityLabel(info == nil ? "Close" : "Back")
            Text(title).font(.caption.bold()).tracking(1.1).textCase(.uppercase).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            if let info {
                Button(action: info) {
                    Image(systemName: "info").font(.headline)
                        .frame(width: 44, height: 44)
                }
                .pulseGlass(in: Circle(), interactive: true)
                .accessibilityLabel("About this score")
            } else {
                Color.clear.frame(width: 44, height: 1)
            }
        }
        .glassGroup()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .buttonStyle(.plain).padding(.horizontal, 16).frame(minHeight: 56)
    }
}

struct SleepMarks: View {
    let count: Int
    let credited: Int

    var body: some View {
        if count > 7 {
            ProgressView(value: Double(min(count, credited)), total: Double(count))
                .tint(Palette.sleep).accessibilityHidden(true)
        } else {
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { index in
                    Capsule().fill(index < credited ? Palette.sleep : Palette.secondaryText.opacity(0.34))
                        .frame(maxWidth: 44).frame(height: 5)
                }
            }.accessibilityHidden(true)
        }
    }
}

struct PulseBadge: View {
    var body: some View {
        Image(systemName: "waveform.path.ecg")
            .font(.body.weight(.medium)).dynamicTypeSize(...DynamicTypeSize.xxLarge).foregroundStyle(.primary)
            .frame(width: 31, height: 31)
            .background(Palette.action.opacity(0.13), in: Circle())
            .accessibilityHidden(true)
    }
}

struct CoachMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var engaged = false

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Palette.activity.opacity(0.28), .clear],
                                         center: .center, startRadius: 0, endRadius: 24))
            ForEach(0..<3, id: \.self) { i in
                Ellipse()
                    .stroke([Palette.sleep, Palette.activity, Palette.action][i], lineWidth: 1.2)
                    .frame(width: 24, height: 37)
                    .rotationEffect(.degrees(Double(i * 60 + 20) + (engaged && !reduceMotion ? 60 : 0)))
            }
            Image(systemName: "sparkle").font(.system(size: 15, weight: .medium))
        }
        .frame(width: 44, height: 44)
        .animation(reduceMotion ? nil : .smooth(duration: 0.5), value: engaged)
        .accessibilityHidden(true)
    }
}

struct LifeDock: View {
    @Binding var tab: PulseTab
    @State private var showCoach = false
    @Namespace private var coachTransition
    @Environment(\.dynamicTypeSize) private var type
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                item(.today, "Today", "house")
                item(.activity, "Activity", "figure.run")
                item(.sleep, "Sleep", "moon")
                item(.health, "Health", "heart")
                item(.more, "More", "ellipsis")
            }
            .padding(.horizontal, 4).frame(minHeight: 62)
            .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: tab)
            .pulseGlass(in: Capsule())

            Button { showCoach = true } label: {
                CoachMark(engaged: showCoach)
                    .frame(width: 56, height: 56)
                    .contentShape(Circle())
            }
            .pulseGlass(in: Circle(), interactive: true)
            .pulseSource("coach", in: coachTransition)
            .accessibilityLabel("Froop Coach")
            .accessibilityIdentifier("dock.coach")
        }
        .glassGroup()
        .sheet(isPresented: $showCoach) {
            CoachView().pulseDetail("coach", in: coachTransition, reduceMotion: reduceMotion)
        }
        .buttonStyle(.plain).padding(.horizontal, 12).padding(.vertical, 5)
        .sensoryFeedback(.selection, trigger: tab)
        .background {
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: Palette.night, location: 0.38)],
                           startPoint: .top, endPoint: .bottom).padding(.top, -26).ignoresSafeArea(edges: .bottom)
        }
    }

    private func item(_ destination: PulseTab, _ title: String, _ symbol: String) -> some View {
        let selected = tab == destination
        return Button {
            tab = destination
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3)
                    .scaleEffect(selected && !reduceMotion ? 1.08 : 1)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(height: 24)
                    .overlay {
                        if destination == .health {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 8, weight: .bold)).offset(y: 2)
                        }
                    }
                if !type.isAccessibilitySize {
                    Text(title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .foregroundStyle(selected ? Palette.action : Palette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background {
                if selected {
                    Capsule()
                        .fill(Palette.action.opacity(0.11))
                        .matchedGeometryEffect(id: "tab", in: highlight)
                        .padding(.vertical, 2)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("dock.\(title)")
    }
}

struct LifeMenu: View {
    let homeOffset: Int
    @Binding var tab: PulseTab
    @State private var timeline = false
    @State private var journal = false
    @State private var settings = false
    @State private var coach = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("My MG").lifeCaption().foregroundStyle(.secondary)
                VStack(spacing: 0) {
                    row("Live", "waveform.path.ecg") { tab = .live }
                    Divider().padding(.leading, 44)
                    row("Band data", "sensor.tag.radiowaves.forward") { tab = .band }
                    Divider().padding(.leading, 44)
                    row("Calibration Timeline", "circle.dashed") { timeline = true }
                }
                .padding(.horizontal, 16)
                .precisionSurface(tint: Palette.activity)
                Text("Personal").lifeCaption().foregroundStyle(.secondary).padding(.top, 14)
                VStack(spacing: 0) {
                    row("Froop Coach", "sparkles") { coach = true }
                    Divider().padding(.leading, 44)
                    row("Settings & privacy", "gearshape") { settings = true }
                    Divider().padding(.leading, 44)
                    row("Apps", "square.grid.2x2") { tab = .apps }
                    Divider().padding(.leading, 44)
                    row("Community", "person.3") { tab = .community }
                    Divider().padding(.leading, 44)
                    row("Journal", "book.closed") { journal = true }
                }
                .padding(.horizontal, 16)
                .precisionSurface(tint: Palette.sleep)
                FeatureLink(.more, "Connections, permissions and community")
                DisclosureGroup("Service availability") {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Pairing your band doesn’t link your WHOOP account. Check your membership or family plan in WHOOP.")
                        Text("Partner support, web access and service notifications aren’t connected. Check Live for band setup and update guidance.")
                        Button("Open Live", systemImage: "sensor.tag.radiowaves.forward") { tab = .live }.frame(minHeight: 44)
                    }
                    .font(.subheadline).padding(.top, 10)
                }
                .padding(16)
                .precisionSurface()
            }
            .padding(16)
        }
        .background { LifeBackdrop() }
        .navigationTitle("More")
        .sheet(isPresented: $coach) { CoachView() }
        .sheet(isPresented: $settings) {
            HomeLayoutEditor(layout: try? HomeLayout.read(from: RunLog())) { _ in }
        }
        .sheet(isPresented: $journal) { BehaviorJournalView(log: RunLog(), initialDate: .now) }
        .fullScreenCover(isPresented: $timeline) { CalibrationView(offset: homeOffset) { tab = .health } }
    }

    private func row(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 15) {
                Image(systemName: symbol).foregroundStyle(Palette.action).frame(width: 30, height: 30).background(Palette.action.opacity(0.08), in: Circle())
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }
            .padding(.vertical, 14).contentShape(Rectangle())

        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }
}

struct CommunityView: View {
    @Binding var tab: PulseTab

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("Private by default", systemImage: "lock.shield")
                    .font(.title2.bold()).foregroundStyle(Palette.action)
                Text("There’s no public profile, team or follower feed in Froop. Each workout stays on your iPhone until you choose to share it.")
                Text("Share an activity").font(.headline).padding(.top, 12)
                Text("Choose a saved workout, review what’s included and select a destination.")
                    .foregroundStyle(.secondary)
                Button("Saved activities", systemImage: "figure.run") { tab = .activity }
                Button("Sharing settings", systemImage: "square.and.arrow.up") { tab = .apps }
            }
            .buttonStyle(.bordered).controlSize(.large)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { LifeBackdrop() }
        .navigationTitle("Community")
    }
}
