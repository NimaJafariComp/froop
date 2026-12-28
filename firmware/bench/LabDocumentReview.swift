import Foundation

// B310 · F122. Local intake of one current, explicitly selected bloodwork document.
struct LabDocumentReview {
    struct Selection {
        var profile, documentID: UUID // Fresh local document ID per selection.
        var selected: Date
        var ageInYears: Int?
        var origin: CalibrationTimeline.Evidence
        var consent: ServiceGrant
    }

    struct Reference: Equatable {
        var lower, upper: String
        var unit: String
    }

    struct Row: Equatable {
        var marker, value, unit: String
        var reference: Reference?
    }

    struct Document: Equatable {
        var profile, id: UUID
        var source: String
        var collected, revised: Date // Specimen time and latest local draft edit.
        var rows: [Row]
    }

    struct Approval {
        let reviewer: UUID
        let document: Document
        let reviewed: Date
    }

    struct Result {
        let reading: ReviewedMarker
        let reference: ClosedRange<Double>?
    }

    let document: Document
    let results: [Result]

    // F122 is local consent only. It cannot confirm sharingConsent or verifiedUpload.
    init?(_ document: Document, profile: UUID, selection: Selection?, approval: Approval?, asOf: Date) {
        guard let selection, selection.profile == profile, document.profile == profile,
              selection.documentID == document.id, selection.origin == .available,
              (selection.ageInYears ?? 0) >= 18,
              !document.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              selection.consent.access(for: document.source, scope: CalibrationTimeline.Feature.labUpload.rawValue,
                                       at: asOf) != nil,
              selection.consent.issued <= selection.selected,
              document.collected > .distantPast, document.collected <= selection.selected,
              selection.selected <= document.revised, document.revised <= asOf, asOf < .distantFuture,
              !document.rows.isEmpty else { return nil }

        var parsed = [Result]()
        var seen = Set<String>()
        for row in document.rows {
            // Explicit catalog keys only. Never infer a missing unit or convert a supplied range.
            switch (row.marker, row.unit) {
            case ("fasting_glucose", "mmol/L"), ("fasting_glucose", "mg/dL"),
                 ("ldl", "mmol/L"), ("ldl", "mg/dL"), ("hba1c", "mmol/mol"), ("hba1c", "%"): break
            default: return nil
            }
            guard seen.insert(row.marker).inserted, let value = Self.number(row.value),
                  row.unit != "%" || value <= 100 else { return nil }
            var range: ClosedRange<Double>?
            if let reference = row.reference {
                guard reference.unit == row.unit, let lower = Self.number(reference.lower),
                      let upper = Self.number(reference.upper), lower < upper,
                      row.unit != "%" || upper <= 100 else { return nil }
                range = lower...upper
            }
            let reading = ReviewedMarker(source: document.source, collected: document.collected,
                                         marker: row.marker, unit: row.unit, value: value)
            parsed.append(Result(reading: reading, reference: range))
        }
        self.document = document
        // A correction, re-selection or profile switch needs a fresh human decision.
        if let approval, approval.reviewer == profile, approval.document == document,
           approval.reviewed >= document.revised, approval.reviewed <= asOf {
            results = parsed
        } else {
            results = []
        }
    }

    private static func number(_ text: String) -> Double? {
        guard text.utf8.count <= 15, text.wholeMatch(of: #/[0-9]+(?:\.[0-9]+)?/#) != nil else { return nil }
        return Double(text)
    }
}
