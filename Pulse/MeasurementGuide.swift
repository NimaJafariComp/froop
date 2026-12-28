import SwiftUI

/// A rehearsal never reports electrode contact, cuff ownership or a calibrated result.
struct MeasurementGuide: View {
    enum Kind { case ecg, cuff }
    let kind: Kind

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(kind == .ecg ? "How to take an ECG" : "How to use the cuff",
                  systemImage: kind == .ecg ? "waveform.path.ecg" : "heart.text.square")
                .font(.headline).accessibilityAddTraits(.isHeader)
            PlacementDiagram(ecg: kind == .ecg)
            if kind == .ecg {
                step(1, "Sit with both arms supported", "Rest your forearms on a table. Wear your MG snugly on the wrist selected in WHOOP. Use an ECG-compatible clasp and clean, dry skin.")
                step(2, "Touch both contacts lightly", "Open ECG in the WHOOP app. When prompted, place the opposite thumb and index finger in the two metal indents. Don’t squeeze.")
                step(3, "Keep still for 30 seconds", "Keep touching both contacts until the recording ends.")
                Divider()
                PracticeCountdown(kind: .ecg)
                Text("Practice only. Froop can’t check contact or record an ECG. Eligible users can record in WHOOP.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            } else {
                step(1, "Use an upper-arm cuff", "Use a validated automatic monitor and the correct cuff size.")
                step(2, "Rest for five minutes", "Sit quietly with your back supported, feet flat and legs uncrossed. For morning calibration, measure before breakfast, caffeine or exercise.")
                step(3, "Support your arm at heart level", "Wrap the cuff on bare skin just above your elbow. Rest your arm on a table with the middle of the cuff level with your heart. Stay still and quiet.")
                step(4, "Log three cuff readings", "Follow the monitor’s instructions and the timing prompts in WHOOP. Enter both numbers from each reading.")
                Text("Froop can’t verify cuff use. This guide won’t change your calibration.")
                    .font(.footnote).foregroundStyle(Palette.secondaryText)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .precisionPanel()
    }

    private func step(_ index: Int, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            let tint = kind == .ecg ? Palette.heart : Palette.activity
            Text(String(index)).font(.subheadline.bold()).foregroundStyle(tint)
                .frame(width: 26, height: 26).background(tint.opacity(0.13), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.bold())
                Text(detail).font(.subheadline).foregroundStyle(Palette.secondaryText)
            }
        }.accessibilityElement(children: .combine)
    }
}

private struct PlacementDiagram: View {
    let ecg: Bool

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 320, y: size.height / 166)
            if ecg { contacts(&context) } else { posture(&context) }
        }
        .aspectRatio(320 / 166, contentMode: .fit)
        .background(Palette.night, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityLabel(ecg ? "A thumb and index finger touch the top and bottom contact points of the clasp."
                                : "A seated person with feet flat, arm on the table and upper-arm cuff aligned with the heart.")
    }

    private func contacts(_ c: inout GraphicsContext) {
        let skin = Palette.upper
        let edge = Palette.secondaryText
        var arm = Path()
        arm.move(to: CGPoint(x: -4, y: 34))
        arm.addCurve(to: CGPoint(x: 188, y: 47), control1: CGPoint(x: 102, y: 44), control2: CGPoint(x: 152, y: 53))
        arm.addCurve(to: CGPoint(x: 288, y: 53), control1: CGPoint(x: 225, y: 39), control2: CGPoint(x: 276, y: 40))
        arm.addLine(to: CGPoint(x: 288, y: 120))
        arm.addCurve(to: CGPoint(x: 173, y: 119), control1: CGPoint(x: 244, y: 142), control2: CGPoint(x: 203, y: 117))
        arm.addCurve(to: CGPoint(x: -4, y: 132), control1: CGPoint(x: 110, y: 116), control2: CGPoint(x: 51, y: 125))
        c.fill(arm, with: .color(skin))
        c.stroke(arm, with: .color(edge), lineWidth: 1.4)
        let strap = Path(roundedRect: CGRect(x: 94, y: 39, width: 64, height: 88), cornerRadius: 12)
        c.fill(strap, with: .color(Palette.night))
        c.stroke(strap, with: .color(edge), lineWidth: 1.4)
        for x in stride(from: 102, through: 150, by: 4) {
            c.fill(Path(CGRect(x: CGFloat(x), y: 43, width: 1.5, height: 80)), with: .color(edge.opacity(0.35)))
        }
        let clasp = Path(roundedRect: CGRect(x: 88, y: 51, width: 76, height: 64), cornerRadius: 15)
        c.fill(clasp, with: .color(Palette.forest))
        c.stroke(clasp, with: .color(.primary.opacity(0.8)), lineWidth: 2)
        c.draw(Image(systemName: "waveform.path.ecg"), at: CGPoint(x: 126, y: 83))
        for flip in [false, true] {
            var g = c
            if flip { g.translateBy(x: 0, y: 166); g.scaleBy(x: 1, y: -1) }
            var finger = Path()
            finger.move(to: CGPoint(x: 328,y: 81))
            finger.addCurve(to: CGPoint(x: 195,y: 48), control1: CGPoint(x: 266,y: 70), control2: CGPoint(x: 241,y: 31))
            finger.addCurve(to: CGPoint(x: 118,y: 46), control1: CGPoint(x: 160,y: 50), control2: CGPoint(x: 128,y: 59))
            finger.addCurve(to: CGPoint(x: 149,y: 15), control1: CGPoint(x: 106,y: 27), control2: CGPoint(x: 128,y: 17))
            finger.addCurve(to: CGPoint(x: 326,y: 13), control1: CGPoint(x: 225,y: 7), control2: CGPoint(x: 261,y: 3))
            g.fill(finger, with: .color(Palette.forest))
            g.stroke(finger, with: .color(.primary.opacity(0.84)), lineWidth: 1.6)
            g.stroke(Path(roundedRect: CGRect(x: 124,y: 24,width: 28,height: 15),cornerRadius: 7), with: .color(edge), lineWidth: 1)
            g.fill(Path(ellipseIn: CGRect(x: 113,y: 38,width: 26,height: 26)), with: .color(Palette.heart.opacity(0.22)))
            g.fill(Path(ellipseIn: CGRect(x: 120,y: 45,width: 12,height: 12)), with: .color(Palette.heart))
        }
    }

    private func posture(_ c: inout GraphicsContext) {
        func line(_ pts: [CGPoint], _ color: Color, _ width: CGFloat) {
            var p = Path()
            p.addLines(pts)
            c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        let edge = Palette.secondaryText
        let body = Color.primary
        line([.init(x: 23,y: 154),.init(x: 297,y: 154)],edge.opacity(0.4),1)
        line([.init(x: 45,y: 47),.init(x: 49,y: 112),.init(x: 124,y: 112)],edge,5)
        line([.init(x: 52,y: 112),.init(x: 52,y: 152)],edge,5)
        line([.init(x: 77,y: 99),.init(x: 129,y: 101),.init(x: 130,y: 143)],body,18)
        line([.init(x: 129,y: 148),.init(x: 153,y: 148)],body,9)
        line([.init(x: 77,y: 96),.init(x: 78,y: 61)],body,37)
        line([.init(x: 78,y: 50),.init(x: 78,y: 31)],body,13)
        c.fill(Path(ellipseIn: CGRect(x: 64,y: 10,width: 34,height: 35)), with: .color(body))
        line([.init(x: 94,y: 26),.init(x: 99,y: 31),.init(x: 94,y: 31)],body,3)
        line([.init(x: 149,y: 93),.init(x: 287,y: 93)],edge,5)
        line([.init(x: 270,y: 94),.init(x: 270,y: 152)],edge,5)
        line([.init(x: 96,y: 53),.init(x: 153,y: 83),.init(x: 211,y: 83)],body,13)
        line([.init(x: 207,y: 83),.init(x: 222,y: 81)],body,7)
        var cuff = c
        cuff.translateBy(x: 119, y: 65)
        cuff.rotate(by: .degrees(28))
        cuff.fill(Path(roundedRect: CGRect(x: -15,y: -14,width: 30,height: 28),cornerRadius: 5),with:.color(Palette.activity))
        cuff.stroke(Path(CGRect(x: -10,y: -10,width: 19,height: 20)),with:.color(Palette.night.opacity(0.7)),lineWidth:1)
        var level = Path()
        level.addLines([CGPoint(x: 79,y: 65),CGPoint(x: 265,y: 65)])
        c.stroke(level,with:.color(Palette.activity),style:StrokeStyle(lineWidth:1.5,dash:[4,4]))
        var heart = c.resolve(Image(systemName: "heart.fill"))
        heart.shading = .color(Palette.heart)
        c.draw(heart, at: CGPoint(x: 78, y: 65))
        let monitor = Path(roundedRect: CGRect(x: 238,y: 70,width: 34,height: 20),cornerRadius: 5)
        c.fill(monitor,with:.color(Palette.activity))
        c.fill(Path(CGRect(x:244,y:74,width:21,height:9)),with:.color(Palette.night))
        var tube = Path()
        tube.move(to: CGPoint(x: 125,y: 76))
        tube.addCurve(to: CGPoint(x: 241,y: 86),control1:CGPoint(x: 173,y: 143),control2:CGPoint(x: 242,y: 127))
        c.stroke(tube,with:.color(Palette.activity),lineWidth:1.7)
    }
}


struct PracticeCountdown: View {
    enum Kind { case ecg, wake }
    let kind: Kind
    @State private var start: Date?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let ecg = kind == .ecg
        Group {
            if let start {
                TimelineView(.explicit((0...30).map { start.addingTimeInterval(Double($0)) })) { tick in
                    let remaining = max(0, min(30, 30 - tick.date.timeIntervalSince(start)))
                    HStack(spacing: 14) {
                        ZStack {
                            Circle().stroke(Palette.upper, lineWidth: 5)
                            Circle().trim(from: 0, to: remaining / 30)
                                .stroke(ecg ? Palette.heart : Palette.stress, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Text("\(Int(ceil(remaining)))s").font(.headline.monospacedDigit())
                        }.frame(width: 60, height: 60).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(remaining > 0 ? (ecg ? "Practicing the hold" : "Wake up · Silent preview") : "Practice complete").font(.subheadline.bold())
                            Text(remaining > 0 ? "\(Int(ceil(remaining))) seconds left" : (ecg ? "No ECG recorded" : "No alarm scheduled")).font(.caption)
                        }
                        Spacer()
                        Button(remaining > 0 ? "Stop" : "Done") { self.start = nil }.frame(minHeight: 44)
                    }
                }
            } else {
                Button(ecg ? "Practice the 30-second hold" : "Preview alarm for 30 seconds", systemImage: ecg ? "timer" : "alarm") { start = .now }
                    .frame(minHeight: 44).font(.subheadline.bold()).accessibilityIdentifier(ecg ? "ecg.practice" : "sleep.wake.practice")
            }
        }
        .onDisappear { start = nil }
        .onChange(of: phase) { _, value in if value != .active { start = nil } }
    }
}
