import AuthenticationServices
import SwiftUI

struct IntegrationsView: View {
    let strava: StravaConnection
    @Environment(\.webAuthenticationSession) private var browser
    @State private var disconnect = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.title2)
                        .foregroundStyle(Palette.action)
                        .accessibilityHidden(true)
                    Text("Share from Froop")
                        .font(.title.bold())
                    Text("In Activity, tap the share button beside a saved workout with MG heart rate coverage. Choose where to send it each time.")
                    Text("Direct workout sharing sends the sport and times. A FIT file also includes MG heart rate.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
                .listRowBackground(Palette.forest)
            }
            Section {
                Label("Apple Health", systemImage: "heart.fill")
                    .font(.headline)
                Text("To share heart rate, open Band → Review all recordings and choose one session. To share a workout, choose a workout without pauses in Activity.")
                    .font(.subheadline)
            } footer: {
                Text("Froop asks for write access when you share. It never reads from Apple Health.")
            }
            Section {
                Label("FIT workout file", systemImage: "doc")
                    .font(.headline)
                Text("In Activity, choose Review FIT file with heart rate, then save to Files. Use a past workout or a new timer workout recorded without pauses. Keep the original MG recording.")
                    .font(.subheadline)
                Link("Open Strava file upload", destination: URL(string: "https://www.strava.com/upload/select")!)
                    .frame(minHeight: 44)
            } footer: {
                Text("You choose the file on Strava. Check for duplicates, health data permissions and activity visibility before uploading.")
            }
            Section {
                LabeledContent {
                    Text(strava.api == nil ? "Setup needed" : strava.link.rawValue)
                        .foregroundStyle(.secondary)
                } label: {
                    Label("Direct Strava sharing", systemImage: "figure.run").font(.headline)
                }
                if strava.api == nil {
                    Text("Direct sharing needs a registered Strava app and a private connection service. You can still save a FIT file.")
                        .font(.subheadline)
                } else if strava.link == .unlinked {
                    Text("Connect to send individual workouts to Strava. Froop requests permission to write activities only.")
                        .font(.subheadline)
                    Button("Connect with Strava") {
                        Task { await strava.connect(browser) }
                    }
                } else {
                    if strava.link == .blocked {
                        Text("Froop can’t confirm export-only access. Revoke this connection before linking again.")
                            .font(.subheadline)
                    } else {
                        Text("Choose Review Strava export in Activity. Elapsed time includes pauses.")
                            .font(.subheadline)
                    }
                    Button("Disconnect", role: .destructive) { disconnect = true }
                        .confirmationDialog("Remove Strava access?", isPresented: $disconnect, titleVisibility: .visible) {
                            Button("Revoke and disconnect", role: .destructive) {
                                Task { await strava.disconnect(localOnly: false) }
                            }
                            Button("Remove from iPhone only") {
                                Task { await strava.disconnect(localOnly: true) }
                            }
                        }
                }
                if strava.busy { ProgressView() }
                if !strava.message.isEmpty {
                    Text(strava.message).font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("For direct sharing, Froop requests Only Me visibility. Check visibility in Strava after sharing.")
            }
            .disabled(strava.busy)
        }
        .scrollContentBackground(.hidden)
        .background { LifeBackdrop() }
        .navigationTitle("Apps")
    }
}
