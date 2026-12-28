import Foundation

enum LabDocumentReviewCheck {
    static func check() {
        typealias Review = LabDocumentReview
        let profile = UUID(), other = UUID(), id = UUID()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let selected = now.addingTimeInterval(-60), collected = now.addingTimeInterval(-86400)
        func grant(_ source: String = "Lab", scope: String = "F122", issued: Date = .distantPast,
                   expires: Date = .distantFuture, revoked: Date? = nil) -> ServiceGrant {
            ServiceGrant(provider: source, access: .free, scopes: [scope], issued: issued,
                         expires: expires, revoked: revoked)
        }
        let selection = Review.Selection(profile: profile, documentID: id, selected: selected,
                                         ageInYears: 18, origin: .available, consent: grant())
        let row = Review.Row(marker: "fasting_glucose", value: "5.2", unit: "mmol/L",
                             reference: .init(lower: "3", upper: "5", unit: "mmol/L"))
        let document = Review.Document(profile: profile, id: id, source: "Lab", collected: collected,
                                       revised: selected, rows: [row, .init(marker: "hba1c", value: "6", unit: "%")])
        let approval = Review.Approval(reviewer: profile, document: document, reviewed: now)
        func read(_ input: Review.Document = document, using access: Review.Selection? = selection,
                  approved: Review.Approval? = approval) -> Review? {
            Review(input, profile: profile, selection: access, approval: approved, asOf: now)
        }

        let result = read()!.results
        precondition(result.count == 2 && result[0].reference == 3...5 && result[1].reference == nil)
        precondition(result[0].reading == ReviewedMarker(source: "Lab", collected: collected,
                                                        marker: "fasting_glucose", unit: "mmol/L", value: 5.2))
        precondition(read(approved: nil)?.results.isEmpty == true)
        for stale in [Review.Approval(reviewer: other, document: document, reviewed: now),
                      .init(reviewer: profile, document: document, reviewed: collected),
                      .init(reviewer: profile, document: document, reviewed: now.addingTimeInterval(1))] {
            precondition(read(approved: stale)?.results.isEmpty == true)
        }
        var corrected = document
        corrected.rows[0].value = "4.2"
        precondition(read(corrected)?.results.isEmpty == true)
        let accepted = Review.Approval(reviewer: profile, document: corrected, reviewed: now)
        precondition(read(corrected, approved: accepted)?.results.first?.reading.value == 4.2)
        var reselected = selection
        reselected.documentID = UUID()
        var fresh = document
        fresh.id = reselected.documentID
        precondition(read(fresh, using: reselected)?.results.isEmpty == true)

        precondition(read(using: nil) == nil)
        var denied = selection
        denied.profile = other
        precondition(read(using: denied) == nil)
        denied = selection
        denied.origin = .unverified
        precondition(read(using: denied) == nil)
        denied = selection
        for age in [nil, 17] {
            denied.ageInYears = age
            precondition(read(using: denied) == nil)
        }
        denied = selection
        for consent in [grant("Other"), grant(scope: "F89"), grant(issued: now),
                        grant(expires: now), grant(revoked: now)] {
            denied.consent = consent
            precondition(read(using: denied) == nil)
        }
        func reject(_ edit: (inout Review.Document) -> Void) {
            var invalid = document
            edit(&invalid)
            precondition(read(invalid) == nil)
        }
        reject { $0.profile = other }
        reject { $0.id = UUID() }
        reject { $0.collected = now }
        reject { $0.revised = now.addingTimeInterval(1) }
        reject { $0.rows = [] }
        reject { $0.rows.append(row) }
        reject { $0.rows[1].marker = "unknown" }
        reject { $0.rows[1].value = "600" }
        reject { $0.rows[1].reference = .init(lower: "3", upper: "600", unit: "%") }
        for unit in ["", "?", "mg", "mmol/mol", "%"] { reject { $0.rows[0].unit = unit } }
        for text in ["", "NaN", "inf", "-2", "1,5", "<5", "5?", "0xA", "1e3"] {
            reject { $0.rows[0].value = text }
        }
        reject { $0.rows[0].reference?.unit = "mg/dL" }
        reject { $0.rows[0].reference?.lower = "6" }
        reject { $0.rows[0].reference?.upper = "?" }
    }
}
