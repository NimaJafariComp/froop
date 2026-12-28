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
    static let panelInset: CGFloat = 14
    static let panelRadius: CGFloat = 14
    static let sectionGap: CGFloat = 11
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
        padding(.horizontal, PrecisionLayout.panelInset)
            .padding(.vertical, 9)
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let followsBackdrop = scheme == .dark && !solid && contrast == .standard
        shape.fill(followsBackdrop ? Color.white.opacity(0.055) : Palette.forest)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(.primary.opacity(0.5), lineWidth: 1)
                } else if !solid {
                    shape.fill(tint.opacity(0.012))
                }
            }
            .allowsHitTesting(false)
    }
}
