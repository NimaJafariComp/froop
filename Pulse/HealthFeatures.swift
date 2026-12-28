import SwiftUI
import Charts
import PDFKit

// Inputs are already-qualified display records. A missing record, range or score stays missing.
// No collector, notification scheduler, file importer or account client is owned by these views.
struct HealthFeatureInputs {
    enum Measure: Int, CaseIterable {
        case rest = 46, variability, breathing, temperature, oxygen

        var title: String {
            switch self {
            case .rest: "Resting heart rate"
            case .variability: "Heart rate variability"
            case .breathing: "Respiratory rate"
            case .temperature: "Skin temperature"
            case .oxygen: "Blood oxygen"
            }
        }
        var unit: String {
            switch self {
            case .rest: "bpm"
            case .variability: "ms"
            case .breathing: "br/min"
            case .temperature: "°F"
            case .oxygen: "%"
            }
        }
        var symbol: String {
            switch self {
            case .rest: "heart.fill"
            case .variability: "waveform.path.ecg"
            case .breathing: "lungs.fill"
            case .temperature: "thermometer.medium"
            case .oxygen: "drop.fill"
            }
        }
        var tint: Color {
            switch self {
            case .rest: Palette.heart
            case .variability: Palette.action
            case .breathing: Palette.sleep
            case .temperature: Palette.stress
            case .oxygen: Palette.activity
            }
        }
        var need: String {
            switch self {
            case .rest: "Needs a reliable heart rate during sleep."
            case .variability: "Needs the time between individual beats."
            case .breathing: "No reliable overnight breathing data."
            case .temperature: "Needs steady skin contact and a usual temperature range."
            case .oxygen: "No calibrated overnight oxygen reading."
            }
        }
        func display(_ number: Double) -> String {
            let precision = self == .temperature || self == .breathing ? 1 : 0
            let value = self == .temperature && abs(number) < 0.05 ? 0.0 : number
            return (self == .temperature && value > 0 ? "+" : "") + value.formatted(.number.precision(.fractionLength(precision)))
        }
    }

    struct Reading {
        let value: Double
        let usual: ClosedRange<Double>?
        let minutes: Int
        let method: String
    }
    enum Recovery {
        case syncing, pending, unavailable(String), score(Int, method: String)
    }
    struct Night {
        let date: Date
        let readings: [Measure: Reading]
        let recovery: Recovery
        let habits: [String: Bool]

        var score: Int? {
            guard case .score(let value, _) = recovery, (0...100).contains(value) else { return nil }
            return value
        }
    }
    typealias StressInterval = StressTimeline.Span

    static func display(for context: FeatureContext) -> Self {
        #if DEBUG && targetEnvironment(simulator)
        if context.sample { return study(through: context.day, gaps: context.gaps) }
        #endif
        return Self()
    }

    struct AgeReview {
        let date: Date
        let age: Double
        let pace: Double
        let method: String
        let contributors: [String]
    }
    struct Tracing {
        let date: Date
        let secondsPerPoint: Double
        let millivolts: [Double]
        let usableContact: Bool
        let interpretation: String?
    }
    struct Pressure {
        let date: Date
        let systolic: Int
        let diastolic: Int
        let source: String
    }
    struct Biomarker {
        let name: String
        let value: String
        let unit: String
        let reference: String
    }
    struct Lab {
        let date: Date
        let provider: String
        let results: [Biomarker]
        let freshThrough: Date?
    }

    var nights: [Night] = []
    var stress: [StressInterval] = []
    var ageReviews: [AgeReview] = []
    var tracings: [Tracing] = []
    var rhythmNotices: [Date] = []
    var pressure: [Pressure] = []
    var calibratedUntil: Date?
    var forecast: DateInterval?
    var labs: [Lab] = []

    func night(_ date: Date) -> Night? {
        nights.first { Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    func history(_ metric: Measure, in period: DateInterval) -> [Night] {
        let accepted = series(metric, in: period).values
        return nights.filter { accepted[healthDay($0.date)] != nil && $0.readings[metric] != nil }
            .sorted { $0.date < $1.date }
    }
}

private typealias Measure = HealthFeatureInputs.Measure
private typealias Night = HealthFeatureInputs.Night

private func healthDay(_ date: Date, offset: Int = 0) -> Date {
    let cal = Calendar.current
    return cal.startOfDay(for: cal.date(byAdding: .day, value: offset, to: date) ?? date)
}

private func healthPeriod(ending date: Date, days: Int) -> DateInterval {
    DateInterval(start: healthDay(date, offset: 1 - days), end: healthDay(date, offset: 1))
}

private func shortDate(_ date: Date) -> String {
    date.formatted(date: .abbreviated, time: .omitted)
}

private func rangeTitle(_ period: DateInterval) -> String {
    "\(shortDate(period.start)) – \(shortDate(healthDay(period.end, offset: -1)))"
}

private func note(_ text: String) -> some View {
    Text(text).font(.subheadline).foregroundStyle(Palette.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
}

private func mark(_ title: String) -> some View {
    Text(title).lifeCaption().accessibilityAddTraits(.isHeader)
}

struct HealthFeatures: View {
    let context: FeatureContext
    private let data: HealthFeatureInputs

    init(context: FeatureContext, inputs: HealthFeatureInputs? = nil) {
        self.context = context
        self.data = inputs ?? .display(for: context)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            mark("Overnight vitals")
            FeatureRow(52, "Health Monitor", "heart.text.square", "Compare five measurements") {
                MonitorReview(context: context, data: data)
            }
            ForEach(Measure.allCases, id: \.rawValue) { metric in
                FeatureRow(metric.rawValue, metric.title, metric.symbol, metric.unit) {
                    VitalHistory(context: context, data: data, metric: metric)
                }
            }
            mark("Recovery & stress").padding(.top, 10)
            FeatureRow(51, "Daily recovery", "sunrise.fill", "Contributors and baseline") {
                RecoveryReview(context: context, data: data, calendarFirst: false)
            }
            FeatureRow(111, "Recovery calendar", "calendar", "Browse four weeks") {
                RecoveryReview(context: context, data: data, calendarFirst: true)
            }
            FeatureRow(53, "Stress monitor", "waveform.path", "Time of day and exercise") {
                StressReview(context: context, data: data, summaryFirst: false)
            }
            stressSummary
            ForEach(HealthGroup.allCases, id: \.self) { group in
                mark(group.rawValue).padding(.top, 10)
                reviews(group)
            }
        }
    }

    @ViewBuilder func reviews(_ group: HealthGroup) -> some View {
        switch group {
        case .heart: heart
        case .personal: personal
        case .reports: history
        case .care: care
        }
    }

    var stressSummary: some View {
        FeatureRow(116, "Stress summary", "bell", "Time in each level and reminders") {
            StressReview(context: context, data: data, summaryFirst: true)
        }
    }

    @ViewBuilder private var heart: some View {
        FeatureRow(57, "ECG", "waveform.path.ecg", context.sample ? "Contact, tracing and report" : "On demand · Practice only") {
            TracingReview(context: context, data: data, screening: false)
        }
        FeatureRow(58, "AFib screening", "heart.text.square", context.sample ? "Interpretation by recording" : "Requires an eligible ECG") {
            TracingReview(context: context, data: data, screening: true)
        }
        FeatureRow(59, "Rhythm notifications", "bell.badge", context.sample ? "Monitoring and history" : "Periodic checks · Monitoring unavailable") {
            RhythmReview(context: context, data: data)
        }
        FeatureRow(60, "Blood pressure", "heart.circle", context.sample ? "Calibration and paired readings" : "Cuff setup · Estimates unavailable") {
            PressureReview(context: context, data: data)
        }
    }

    @ViewBuilder private var personal: some View {
        FeatureRow(61, "Cycle & symptoms", "calendar.circle", "Private calendar") {
            CycleReview(context: context, data: data, predictions: false)
        }
        FeatureRow(117, "Symptom forecasts", "calendar.badge.clock", "Logged and predicted windows") {
            CycleReview(context: context, data: data, predictions: true)
        }
        FeatureRow(62, "Pregnancy & postpartum", "calendar", "Choose your timeline") {
            LifeStageReview(context: context, data: data)
        }
        FeatureRow(74, "GLP-1 companion", "checklist", "Choose daily goals") {
            GoalReview(context: context)
        }
    }

    @ViewBuilder private var history: some View {
        FeatureRow(75, "Compare trends", "chart.xyaxis.line", "Compare nights across two periods") {
            VitalHistory(context: context, data: data, metric: .rest, comparing: true)
        }
        FeatureRow(76, "Month in Review", "calendar", "Compare the same days last month") {
            MonthReview(context: context, data: data)
        }
        FeatureRow(67, "Behavior insights", "book.closed", "Days with and without a habit") {
            HabitReview(context: context, data: data)
        }
        FeatureRow(78, "Health report", "doc.text", "Choose measurements and dates") {
            ReportReview(context: context, data: data)
        }
        FeatureRow(55, "Healthspan age", "circle.hexagongrid", "Contributors and eligibility") {
            AgeReviewPage(context: context, data: data, paceFirst: false)
        }
        FeatureRow(56, "Pace of aging", "gauge.with.dots.needle.33percent", "Change over time") {
            AgeReviewPage(context: context, data: data, paceFirst: true)
        }
        FeatureRow(123, "Healthspan biomarkers", "cross.case", "Sources and collection dates") {
            LabReview(context: context, data: data, healthspan: true)
        }
    }

    @ViewBuilder private var care: some View {
        FeatureRow(89, "Advanced Labs", "testtube.2", "Results by panel") {
            LabReview(context: context, data: data, healthspan: false)
        }
        FeatureRow(122, "Existing lab report", "doc.badge.plus", "Review fields before import") {
            LabImportReview(context: context, data: data)
        }
        FeatureRow(90, "Health records", "folder", "Provider permissions") {
            RecordsReview(context: context, data: data)
        }
        FeatureRow(91, "Clinician consultations", "person.2", "Prepare a visit") {
            VisitReview(context: context)
        }
    }
}

// MARK: - Dated measurements

private struct SignalPicker: View {
    @Binding var metric: Measure
    var body: some View {
        Picker("Measurement", selection: $metric) {
            ForEach(Measure.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu).frame(minHeight: 44)
    }
}

private struct PeriodPicker: View {
    @Binding var days: Int
    let choices: [Int]
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let picker = Picker("Time range", selection: $days) {
            ForEach(choices, id: \.self) { day in
                Text("\(day)D").tag(day).accessibilityLabel("\(day) days")
            }
        }
        if type >= .xxLarge { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
    }
}

private extension HealthFeatureInputs {
    func series(_ metric: Measure, in period: DateInterval) -> NightSeries {
        let rows = nights.compactMap { night -> NightSeries.Observation? in
            guard period.start <= night.date && night.date < period.end, let reading = night.readings[metric], reading.minutes > 0 else { return nil }
            return .init(date: night.date, value: reading.value, method: reading.method)
        }
        return NightSeries(period: period, readings: rows)
    }
}

private func averageText(_ number: Double) -> String {
    (abs(number) < 0.05 ? 0 : number).formatted(.number.precision(.fractionLength(1)))
}

private struct PeriodComparison: View {
    let metric: Measure
    let current: NightSeries
    let prior: NightSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                column("Selected", current, color: metric.tint)
                Divider()
                column("Previous", prior, color: Palette.secondaryText)
            }.fixedSize(horizontal: false, vertical: true)
            Divider()
            if let change = current.difference(from: prior, atDisplayPrecision: true) {
                let amount = averageText(abs(change))
                let unit = metric == .oxygen ? (abs(change) == 1 ? "percentage point" : "percentage points") : metric.unit
                let direction = change < 0 ? "lower" : "higher"
                Label(change == 0 ? "Average unchanged" : "\(amount) \(unit) \(direction) on average",
                      systemImage: change == 0 ? "equal" : change < 0 ? "arrow.down.right" : "arrow.up.right")
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
            } else if current.mixedMethods || prior.mixedMethods ||
                        (!current.values.isEmpty && !prior.values.isEmpty && !current.comparable(to: prior)) {
                note("Different measurement methods. No comparison.")
            } else {
                note("Missing nights. No comparison.")
            }
        }.precisionPanel()
    }

    private func column(_ title: String, _ series: NightSeries, color: Color) -> some View {
        let short = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let style = Calendar.current.isDate(current.period.end.addingTimeInterval(-1), equalTo: prior.period.start, toGranularity: .year)
            ? short : short.year()
        return VStack(alignment: .leading, spacing: 5) {
            Text(title).lifeCaption().foregroundStyle(color)
            PrecisionValue(value: series.displayedAverage.map(averageText) ?? "—", unit: metric.unit, size: 29)
            Text("\(series.period.start.formatted(style)) – \(series.period.end.addingTimeInterval(-1).formatted(style))")
                .font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
            Text("\(series.values.count) of \(series.dates.count) nights").font(.caption.monospacedDigit())
            ProgressView(value: Double(series.values.count), total: Double(series.dates.count)).tint(color)
                .accessibilityHidden(true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct VitalHistory: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State var metric: Measure
    var comparing = false
    @State private var days = 7
    @State private var cursor: Date?

    var body: some View {
        let period = healthPeriod(ending: context.day, days: days)
        let nights = data.history(metric, in: period)
        let date = min(healthDay(context.day), max(period.start, healthDay(cursor ?? context.day)))
        FeaturePage(comparing ? "Compare trends" : metric.title, context: FeatureContext(day: date),
                    calibration: comparing ? .trends : CalibrationTimeline.Feature(number: metric.rawValue)) {
            if comparing {
                compare(period, date: date, nights: nights)
            } else {
                detail(period, date: date, nights: nights)
            }
        }
    }

    private func compare(_ period: DateInterval, date: Date, nights: [Night]) -> some View {
        let earlier = healthPeriod(ending: healthDay(context.day, offset: -days), days: days)
        let current = data.series(metric, in: period)
        let prior = data.series(metric, in: earlier)
        let previousDate = healthDay(date, offset: -days)
        return Group {
            SignalPicker(metric: $metric)
            PeriodPicker(days: $days, choices: [7, 30, 180, 365]).onChange(of: days) { _, _ in cursor = nil }
            PeriodComparison(metric: metric, current: current, prior: prior)
            if !current.values.isEmpty || !prior.values.isEmpty {
                if current.values.isEmpty {
                    note("No readings for the selected period.")
                } else if !current.mixedMethods {
                    plot(period, nights: nights, date: date, current: current, comparison: prior)
                }
                if current.values.isEmpty || current.mixedMethods {
                    VStack(spacing: 10) {
                        readingRow(date, from: current, color: metric.tint)
                        readingRow(previousDate, from: prior, color: Palette.secondaryText)
                    }.precisionPanel()
                }
                note(days > 30 ? "Select a night to see its personal range. Gaps stay blank."
                     : "Tap a date to compare nights. Bands show personal ranges when available.")
                DatePicker("Inspect night", selection: Binding(get: { date }, set: { cursor = $0 }),
                           in: period.start...healthDay(context.day), displayedComponents: .date)
            } else {
                ContentUnavailableView("No overnight readings", systemImage: metric.symbol, description: Text(metric.need))
            }
            NavigationLink {
                MonthReview(context: context, data: data, metric: metric, selected: date)
            } label: {
                Label("Month in Review", systemImage: "calendar").font(.headline).frame(minHeight: 44)
            }.accessibilityIdentifier("trends.month")
        }
    }

    private func readingRow(_ day: Date, from series: NightSeries, color: Color) -> some View {
        HStack {
            Text(shortDate(day))
            Spacer()
            Text(series.values[day].map { "\(metric.display($0)) \(metric.unit)" } ?? "No reading")
                .foregroundStyle(color).monospacedDigit()
        }.font(.subheadline.weight(.semibold))
    }

    @ViewBuilder private func detail(_ period: DateInterval, date: Date, nights: [Night]) -> some View {
        if let reading = nights.first(where: { healthDay($0.date) == date })?.readings[metric] {
            VStack(alignment: .leading, spacing: 5) {
                PrecisionValue(value: metric.display(reading.value), unit: metric.unit, size: 50)
                    .foregroundStyle(metric.tint)
                if metric == .temperature {
                    let direction = reading.value > 0 ? "Warmer" : "Cooler"
                    Text(abs(reading.value) < 0.05 ? "At your usual wrist temperature" : "\(direction) than usual")
                        .font(.headline)
                }
                if let usual = reading.usual {
                    let position = reading.value < usual.lowerBound ? "Below" : reading.value > usual.upperBound ? "Above" : "Within"
                    Text("\(position) your usual range · \(metric.display(usual.lowerBound)) to \(metric.display(usual.upperBound)) \(metric.unit)")
                        .font(.subheadline.weight(.medium))
                } else {
                    note("Usual range unknown")
                }
                note("\(reading.method) · \(reading.minutes) min covered")
            }
        } else {
            Label {
                Text(context.sample || cursor != nil ? "No reading for \(shortDate(date))" : "No reading for this night")
                    .font(.title3.weight(.semibold))
            } icon: {
                Image(systemName: metric.symbol).foregroundStyle(metric.tint)
            }
            if context.sample { note(metric.need) }
        }
        if data.nights.contains(where: { $0.readings[metric] != nil }) {
            PeriodPicker(days: $days, choices: [7, 30, 180, 365])
                .onChange(of: days) { _, _ in cursor = nil }
        }
        if !nights.isEmpty {
            plot(period, nights: nights, date: date)
            DatePicker("Inspect night", selection: Binding(get: { date }, set: { cursor = $0 }),
                       in: period.start...healthDay(context.day), displayedComponents: .date)
        }
        if !nights.isEmpty {
            let earlier = healthPeriod(ending: healthDay(period.start, offset: -1), days: days)
            mark("\(days)-night averages")
            PeriodComparison(metric: metric, current: data.series(metric, in: period),
                             prior: data.series(metric, in: earlier))
            DisclosureGroup("Measurement history") {
                LazyVStack(spacing: 0) {
                    ForEach(nights.reversed(), id: \.date) { night in
                        if let reading = night.readings[metric] {
                            Button { cursor = night.date } label: {
                                LabeledContent(shortDate(night.date), value: "\(metric.display(reading.value)) \(metric.unit)")
                                    .frame(minHeight: 44)
                            }
                        }
                    }
                }
            }
        }
    }

    // The full width of a day selects that day, including both sides of its dot.
    private func midpoint(_ date: Date) -> Date {
        let day = healthPeriod(ending: date, days: 1)
        return day.start.addingTimeInterval(day.duration / 2)
    }

    private func plot(_ period: DateInterval, nights: [Night], date: Date, current: NightSeries? = nil,
                      comparison prior: NightSeries? = nil) -> some View {
        let comparison = prior.flatMap { current?.comparable(to: $0) == true ? $0 : nil }
        let pointSize: CGFloat = days <= 30 ? 30 : days <= 180 ? 6 : 4
        return VStack(alignment: .leading, spacing: 8) {
            if comparison != nil {
                HStack(spacing: 16) {
                    Label("Selected", systemImage: "circle.fill").foregroundStyle(metric.tint)
                    Label("Previous", systemImage: "diamond.fill").foregroundStyle(Palette.secondaryText)
                }.font(.caption.weight(.semibold))
            } else { mark(metric.title) }
            Chart {
                if let comparison {
                    ForEach(comparison.dates, id: \.self) { previous in
                        if let value = comparison.values[previous] {
                            PointMark(x: .value("Relative date", midpoint(healthDay(previous, offset: days))),
                                      y: .value("Previous", value))
                                .symbol(.diamond).symbolSize(pointSize)
                                .foregroundStyle(Palette.secondaryText)
                                .accessibilityLabel("Previous period, \(shortDate(previous))")
                        }
                    }
                }
                ForEach(nights, id: \.date) { night in
                    if let reading = night.readings[metric] {
                        let selected = date == healthDay(night.date)
                        if let usual = reading.usual, days <= 30 || selected {
                            RuleMark(x: .value("Date", midpoint(night.date)), yStart: .value("Usual low", usual.lowerBound),
                                     yEnd: .value("Usual high", usual.upperBound))
                                .lineStyle(StrokeStyle(lineWidth: days <= 7 ? 14 : days <= 30 ? 3 : 9, lineCap: .round))
                                .foregroundStyle(metric.tint.opacity(0.27))
                        }
                        PointMark(x: .value("Date", midpoint(night.date)), y: .value(metric.unit, reading.value))
                            .symbolSize(days > 30 && selected ? 48 : pointSize).foregroundStyle(metric.tint)
                    }
                }
                RuleMark(x: .value("Selected", midpoint(date))).lineStyle(StrokeStyle(dash: [4, 4])).foregroundStyle(.secondary)
            }
            .chartXScale(domain: period.start...period.end)
            .chartXAxis {
                if days == 7 {
                    AxisMarks(values: (0..<7).map { midpoint(healthDay(period.start, offset: $0)) }) {
                        AxisValueLabel(format: .dateTime.weekday(.narrow), centered: false)
                    }
                } else {
                    AxisMarks()
                }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .inspectTime($cursor).frame(height: 156)
            if let current, let prior {
                readingRow(date, from: current, color: metric.tint)
                readingRow(healthDay(date, offset: -days), from: prior, color: Palette.secondaryText)
            } else {
                note(days > 30 ? "Select a night to see its personal range. Gaps stay blank."
                     : "Dots show readings. Vertical bands show the personal range when available.")
            }
        }
        .precisionPanel()
    }
}

private struct OvernightRow: View {
    let data: HealthFeatureInputs
    let metric: Measure
    let date: Date
    var comparePrevious = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let reading = data.night(date)?.readings[metric]
        let within = reading.flatMap { $0.usual?.contains($0.value) }
        NavigationLink {
            VitalHistory(context: FeatureContext(day: date), data: data, metric: metric)
        } label: {
            let stack = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                : AnyLayout(HStackLayout(spacing: 8))
            VStack(alignment: .leading, spacing: 4) {
                stack {
                    HStack(spacing: 10) {
                        Image(systemName: metric.symbol).foregroundStyle(metric.tint)
                            .frame(width: 19).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(metric.title).font(.subheadline.weight(.semibold))
                            Text(detail(reading)).font(.caption)
                                .foregroundStyle(!comparePrevious && within == false ? Palette.stress : Palette.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !comparePrevious && type <= .large && reading != nil { trend }
                    if let reading {
                        PrecisionValue(value: metric.display(reading.value), unit: metric.unit, size: 20)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(Palette.secondaryText)
                }
                if !comparePrevious, let reading, let range = reading.usual, range.lowerBound < range.upperBound {
                    rangeTrack(reading.value, range: range)
                }
            }
            .frame(minHeight: 44).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain).multilineTextAlignment(.leading)
        .accessibilityIdentifier("vital.\(metric.rawValue)")
    }

    private func detail(_ reading: HealthFeatureInputs.Reading?) -> String {
        guard let reading else { return "No reading yet" }
        if comparePrevious {
            let pair = data.history(metric, in: healthPeriod(ending: date, days: 2))
            guard pair.count == 2, let prior = pair.first?.readings[metric], prior.method == reading.method else {
                return "No comparable night"
            }
            let delta = reading.value - prior.value
            if metric.display(reading.value) == metric.display(prior.value) { return "Same as previous night" }
            let change = abs(delta).formatted(.number.precision(.fractionLength(0...1)))
            return "\(change) \(metric.unit) \(delta > 0 ? "higher" : "lower")"
        }
        guard let range = reading.usual else { return "No personal range" }
        let position = range.contains(reading.value) ? "Within" : reading.value < range.lowerBound ? "Below" : "Above"
        return "\(position) · \(metric.display(range.lowerBound)) to \(metric.display(range.upperBound))"
    }

    private var trend: some View {
        let values = (-6...0).map { data.night(healthDay(date, offset: $0))?.readings[metric]?.value }
        return Canvas { context, size in
            let points = values.compactMap { $0 }
            guard let low = points.min(), let high = points.max() else { return }
            var previous: CGPoint?
            for (i, value) in values.enumerated() {
                guard let value else { previous = nil; continue }
                let fraction = high == low ? 0.5 : (value - low) / (high - low)
                let point = CGPoint(x: 2 + (size.width - 4) * CGFloat(i) / 6, y: 2 + (size.height - 4) * (1 - fraction))
                if let previous {
                    var path = Path()
                    path.move(to: previous)
                    path.addLine(to: point)
                    context.stroke(path, with: .color(metric.tint), lineWidth: 1.5)
                }
                let radius: CGFloat = i == 6 ? 2.3 : 1.1
                context.fill(Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                   width: radius * 2, height: radius * 2)), with: .color(metric.tint))
                previous = point
            }
        }
        .frame(width: 40, height: 18).accessibilityHidden(true)
    }

    private func rangeTrack(_ value: Double, range: ClosedRange<Double>) -> some View {
        let width = range.upperBound - range.lowerBound
        let left = min(range.lowerBound - width * 0.35, value)
        let right = max(range.upperBound + width * 0.35, value)
        return GeometryReader { proxy in
            let unit = (proxy.size.width - 10) / (right - left)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.secondaryText.opacity(0.22)).frame(height: 3)
                Capsule().fill(Palette.pulse.opacity(0.7)).frame(width: width * unit, height: 3)
                    .offset(x: 5 + (range.lowerBound - left) * unit)
                Circle().fill(range.contains(value) ? Color.primary : Palette.stress)
                    .frame(width: 10, height: 10).offset(x: (value - left) * unit)
            }
        }
        .frame(height: 10).accessibilityHidden(true)
    }
}

struct MonitorReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var exceptionsOnly = false
    @State private var alerts = false

    var body: some View {
        let readings = data.night(context.day)?.readings ?? [:]
        let assessed = readings.values.filter { $0.usual != nil }
        let outside = Measure.allCases.filter { metric in
            guard let reading = readings[metric], let range = reading.usual else { return false }
            return !range.contains(reading.value)
        }
        FeaturePage("Health Monitor", context: context, calibration: .healthMonitor) {
            if assessed.isEmpty {
                Text(readings.isEmpty ? "Waiting for overnight measurements" : "Building your personal ranges").font(.headline)
                note("Once Froop knows your usual range, you can see how each reading compares.")
            } else {
                HStack(spacing: 14) {
                    PrecisionValue(value: "\(assessed.count - outside.count)", unit: "of \(assessed.count)", size: 50)
                        .foregroundStyle(Palette.pulse)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("Within usual range").font(.headline)
                        Text("\(outside.count) outside · \(Measure.allCases.count - assessed.count) unassessed")
                            .font(.footnote).foregroundStyle(Palette.secondaryText)
                    }.multilineTextAlignment(.trailing)
                }
                Toggle("Show changes only", isOn: $exceptionsOnly).font(.subheadline.weight(.medium))
                    .accessibilityIdentifier("monitor.changes")
            }
            VStack(spacing: 0) {
                HStack {
                    mark("Overnight vitals").accessibilityIdentifier("Overnight vitals")
                    Spacer()
                    if !readings.isEmpty { Text("7 nights  ·  Latest").font(.caption).foregroundStyle(Palette.secondaryText) }
                }.padding(.bottom, 10)
                VStack(spacing: 0) {
                    ForEach(exceptionsOnly ? outside : Measure.allCases, id: \.self) { metric in
                        OvernightRow(data: data, metric: metric, date: context.day)
                    }
                    if exceptionsOnly && outside.isEmpty { note("No changes among the assessed measurements.") }
                }
                .padding(.horizontal, 14).padding(.vertical, 4)
                .background(Palette.forest, in: RoundedRectangle(cornerRadius: PrecisionLayout.panelRadius))
            }
            if !assessed.isEmpty && (!exceptionsOnly || !outside.isEmpty) {
                note("Dots show this night. Lines show seven nights.")
            }
            Divider()
            Toggle("Preview change alerts", isOn: $alerts).accessibilityIdentifier("monitor.alerts")
            if alerts {
                if let metric = outside.first, let item = readings[metric], let range = item.usual {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(metric.title, systemImage: "bell.badge").font(.headline)
                        note("\(metric.display(item.value)) \(metric.unit) · Your usual range is \(metric.display(range.lowerBound)) to \(metric.display(range.upperBound)) \(metric.unit).")
                    }.precisionPanel()
                }
                note("Only assessed changes would appear here. Notifications aren’t enabled.")
            }
        }
    }
}

struct RecoveryReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    let calendarFirst: Bool
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    private struct Request: Equatable {
        let end: Date
        let days, revision, retry: Int
        let complete: Bool
    }
    @State private var now = Date.now
    @State private var loaded: (key: Request, nights: [Date: NightEstimate])?
    @State private var failed: Request?
    @State private var retry = 0
    @State private var offset = 0
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var date: Date { healthDay(context.day, offset: offset) }
    private var days: ClosedRange<Int> {
        calendarFirst || expanded ? -27...0 : NightWindow.offsets(including: offset)
    }
    private var request: Request? {
        guard phase == .active, !context.sample, data.nights.isEmpty, let receiver, !receiver.relaying else { return nil }
        let end = healthDay(context.day, offset: days.upperBound)
        let period = RateWindow.overnight(endingOn: end)
        return Request(end: end, days: days.count, revision: receiver.archiveRevision, retry: retry,
                       complete: period.map { BandReceiptPeriod.observed($0, through: now) == $0 } ?? false)
    }
    private var history: [Date: NightEstimate]? { loaded?.key == request ? loaded?.nights : nil }

    private func score(on day: Date) -> (value: Int, method: String)? {
        if let estimate = history?[day], let value = estimate.recovery {
            return (value, estimate.current.fromBand ? "Experimental · Band history" : "Experimental · iPhone recording")
        }
        guard let night = data.night(day), let value = night.score, case .score(_, let method) = night.recovery else { return nil }
        return (value, method)
    }

    var body: some View {
        let selected = FeatureContext(day: date)
        let key = request
        FeaturePage(calendarFirst ? "Recovery calendar" : "Daily recovery", context: selected,
                    calibration: calendarFirst ? .recoveryCalendar : .recovery) {
            if calendarFirst {
                calendar
                RecordedBandInputs(feature: .recoveryCalendar, context: selected)
            }
            if let key, key == failed {
                Button("Couldn’t load your nights. Try again") { retry += 1 }.frame(minHeight: 44)
            } else if key != nil && history == nil {
                ProgressView("Reading your nights…")
            } else {
                summary
            }
            if !calendarFirst { calendar }
            VStack(spacing: 0) {
                if context.sample || !data.nights.isEmpty {
                    HStack {
                        mark("Overnight signals")
                        Spacer()
                        Text("vs. previous night").font(.caption).foregroundStyle(Palette.secondaryText)
                    }.padding(.bottom, 9)
                    VStack(spacing: 0) {
                        ForEach([Measure.variability, .rest, .breathing], id: \.self) { metric in
                            if metric != .variability { Divider() }
                            OvernightRow(data: data, metric: metric, date: date, comparePrevious: true)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 4)
                    .background(Palette.forest, in: RoundedRectangle(cornerRadius: PrecisionLayout.panelRadius))
                } else if let input = history?[date]?.current, input.hasPulse,
                          let ms = input.variability, let bpm = input.lowBPM {
                    VStack(alignment: .leading, spacing: 12) {
                        mark("Overnight signals")
                        LabeledContent("Heart rate variability", value: "\(Int(ms.rounded())) ms")
                        Divider()
                        LabeledContent("Lowest 15-minute average", value: "\(Int(bpm.rounded())) bpm")
                        note(input.fromBand ? "Estimated from your band’s saved history." : "Estimated from your iPhone recording.")
                    }.font(.subheadline.monospacedDigit()).precisionPanel()
                }
                let stages = selected.stages
                NavigationLink {
                    SleepStagesPage(context: selected, timeline: stages)
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Sleep stages", systemImage: "moon.fill").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Palette.sleep)
                            if let time = stages?.asleep {
                                Text(NightWindow.displayTime(time)).font(.title2.weight(.semibold).monospacedDigit())
                            } else if stages != nil {
                                Text("Incomplete").font(.footnote).foregroundStyle(Palette.secondaryText)
                            }
                        }
                        Spacer()
                        if let stages, type < .xxLarge {
                            StageSparkline(night: stages).frame(maxWidth: 156)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(Palette.secondaryText).font(.caption2.bold())
                    }.frame(minHeight: 52).padding(.top, 12).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("recovery.sleep")
            }
        }
        .privacySensitive()
        .task(id: key?.complete) {
            guard let key, !key.complete, let period = RateWindow.overnight(endingOn: key.end) else { return }
            let delay = period.end.addingTimeInterval(LiveSession.maximumCoverageGap).timeIntervalSinceNow
            if delay > 0 {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
            if !Task.isCancelled { now = .now }
        }
        .task(id: key) {
            loaded = nil
            failed = nil
            guard let key, let receiver else { return }
            do {
                let nights = try await receiver.recorder.database.recoveryHistory(endingOn: key.end, days: key.days, through: now)
                if !Task.isCancelled { loaded = (key, nights) }
            } catch {
                if !Task.isCancelled { failed = key }
            }
        }
    }

    @ViewBuilder private var summary: some View {
        if let (value, method) = score(on: date) {
            let previous = score(on: healthDay(date, offset: -1))
            let prior = previous?.method == method ? previous?.value : nil
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
                : AnyLayout(HStackLayout(spacing: 16))
            layout {
                ScoreRing(value: value, tint: Palette.pulse, showsScale: true)
                if type < .xxLarge { Spacer(minLength: 0) }
                VStack(alignment: type >= .xxLarge ? .leading : .trailing, spacing: 4) {
                    if let prior {
                        let difference = value - prior
                        let amount = abs(difference)
                        mark(difference == 0 ? "Unchanged" : difference > 0 ? "Up" : "Down")
                        if difference != 0 {
                            PrecisionValue(value: String(amount), unit: amount == 1 ? "point" : "points", size: 32)
                                .foregroundStyle(.primary)
                        }
                        Text("Previous night  \(prior)%").font(.subheadline.monospacedDigit())
                    } else {
                        Text("No comparable score").font(.headline)
                    }
                    Text(method).font(.caption).foregroundStyle(Palette.secondaryText)
                }
            }
        } else if let estimate = history?[date], estimate.current.hasPulse {
            VStack(alignment: .leading, spacing: 6) {
                Text("Learning your usual range").font(.headline)
                note("\(estimate.pulseNights) of 3 earlier nights recorded the same way in the past week. Keep wearing your MG overnight.")
            }.precisionPanel()
        } else {
            VStack(alignment: .leading, spacing: 6) {
                switch data.night(date)?.recovery {
                case .pending:
                    Text("Result pending").font(.headline)
                    note("The overnight assessment is still pending.")
                case .syncing:
                    Text("Waiting for sync").font(.headline)
                    note("Waiting for the overnight recording to arrive.")
                case .unavailable(let reason):
                    Text("Recovery unavailable").font(.headline)
                    note(reason)
                case .score, nil:
                    Text("No score for this night").font(.headline)
                    note("Recovery needs two hours of heart rate and five clear minutes of beat timing. Check after 8 AM.")
                }
            }.precisionPanel()
        }
    }

    private var calendar: some View {
        let month = calendarFirst || expanded
        let start = healthDay(context.day, offset: days.lowerBound)
        let end = healthDay(context.day, offset: days.upperBound)
        let dateFormat = Date.FormatStyle.dateTime.month().day()
        let weekTitle = "\(start.formatted(dateFormat)) – \(end.formatted(dateFormat))"
        let showBars = !month && days.contains { score(on: healthDay(context.day, offset: $0)) != nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                mark(month ? "Last 28 days" : weekTitle)
                Spacer()
                if !calendarFirst {
                    Button(month ? "Show week" : "28 days", systemImage: "calendar") {
                        expanded.toggle()
                    }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    .accessibilityIdentifier("recovery.period")
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2),
                                     count: type >= .xxLarge ? 3 : 7), spacing: 6) {
                ForEach(days, id: \.self) { index in
                    let day = healthDay(context.day, offset: index)
                    let score = self.score(on: day)?.value
                    let selected = index == offset
                    Button { offset = index } label: {
                        VStack(spacing: 4) {
                            if month || !showBars {
                                Text(day, format: .dateTime.day()).font(.caption).foregroundStyle(Palette.secondaryText)
                            }
                            Text(score.map(String.init) ?? "–").font(.footnote.weight(.semibold).monospacedDigit())
                            if showBars {
                                ZStack(alignment: .bottom) {
                                    if let score {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Palette.pulse.opacity(selected ? 1 : 0.58))
                                            .frame(width: 17, height: max(2, 0.56 * CGFloat(score)))
                                    }
                                }.frame(height: 56, alignment: .bottom)
                            }
                            if !month {
                                Text(day, format: .dateTime.weekday(.narrow)).font(.caption)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 48).padding(.vertical, 5)
                        .background(Palette.pulse.opacity(month ? Double(score ?? 0) / 460 : 0), in: RoundedRectangle(cornerRadius: 9))
                        .overlay { if selected { RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.action) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recovery.day.\(index)")
                    .accessibilityLabel(shortDate(day)).accessibilityValue(score.map { "\($0) percent recovery" } ?? "No score")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.animation(reduceMotion ? nil : .snappy(duration: 0.28), value: offset)
            if month { note("Select a date to review it. A dash means there’s no score.") }
        }
    }
}

extension StressTimeline {
    struct Estimate: Sendable {
        let spans: [Span]
        let priorDays: Int
        let source: String
    }

    static func estimate(day: DateInterval, through now: Date, database: LiveDatabase,
                         workouts: [RunRecord]) async throws -> Estimate {
        let phone = try await recorded(day: day, through: now, database: database, workouts: workouts)
        // Never compare one source’s timing against the other source’s baseline.
        if phone.spans.isEmpty {
            let band = try await compare(day: day, through: now, workouts: workouts) { interval in
                try await database.storedStressMinutes(in: interval)
            }
            if !band.spans.isEmpty || band.priorDays > phone.priorDays {
                return Estimate(spans: band.spans, priorDays: band.priorDays, source: "Band history")
            }
        }
        return Estimate(spans: phone.spans, priorDays: phone.priorDays, source: "iPhone recording")
    }
}

extension StressTimeline.Span.Level {
    var tint: Color {
        switch self {
        case .low: Palette.activity
        case .moderate: Palette.stress
        case .high: Palette.heart
        }
    }
}

struct StressTrace: View {
    let records: [StressTimeline.Span]
    let start: Date
    let end: Date
    let cursor: Date?

    var body: some View {
        Chart {
            ForEach(records.indices, id: \.self) { index in
                let item = records[index]
                if item.workout {
                    RectangleMark(xStart: .value("Start", item.time.start), xEnd: .value("End", item.time.end))
                        .foregroundStyle(Palette.activity.opacity(0.18))
                }
                RectangleMark(xStart: .value("From", item.time.start), xEnd: .value("Until", item.time.end),
                              yStart: .value("Base", 0.0), yEnd: .value("Level", item.value))
                    .foregroundStyle(LinearGradient(colors: [item.level.tint.opacity(0.33), item.level.tint.opacity(0.035)],
                                                    startPoint: .top, endPoint: .bottom))
                if index > 0, records[index - 1].time.end == item.time.start {
                    RuleMark(x: .value("Change", item.time.start),
                             yStart: .value("Previous level", records[index - 1].value),
                             yEnd: .value("Current level", item.value))
                        .foregroundStyle(item.level.tint.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                }
                RuleMark(xStart: .value("From", item.time.start), xEnd: .value("Until", item.time.end), y: .value("Level", item.value))
                    .foregroundStyle(item.level.tint).lineStyle(StrokeStyle(lineWidth: 2.5))
            }
            if cursor == nil, let last = records.last {
                RuleMark(x: .value("Last reading", last.time.end))
                    .foregroundStyle(Palette.secondaryText).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .accessibilityHidden(true)
                PointMark(x: .value("Last reading", last.time.end), y: .value("Score", last.value))
                    .foregroundStyle(last.level.tint).symbolSize(36)
                    .accessibilityHidden(true)
            }
            if let cursor {
                RuleMark(x: .value("Selected", cursor)).lineStyle(StrokeStyle(dash: [3, 3])).foregroundStyle(Color.primary)
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: -0.05...3.05)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, 1.0, 2.0, 3.0]) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 4]))
                AxisValueLabel()
            }
        }
    }
}

struct StressReview: View {
    typealias Interval = StressTimeline.Span
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(Receiver.self) private var receiver: Receiver?
    @Environment(\.scenePhase) private var phase
    private struct Request: Equatable {
        let day: DateInterval
        let revision: Int
        let retry: Int
    }
    @State private var retry = 0
    @State private var loaded: (key: Request, spans: [Interval], priorDays: Int, source: String, through: Date)?
    @State private var failed: Request?
    let context: FeatureContext
    let data: HealthFeatureInputs
    let summaryFirst: Bool
    @State private var cursor: Date?
    @State private var includeTraining = true
    @State private var reminders = false
    @State private var reminder = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: .now) ?? .now
    @State private var feeling = "Unanswered"
    @State private var breathing = false

    var body: some View {
        let day = healthPeriod(ending: context.day, days: 1)
        let request = receiver.flatMap { source in
            phase == .active && !context.sample && data.stress.isEmpty && !source.relaying
                ? Request(day: day, revision: source.archiveRevision, retry: retry) : nil
        }
        let result = loaded?.key == request ? loaded : nil
        FeaturePage(summaryFirst ? "Stress summary" : "Stress Monitor", context: context,
                    calibration: summaryFirst ? .stressSummary : .stress) {
            if let request, failed == request {
                note("Couldn’t read your saved heartbeats.")
                Button("Try again") { retry += 1 }
            } else if request != nil && result == nil {
                ProgressView("Comparing your heartbeats…")
            } else if let timeline = StressTimeline(day: day, through: result?.through ?? .now, spans: result?.spans ?? data.stress) {
                if let result, result.priorDays > 0 {
                    mark(result.source)
                }
                if timeline.spans.isEmpty {
                    Label("No stress reading", systemImage: "gauge.with.dots.needle.33percent")
                        .font(.title2.weight(.semibold)).foregroundStyle(Palette.stress)
                    if let days = result?.priorDays, days < 3 {
                        note("Learning your usual rhythm · \(days) of 3 days. Each needs five clear minutes of beat timing in the previous week.")
                    } else {
                        note("Froop needs clear minutes of heart rate and beat timing on this day. Check-ins stay separate.")
                    }
                } else {
                    let records = timeline.spans.filter { includeTraining || !$0.workout }
                    if summaryFirst { summary(records, timeline) }
                    if timeline.workoutTime > 0 {
                        Toggle("Include workouts", isOn: $includeTraining).font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("stress.workouts")
                    }
                    if records.isEmpty {
                        note("Only workout intervals are available. Include workouts to see the trace.")
                    } else {
                        trace(records, timeline)
                    }
                    if !summaryFirst { summary(records, timeline) }
                    if let result {
                        note("Experimental · Compares pulse and beat variability with \(result.priorDays) previous days. Exercise can raise the score. It doesn’t measure how you feel.")
                    }
                }
            } else {
                note("Conflicting time intervals. Stress and duration are unavailable for this day.")
            }
            if result != nil {
                Button("Refresh readings", systemImage: "arrow.clockwise") { retry += 1 }
                    .frame(minHeight: 44)
            }
            Button("Guided breathing", systemImage: "wind") { breathing = true }
                .font(.headline).frame(minHeight: 44).padding(.horizontal, 18)
                .pulseGlass(in: Capsule(), interactive: true)
                .accessibilityIdentifier("stress.breathe")
            Divider()
            mark("Personal check-in")
            Picker("How do you feel?", selection: $feeling) {
                ForEach(["Unanswered", "Relaxed", "Neutral", "Tense"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
            note("Your answer stays in this preview and doesn’t change any measurements.")
            Toggle("Evening summary reminder", isOn: $reminders).accessibilityIdentifier("stress.reminder")
            if reminders {
                DatePicker("Local time", selection: $reminder, displayedComponents: .hourAndMinute)
                note("This is a reminder preview. No notification will be scheduled.")
            }
        }
        .task(id: request) {
            cursor = nil
            loaded = nil
            failed = nil
            guard let request, let receiver else { return }
            do {
                repeat {
                    let through = Date.now
                    let value = try await StressTimeline.estimate(day: day, through: through,
                        database: receiver.recorder.database, workouts: try RunLog().read())
                    try Task.checkCancellation()
                    loaded = (request, value.spans, value.priorDays, value.source, through)
                    guard through < day.end else { break }
                    try await Task.sleep(for: .seconds(60))
                } while !Task.isCancelled
            } catch {
                if !Task.isCancelled { failed = request }
            }
        }
        .sheet(isPresented: $breathing) { BreathingMinute() }
    }

    private func summary(_ records: [Interval], _ timeline: StressTimeline) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                mark("Time by level")
                Spacer()
                Text("Through \(timeline.elapsed.end, format: .dateTime.hour().minute())")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
            }
            if !records.isEmpty {
                let observed = records.reduce(0) { $0 + $1.time.duration }
                let low = records.filter { $0.level == .low }.reduce(0) { $0 + $1.time.duration }
                Text("Stress was low for \((low / observed).formatted(.percent.precision(.fractionLength(0)))) of the recorded time.")
                    .font(.headline)
                ForEach(Interval.Level.allCases, id: \.self) { level in
                    let total = records.filter { $0.level == level }.reduce(0) { $0 + $1.time.duration }
                    LabeledContent(level.rawValue, value: NightWindow.duration(total)).font(.subheadline.monospacedDigit())
                    ProgressView(value: total, total: observed).tint(level.tint).accessibilityHidden(true)
                }
            }
            Divider()
            if !includeTraining {
                LabeledContent("Workout time omitted", value: NightWindow.duration(timeline.workoutTime))
            }
            LabeledContent("Unobserved", value: NightWindow.duration(timeline.missing))
        }
        .font(.subheadline.monospacedDigit()).precisionPanel()
    }

    private func trace(_ records: [Interval], _ timeline: StressTimeline) -> some View {
        // Fit the trace to the recorded portion of the day. Keep internal gaps and
        // the same domain when workout intervals are hidden.
        let start = timeline.spans.first?.time.start ?? timeline.elapsed.start
        let end = timeline.spans.last?.time.end ?? timeline.elapsed.end
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                mark(cursor == nil ? "Last measured" : "Selected time")
                Spacer()
                if cursor != nil {
                    Button("Latest") { cursor = nil }.font(.footnote.weight(.semibold))
                        .frame(minWidth: 55, minHeight: 44).accessibilityIdentifier("stress.latest")
                }
            }.frame(height: 24)
            let selected = cursor.flatMap { timeline.span(at: $0) }
            if let record = cursor == nil ? records.last : selected, includeTraining || !record.workout {
                PrecisionValue(value: record.value.formatted(.number.precision(.fractionLength(1))),
                               unit: "of 3 · \(record.level.rawValue)", size: 46).foregroundStyle(record.level.tint)
                    .contentTransition(.numericText(value: record.value))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: record.value)
                Text("\(record.time.start.formatted(date: .omitted, time: .shortened)) – \(record.time.end.formatted(date: .omitted, time: .shortened))\(record.workout ? " · Workout" : "")")
                    .font(.subheadline.monospacedDigit())
            } else if let cursor {
                Text("—").font(.system(size: 46, weight: .semibold))
                Text("\(cursor, format: .dateTime.hour().minute()) · \(selected?.workout == true ? "Workout omitted" : "No reading")")
                    .font(.subheadline.monospacedDigit())
            }
            StressTrace(records: records, start: start, end: end, cursor: cursor)
            .inspectTime($cursor).frame(height: 176)
            .accessibilityIdentifier("stress.trace")
            Text("Recorded span · \(start, format: .dateTime.hour().minute()) – \(end, format: .dateTime.hour().minute())")
                .font(.footnote.weight(.medium).monospacedDigit())
            Text(includeTraining && timeline.workoutTime > 0 ? "Blue shading marks workouts. Gaps have no reading." : "Tap a time to inspect it. Gaps have no reading.")
                .font(.footnote).foregroundStyle(Palette.secondaryText)
        }.precisionPanel(tint: Palette.stress)
    }
}

// MARK: - Heart checks

private struct TracingReview: View {
    @Environment(Receiver.self) private var receiver: Receiver?
    let context: FeatureContext
    let data: HealthFeatureInputs
    let screening: Bool
    @State private var date: Date?
    @State private var offset = 0
    @State private var preview = false
    @State private var reviewSetup = false

    var body: some View {
        let records = data.tracings.filter { $0.date < healthDay(context.day, offset: 1) }.sorted { $0.date > $1.date }
        FeaturePage(screening ? "AFib screening" : "ECG", context: context) {
            if !screening, !context.sample, SensorLink.windowReleased, let receiver {
                NavigationLink {
                    SensorView(receiver: receiver)
                } label: {
                    Label("Open MG signals for live ECG", systemImage: "waveform.path.ecg")
                }
                note("Select Live ECG and choose your wrist. Keep Froop open through the stop check. This research recording doesn’t include rhythm screening.")
            } else if records.isEmpty && !screening {
                MeasurementGuide(kind: .ecg)
            } else {
                DisclosureGroup("How to record a 30-second ECG", isExpanded: $reviewSetup) {
                    MeasurementGuide(kind: .ecg)
                }.frame(minHeight: 44)
            }
            if let first = records.first {
                let selected = records.first(where: { $0.date == date }) ?? first
                Picker("Recording", selection: Binding(get: { selected.date }, set: { newDate in
                    date = newDate
                    offset = 0
                    preview = false
                })) {
                    ForEach(records, id: \.date) { record in
                        Text(record.date.formatted(date: .abbreviated, time: .shortened)).tag(record.date)
                    }
                }
                .pickerStyle(.menu)
                if selected.usableContact && !selected.millivolts.isEmpty && selected.secondsPerPoint > 0 {
                    if screening { finding(selected) }
                    waveform(selected)
                    if !screening { finding(selected) }
                    Toggle("Preview report", isOn: $preview)
                    if preview {
                        VStack(alignment: .leading, spacing: 8) {
                            mark("ECG report")
                            Text(selected.date.formatted(date: .long, time: .shortened))
                            note("Single lead · \(selected.millivolts.count) samples · Contact accepted")
                            Text(selected.interpretation ?? "No interpretation")
                            note("The preview stays on this screen. Sharing requires an authorized report.")
                        }.precisionPanel()
                    }
                } else {
                    Label("Recording excluded", systemImage: "exclamationmark.circle").font(.headline)
                    note("Contact or signal quality was insufficient. There’s no tracing or rhythm interpretation to review.")
                }
            } else {
                Text(screening ? "No eligible ECG" : "No calibrated ECG report").font(.title3.bold())
                note("A saved experimental signal can’t provide a rhythm diagnosis.")
            }
        }
    }

    private func finding(_ record: HealthFeatureInputs.Tracing) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            mark("Recording interpretation")
            Text(record.interpretation ?? "Unavailable").font(.title2.weight(.semibold))
            note("An inconclusive result can’t determine rhythm. This preview does not perform screening.")
        }
    }

    private func waveform(_ record: HealthFeatureInputs.Tracing) -> some View {
        let width = max(1, Int(3 / record.secondsPerPoint))
        let start = min(offset * width, record.millivolts.count)
        let end = min(start + width, record.millivolts.count)
        return VStack(alignment: .leading, spacing: 10) {
            mark("Electrical tracing · mV")
            Chart {
                ForEach(start..<end, id: \.self) { index in
                    LineMark(x: .value("Seconds", Double(index) * record.secondsPerPoint),
                             y: .value("mV", record.millivolts[index])).foregroundStyle(Palette.heart)
                }
            }
            .frame(height: 148)
            Stepper("Seconds \(offset * 3)–\((offset + 1) * 3)", value: $offset,
                    in: 0...max(0, (record.millivolts.count - 1) / width))
        }.precisionPanel()
    }
}

private struct RhythmReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var requested = false
    @State private var includeDetails = false
    @State private var days = 30

    var body: some View {
        FeaturePage("Rhythm notifications", context: context) {
            Label("Monitoring unavailable", systemImage: "bell.slash").font(.headline)
            note("Irregular rhythm monitoring needs its own authorization. A silent history provides no information about heart rhythm.")
            Toggle("Preview notification preferences", isOn: $requested)
            if requested {
                Toggle("Include details on the Lock Screen", isOn: $includeDetails)
                VStack(alignment: .leading, spacing: 6) {
                    mark("Notification preview")
                    Text(includeDetails ? "Open Froop to review a rhythm notification." : "Open Froop to review an update.")
                    note("No monitoring or notifications have been enabled.")
                }.precisionPanel()
            }
            mark("Notification history")
            PeriodPicker(days: $days, choices: [7, 30, 180])
            let period = healthPeriod(ending: context.day, days: days)
            let events = data.rhythmNotices.filter { period.start <= $0 && $0 < period.end }
            if events.isEmpty { note("No notifications available for these dates.") }
            ForEach(events, id: \.self) { date in
                DisclosureGroup(date.formatted(date: .abbreviated, time: .shortened)) {
                    note("Historical notification only. No ECG interpretation is attached.")
                }
            }
        }
    }
}

private struct PressureReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var showCuff = false
    @State private var days = 7
    @State private var cursor: Date?

    var body: some View {
        let period = healthPeriod(ending: context.day, days: days)
        let pairs = data.pressure.filter { $0.date >= period.start && $0.date < period.end }.sorted { $0.date < $1.date }
        FeaturePage("Blood pressure", context: context) {
            let progress = context.calibration(now: .now).progress(.bloodPressure)
            if data.calibratedUntil == nil {
                MeasurementGuide(kind: .cuff)
            } else {
                DisclosureGroup("Upper-arm cuff setup", isExpanded: $showCuff) {
                    MeasurementGuide(kind: .cuff)
                }.frame(minHeight: 44)
            }
            if let date = data.calibratedUntil, date >= context.day, progress.canShowResult {
                Label(progress.status, systemImage: "calendar").font(.subheadline)
                if progress.phase == .recalibrationDue { note("Refresh the calibration with three new cuff readings.") }
                if let last = pairs.last {
                    let selected = cursor.flatMap { date in pairs.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }
                    if let point = cursor == nil ? last : selected {
                        PrecisionValue(value: "\(point.systolic)/\(point.diastolic)", unit: "mmHg", size: 44)
                        note("\(shortDate(point.date)) · \(point.source)")
                        Text("\(point.systolic) during a beat · \(point.diastolic) between beats")
                            .font(.subheadline)
                    } else { note("No paired reading for this day.") }
                    Chart {
                        ForEach(pairs, id: \.date) { pair in
                            RuleMark(x: .value("Date", pair.date), yStart: .value("Diastolic", pair.diastolic),
                                     yEnd: .value("Systolic", pair.systolic)).foregroundStyle(Palette.secondaryText)
                            PointMark(x: .value("Date", pair.date), y: .value("Systolic", pair.systolic)).foregroundStyle(Palette.heart)
                            PointMark(x: .value("Date", pair.date), y: .value("Diastolic", pair.diastolic)).foregroundStyle(Palette.activity)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false)).chartXScale(domain: period.start...period.end)
                    .chartXSelection(value: $cursor).frame(height: 170).precisionPanel()
                    note("Upper dots · Systolic     Lower dots · Diastolic")
                } else { note("No paired readings in this period.") }
            } else {
                Text(data.calibratedUntil == nil ? "No blood pressure reading" : progress.canShowResult ? "Calibration expired" : progress.status).font(.title3.bold())
                note("You’ll need readings from a blood pressure cuff and an up-to-date calibration. Heart rate alone isn’t enough.")
            }
            PeriodPicker(days: $days, choices: [7, 30, 180]).onChange(of: days) { _, _ in cursor = nil }
            note(rangeTitle(period))
            DisclosureGroup("Review requirements") {
                note("Each reading needs a date, source and paired values in mmHg. Froop can’t estimate pressure from heart rate alone.")
            }
        }
    }
}

// MARK: - Private drafts

private struct Checklist: View {
    let items: [String]
    @Binding var checked: Set<String>

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.self) { item in
                Button {
                    if checked.contains(item) { checked.remove(item) } else { checked.insert(item) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: checked.contains(item) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(checked.contains(item) ? Palette.action : Palette.secondaryText)
                        Text(item).multilineTextAlignment(.leading)
                        Spacer()
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(checked.contains(item) ? "Selected" : "Unselected")
            }
        }.precisionPanel()
    }
}

private struct CycleReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    let predictions: Bool
    @State private var optedIn = false
    @State private var showForecast = false
    @State private var selected: Date?
    @State private var diary: [Date: Set<String>] = [:]

    var body: some View {
        FeaturePage(predictions ? "Symptom forecasts" : "Cycle & symptoms", context: context) {
            Toggle("Use a private calendar in this preview", isOn: $optedIn)
                .onChange(of: optedIn) { _, value in
                    if !value { diary = [:]; selected = nil; showForecast = false }
                }
            note("Entries stay on this page. Turning the calendar off clears this draft. Unanswered days stay unknown.")
            if optedIn {
                if predictions { forecast }
                let date = healthDay(selected ?? context.day)
                DatePicker("Log date", selection: Binding(get: { date }, set: { selected = healthDay($0) }),
                           in: ...context.day, displayedComponents: .date)
                mark("Logged symptoms")
                Checklist(items: ["Period", "Cramps", "Headache", "Low energy", "Bloating"],
                          checked: Binding(get: { diary[date] ?? [] }, set: { diary[date] = $0.isEmpty ? nil : $0 }))
                if !diary.isEmpty {
                    mark("Your entries")
                    ForEach(diary.keys.sorted(by: >), id: \.self) { entry in
                        Button { selected = entry } label: {
                            LabeledContent(shortDate(entry), value: (diary[entry] ?? []).sorted().joined(separator: ", "))
                                .frame(minHeight: 44)
                        }
                    }
                }
                if !predictions { forecast }
            }
        }
    }

    private var forecast: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Show predicted windows", isOn: $showForecast)
            if showForecast {
                if let window = data.forecast {
                    Label("Possible symptom window", systemImage: "calendar.badge.clock").font(.headline)
                    Text(rangeTitle(window)).monospacedDigit()
                    note("An uncertain forecast, separate from your entries. Turn off predictions to hide it.")
                } else {
                    note("A forecast needs enough dated cycles and symptoms. Adding a single entry won’t generate one.")
                }
            }
        }.precisionPanel()
    }
}

private struct LifeStageReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var optedIn = false
    @State private var postpartum = false
    @State private var anchor: Date?
    @State private var metric = Measure.rest

    var body: some View {
        FeaturePage("Pregnancy & postpartum", context: context) {
            Toggle("Preview a private timeline", isOn: $optedIn)
                .onChange(of: optedIn) { _, enabled in if !enabled { anchor = nil; postpartum = false } }
            note("You choose the context and date. Froop doesn’t infer a pregnancy or stage.")
            if optedIn {
                Picker("Context", selection: $postpartum) {
                    Text("Pregnancy").tag(false)
                    Text("Postpartum").tag(true)
                }.onChange(of: postpartum) { _, _ in anchor = nil }
                if let anchor {
                    let days = Calendar.current.dateComponents([.day], from: healthDay(anchor), to: healthDay(context.day)).day ?? 0
                    VStack(alignment: .leading, spacing: 8) {
                        DatePicker(postpartum ? "Birth date" : "Timeline start",
                                   selection: Binding(get: { anchor }, set: { self.anchor = $0 }),
                                   in: ...context.day, displayedComponents: .date)
                        PrecisionValue(value: String(days), unit: "days since this date", size: 38)
                        note("Calendar time only. No clinical stage is assigned.")
                    }.precisionPanel()
                    SignalPicker(metric: $metric)
                    timeline(from: anchor)
                    Button("Clear date") { self.anchor = nil }.frame(minHeight: 44)
                } else {
                    Button("Choose a timeline date", systemImage: "calendar") { anchor = context.day }
                        .frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder private func timeline(from start: Date) -> some View {
        let period = DateInterval(start: healthDay(start, offset: -7), end: healthDay(context.day, offset: 1))
        let history = data.history(metric, in: period)
        if history.isEmpty {
            note("There aren’t enough \(metric.title.lowercased()) readings to compare these dates.")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                mark("\(metric.title) · \(metric.unit)")
                Chart {
                    ForEach(history, id: \.date) { night in
                        if let value = night.readings[metric]?.value {
                            PointMark(x: .value("Night", night.date), y: .value(metric.unit, value))
                                .foregroundStyle(metric.tint)
                        }
                    }
                    RuleMark(x: .value("Start", healthDay(start))).lineStyle(StrokeStyle(dash: [4, 3]))
                }
                .chartXScale(domain: period.start...period.end)
                .chartYScale(domain: .automatic(includesZero: false)).frame(height: 150)
                note("The dashed line marks your chosen date. The chart starts one week earlier for context.")
            }.precisionPanel()
        }
    }
}

private struct GoalReview: View {
    let context: FeatureContext
    @State private var show = false
    @State private var selected: Set<String> = []
    @State private var completed: Set<String> = []
    private let options = ["Movement", "Strength", "Hydration", "Protein"]

    var body: some View {
        FeaturePage("GLP-1 companion", context: context) {
            Toggle("Preview a personal checklist", isOn: $show)
                .onChange(of: show) { _, enabled in if !enabled { selected = []; completed = [] } }
            note("Choose your own goals. This checklist doesn’t assume medication use or provide dosing advice.")
            if show {
                mark("Choose goals")
                Checklist(items: options, checked: $selected)
                    .onChange(of: selected) { _, current in completed.formIntersection(current) }
                if !selected.isEmpty {
                    mark("Daily check-in")
                    PrecisionValue(value: String(completed.count), unit: "of \(selected.count) completed", size: 38)
                    ProgressView(value: Double(completed.count), total: Double(selected.count)).tint(Palette.action)
                    Checklist(items: options.filter { selected.contains($0) }, checked: $completed)
                }
            }
        }
    }
}

// MARK: - Longitudinal views

private struct HabitReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var habit = "Late caffeine"
    @State private var days = 30

    var body: some View {
        let period = healthPeriod(ending: context.day, days: days)
        let nights = data.nights.filter { $0.date >= period.start && $0.date < period.end }
        let withHabit = scores(nights, answer: true)
        let without = scores(nights, answer: false)
        FeaturePage("Behavior insights", context: context) {
            Picker("Prior-day habit", selection: $habit) {
                ForEach(["Late caffeine", "Evening screen time", "Outdoor walk"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu)
            PeriodPicker(days: $days, choices: [7, 30, 180])
            note(rangeTitle(period))
            VStack(alignment: .leading, spacing: 12) {
                mark("Next-day recovery")
                LabeledContent("With habit", value: "\(withHabit.count) days")
                LabeledContent("Without habit", value: "\(without.count) days")
                LabeledContent("Missing answer or score", value: "\(max(0, days - withHabit.count - without.count)) days")
                if withHabit.count >= 5 && without.count >= 5 {
                    Divider()
                    bar("With habit", withHabit)
                    bar("Without habit", without)
                    note("These group averages describe an association. Training, sleep and other habits can also differ.")
                } else {
                    note("The preview needs at least five answered days with a recovery score in each group.")
                }
            }.precisionPanel()
        }
    }

    private func scores(_ nights: [Night], answer: Bool) -> [Int] {
        nights.compactMap { night in
            guard night.habits[habit] == answer, case .score(let value, _) = night.recovery else { return nil }
            return value
        }
    }

    private func bar(_ title: String, _ values: [Int]) -> some View {
        let average = Double(values.reduce(0, +)) / Double(values.count)
        return VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title, value: "\(Int(average.rounded()))%")
            ProgressView(value: average, total: 100).tint(Palette.pulse)
        }
    }
}

private struct MonthReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State var metric = Measure.rest
    @State private var offset = 0
    @State private var selected: Date?

    init(context: FeatureContext, data: HealthFeatureInputs, metric: Measure = .rest, selected: Date? = nil) {
        self.context = context
        self.data = data
        _metric = State(initialValue: metric)
        _selected = State(initialValue: selected)
        let cal = Calendar.current
        if let selected, let start = cal.dateInterval(of: .month, for: selected)?.start,
           let end = cal.dateInterval(of: .month, for: context.day)?.start {
            _offset = State(initialValue: cal.dateComponents([.month], from: start, to: end).month ?? 0)
        }
    }

    var body: some View {
        if let month = NightSeries.Month(through: context.day, monthsBack: offset) {
            let series = data.series(metric, in: month.visible)
            let day = selected ?? healthDay(month.visible.end, offset: -1)
            FeaturePage("Month in Review", context: FeatureContext(day: day)) {
                VStack(spacing: 4) {
                    HStack {
                        turn(-1)
                        Spacer()
                        VStack(spacing: 2) {
                            Text(month.full.start, format: .dateTime.month(.wide).year())
                                .font(.title3.weight(.semibold))
                            Text(month.visible.end < month.full.end ? "Month in progress" : "Full month")
                                .font(.caption).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer()
                        turn(1)
                    }
                    SignalPicker(metric: $metric)
                }
                calendar(month, series: series, day: day)
                mark("Same days last month")
                PeriodComparison(metric: metric, current: data.series(metric, in: month.matched),
                                 prior: data.series(metric, in: month.previous))
                if month.matched.end < month.visible.end {
                    note("Only the first \(Calendar.current.component(.day, from: month.matched.end.addingTimeInterval(-1))) days have a match last month. Later dates still appear above.")
                }
                if !series.missing.isEmpty {
                    DisclosureGroup("Missing nights · \(series.missing.count)") {
                        note(series.missing.map(shortDate).joined(separator: " · ")).padding(.vertical, 6)
                    }.frame(minHeight: 44)
                }
                NavigationLink {
                    ReportReview(context: FeatureContext(day: day), data: data)
                } label: {
                    Label("Health report through \(shortDate(day))", systemImage: "doc.text")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }.accessibilityIdentifier("month.report")
            }
        }
    }

    private func turn(_ direction: Int) -> some View {
        Button {
            selected = nil
            offset -= direction
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right").frame(width: 44, height: 44)
        }
        .disabled(!(0...12).contains(offset - direction))
        .accessibilityLabel(direction < 0 ? "Previous month" : "Next month")
    }

    private func calendar(_ month: NightSeries.Month, series: NightSeries, day: Date) -> some View {
        let cal = Calendar.current
        let count = cal.dateComponents([.day], from: month.full.start, to: month.full.end).day ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(series.values.count) of \(series.dates.count) nights").font(.headline.monospacedDigit())
                Spacer()
                Text(metric.unit).font(.caption.weight(.medium)).foregroundStyle(Palette.secondaryText)
            }
            HStack(spacing: 1) {
                ForEach(0..<7, id: \.self) { index in
                    Text(cal.veryShortStandaloneWeekdaySymbols[(index + cal.firstWeekday - 1) % 7])
                        .font(.caption.bold()).foregroundStyle(Palette.secondaryText)
                        .frame(maxWidth: .infinity).accessibilityHidden(true)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: 7), spacing: 3) {
                ForEach((-month.firstColumn)..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(0..<count, id: \.self) { index in
                    let date = healthDay(month.full.start, offset: index)
                    let future = date >= month.visible.end
                    let value = series.values[date]
                    let isSelected = day == date
                    Button { selected = date } label: {
                        VStack(spacing: 3) {
                            Text(date, format: .dateTime.day()).font(.caption)
                                .foregroundStyle(future ? Palette.secondaryText.opacity(0.45) : Palette.secondaryText)
                            Text(future ? " " : value.map(metric.display) ?? "—")
                                .font(.footnote.bold().monospacedDigit()).minimumScaleFactor(0.72).lineLimit(1)
                                .foregroundStyle(value == nil ? Palette.secondaryText : metric.tint)
                        }
                        .frame(maxWidth: .infinity, minHeight: 45)
                        .background(metric.tint.opacity(value == nil ? 0 : 0.09), in: RoundedRectangle(cornerRadius: 8))
                        .overlay { if isSelected { RoundedRectangle(cornerRadius: 8).strokeBorder(metric.tint, lineWidth: 1.5) } }
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(future)
                        .accessibilityLabel(shortDate(date))
                        .accessibilityValue(future ? "Upcoming" : value.map { "\(metric.display($0)) \(metric.unit)" } ?? "Missing")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("month.day.\(index + 1)")
                }
            }
            Divider()
            NavigationLink {
                VitalHistory(context: FeatureContext(day: day), data: data, metric: metric)
            } label: {
                HStack {
                    Text(day, format: .dateTime.weekday().month().day())
                    Spacer()
                    Text(series.values[day].map { "\(metric.display($0)) \(metric.unit)" } ?? "No reading")
                    Image(systemName: "chevron.right").font(.caption.bold())
                }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }.accessibilityIdentifier("month.detail")
        }.precisionPanel()
    }
}

private struct ReportReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var days = 30
    @State private var fields: Set<String> = []

    var body: some View {
        let period = healthPeriod(ending: context.day, days: days)
        let selected = Measure.allCases.filter { fields.contains($0.title) }
        let report = HealthReport(dates: rangeTitle(period), sample: context.sample, rows: selected.map { metric in
            let series = data.series(metric, in: period)
            let mean = series.average.map { "\(averageText($0)) \(metric.unit)" }
            return HealthReport.Row(title: metric.title, mean: mean ?? (series.mixedMethods ? "Methods differ" : "No readings"),
                                    dates: series.dates, missing: Set(series.missing))
        })
        FeaturePage("Health report", context: context) {
            PeriodPicker(days: $days, choices: [30, 180])
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: "doc.text").font(.title2).foregroundStyle(Palette.activity)
                    Text("\(days)-day summary").font(.title2.weight(.semibold))
                }
                Text(report.dates).font(.subheadline).foregroundStyle(Palette.secondaryText)
                Divider()
                Label("Private preview on this iPhone", systemImage: "lock.fill")
                    .font(.footnote.weight(.medium)).foregroundStyle(Palette.secondaryText)
            }.precisionPanel()
            mark("Measurements to include")
            VStack(spacing: 0) {
                ForEach(Measure.allCases, id: \.self) { metric in
                    let checked = fields.contains(metric.title)
                    if metric != .rest { Divider() }
                    Button {
                        if checked { fields.remove(metric.title) } else { fields.insert(metric.title) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: metric.symbol).foregroundStyle(metric.tint).frame(width: 24)
                            Text(metric.title).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading)
                            Spacer()
                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(checked ? Palette.action : Palette.secondaryText).font(.title3)
                        }.frame(minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityValue(checked ? "Selected" : "Unselected")
                    .accessibilityIdentifier("report.field.\(metric.rawValue)")
                }
            }.precisionPanel()
            NavigationLink {
                ReportContents(context: context, report: report) { fields.removeAll() }
            } label: {
                Text(selected.isEmpty ? "Preview report" : "Preview report · \(selected.count)")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(selected.isEmpty ? Palette.secondaryText : Palette.night)
                    .background(selected.isEmpty ? Palette.upper : Palette.action, in: Capsule())
            }.buttonStyle(.plain).disabled(selected.isEmpty).accessibilityIdentifier("report.preview")
            note("Only selected averages, dates and coverage appear in the report. Raw readings and journal answers stay private.")
        }
    }
}

private struct ReportContents: View {
    let context: FeatureContext
    let report: HealthReport
    let cancel: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var document: PDFDocument?
    @State private var showing = false
    @State private var failed = false

    var body: some View {
        FeaturePage("Report preview", context: context) {
            Text(report.dates).font(.headline)
            if report.available {
                Button {
                    document = report.render()
                    failed = document == nil
                    showing = !failed
                } label: {
                    Label("View PDF", systemImage: "doc.richtext")
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(Palette.night).background(Palette.action, in: Capsule())
                }.accessibilityIdentifier("report.pdf")
                if failed { note("The PDF couldn’t be prepared. Your selection is unchanged.") }
            } else {
                note("There are no recorded nights for these measurements. Choose another period or edit the selection.")
            }
            ForEach(report.rows) { row in
                VStack(alignment: .leading, spacing: 8) {
                    mark(row.title)
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.mean).font(.title3.weight(.semibold).monospacedDigit())
                        Spacer()
                        Text(row.coverage).font(.caption).foregroundStyle(Palette.secondaryText)
                    }
                    ProgressView(value: Double(row.covered), total: Double(row.dates.count)).tint(Palette.activity)
                    if !row.missing.isEmpty {
                        DisclosureGroup("\(row.missing.count) missing nights") {
                            note(row.missing.sorted().map(shortDate).joined(separator: " · ")).padding(.top, 6)
                        }.frame(minHeight: 44)
                    }
                }.precisionPanel()
            }
            note("The preview stays on this iPhone. Nothing has been saved or shared.")
            HStack {
                Button("Edit selection") { dismiss() }.frame(minHeight: 44)
                Spacer()
                Button("Cancel preview", role: .cancel) { cancel(); dismiss() }.frame(minHeight: 44)
                    .accessibilityIdentifier("report.cancel")
            }
        }
        .sheet(isPresented: $showing, onDismiss: { document = nil }) {
            NavigationStack {
                if let document {
                    HealthReportPages(document: document)
                        .privacySensitive().opacity(phase == .active ? 1 : 0)
                        .accessibilityHidden(phase != .active)
                        .navigationTitle("Report PDF").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
                }
            }
        }
    }
}

private struct AgeReviewPage: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    let paceFirst: Bool
    @State private var cursor: Date?
    @State private var days = 30

    var body: some View {
        let period = healthPeriod(ending: context.day, days: days)
        let records = data.ageReviews.filter { $0.date >= period.start && $0.date < period.end }.sorted { $0.date < $1.date }
        FeaturePage(paceFirst ? "Pace of aging" : "Healthspan age", context: context) {
            PeriodPicker(days: $days, choices: [30, 90, 180]).onChange(of: days) { _, _ in cursor = nil }
            note(rangeTitle(period))
            if let latest = records.last {
                let current = cursor.flatMap { day in
                    records.min { abs($0.date.timeIntervalSince(day)) < abs($1.date.timeIntervalSince(day)) }
                } ?? latest
                if paceFirst {
                    AgePaceScale(pace: current.pace).precisionPanel()
                } else {
                    ZStack {
                        AgeOrb(emerald: true).frame(width: 210, height: 210)
                        VStack(spacing: 4) {
                            PrecisionValue(value: current.age.formatted(.number.precision(.fractionLength(1))),
                                           unit: "", size: 38)
                            Text("Health age").lifeCaption()
                        }.foregroundStyle(.white)
                    }
                    .frame(maxWidth: .infinity)
                }
                note("Review dated \(shortDate(current.date)) · \(current.method)")
                Chart {
                    ForEach(records, id: \.date) { item in
                        PointMark(x: .value("Review", item.date), y: .value("Estimate", value(item)))
                            .symbolSize(42).foregroundStyle(Palette.pulse)
                    }
                    RuleMark(x: .value("Selected", current.date)).lineStyle(StrokeStyle(dash: [3, 4]))
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXSelection(value: $cursor).frame(height: 154).precisionPanel()
                mark("Contributors")
                ForEach(current.contributors, id: \.self) { item in
                    Label(item, systemImage: "circle.fill").font(.subheadline)
                }
            } else {
                Text("No estimate yet").font(.headline)
                note("Your health age depends on more than sleep. Froop needs a longer record of your sleep and activity.")
            }
            DisclosureGroup("How this changes over time") {
                note(paceFirst ? "Pace compares change in estimated health age with elapsed calendar time. Each point needs a sufficiently long baseline."
                    : "Health age is a model estimate based on multiple contributors. It can’t be determined from a single measurement.")
            }
            NavigationLink("Review lab context") { LabReview(context: context, data: data, healthspan: true) }
                .frame(minHeight: 44)
        }
    }

    private func value(_ record: HealthFeatureInputs.AgeReview) -> Double { paceFirst ? record.pace : record.age }
}

// MARK: - Labs and care. Permissions here describe a draft, never the operating system or a provider.

private struct LabReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    let healthspan: Bool
    @State private var panel: Date?
    @State private var showReference = true

    var body: some View {
        let labs = data.labs.filter { $0.date < healthDay(context.day, offset: 1) }.sorted { $0.date > $1.date }
        FeaturePage(healthspan ? "Healthspan biomarkers" : "Advanced Labs", context: context) {
            if let first = labs.first {
                let selected = labs.first { $0.date == panel } ?? first
                Picker("Collection date", selection: Binding(get: { selected.date }, set: { panel = $0 })) {
                    ForEach(labs, id: \.date) { lab in Text(shortDate(lab.date)).tag(lab.date) }
                }.pickerStyle(.menu)
                Text(selected.provider).font(.title3.weight(.semibold))
                if healthspan {
                    if let until = selected.freshThrough {
                        note(until < context.day ? "Historical panel · Outside its review window" : "Review window ends \(shortDate(until))")
                    } else { note("No review window supplied. Freshness unknown.") }
                    note("These results are shown for context. They don’t change an age estimate.")
                }
                Toggle("Show provider reference intervals", isOn: $showReference)
                ForEach(selected.results, id: \.name) { result in
                    VStack(alignment: .leading, spacing: 6) {
                        mark(result.name)
                        PrecisionValue(value: result.value, unit: result.unit, size: 30)
                        if showReference { note("Provider interval · \(result.reference) \(result.unit)") }
                    }.precisionPanel()
                }
                if healthspan {
                    DisclosureGroup("Source panel") {
                        LabeledContent("Provider", value: selected.provider)
                        LabeledContent("Collected", value: shortDate(selected.date))
                    }
                }
            } else {
                Text("No provider results").font(.headline)
                note("Dated results with units and a reference interval must come from a provider report.")
            }
            NavigationLink("Review an existing lab report") { LabImportReview(context: context, data: data) }
                .frame(minHeight: 44)
        }
    }
}

private struct LabImportReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var provider = ""
    @State private var collection: Date?
    @State private var test = ""
    @State private var reading = ""
    @State private var units = ""
    @State private var reviewed = false

    private var complete: Bool {
        guard let value = Double(reading), value.isFinite, value >= 0, collection != nil else { return false }
        return !provider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !test.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !units.isEmpty
    }

    var body: some View {
        FeaturePage("Review lab report", context: context) {
            note("Review one result against its original document. No file is opened, uploaded or saved.")
            if reviewed, let collection {
                VStack(alignment: .leading, spacing: 8) {
                    mark("Field preview")
                    Text(provider).font(.headline)
                    note("Collected \(shortDate(collection))")
                    Text(test).font(.headline)
                    PrecisionValue(value: reading, unit: units, size: 32)
                    note("Check the source and units with the original report. Import is unavailable.")
                }.precisionPanel()
                Button("Edit fields") { reviewed = false }.frame(minHeight: 44)
            } else {
                if context.sample, let lab = data.labs.first, let item = lab.results.first {
                    Button("Review sample fields", systemImage: "doc.text") {
                        provider = lab.provider
                        collection = lab.date
                        test = item.name
                        reading = item.value
                        units = item.unit
                    }.frame(minHeight: 44)
                }
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Provider", text: $provider)
                    if let date = collection {
                        DatePicker("Collected", selection: Binding(get: { date }, set: { collection = $0 }),
                                   in: ...context.day, displayedComponents: .date)
                    } else {
                        Button("Choose collection date") { collection = healthDay(context.day) }.frame(minHeight: 44)
                    }
                    TextField("Test name", text: $test)
                    TextField("Numeric result", text: $reading).keyboardType(.decimalPad)
                    Picker("Reported units", selection: $units) {
                        Text("Choose").tag("")
                        ForEach(["mg/dL", "g/dL", "mmol/L", "ng/mL", "%"], id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.menu)
                }.textFieldStyle(.roundedBorder).precisionPanel()
                if !complete { note("Enter the provider, collection date, test, result and exact unit. Leave ambiguous fields blank.") }
                Button("Preview fields") { reviewed = true }.disabled(!complete).frame(minHeight: 44)
            }
            Button("Clear draft", role: .cancel) {
                reviewed = false
                provider = ""; collection = nil; test = ""; reading = ""; units = ""
            }.frame(minHeight: 44)
        }
    }
}

private struct RecordsReview: View {
    let context: FeatureContext
    let data: HealthFeatureInputs
    @State private var provider = ""
    @State private var permissions: Set<String> = []
    @State private var review = false

    var body: some View {
        FeaturePage("Health records", context: context) {
            Label("No provider connected", systemImage: "lock").font(.headline)
            note("Review the access you would grant. No authorization request or records transfer will start.")
            if review {
                VStack(alignment: .leading, spacing: 10) {
                    mark("Requested access")
                    Text(provider).font(.headline)
                    ForEach(permissions.sorted(), id: \.self) { category in
                        Label(category, systemImage: "eye")
                    }
                    note("Read only. Removing access would stop future retrieval.")
                    Button("Edit permissions") { review = false }.frame(minHeight: 44)
                }.precisionPanel()
                if context.sample && permissions.contains("Lab results") {
                    mark("Sample record timeline")
                    ForEach(data.labs.filter { $0.provider == provider }, id: \.date) { panel in
                        LabeledContent(shortDate(panel.date), value: "\(panel.results.count) results")
                    }
                }
            } else {
                TextField("Provider name", text: $provider).textFieldStyle(.roundedBorder)
                if context.sample, let source = data.labs.first?.provider {
                    Button("Use sample provider") { provider = source; permissions = ["Lab results"] }.frame(minHeight: 44)
                }
                Checklist(items: ["Lab results", "Visit summaries", "Immunizations"], checked: $permissions)
                Button("Review permissions") { review = true }
                    .disabled(provider.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || permissions.isEmpty)
                    .frame(minHeight: 44)
            }
            Button("Remove draft access", role: .cancel) { provider = ""; permissions = []; review = false }
                .frame(minHeight: 44)
        }
    }
}

private struct VisitReview: View {
    let context: FeatureContext
    @State private var visit = "Video"
    @State private var topic = "Lab results"
    @State private var questions = ""
    @State private var review = false

    var body: some View {
        FeaturePage("Clinician consultation", context: context) {
            Label("Booking unavailable", systemImage: "calendar").font(.headline)
            note("Regional eligibility, providers and fees are unconfirmed. Prepare questions here without sending them.")
            if review {
                VStack(alignment: .leading, spacing: 8) {
                    mark("Visit plan")
                    LabeledContent("Preferred format", value: visit)
                    LabeledContent("Topic", value: topic)
                    if !questions.isEmpty { Text(questions) }
                    Divider()
                    note("A provider would need to confirm availability, cost and a time before you could book.")
                }.precisionPanel()
                Button("Edit visit plan") { review = false }.frame(minHeight: 44)
            } else {
                Picker("Format", selection: $visit) {
                    ForEach(["Video", "In person", "No preference"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                Picker("Topic", selection: $topic) {
                    ForEach(["Lab results", "Health records", "Other"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.menu)
                TextField("Questions for the visit", text: $questions, axis: .vertical)
                    .lineLimit(2...6).textFieldStyle(.roundedBorder)
                Button("Review visit plan") { review = true }.frame(minHeight: 44)
            }
            Button("Discard plan", role: .cancel) {
                review = false; visit = "Video"; topic = "Lab results"; questions = ""
            }.frame(minHeight: 44)
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
// Fictional display records, never fed to measurements, storage or exports.
private extension HealthFeatureInputs {
    static func study(through day: Date, gaps: Bool) -> Self {
        var result = Self()
        let anchor = Date.now
        for index in 0..<365 {
            let date = healthDay(anchor, offset: -index)
            let variation = Double((index * 11 + index / 3) % 9) - 4
            if index.isMultiple(of: 7) {
                result.ageReviews.append(AgeReview(date: date, age: 36.4 + variation / 10, pace: 0.93 - variation / 20,
                                                   method: "Illustrative weekly review",
                                                   contributors: ["Sleep consistency", "Movement", "Strength training"]))
            }
            if gaps && index % 8 == 2 { continue }
            let minutes = 382 + (index * 19) % 94
            var readings: [Measure: Reading] = [
                .rest: Reading(value: 57 + variation, usual: 54...61, minutes: minutes, method: "Sample · Overnight pulse"),
                .variability: Reading(value: 61 - variation * 2, usual: 54...67, minutes: minutes - 14, method: "Sample · RMSSD"),
                .breathing: Reading(value: 15.3 + variation / 10, usual: 14.7...16.1, minutes: minutes, method: "Sample · Sleep"),
                .temperature: Reading(value: SkinTemperature.changeInFahrenheit(variation / 10),
                                      usual: -0.54...0.54, minutes: minutes, method: "Sample · Wrist change"),
                .oxygen: Reading(value: 97 + (variation / 3).rounded(), usual: 96...99, minutes: minutes - 12, method: "Sample · Optical")
            ]
            let recovery: Recovery
            switch gaps ? CalibrationSnapshot.recoveryEvidence(age: index) : .available {
            case .missingSignal:
                readings.removeValue(forKey: .variability)
                recovery = .unavailable("There wasn’t enough reliable information about the time between heartbeats that night.")
            case .syncing:
                recovery = .syncing
            case .pending:
                recovery = .pending
            default:
                recovery = .score(48 + (index * 23 + 31) % 47, method: "Sample baseline")
            }
            result.nights.append(Night(date: date, readings: readings, recovery: recovery,
                                      habits: ["Late caffeine": index % 3 == 1,
                                               "Evening screen time": index % 5 < 2, "Outdoor walk": index.isMultiple(of: 2)]))
            if index < 30 {
                result.pressure.append(Pressure(date: date, systolic: 115 + Int(variation), diastolic: 74 + Int(variation),
                                                source: "Sample pair"))
            }
        }
        result.calibratedUntil = healthDay(day, offset: gaps ? -1 : 14)
        let period = healthPeriod(ending: day, days: 1)
        for index in 0..<Int(period.duration / 900) {
            guard !gaps || (index % 14) > 2 else { continue }
            let start = period.start.addingTimeInterval(Double(index) * 900)
            let workout = (36...39).contains(index)
            let level = workout ? 2.5 : Double((index * 7 + index / 4) % 12) / 10 + (index > 28 ? 0.8 : 0.1)
            let category: StressInterval.Level = workout ? .high : level < 1 ? .low : .moderate
            result.stress.append(StressInterval(time: DateInterval(start: start, duration: 900), value: level,
                                                 level: category, workout: workout))
        }
        let illustration = (0..<3_000).map { index -> Double in
            let p = Double(index % 83)
            let pulse = max(0, 1 - abs(p - 29) / 3)
            let trough = max(0, 1 - abs(p - 33) / 4)
            let swell = max(0, 1 - abs(p - 54) / 10)
            return pulse - 0.30 * trough + 0.17 * swell
        }
        result.tracings = [
            Tracing(date: healthDay(day, offset: -1), secondsPerPoint: 0.01, millivolts: gaps ? [] : illustration,
                    usableContact: !gaps, interpretation: gaps ? nil : "Inconclusive"),
            Tracing(date: healthDay(day, offset: -7), secondsPerPoint: 0.01, millivolts: gaps ? illustration : [],
                    usableContact: gaps, interpretation: nil)
        ]
        if !gaps {
            result.forecast = DateInterval(start: healthDay(day, offset: 3), end: healthDay(day, offset: 6))
            result.rhythmNotices = [healthDay(day, offset: -11)]
        }
        for offset in [8, 122] {
            let lab = Lab(date: healthDay(day, offset: -offset), provider: "Sample laboratory",
                          results: [Biomarker(name: "Marker A", value: offset == 8 ? "17" : "19", unit: "ng/mL", reference: "10–30"),
                                    Biomarker(name: "Marker B", value: offset == 8 ? "3.4" : "3.9", unit: "mmol/L", reference: "2–5")],
                          freshThrough: healthDay(day, offset: 60 - offset))
            result.labs.append(lab)
        }
        return result
    }
}
#endif
