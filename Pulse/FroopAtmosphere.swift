import SwiftUI

/// Projected Three.js ribbon. The geometry is decorative and independent of readings.
struct FroopAtmosphere: View {
    var animated = true
    var colors: [Color] = [Palette.sleep, Palette.pulse, Palette.activity]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    private static let frames = 24, strands = 28, columns = 65
    private static let mesh: [CGFloat] = {
        guard let data = NSDataAsset(name: "FroopCurrent")?.data,
              data.count == frames * strands * columns * 2 else { return [] }
        return data.withUnsafeBytes { bytes in
            stride(from: 0, to: bytes.count, by: 2).map {
                CGFloat(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: $0, as: Int16.self))) / 32767
            }
        }
    }()

    var body: some View {
        if !reduceTransparency {
            let still = !animated || reduceMotion || lowPower || phase != .active
            ZStack {
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
                    .opacity(0.12)
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { clock in
                    let time = still ? 0 : clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 16) / 16
                    Canvas { context, size in
                        Self.draw(&context, size: size, phase: time, colors: colors)
                    }
                }
            }
            .opacity(scheme == .dark ? 1 : 0.6)
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0), .init(color: .white, location: 0.26),
                .init(color: .white, location: 0.5), .init(color: .clear, location: 0.84)
            ], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
        }
    }

    private static func draw(_ context: inout GraphicsContext, size: CGSize, phase: Double, colors: [Color]) {
        guard !mesh.isEmpty else { return }
        let position = phase * Double(frames)
        let first = Int(position), second = (first + 1) % frames
        let mix = CGFloat(position - Double(first))
        let ink = GraphicsContext.Shading.linearGradient(Gradient(colors: colors), startPoint: .zero,
                                                         endPoint: CGPoint(x: size.width, y: 0))
        for line in 0..<strands {
            var path = Path()
            for column in 0..<columns {
                let a = mesh[(first * strands + line) * columns + column]
                let b = mesh[(second * strands + line) * columns + column]
                let point = CGPoint(x: CGFloat(column) * size.width / CGFloat(columns - 1),
                                    y: (0.38 - (a + (b - a) * mix) * 0.5) * size.height)
                if column == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.opacity = line.isMultiple(of: 7) ? 0.34 : 0.16
            context.stroke(path, with: ink, lineWidth: 0.55)
        }
    }
}
