<p align="center"><img src="docs/images/froop.svg" width="100%" alt="Froop · Open-source wearable analytics for iPhone"></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-b1f006?style=flat-square&labelColor=202329"></a>
  <img alt="iOS 17 or newer" src="https://img.shields.io/badge/iOS-17%2B-f5f5f7?style=flat-square&labelColor=202329">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-ff7353?style=flat-square&labelColor=202329">
  <img alt="Bluetooth Low Energy" src="https://img.shields.io/badge/Bluetooth-LE-41c6ff?style=flat-square&labelColor=202329">
  <a href="research/README.md"><img alt="Research preview" src="https://img.shields.io/badge/status-research_preview-bba2ff?style=flat-square&labelColor=202329"></a>
</p>

<p align="center"><a href="#run-froop">Run Froop</a> · <a href="#mg-experiment">MG results</a> · <a href="#mg-sensors">Sensors</a> · <a href="#signal-map">Signal map</a> · <a href="#accuracy">Accuracy</a> · <a href="DESIGN.md">Design</a> · <a href="lab/README.md">Signal lab</a> · <a href="research/feature-map.csv">125 research targets</a></p>

**Froop** is a local-first iPhone app for exploring heart rate, sleep and training load from a wearable. Built by [Nima Jafari](https://github.com/NimaJafariComp). The app records supported Bluetooth readings, keeps a local history and lets you inspect the data behind each estimate.

A day with 16 minutes of recorded heart rate has **16 minutes of coverage**. The other 23 hours and 44 minutes stay blank. That distinction carries through to the charts, training zones and personal baselines.

## Inside the app

<table>
<tr><th>Today</th><th>Sleep</th><th>Health</th></tr>
<tr>
<td width="33%"><img src="docs/images/today.png" alt="Today with Sleep, Recovery and Strain rings above steps, active calories, GPS distance and workout minutes"></td>
<td width="33%"><img src="docs/images/sleep.png" alt="Estimated sleep duration against the sleep reference, with inline sleep stages and overnight heart rate"></td>
<td width="33%"><img src="docs/images/health.png" alt="Daily heart rate ranges over seven days and Health Monitor"></td>
</tr>
<tr><th>Sleep performance</th><th>Recovery</th><th>Strain</th></tr>
<tr>
<td><img src="docs/images/sleep-score.png" alt="Sleep score and timing, continuity and duration comparisons"></td>
<td><img src="docs/images/recovery.png" alt="Recovery with heart rate and beat timing compared to earlier nights"></td>
<td><img src="docs/images/strain.png" alt="Strain with time at high effort and recorded movement"></td>
</tr>
<tr><th>Heart rate</th><th>Sleep stages</th><th>Active calories</th></tr>
<tr>
<td><img src="docs/images/heartrate.png" alt="Heart rate range with a selected 15-minute window"></td>
<td><img src="docs/images/sleep-stages-inline.png" alt="Overnight heart rate, stage totals and unclassified minutes"></td>
<td><img src="docs/images/active-energy.png" alt="Active calories from walking and workouts"></td>
</tr>
<tr><th>Stress Monitor</th><th>Time by stress level</th><th>Weekday trends</th></tr>
<tr>
<td><img src="docs/images/stress-monitor.png" alt="Experimental stress gauge and daily trace with a shaded sleep window"></td>
<td><img src="docs/images/stress-breakdown.png" alt="Low, medium and high stress across the day and outside sleep and workouts"></td>
<td><img src="docs/images/stress-trends.png" alt="Total recorded stress by level compared across Sundays"></td>
</tr>
</table>

*These iPhone simulator screenshots use synthetic recordings and a sample maximum heart rate of 188 bpm. Gaps in the charts represent missing readings. The scores illustrate the interface only.*

**Stress Monitor** shows how your readings change throughout the day. Tap the chart to inspect a reading or zoom in for a closer look. The cards show time at each level for the whole day, outside workouts and sleep, and during sleep. With at least two previous matching weekdays, the thinner bar shows your average across up to four weeks.

**Daily activity** shows steps, active calories, GPS distance and workout minutes. Tap **Today → Calories** to enter your weight in kg or lb. Add your walking step length in centimeters to include steps outside saved workouts. Changing the settings recalculates past days on this iPhone.

[How the estimate works](#active-calories)

**Sleep** compares recorded duration with Froop’s scoring reference. The seven-night view shows when each sleep period began and ended. Dashed lines mark the median of earlier recorded nights. Missing nights stay blank.

**Sleep stages** appears directly below the main reading on Sleep. Each bar starts with its share of the full night. Tap a stage to move the bars into time order and highlight its intervals on the heart-rate trace. Select **All** to return to totals. The trace shows 30-second averages. Unclassified minutes stay outside all four stage totals.

[Watch the transition in the simulator](docs/images/sleep-stages.mp4) · [See Light sleep highlighted](docs/images/stages-light.png)

**Strain and Recovery** share a seven-day chart on Today and both score pages. Read Strain against the left scale and Recovery against the right. Gaps indicate missing scores or a change of Recovery source.


- **Today** brings Sleep, Recovery and Strain together. Select a different date to review earlier readings.
- **Activity** records workouts, supports configurable heart-rate zones and asks you to review suggested workouts before saving.
- **Sleep** shows duration, continuity and experimental stages. Uncertain intervals stay unclassified.
- **Health** keeps iPhone recordings and band history distinguishable. Select a day to inspect individual 15-minute ranges.
- **More** holds device controls, the journal and setup. Some workflows remain previews.

## Froop Coach

Tap the **sparkles button** beside the bottom tabs to open Coach without leaving your current page. You can also open **Froop Coach** from Today or More. Use **Preview summary on this iPhone** to see a local snapshot before signing in. Choose **Continue with ChatGPT** to connect an [eligible ChatGPT plan](https://developers.openai.com/siwc/token-sharing-open-source). Requests use your plan allowance or available credits. Froop has no API-key fallback.

| Ask Coach | What it uses |
| --- | --- |
| Get today’s briefing | Seven days of available summaries, recording gaps and personal baselines |
| Ask a follow-up | Your question, recent conversation and a fresh reading summary |
| Compare an earlier week | Choose 1, 7 or 28 days and an end date in ChatGPT & data sharing |
| Brief me whenever Froop opens | Optional. Sends a new seven-day summary on each foreground opening. Turn it off to ask manually |

**Sign in once.** Froop restores your connection from this iPhone’s Keychain and refreshes it when needed. A temporary outage keeps your connection intact. If you sign out or ChatGPT invalidates the grant, sign in again.

**How Coach finds evidence.** For each request, Froop creates an in-memory SQLite vector index from the selected dates. It uses a small English health vocabulary, date and time tags and cosine similarity to rank up to 12 excerpts. It reads matching 15-minute windows from saved heart-rate records for ranges, means, interval counts and recording breaks. Specific sensor questions can include packet counts. Daily summaries remain available when a question has no matches. The index is discarded after retrieval. There is no remote embedding service.

Froop prepares summaries on the phone. When you send a question or request a briefing, OpenAI receives the selected summary, matching evidence and any coaching preference. Chat also includes recent messages. Standard habit answers require a separate opt-in. Raw signals, routes, device identifiers, imported workouts and journal free text are excluded from the automatic summary. Anything you type in chat goes to OpenAI.

Froop keeps chat and briefings in memory. Sign-in credentials stay in the iPhone Keychain. The client requests un-stored responses with `store: false`. This does not imply zero retention by the service. [Manage ChatGPT usage](https://chatgpt.com/settings/usage) or sign out in Coach. Coach is read-only, does not control your band and cannot diagnose medical conditions.

## Run Froop

Use a Mac with Xcode, an installed iOS simulator runtime, Python 3 and the Xcode command-line tools. The app targets iOS 17 and later. The project and scheme retain their original internal name, **Pulse**.

```sh
git clone https://github.com/NimaJafariComp/froop.git
cd froop
make simulator
open Pulse.xcodeproj
```

Choose the **Pulse** scheme and an iPhone simulator, then press **Run**. To explore selected preview screens, add `-PulseSample complete` or `-PulseSample gaps` to the Debug scheme’s launch arguments. These fixtures cover selected screens. The gallery above uses a separate synthetic recording replay.

### Use your own band

The current adapter targets **WHOOP MG**. Froop is an independent project. It is not affiliated with, sponsored by or endorsed by WHOOP. The device name identifies the hardware studied. Other watches need their own adapter.

1. Enable heart-rate broadcasting on your band. This may require the manufacturer’s app.
2. Run `python3 scripts/configure_band.py` in a terminal. Enter your own band code at the hidden prompt. This writes an ignored local selection filter to `private/Owner.xcconfig`.
3. In Xcode, select your development team, set a unique bundle identifier and check the target’s signing capabilities. Build and run on your iPhone.
4. Allow Bluetooth access, connect the selected band and confirm live heart rate before opting into recording.

The filter matches an advertised name. It does not establish device identity cryptographically. Keep configured builds private. Never upload your band code, configuration, recordings, health exports or diagnostic logs to an issue.

## MG experiment

**One WHOOP MG running stock firmware 50.44.1.0 delivered heart rate, motion and optical samples together.** We tested the physical band with separate Mac and iPhone research tools. The screenshots above use synthetic data. The table below reports observations from the band.

| Test | Observed result | What it tells us |
| --- | --- | --- |
| Standalone iPhone connection | 75 heart-rate reports in 74.54 seconds with the vendor app closed. Only 19 included beat intervals. | Live heart rate worked. Beat timing had gaps. |
| Simultaneous streams on Mac | 77 matching motion and optical records in 77.014 seconds, alongside 77 heart-rate reports | The two raw streams shared a consistent time base during this run. |
| Motion | 7,700 three-axis samples each for acceleration and rotation | About 100 samples/s per sensor. Physical calibration remains open. |
| Optical | 1,925 values in each of six active columns | About 25 values/s per column. The six columns do not establish six wavelengths. |
| Selective shutdown | Motion continued after optical stopped. After both stopped, 17 heart-rate reports arrived with zero raw frames. | The connection remained live while the raw streams went quiet. |

**Offline sync remains an open question.** The phone received 41 stored-format records on a shared connection. A standalone listening test saw no transfer. We have yet to demonstrate that Froop can recover a known gap on its own.

[Read the experiment notes](research/README.md#physical-mg-tests) for controls, incomplete runs and replay results.

## MG sensors

We track **five sensing functions** on the MG. Three delivered raw samples we could decode in live research tests. The count groups optical wavelengths together and counts acceleration and rotation separately, even when they share a chip. It is not a complete count of electronic components.

| Sensing function | What we decoded | Usable today | Still open |
| --- | --- | --- | --- |
| Optical pulse sensing (PPG) | 🟡 Six signed columns at about 25 values/s each | Live heart rate in Froop via a separate processed report. Raw columns for research only | Map green, red and infrared light to samples and confirm gain |
| Accelerometer | 🟡 Three signed axes at about 100 samples/s | Research motion analysis | Verify axis directions and scale in g |
| Gyroscope | 🟡 Three signed axes at about 100 samples/s | Research rotation analysis | Verify axis directions, bias and degrees per second |
| Skin temperature | 🟠 R18 skin field and two auxiliary fields | Experimental °F display when eligible records exist | Confirm the field measures wrist temperature and check calibration |
| ECG electrodes | 🟠 Filtered R17 and raw R16 decoders | [Review saved traces in both builds](#ecg-and-overnight-oxygen). Only the research build can request live ECG | Verify a complete session on this MG and calibrate timing and amplitude |

🟡 Live raw samples decoded · 🟠 Experimental field or acquisition path

**Which readings are separate?** Heart rate and optional beat intervals arrive as processed reports. Steps come from a counter. HRV, breathing, sleep and recovery are calculated. We have no verified direct blood-pressure channel or calibrated oxygen percentage. GPS comes from the phone.

### What the firmware adds

Froop reads **seven record formats** from a stock MG firmware study. The image was **50.41.1.0**. The physical band ran **50.44.1.0**. The table describes what Froop can decode when a matching packet arrives. It does not guarantee delivery on demand.

| Record | Publication in the inspected build | What Froop does with it |
| --- | --- | --- |
| R16 / R17 | Live and history | Review raw and filtered ECG separately. Show lead and sample flags, signed lead diagnostics and reported signal problems. |
| R18 | History | Read heart rate, beat intervals, motion, cadence, counter source, activity and temperature. Compare motion state against the band’s selected state and screen oxygen codes. |
| R20 | Live and history | Preserve both detectors, light settings and alternate routing. Count periods when blocks 2 and 3 switch on together. |
| R21 | Live and history | Read acceleration and rotation separately, including short groups, range codes and clipping. |
| R22 | History | Decode tagged optical, movement and timing records. Show motion summaries and axis values where present. |
| R26 | History | Recover compact optical samples up to the first ambiguous difference. Keep the original clock, burst code and separate motion field. |

**What the lights tell us.** In firmware power tests CH1 is green, CH2 and CH3 form a red/infrared pair, CH5 is background infrared and CH6 is ambient. The fourth output block can carry input 6. These labels do not determine the colors during normal wear.

**What our band actually sent.** Across 32 saved research sessions, all 3,680 optical packets used that alternate fourth input. Blocks 1, 4 and 5 carried 552,000 detector values in total. Blocks 2 and 3 stayed empty. We saw **zero paired bursts**. [How the detector works and what remains unknown](research/README.md#firmware-and-record-routing).

## Signal map

**Sampling rate describes delivery.** It does not tell you how close a reading is to a reference instrument. Observations below apply to tested configurations. Raw research streams are disabled in the normal app.

| Signal | What Froop can read or compute | Evidence boundary |
| --- | --- | --- |
| Heart rate | Standard Bluetooth heart rate, roughly one report per second | Live delivery observed. Reference error unmeasured |
| Battery and firmware | Percentage and device information when exposed | Device-reported values |
| Beat intervals | Optional timing words, screened RMSSD and breathing estimates | Timing quality and source matter |
| Motion | Signed acceleration and rotation, around 100 samples/s | Research decoder. Physical scale and axes need calibration |
| Optical | Approximately 25 values/s per active column | Alternate input identified. Wavelength order and gain unresolved |
| Movement | Counter changes and experimental activity suggestions | A counter increment may differ from a footfall |
| Skin temperature | R18 skin estimate in hundredths of °C, displayed in °F | Wrist calibration unverified |
| Blood oxygen | Experimental estimate from saved 30-second sleep windows | A single code is insufficient. The mapping is unverified on this MG |
| ECG | Saved trace review in both builds. Recording controls in the research build | Synthetic tests only for the new workflow. No rhythm classification |
| Blood pressure | Cuff calibration research and eligibility logic | No validated pressure output |
| Stored history | Replay, conflict checks, charts and coverage | Automatic retrieval after disconnection remains unverified |

[24 sensor and input domains](research/sensor-map.csv) · [Decoder notes](research/README.md) · [Research inventory](research/feature-map.csv) · [Source catalogue](research/references.csv)

### ECG and overnight oxygen

| Capability | Standard Froop app | Opt-in research build | Evidence so far |
| --- | --- | --- | --- |
| Live ECG · R17 | Review saved signals | Select wrist, start live output, record and stop | Simulated Bluetooth session passed. No complete recording verified on our MG |
| Filtered ECG waveform | Plot the last qualifying continuous attempt or a separate packet | Same review after capture | Up to 100 samples per packet, nominally 100 Hz. Voltage scale unverified |
| Raw ECG · R16 | Decode existing raw records and inspect individual packets | Same decoder. No request to save raw ECG on the band | Up to 500 signed 18-bit samples per packet, nominally 500 Hz. Synthetic decoding tests passed |
| ECG interruption recovery | No ECG control commands | Stop generation, close live output and check for silence while heart rate continues | Simulated cancellation, refusal and stop-only recovery tested |
| Overnight oxygen · R18 | Experimental percentage in Health Monitor and Blood Oxygen when qualifying reports exist | Same calculation | Synthetic records tested. No independent accuracy result on this MG |
| Red and infrared channels | No wavelength assignment | Inspect raw optical columns | Six populated columns observed. Their wavelengths remain unresolved |

The oxygen estimate uses saved band reports. It does not derive saturation from the live optical columns. ECG traces remain in band units. Froop does not provide rhythm screening or a diagnostic report.

[How Froop screens signals and handles missing data](research/README.md#ecg-and-oxygen-methods)

## Active calories

Froop estimates energy **above rest**. It has no all-day total or resting calorie model. The estimate covers saved activity only. A dash means there was insufficient input.

- Qualifying GPS walks and runs use approximate level-ground costs of 0.5 and 1 kcal per kg per km respectively. Froop checks pace and requires at least 80% route coverage.
- Other workout time uses representative [2024 Adult Compendium](https://pacompendium.com/wp-content/uploads/2024/03/1_2024-adult-compendium_1_2024.pdf) intensities for walking, running, hiking, cycling, strength, rowing, swimming and yoga. The calculation subtracts one resting MET. A paused workout spanning midnight is divided proportionally.
- For other walking, Froop multiplies recorded step increments by your step length and applies the walking cost. It excludes seconds overlapping a saved workout, including pauses. Stored movement changes remain separate because their meaning is uncertain.

In the synthetic replay, a 70 kg profile and 2.52 km walk contributed 88 kcal. Of 4,784 recorded increments, 2,392 were outside that workout. At 75 cm per step they added 63 kcal, bringing the estimate to **151 active kcal**. The replay checks arithmetic and overlap handling. Terrain, effort, fitness and missed or extra steps can change real expenditure. No calorimetry validation has been performed.

## Accuracy

The most useful benchmark so far is also a warning about interpreting the scores. On a [public Apple Watch dataset](research/SLEEP.md), a simple rule that always guessed light sleep was close to the four-stage model.

| Exploratory comparison | Epochs | Froop accuracy | Always light |
| --- | ---: | ---: | ---: |
| All eligible epochs | 25,256 | 57.61% | 56.56% |
| After withholding uncertain epochs | 20,831 | 60.64% | 55.60% |

The model missed more than half of the retained wake epochs. Training decisions used the same cross-validation folds. **These figures do not measure accuracy on MG.** No clinical accuracy is claimed for any score. Do not use Froop for diagnosis, treatment or emergency monitoring.

### How calibration works

Sleep duration and nightly comparisons use eligible nights from the preceding week. The selected night stays out of its own baseline. Where three usable nights are required, the interface shows progress until all three qualify. Experimental Stress needs five usable minutes on each of at least three prior days and keeps the two recording sources separate. Feature milestones in the [calibration catalogue](firmware/bench/CalibrationTimeline.swift) can have different requirements.

Froop’s scores are independent estimates. The [125-row feature map](research/feature-map.csv) includes research questions, external dependencies and unfinished workflows. It is not a count of working features.

## Engineering

```mermaid
flowchart LR
    A[Band] --> B[CoreBluetooth]
    B --> C[Live receipts]
    B --> D[Received history]
    C --> E[(Local SQLite)]
    D --> E
    E --> F[Timing and gap checks]
    F --> G[Personal baselines]
    F --> H[SwiftUI charts]
    G --> H
    G --> I[Local Coach summary]
    I -->|Opt-in| J[ChatGPT plan]
```

| Area | Start here |
| --- | --- |
| Device selection and live recording | [Receiver](Pulse/Receiver.swift) · [Recorder](Pulse/LiveRecorder.swift) |
| Stored reports and timing | [Decoder](firmware/bench/StoredSummary.swift) · [Signal review](Pulse/SensorReview.swift) · [Coverage](Pulse/WindowCoverage.swift) |
| Experimental models | [Sleep](Pulse/SleepTimeline.swift) · [Recovery](Pulse/NightSeries.swift) · [Stress](Pulse/StressTimeline.swift) |
| Design | [Precision](DESIGN.md) · [SwiftUI components](Pulse/DesignSystem/Precision.swift) |
| Offline experiments | [Swift research modules](firmware/bench/) · [Portable C and Python lab](lab/) |

Core analysis runs locally. Optional exports and partner integrations require separate setup. The source distribution excludes personal archives, signing material, vendor binaries, extracted applications and raw research datasets. The portable lab simulates a recorder and does not install firmware on a watch.

### Verification

```sh
make check                              # App logic, replay and inert receiver
make coach-check                        # Offline sign-in, loopback and response fixtures
make -C firmware check-features check-export
make -C lab check                       # Synthetic signal path, no watch needed
make iphone                             # Unsigned iOS build
```

Contributions are welcome. For decoder changes, include a minimal synthetic fixture, expected units and a failure case. For estimates, document the baseline, missing-data rules, comparison population and error metric.

## License and credits

[MIT](LICENSE) © 2026 Nima Jafari. Third-party names and datasets remain subject to their respective rights and terms. Sleep-model attribution and dataset licensing are in [Sleep research](research/SLEEP.md). Thanks to the public research and interoperability communities.
