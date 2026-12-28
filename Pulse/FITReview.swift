import SwiftUI
import UniformTypeIdentifiers

extension FITWorkout: Transferable {
    static let fileType = UTType(filenameExtension: "fit") ?? .data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: fileType) { $0.encoded }
    }
}

struct FITReview: View {
    let run: RunRecord
    let database: LiveDatabase
    let log: RunLog
    @Environment(\.dismiss) private var dismiss
    @State private var file: FITWorkout?
    @State private var issue: String?
    @State private var exporting = false
    @State private var saved = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(run.sport.title, systemImage: run.sport.symbol)
                            .font(.title2.bold()).foregroundStyle(Palette.action)
                        Text(run.start.workoutTime())
                        Text(Duration.seconds(run.seconds).formatted(.time(pattern: .hourMinuteSecond)))
                            .font(.largeTitle.bold().monospacedDigit())
                        if let file {
                            Divider()
                            Label("\(file.points.count) of \(file.received) MG readings", systemImage: "heart.fill")
                                .font(.headline).foregroundStyle(Palette.pulse)
                            Text("FIT keeps the first heart rate this iPhone received each second. Missing seconds stay empty.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .background(Palette.forest, in: RoundedRectangle(cornerRadius: 22))
                    if let issue {
                        Label(issue, systemImage: "exclamationmark.triangle")
                    }
                    if saved {
                        Label("File saved", systemImage: "checkmark.circle.fill")
                            .font(.headline).foregroundStyle(Palette.action)
                        Text("Before uploading to Strava, check for duplicates, health data permissions and activity visibility.")
                        Link("Open Strava file upload", destination: URL(string: "https://www.strava.com/upload/select")!)
                            .frame(minHeight: 44)
                    } else if file != nil {
                        Text("The file includes sport, times and heart rate only.")
                        Text("Choose On My iPhone to keep it local. Other locations may sync it to the cloud. Saved copies remain after you delete a workout.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if run.strava != nil {
                            Label("Check Strava before uploading. This workout may already be there.", systemImage: "exclamationmark.triangle")
                        }
                        Button { exporting = true } label: {
                            Label("Save FIT to Files", systemImage: "folder")
                                .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .tint(Palette.green)
                        .disabled(exporting)
                    } else if issue == nil {
                        ProgressView("Checking MG recording…")
                    }
                }
                .padding()
            }
            .background(Palette.night)
            .navigationTitle("Workout file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .privacySensitive()
            .task {
                do {
                    let reviewed = try await database.fitWorkout(run, log: log)
                    if !Task.isCancelled { file = reviewed }
                } catch FITWorkout.Failure.unrepresentable {
                    issue = "FIT needs readings in at least two different seconds and heart rates between 1 and 254 bpm."
                } catch {
                    issue = "Couldn’t match this workout to its saved MG readings. Check the recording in Band."
                }
            }
            .fileExporter(isPresented: $exporting, item: file, contentTypes: [FITWorkout.fileType],
                          defaultFilename: "Froop Workout.fit") { result in
                switch result {
                case .success:
                    issue = nil
                    saved = true
                case .failure:
                    issue = "Couldn’t save the file. Check storage or choose another folder."
                }
            } onCancellation: {
                issue = nil
            }
        }
    }
}
