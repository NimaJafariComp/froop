import SwiftUI
import PDFKit

/// This is the entire payload available to the renderer. No raw readings,
/// identifiers, journal answers, unselected fields or original input objects.
struct HealthReport {
    struct Row: Identifiable {
        let title: String
        let mean: String
        let dates: [Date]
        let missing: Set<Date>
        var id: String { title }
        var covered: Int { dates.count - missing.count }
        var coverage: String { "\(covered) of \(dates.count) nights" }
    }

    let dates: String
    let sample: Bool
    let rows: [Row]
    var available: Bool { rows.contains { $0.covered > 0 } }

    @MainActor func render() -> PDFDocument? {
        guard available else { return nil }
        let page = CGRect(x: 0, y: 0, width: 420, height: 620)
        let ink = UIColor(red: 0.08, green: 0.11, blue: 0.15, alpha: 1)
        let blue = UIColor(red: 0.0, green: 0.33, blue: 0.58, alpha: 1)
        let muted = UIColor(white: 0.34, alpha: 1)
        let paper = UIColor(white: 0.91, alpha: 1)
        func text(_ string: String, x: CGFloat = 24, y: CGFloat, size: CGFloat,
                  color: UIColor = .black, weight: UIFont.Weight = .regular) {
            (string as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color
            ])
        }
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { renderer in
            let canvas = renderer.cgContext
            let perPage = rows.first?.dates.count == 180 ? 2 : 5
            for first in stride(from: 0, to: rows.count, by: perPage) {
                renderer.beginPage()
                canvas.setFillColor(ink.cgColor)
                canvas.fill(CGRect(x: 0, y: 0, width: 420, height: 100))
                text("PULSE   /   HEALTH REPORT", y: 18, size: 12, color: .white, weight: .bold)
                text(sample ? "SAMPLE DATA" : "PREVIEW", x: 300, y: 18, size: 12, color: .white, weight: .bold)
                text(dates, y: 46, size: 20, color: .white, weight: .semibold)
                text("Nightly averages", y: 115, size: 18, color: ink, weight: .bold)
                text("Each row spans 30 nights. Filled dots mark recorded nights.", y: 143, size: 12, color: muted)
                for (index, row) in rows.dropFirst(first).prefix(perPage).enumerated() {
                    let y = CGFloat(176 + index * (perPage == 2 ? 185 : 77))
                    text(row.title, y: y, size: 15, color: ink, weight: .semibold)
                    text(row.mean, x: 252, y: y, size: 15, color: blue, weight: .semibold)
                    text(row.coverage, y: y + 22, size: 12, color: muted)
                    for (i, day) in row.dates.enumerated() {
                        let column = i % 30
                        let line = y + CGFloat(47 + i / 30 * 21)
                        if column == 0 {
                            text(day.formatted(.dateTime.month(.abbreviated).day()), y: line - 4, size: 11, color: muted)
                        }
                        let dot = CGRect(x: 91 + CGFloat(column * 10), y: line, width: 6, height: 6)
                        if row.missing.contains(day) {
                            canvas.setStrokeColor(muted.cgColor)
                            canvas.strokeEllipse(in: dot)
                        } else {
                            canvas.setFillColor(blue.cgColor)
                            canvas.fillEllipse(in: dot)
                        }
                    }
                }
                canvas.setFillColor(paper.cgColor)
                canvas.fill(CGRect(x: 24, y: 566, width: 372, height: 1))
                text("Empty dots are missing nights. Gaps are excluded.", y: 579, size: 11, color: muted)
                text("\(first / perPage + 1) / \((rows.count + perPage - 1) / perPage)", x: 357, y: 579, size: 11, color: muted)
            }
        }
        return PDFDocument(data: data)
    }
}

struct HealthReportPages: UIViewRepresentable {
    let document: PDFDocument

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = true
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
}
