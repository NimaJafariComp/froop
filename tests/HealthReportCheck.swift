// Synthetic in-memory PDF round trip. Run in an isolated iOS simulator.
import UIKit
import PDFKit
@main struct HealthReportCheck {
    @MainActor static func main() {
        for span in [30, 180] {
            let dates = (0..<span).map { Date(timeIntervalSince1970: 1672592400 + 86400 * Double($0)) }
            let absent = Set(dates.enumerated().filter { $0.offset % 5 == 0 }.map(\.element))
            let rows = (1...5).map { HealthReport.Row(title: "Selected field \($0)", mean: "5\($0).2 bpm", dates: dates, missing: absent) }
            for n in 1...5 {
                let report = HealthReport(dates: "January - June", sample: true, rows: Array(rows.prefix(n)))
                guard let pdf = report.render(), let rendered = pdf.string else { fatalError("unreadable") }
                precondition(pdf.pageCount == (span == 30 ? 1 : (n + 1) / 2))
                for i in 1...5 {
                    precondition(rendered.contains("Selected field \(i)") == (i <= n))
                    precondition(rendered.contains("5\(i).2 bpm") == (i <= n))
                }
                for i in 0..<pdf.pageCount {
                    let text = pdf.page(at: i)!.string!
                    precondition(text.contains("SAMPLE DATA") && text.contains("\(span * 4 / 5) of \(span) nights"))
                }
            }
            let empty = HealthReport.Row(title: "none", mean: "No readings", dates: dates, missing: Set(dates))
            precondition(HealthReport(dates: "", sample: false, rows: [empty]).render() == nil)
        }
        print("Report PDF roundtrip passed for 30/180 nights, 1...5 fields, field exclusion, coverage, empty and page count")
    }
}
