import SwiftUI

struct BandSetupGuide: View {
    let status: String
    let active: Bool
    let canSelect: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if active && !canSelect {
                    ProgressView().accessibilityHidden(true)
                }
                Text(active ? status : "Connect your MG")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
            }
            if !active {
                step("iphone.radiowaves.left.and.right", "Get ready",
                     "Wear your MG near your iPhone and turn on Bluetooth. Froop connects to the band’s heart rate broadcast.")
                step("heart.fill", "Heart Rate Broadcast",
                     "In WHOOP, tap the device icon, then check that broadcast is on under Status.")
                step("sensor.tag.radiowaves.forward", "Find your band",
                     "Tap Find my MG, allow Bluetooth if asked and select only your own band.")
                Divider()
                Label(status, systemImage: "circle.dashed")
                    .font(.subheadline.weight(.medium))
            } else if canSelect {
                Text("Check the name against the ID on your sensor before you tap your band below.")
                    .foregroundStyle(Palette.secondaryText)
            } else {
                Text("Keep your MG close. Your first heart rate will confirm the live connection.")
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .precisionPanel()
    }

    private func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Palette.action)
                .frame(minWidth: 32, minHeight: 32)
                .background(Palette.upper, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct BandBattery<Channel: AnyObject>: View {
    let source: BatterySubscription<Channel>
    let active: Bool
    let now: Date

    var body: some View {
        let recent = source.recentLevel(at: now)
        VStack(alignment: .leading, spacing: 10) {
            if let level = source.level, let time = source.receivedAt {
                LabeledContent {
                    Text("\(level)%").font(.title2.weight(.semibold)).monospacedDigit()
                } label: {
                    Text(recent == nil ? "Last known MG battery" : "MG battery").font(.headline)
                }
                ProgressView(value: Double(level), total: 100)
                    .tint(recent == nil ? Palette.secondaryText : Palette.action)
                    .accessibilityHidden(true)
                Text("Received \(time.formatted(date: .abbreviated, time: .standard))")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else {
                Text("MG battery").font(.headline)
                Text(active ? "No battery level reported yet." : "Connect your MG to check its charge.")
                    .font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
            if source.subscribed {
                Label("Listening for battery changes", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.footnote)
            }
            Text("Froop can’t detect charging. Check the charger light and look for a newer battery reading before heading out.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }
        .precisionPanel()
    }
}
