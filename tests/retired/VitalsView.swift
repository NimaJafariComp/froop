import SwiftUI

struct VitalsView: View {
    @Environment(\.scenePhase) private var phase
    @State private var reader = VitalsReader()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Apple Health", systemImage: "heart.fill")
                        .font(.headline)
                        .foregroundStyle(Palette.mint)
                    Text("Last 30 days").font(.title.bold())
                    Text("Choose one type of saved record to review. Pulse displays existing records without taking measurements or interpreting results.")
                }
                .padding(22)
                .foregroundStyle(.white)
                .listRowBackground(Palette.forest)
                .listRowInsets(EdgeInsets())
                Button("View blood pressure", systemImage: "heart.text.square") {
                    reader.load(.pressure)
                }
                .disabled(reader.loading)
                Button("View ECG dates and durations", systemImage: "waveform.path.ecg") {
                    reader.load(.ecg)
                }
                .disabled(reader.loading)
            } footer: {
                Text("Read only. Choosing another type, leaving this screen or switching apps clears the preview.")
            }

            if !reader.status.isEmpty {
                Section {
                    if reader.loading { ProgressView() }
                    Text(reader.status).foregroundStyle(.secondary)
                    Button("Clear preview", action: reader.clear)
                }
            }
            if !reader.pressures.isEmpty {
                Section("Blood pressure") {
                    ForEach(reader.pressures) { reading in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(reading.date.formatted(date: .abbreviated, time: .shortened))
                            Text("\(reading.systolic, format: .number)/\(reading.diastolic, format: .number) mmHg")
                                .font(.headline.monospacedDigit())
                                .accessibilityLabel("Systolic \(reading.systolic, format: .number), diastolic \(reading.diastolic, format: .number) millimeters of mercury")
                            Text(reading.source).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !reader.ecgs.isEmpty {
                Section("ECG recordings") {
                    ForEach(reader.ecgs) { recording in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(recording.date.formatted(date: .abbreviated, time: .shortened))
                            Text("\(recording.duration, format: .number) s")
                                .font(.headline.monospacedDigit())
                                .accessibilityLabel("\(recording.duration, format: .number) seconds")
                            Text(recording.source).font(.subheadline).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("Blood pressure & ECG")
        .navigationBarTitleDisplayMode(.inline)
        .privacySensitive()
        .onDisappear(perform: reader.clear)
        .onChange(of: phase) { _, next in
            if next == .background { reader.clear() }
        }
    }
}
