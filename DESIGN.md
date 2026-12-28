# Froop · Precision

## Froop voice and everyday screens

Lead with what the person recorded, how it compares with their usual range and one useful action when available. Use familiar words, clear units and short sentences. Distinguish a missing reading, a feature still learning a baseline and a measurement Froop cannot provide yet. Give a time estimate only when the calibration rule supports it. Keep examples and unsaved changes clearly labeled. Use the official app as a reference for clarity, with original wording and layouts.

For measured features, pair a plain-language finding with a visual that shows why it matters. Show when a change happened, the comparison period and any gaps. Let people inspect the readings behind the summary. Use only supported comparisons and describe uncertainty when timing, wear or calibration is incomplete.

Keep packet names, raw ticks, firmware hypotheses, test counts and engineering status out of everyday screens. More → Band data → Advanced → Show sensor diagnostics is off by default. It controls visibility only. Never hide an active check’s stop control, data sharing choices or safety limits.

## Reading order

1. Identify the date and connection state. Keep the daily metric links small. Preserve the selected day on drill-down.
2. Lead with the best available measurement and its unit. Distinguish a current reading, an elapsed recording interval, a saved workout and an estimate in the text.
3. Show a trace only at the resolution supported by the data. Give the user one short interpretation and access to the underlying coverage.
4. Keep the workout shortcut close to the reading. Opening setup can never start a timer, location access or recording. Keep the journal reachable alongside it.
5. Group related signals on charcoal. Use open space and separators between independent actions. A missing measurement gets a short reason and an appropriate action. Suppress empty score rings and decorative graphs.

Retain the five roots Today, Activity, Sleep, Health and More. Native navigation, menus, lists, sheets and SF Symbols carry routine interactions. Custom drawing is for waveform, coverage, timing and calibrated comparison graphics.

## Colors

[Named colors](Pulse/Assets.xcassets) use sRGB and the prefix `Pulse`. Use [Palette](Pulse/DesignSystem/Precision.swift) from SwiftUI. Text on the canvas uses system primary. Use Support for dates, captions and units. Use Canvas for text over Action. Use FilledControl on controls with white foregrounds. Recovery and Action are independently named even when they share a value. Color indicates the metric family. A symbol and label must convey its meaning in monochrome.

| Name | Dark | Light | Increased contrast dark | Increased contrast light |
| --- | --- | --- | --- | --- |
| Canvas | #101518 | #EFF2F7 | #000000 | #F5F7FB |
| Surface | #20272B | #FFFFFF | #101820 | #FFFFFF |
| Raised | #283139 | #E4E7EF | #18232D | #DDE6EF |
| Support | #A5AAAE | #4B5869 | #D7E5EF | #1D2A36 |
| Action | #B1F006 | #446500 | #C7FF40 | #324A00 |
| FilledControl | #466500 | #466500 | #2D4800 | #2D4800 |
| Sleep | #BBA2FF | #4E40AF | #D6D7FF | #352282 |
| Deep | #896EF7 | #5223A1 | #A392FF | #331485 |
| Recovery | #B1F006 | #446500 | #C7FF40 | #324A00 |
| Strain | #41C6FF | #005CA4 | #95DEFF | #003F79 |
| Heart | #FF7353 | #AC3419 | #FFAC93 | #832509 |
| Stress | #F6B85B | #824A00 | #FFD092 | #613100 |
| Milestone | #342444 | #EAE7FF | #241937 | #E1DEFE |

Dark is the default. Light and System retain the same page hierarchy with ink adjusted for the lighter surfaces. Use a 4.5 to 1 minimum for body text, 3 to 1 for large text and essential graphical marks. Evaluate actual composited colors on both surfaces. Use system destructive roles for irreversible actions.

## Type and geometry

Use the SF system font. Keep tabular digits and align values with units on their first baseline. Group each number and unit for spoken output. At accessibility sizes stack the unit and move adjacent comparisons below. Standard values below are points at default text size.

| Role | Scale and weight | Behavior |
| --- | --- | --- |
| Tab root and detail | Large title or title, semibold. Detail title2 semibold | Let native headers collapse on scroll |
| Main reading | 50 Today, 68 heart detail, 76 Live, semibold | Scale relative to large title. Reserve condensed width for the athletic heart detail |
| Secondary measurement | 18, 22, 24, 26, 28, 30 or 38 semibold | Choose by importance. Unit uses callout medium |
| Row and summary | Headline or subheadline semibold, body or subheadline regular | Sentence case. Wrap explanatory text |
| Eyebrow and metadata | Caption2 bold, tracking 1.1 pt for short uppercase labels. Footnote or caption for metadata | Preserve units and accessibility labels. Avoid uppercase paragraphs |

Use 20 pt outer margins on custom pages, 14 pt horizontal and 9 pt vertical panel padding and continuous 14 pt corners. Use 4–6 pt inside a label group, 8–12 pt between related rows, 11 pt between dashboard sections and 20–28 pt between major blocks. A workout capsule is at least 52 pt high. Buttons have a minimum 44 × 44 pt target. Preserve native safe areas and scrolling at all sizes. Do not shrink a paragraph to fit a single line.

## Charts and states

- Heart rate uses a coral 2.4 pt round line on Surface, with a vertical fill from 42% to 1% and a dot at the newest reading. Anchor the last 60 seconds to monotonic receipt time. End the fill at every segment break. Give the range, units and time window in text. A transient loss must never become a zero or a continuous line.
- Daily history retains actual 15-minute ranges. Use dots for single values and vertical spans for minima and maxima. Label elapsed coverage independently. Do not connect aggregates into a waveform. Keep a clear distinction between missing and future periods.
- Sleep displays a logged duration at 40 pt and diary efficiency at 26 pt when both are defined. Use short hour and minute units. The coral marks are discrete 15-minute means from a single complete recording. Omit interrupted blocks and withhold means for overlapping recordings. Keep chart selection when changing modes. Recovery compares recorded HR and interval-field time over one common window. Neither bar measures readiness.
- Label intervals, eligibility, units and source on every detail page. Retain real zeros when the measurement is defined. Use unavailable text or a dash and a reason for absent readings. Show a progress indicator during read, a specific retry on failure, and remove stale results when their source or date changes.
- Use no more precision than the source. Show beats per minute as integers, time as a labeled interval, and percentage changes in percentage points. Never infer stages, HRV, wear or readiness from time connected. Keep example data visibly labeled and isolated.

- Sleep stages use four fixed lanes. Awake uses Heart, REM uses Strain, Light uses Sleep and Deep uses Deep. Join only adjacent spans. The readout follows the selected interval. Stage shares use the complete window, including awake and unknown time. Reference.
- Recovery and vitals use an open score header and a grouped signal panel. A 100-tick recovery dial needs an actual score. Daily change requires consecutive scores. Center each vital on its civil day and preserve absent dates in seven-night charts. Draw personal ranges only when qualified.
- Day and workout strain use a 116 pt dial with 21 divisions, an 8 pt Strain stroke and a separate 3 pt Action arc for a supplied target. Show one decimal. Stop the cumulative trace at the first gap. Keep measured Edwards load in a separate chart with weighted minutes, a blue baseline for observed zero and blanks for missing intervals.
- Stress uses the supplied level and interval boundaries. Highlight exercise with a shaded span and a workout label. Separate elapsed time without a reading from hidden workouts and future time. Keep guided breathing accessible even with no intervals.
- Trends and reports distinguish selected measurements with colored circles and prior measurements with neutral diamonds. Align by civil day. Retain missing dates, separate incomplete coverage from no change, and state the comparison dates. The calendar shows one month with seven local weekday columns and a visible selected-day outline. Reports show only selected averages and coverage. Filled dots indicate recorded nights and empty outlines identify gaps in the PDF.
- Preview pages show the selected date alongside a persistent sample or draft label. Keep the source distinct from production observations. Recording, provider, sharing and deletion actions cannot run from these pages. Reserve enough space to scroll the final control above the dock.

## Motion and release checks

Pulse uses a 0.28 s snappy selection highlight, 0.22 s pinned metric strip and 0.24 s live numeric change. Use native push and sheet transitions. Use matched zoom only where there is a visible source. Reduce Motion removes custom travel, zoom and digit animation. Reserve regular Liquid Glass for interactive navigation and controls. Reduce Transparency and pre-glass systems use opaque surfaces. Use no custom blur or shadows on measurement panels.

Review graphics first on normal and small iPhone text at 390 × 844 and 440 × 956 pt. Retain responsive text and native accessibility support. Check light and dark, Increase Contrast, Reduce Motion and Reduce Transparency when the affected component depends on them. Include representative populated, empty, insufficient, stale, disconnected, partial, error and recovery paths. Test taps, dismissal, chart selection, noncolor cues and VoiceOver. Compare against the selected layout with equivalent data and note intentional differences. Treat a build, a still image, a navigation test and a physical measurement as separate evidence.

## Motion and review

The score backdrop uses curves projected with Three.js at build time. SwiftUI renders the bundled geometry locally. The checked-in asset is ready for Xcode. To reproduce it from the repository root, run

```sh
npm install --prefix .build/scene --ignore-scripts --no-audit --no-fund three@0.188.0
cp scripts/atmosphere.mjs .build/scene/
node .build/scene/atmosphere.mjs
```

Project review guidance includes [Paul Hudson’s SwiftUI Pro](https://github.com/twostraws/swiftui-agent-skill/tree/f2920b63995263f57b3e198674e89a602efba6d2) and [Antoine van der Lee’s SwiftUI Expert](https://github.com/avdlee/swiftui-agent-skill/tree/5d05fea14f6a570b347ff20326a874ed8e4e5c0b). Each skill retains its MIT license under `.agents/skills`.
