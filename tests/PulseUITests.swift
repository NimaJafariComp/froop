import XCTest

#if targetEnvironment(simulator)
final class PulseUITests: XCTestCase {
    @MainActor
    func testCoachDockPreservesNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "none"]
        app.launch()
        let coach = app.buttons["dock.coach"].firstMatch
        XCTAssertTrue(coach.waitForExistence(timeout: 10))
        for title in ["Today", "Activity", "Sleep", "Health", "More"] {
            let tab = app.buttons["dock.\(title)"].firstMatch
            tab.tap()
            XCTAssertTrue(coach.isHittable, title)
            XCTAssertGreaterThanOrEqual(coach.frame.width, 44)
            XCTAssertFalse(tab.frame.intersects(coach.frame), title)
        }
        app.buttons["Band data"].firstMatch.tap()
        let advanced = app.buttons["Advanced"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        coach.tap()
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(advanced.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["dock.More"].firstMatch.isSelected)
    }

    @MainActor
    func testCoachPreviewWithoutSignIn() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "none"]
        app.launch()
        let card = app.buttons["coach.today"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        if !card.isHittable { app.swipeUp() }
        card.tap()
        let signIn = app.buttons["coach.signIn"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        let preview = app.buttons["Preview summary on this iPhone"].firstMatch
        if !preview.isHittable { app.swipeUp() }
        preview.tap()
        let data = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "Froop through")).firstMatch
        XCTAssertTrue(data.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["Send message"].exists)
    }

    @MainActor
    func testSensorDiagnosticsAreOptional() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let more = app.buttons["dock.More"]
        XCTAssertTrue(more.waitForExistence(timeout: 8))
        more.tap()
        app.buttons["Band data"].firstMatch.tap()
        let advanced = app.buttons["Advanced"].firstMatch
        XCTAssertTrue(advanced.waitForExistence(timeout: 4))
        if !advanced.isHittable { app.swipeUp() }
        advanced.tap()
        let toggle = app.switches["band.sensorDiagnostics"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 4))
        if !toggle.isHittable { app.swipeUp() }
        let link = app.buttons["band.diagnosticsLink"].firstMatch
        XCTAssertFalse(link.exists)
        toggle.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        toggle.tap()
        XCTAssertTrue(link.waitForNonExistence(timeout: 4))
    }

    @MainActor
    func testBandInputsStaySeparateFromResults() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "none"]
        app.launch()
        let health = app.buttons["dock.Health"]
        XCTAssertTrue(health.waitForExistence(timeout: 8))
        health.tap()
        let insights = app.buttons["explore.health"]
        XCTAssertTrue(insights.waitForExistence(timeout: 4))
        insights.tap()
        for (id, heading, coverage) in [
            ("F47", "During sleep · Beat intervals", true),
            ("F49", "During sleep · Wrist temperature", false),
            ("F50", "During sleep · Red and infrared light", false),
            ("F57", "On demand · ECG electrodes", false),
            ("F58", "After an ECG · Saved ECG", false),
            ("F59", "Periodic checks · Optical pulse", true),
            ("F60", "Daily after calibration · Cuff readings and sleep data", true)
        ] {
            let row = app.buttons["feature.\(id)"]
            for _ in 0..<5 where !row.isHittable { app.swipeUp() }
            XCTAssertTrue(row.isHittable, id)
            row.tap()
            let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", heading)).firstMatch
            XCTAssertTrue(note.waitForExistence(timeout: 4), id)
            XCTAssertTrue(app.buttons["requirements.\(id)"].exists, id)
            let recording = app.staticTexts["Your recording"].firstMatch
            XCTAssertEqual(recording.exists, coverage, id)
            if coverage {
                let fields = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Time with beat intervals'")).firstMatch
                XCTAssertTrue(fields.waitForExistence(timeout: 4), id)
            }
            if id == "F47" || id == "F50" {
                XCTAssertTrue(app.staticTexts["No reading for this night"].exists)
                XCTAssertFalse(app.staticTexts["Preview only · Changes won’t be saved"].exists)
                let image = XCTAttachment(screenshot: app.screenshot())
                image.name = "Band inputs " + id
                image.lifetime = .keepAlways
                add(image)
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.navigationBars["Health insights"].waitForExistence(timeout: 4))
        }
    }

    @MainActor
    func testReportPreviewKeepsOnlySelectedFields() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "gaps"]
        app.launch()
        let health = app.buttons["dock.Health"]
        XCTAssertTrue(health.waitForExistence(timeout: 8))
        health.tap()
        app.buttons["explore.health"].tap()
        let report = app.buttons["feature.F78"]
        for _ in 0..<5 where !report.isHittable { app.swipeUp() }
        report.tap()
        let preview = app.buttons["report.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertFalse(preview.isEnabled)
        app.buttons["report.field.46"].tap()
        preview.tap()
        XCTAssertTrue(app.buttons["report.pdf"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["26 of 30 nights"].exists)
        XCTAssertFalse(app.staticTexts["21 of 30 nights"].exists)
        app.buttons["report.pdf"].tap()
        XCTAssertTrue(app.navigationBars["Report PDF"].waitForExistence(timeout: 4))
        app.buttons["Done"].tap()
        app.buttons["report.cancel"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 4))
        XCTAssertFalse(preview.isEnabled)
    }

    @MainActor
    func testStrainWithholdsTotalsAfterGap() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "gaps"]
        app.launch()
        let button = app.buttons["metric.Strain"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
        XCTAssertTrue(app.staticTexts["Incomplete recording"].waitForExistence(timeout: 4))
        app.buttons["Strength"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No score"].exists)
        app.segmentedControls.buttons["Workout"].tap()
        XCTAssertTrue(app.staticTexts["No score"].exists)
        XCTAssertFalse(app.staticTexts["3.6"].exists)
        app.segmentedControls.buttons["Day"].tap()
        app.buttons["strain.target"].tap()
        XCTAssertTrue(app.staticTexts["No target for this day"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testHomeReplacesOpenRecoveryDay() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "none"]
        app.launch()
        let calendar = Calendar.current
        for offset in [-2, -3, -4] {
            let day = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: .now))
            let chooser = app.buttons["Choose day"]
            XCTAssertTrue(chooser.waitForExistence(timeout: 8))
            chooser.tap()
            app.buttons["home.day.\(offset)"].tap()
            app.buttons["metric.Recovery"].tap()
            let expected = day.formatted(.dateTime.month().day().year())
            XCTAssertTrue(app.staticTexts[expected].waitForExistence(timeout: 5))
            // Leave Recovery on the Health stack, as it is when switching tabs.
            app.buttons["dock.Today"].tap()
        }
    }

    @MainActor
    func testRecoverySelectionKeepsMissingStatesSeparate() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-PulseSample", "gaps"]
        app.launch()
        let recovery = app.buttons["metric.Recovery"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 8))
        recovery.tap()
        XCTAssertTrue(app.staticTexts["Recovery unavailable"].waitForExistence(timeout: 5))
        for (offset, state) in [(-1, "Waiting for sync"), (-2, "No score for this night"),
                                (-3, "Result pending"), (0, "Recovery unavailable")] {
            app.buttons["recovery.day.\(offset)"].tap()
            XCTAssertTrue(app.staticTexts[state].waitForExistence(timeout: 3))
        }
        app.buttons["vital.47"].tap()
        XCTAssertTrue(app.navigationBars["Heart rate variability"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No reading for'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Your recording"].exists)
    }

    @MainActor
    func testStagesStaySeparateFromMissingMeasurements() {
        continueAfterFailure = false
        let app = XCUIApplication()
        for mode in ["none", "gaps", "complete"] {
            app.launchArguments = ["-PulseSample", mode]
            app.launch()
            let sleep = app.buttons["dock.Sleep"]
            XCTAssertTrue(sleep.waitForExistence(timeout: 8))
            sleep.tap()
            let stages = app.buttons["feature.F38"].firstMatch
            XCTAssertTrue(stages.waitForExistence(timeout: 4))
            stages.tap()
            XCTAssertTrue(app.navigationBars["Sleep stages"].waitForExistence(timeout: 4))
            let total = app.staticTexts["3h 27m"].firstMatch
            if mode == "none" {
                XCTAssertTrue(app.staticTexts["No sleep stages for this night"].firstMatch.waitForExistence(timeout: 3))
            } else if mode == "gaps" {
                let gap = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'unclassified'")).firstMatch
                XCTAssertTrue(gap.waitForExistence(timeout: 3))
            }
            XCTAssertEqual(total.exists, mode == "complete")
            app.terminate()
        }
    }

    @MainActor
    func testHomePrivacy() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let edit = app.buttons["Customize Today"]
        let privacy = app.switches["home.privacy"].firstMatch
        let shortcuts = app.switches["home.shortcuts"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 8))
        edit.tap()
        XCTAssertTrue(privacy.waitForExistence(timeout: 3))
        if privacy.value as? String == "0" { privacy.tap() }
        if shortcuts.value as? String == "1" { shortcuts.tap() }
        app.buttons["Save"].tap()
        let hidden = app.buttons["Metrics hidden on Today"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        app.terminate()
        app.launch()
        XCTAssertTrue(hidden.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["metric.Sleep"].exists)
        XCTAssertFalse(app.buttons["Stress Monitor"].exists)
        XCTAssertFalse(app.buttons["Night coverage"].exists)
        XCTAssertFalse(app.buttons["Heart rate zones"].exists)
        XCTAssertFalse(app.staticTexts["Recording streak"].exists)
        app.buttons["Sleep"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        hidden.tap()
        XCTAssertTrue(privacy.waitForExistence(timeout: 3))
        XCTAssertEqual(shortcuts.value as? String, "0")
        privacy.tap()
        shortcuts.tap()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Night coverage"].waitForExistence(timeout: 3))
    }

    @MainActor
    func testLifeScreens() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        for name in ["Today", "Activity", "Sleep", "Health", "More"] {
            XCTAssertTrue(app.buttons["dock." + name].waitForExistence(timeout: 8))
        }
        XCTAssertFalse(app.buttons["dock.Humans"].exists)
        app.buttons["metric.Sleep"].tap()
        let performance = app.buttons["Sleep performance"]
        XCTAssertTrue(performance.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["dock.Sleep"].isSelected)
        for _ in 0..<3 where !performance.isHittable { app.swipeUp() }
        performance.tap()
        XCTAssertTrue(app.buttons["Sleep Efficiency"].firstMatch.waitForExistence(timeout: 4))
        app.buttons["Back"].tap()
        for (metric, factor, destination) in [("Recovery", "Respiratory Rate", "Health"), ("Strain", "Steps", "Activity")] {
            app.buttons["dock.Today"].tap()
            let button = app.buttons["metric." + metric]
            XCTAssertTrue(button.waitForExistence(timeout: 4))
            button.tap()
            XCTAssertTrue(app.buttons[factor].firstMatch.waitForExistence(timeout: 4))
            app.buttons["Back"].tap()
            XCTAssertTrue(app.buttons["dock." + destination].isSelected)
        }
        app.buttons["dock.Today"].tap()
        app.swipeUp()
        let pinned = app.buttons["metric.Sleep"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 3))
        XCTAssertTrue(pinned.isHittable)
        pinned.tap()
        XCTAssertTrue(app.buttons["Sleep performance"].waitForExistence(timeout: 4))
        app.buttons["dock.More"].tap()
        app.buttons["Calibration Timeline"].tap()
        XCTAssertTrue(app.buttons["calibration.F43"].waitForExistence(timeout: 4))
        let healthspan = app.buttons["calibration.F55"]
        for _ in 0..<4 where !healthspan.isHittable { app.swipeUp() }
        healthspan.tap()
        let explanation = app.buttons["Understanding Healthspan"]
        XCTAssertTrue(explanation.waitForExistence(timeout: 4))
        explanation.tap()
        XCTAssertTrue(app.staticTexts["Understanding Healthspan"].waitForExistence(timeout: 4))
        app.buttons["Close"].firstMatch.tap()
        app.buttons["Close"].firstMatch.tap()
        let viewHealth = app.buttons["View Health tab"]
        for _ in 0..<6 where !viewHealth.isHittable { app.swipeUp() }
        viewHealth.tap()
        XCTAssertTrue(app.buttons["Health Monitor"].waitForExistence(timeout: 4))
        app.buttons["Healthspan"].tap()
        XCTAssertTrue(app.buttons["How Healthspan works"].waitForExistence(timeout: 4))
        app.buttons["dock.Today"].tap()
        app.buttons["dock.Health"].tap()
        XCTAssertTrue(app.buttons["How Healthspan works"].waitForExistence(timeout: 4))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Health Monitor"].tap()
        XCTAssertTrue(app.staticTexts["Overnight vitals"].waitForExistence(timeout: 4))
        app.buttons["dock.More"].tap()
        app.buttons["Community"].tap()
        XCTAssertTrue(app.buttons["Sharing settings"].waitForExistence(timeout: 3))
        app.buttons["dock.Today"].tap()
        XCTAssertTrue(app.buttons["metric.Sleep"].waitForExistence(timeout: 4))
    }

    @MainActor
    func testMGOnlyNavigation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.buttons["Find my MG"].waitForExistence(timeout: 8))
        let day = app.buttons["Choose day"]
        day.tap()
        app.buttons["home.day.-1"].tap()
        XCTAssertFalse(app.buttons["Find my MG"].exists)
        day.tap()
        app.buttons["home.day.0"].tap()
        XCTAssertTrue(app.buttons["Find my MG"].waitForExistence(timeout: 3))
        app.buttons["Heart rate trends"].tap()
        XCTAssertTrue(app.navigationBars["Heart rate trends"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["dock.Activity"].tap()
        let zones = app.buttons["Heart rate zones"]
        for _ in 0..<4 where !zones.isHittable { app.swipeUp() }
        zones.tap()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3))
        app.buttons["Cancel"].tap()
        app.buttons["dock.Today"].tap()
        let coverage = app.buttons["Night coverage"]
        for _ in 0..<3 where !coverage.isHittable { app.swipeUp() }
        coverage.tap()
        let previous = app.buttons["night.-1"]
        XCTAssertTrue(previous.waitForExistence(timeout: 3))
        previous.tap()
        XCTAssertTrue(previous.isSelected)
        XCTAssertFalse(app.buttons["night.0"].isSelected)
        XCTAssertTrue(app.buttons["View band data"].waitForExistence(timeout: 3))
        app.buttons["View band data"].tap()
        XCTAssertTrue(app.navigationBars["Band data"].waitForExistence(timeout: 3))
        app.buttons["dock.More"].tap()
        app.buttons["Live"].tap()
        app.buttons["Pairing and updates"].tap()
        XCTAssertTrue(app.links["Firmware update guide"].waitForExistence(timeout: 3))
        app.buttons["dock.More"].tap()
        app.buttons["Apps"].tap()
        XCTAssertTrue(app.staticTexts["Share from Froop"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Review Apple Health"].exists)
        app.buttons["dock.More"].tap()
        app.buttons["dock.Activity"].tap()
        XCTAssertTrue(app.buttons["Go to Live"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Find recent runs"].exists)
        XCTAssertFalse(app.buttons["Start run"].exists)
        for _ in 0..<3 where !app.buttons["Go to Live"].isHittable { app.swipeUp() }
        app.buttons["Go to Live"].tap()
        XCTAssertTrue(app.buttons["Find my MG"].waitForExistence(timeout: 3))
    }
}
#elseif DEBUG && PULSE_OWNER_BACKGROUND_TEST
// Explicit physical bench only. Requires an owner-selected MG and authorization to persist listening.
final class OwnerRecordingTests: XCTestCase {
    @MainActor
    func testBackgroundOptIn() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.activate()
        let more = app.buttons["dock.More"]
        XCTAssertTrue(more.waitForExistence(timeout: 10))
        more.tap()
        let live = app.buttons["Live"]
        XCTAssertTrue(live.waitForExistence(timeout: 10))
        live.tap()
        let auto = app.switches["Connect and record automatically"].firstMatch
        XCTAssertTrue(auto.waitForExistence(timeout: 55))
        XCTAssertEqual(auto.value as? String, "1")
        let toggle = app.switches["Keep listening in background"].firstMatch
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        if !toggle.isHittable { app.swipeUp() }
        if toggle.value as? String == "0" { toggle.tap() }
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(app.staticTexts["Background storage ready"].firstMatch.waitForExistence(timeout: 8))
    }
}
#endif
