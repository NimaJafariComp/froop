import SwiftUI

struct RouteView<Actions: View>: View {
    let route: WorkoutRoute
    let sport: WorkoutSport
    @ViewBuilder let actions: () -> Actions
    @State var expanded = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            if expanded && phase == .active {
                VStack(alignment: .leading, spacing: 10) {
                    RouteTrace(points: route.points)
                    let covered = Duration.seconds(route.coveredSeconds).formatted(.units(allowed: [.hours, .minutes, .seconds]))
                    let count = route.points.filter(\.startsSegment).count
                    Text("\(covered) of GPS movement · \(count) \(count == 1 ? "segment" : "segments")")
                        .font(.subheadline.weight(.medium))
                    Text("Estimates include only movement between reliable iPhone positions. Pauses and gaps stay separate. The route stays on this iPhone.")
                        .font(.footnote).foregroundStyle(.secondary)
                    let splits = route.splits
                    if !splits.isEmpty {
                        Text("Movement splits").lifeCaption()
                        ForEach(splits.indices, id: \.self) { index in
                            let split = splits[index]
                            if index == 0 || splits[index - 1].segment != split.segment {
                                Text("Segment \(split.segment)").font(.caption).foregroundStyle(Palette.secondaryText)
                            }
                            HStack {
                                Text(split.meters == 1000 ? "1 km" : "\(Int(split.meters.rounded(.down))) m")
                                Spacer()
                                Text(Duration.seconds(split.seconds.rounded()).formatted(.time(pattern: .minuteSecond)))
                                Text("·")
                                Text(Duration.seconds(split.secondsPerKilometer.rounded()).formatted(.time(pattern: .minuteSecond)) + " /km")
                            }.font(.subheadline.monospacedDigit())
                        }
                        Text("A break starts a new split. Time at a kilometer boundary is estimated between adjacent fixes.")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }
                    actions()
                }
                .padding(.top, 8)
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Label("iPhone route", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.subheadline.weight(.medium)).foregroundStyle(Palette.action)
                if let pace = route.secondsPerKilometer {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) { stats(pace) }.fixedSize()
                        VStack(alignment: .leading, spacing: 4) { stats(pace) }
                    }
                    .font(.headline.monospacedDigit())
                }
            }
            .padding(.vertical, 4)
        }
        .onChange(of: phase) { if phase != .active { expanded = false } }
    }

    @ViewBuilder private func stats(_ pace: Double) -> some View {
        if route.distanceMeters < 1000 {
            Text("≈ \(Int(route.distanceMeters.rounded())) m")
        } else {
            Text("≈ \((route.distanceMeters / 1000).formatted(.number.precision(.fractionLength(2)))) km")
        }
        if sport == .cycling {
            Text("\((3600 / pace).formatted(.number.precision(.fractionLength(1)))) km/h")
        } else {
            Text("\(Duration.seconds(pace.rounded()).formatted(.time(pattern: .minuteSecond))) /km")
                .accessibilityLabel("\(Duration.seconds(pace.rounded()).formatted(.units(allowed: [.minutes, .seconds]))) per kilometer")
        }
    }
}

// Draw locally. No route coordinates or tile requests leave the app.
private struct RouteTrace: View {
    let points: [WorkoutRoute.Point]

    var body: some View {
        Canvas { context, size in
            var grid = Path()
            for i in 1..<6 {
                let x = size.width * Double(i) / 6
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for i in 1..<4 {
                let y = size.height * Double(i) / 4
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(.white.opacity(0.08)), lineWidth: 1)
            guard let origin = points.first else { return }
            let ratio = cos(origin.latitude * .pi / 180)
            var bounds = CGRect.null
            let coordinates = points.map { fix in
                let dx = (fix.longitude - origin.longitude).remainder(dividingBy: 360)
                let point = CGPoint(x: dx * ratio, y: origin.latitude - fix.latitude)
                bounds = bounds.union(CGRect(origin: point, size: .zero))
                return point
            }
            let scale = max(0, min((size.width - 50) / max(bounds.width, 1e-10),
                                   (size.height - 50) / max(bounds.height, 1e-10)))
            func project(_ point: CGPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + scale * (point.x - bounds.midX),
                        y: size.height / 2 + scale * (point.y - bounds.midY))
            }
            var path = Path()
            for (point, fix) in zip(coordinates, points) {
                if fix.startsSegment { path.move(to: project(point)) }
                else { path.addLine(to: project(point)) }
            }
            context.stroke(path, with: .color(Palette.action), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            if let first = coordinates.first, let last = coordinates.last {
                let start = project(first), end = project(last)
                let ring = Path(ellipseIn: CGRect(x: start.x - 7, y: start.y - 7, width: 14, height: 14))
                context.fill(ring, with: .color(Palette.night))
                context.stroke(ring, with: .color(.white), lineWidth: 2)
                context.fill(Path(CGRect(x: end.x - 4, y: end.y - 4, width: 8, height: 8)), with: .color(Palette.pulse))
            }
        }
        .frame(height: 180)
        .background(Palette.night, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) { Text("↑ N").font(.caption.bold()).dynamicTypeSize(...DynamicTypeSize.large).padding(6) }
        .accessibilityLabel("Route outline, north up. Circle marks the start and square marks the end.")
    }
}
