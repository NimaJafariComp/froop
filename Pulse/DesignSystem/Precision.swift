import SwiftUI

enum Palette {
    static let night = Color("PulseCanvas")
    static let forest = Color("PulseSurface")
    static let upper = Color("PulseRaised")
    static let secondaryText = Color("PulseSupport")
    static let action = Color("PulseAction")
    static let green = Color("PulseFilledControl")
    static let sleep = Color("PulseSleep")
    static let pulse = Color("PulseRecovery")
    static let activity = Color("PulseStrain")
    static let heart = Color("PulseHeart")
    static let stress = Color("PulseStress")
    static let plum = Color("PulseMilestone")
}

enum PrecisionLayout {
    static let margin: CGFloat = 20
    static let panelInset: CGFloat = 16
    static let panelRadius: CGFloat = 20
    static let sectionGap: CGFloat = 14
    static let dockClearance: CGFloat = 78
}

struct PrecisionValue: View {
    let value: String
    let unit: String
    @ScaledMetric private var size: CGFloat
    @Environment(\.dynamicTypeSize) private var type

    init(value: String, unit: String, size: CGFloat) {
        self.value = value
        self.unit = unit
        _size = ScaledMetric(wrappedValue: size, relativeTo: .largeTitle)
    }

    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
        layout {
            Text(value)
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .tracking(-size * 0.035)
                .lineLimit(1).minimumScaleFactor(0.52)
            if !unit.isEmpty {
                Text(unit).font(.callout.weight(.medium)).foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func precisionPanel(tint: Color = .clear) -> some View {
        padding(PrecisionLayout.panelInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .precisionSurface(tint: tint)
    }

    func precisionSurface(tint: Color = .clear, radius: CGFloat = PrecisionLayout.panelRadius) -> some View {
        background { PanelSurface(tint: tint, radius: radius) }
    }
}

private struct PanelSurface: View {
    let tint: Color
    let radius: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(Palette.forest)
            .overlay {
                if !solid && contrast == .standard {
                    shape.fill(LinearGradient(colors: [tint.opacity(0.105), .clear, .black.opacity(0.035)],
                                              startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [.primary.opacity(contrast == .increased ? 0.5 : 0.13),
                                                          .primary.opacity(contrast == .increased ? 0.32 : 0.035)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
            }
            .allowsHitTesting(false)
    }
}
