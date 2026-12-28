# Sensor research

Froop is an independent local-first research application. This document separates a transport format, a decoded field, a physiological interpretation and a validated measurement. A successful parser does not establish clinical accuracy. Results depend on the device revision and data source.

## Data path

1. Discover the selected device with the operating system Bluetooth permission flow.
2. Subscribe to supported characteristics. The standard Heart Rate Service (180D, measurement 2A37) conveys processed heart rate and optional interval fields. Battery Service 180F, characteristic 2A19, conveys a percentage when supported.
3. Preserve source, receipt time and available device time independently. Reject invalid lengths, unsupported revisions, duplicate conflicts and discontinuities before computing summaries.
4. Store locally with explicit opt-in. Use contiguous qualified intervals for duration and zones. Missing intervals remain gaps.
5. Compute experimental estimates only from qualified inputs and matching source baselines. Keep phone-only workflows such as GPS separately labeled.

The [Bluetooth Heart Rate Service specification](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/HRS_v1.0/out/en/index-en.html) defines flags and interval units. The [Battery Service specification](https://www.bluetooth.com/wp-content/uploads/Files/Specification/HTML/BAS_v1.1/out/en/index-en.html) defines battery level. Bluetooth access depends on device support and authorization.

## Physical MG tests

These experiments used one band. The live tests below ran on firmware 50.44.1.0. We publish aggregate counts only. The band supplied the heart-rate comparison signal, so agreement with it cannot independently validate a pulse measurement.

### Live delivery

- **Phone connection (B92).** With the vendor app closed, the iPhone read the battery field and subscribed to notifications. All 22 heart-rate messages in a short interrupted run carried interval fields. In a separate 74.54-second run, only 19 of 75 carried them. A steady stream of heart-rate reports can mask gaps in beat timing.
- **Motion and optical controls (B115).** We ran each stream alone, combined them and stopped them separately. The first motion-only run returned 1,699 of 1,700 expected samples per group. The combined run passed all 76 adjacent timing checks across 77 records. After optical shutdown, another 17 motion records arrived without optical data. Heart rate continued after motion shutdown.
- **Optical comparison (B115).** After removing the baseline, four of six columns matched the band's pulse frequency in both short windows. The remaining two matched in neither window. That leaves emitter identity, red and infrared assignment and oxygen estimation unresolved.
- **Step counter (B125–B128).** Across 184 consecutive reports the count stayed flat during seated rest and seated arm swings with zero footfalls. A short walk appeared to undercount. A longer walk appeared closer, but the display was recalled after an interruption. Neither walk had a reliable enough reference to report percentage accuracy.

### Replay across 32 Mac archives

The recordings include partial and overlapping sessions. These totals describe decoder inputs, so they cannot be summed to infer unique beats or hours worn.

| Signal | Retained observations (B411) | Quality check |
| --- | --- | --- |
| Optical | 3,680 frames × 6 columns × 25 samples = **552,000 values** | Two columns had zero drive throughout, consistent with ambient light. |
| Motion | 997 full frames and 17 short frames | Of 404 matching optical and motion timestamps, 403 had both motion groups complete. |
| Standard heart rate | 7,637 packets with 6,025 interval words | 36 gaps between receipts exceeded two seconds. An interval word does not prove an independently timed beat. |

### Stored versus live delivery

A shared phone connection received 41 stored-format records during a wear test (B85). The initiating client was uncertain. Standalone listening (B92) yielded no stored transfer. Listening alone cannot rule out a request-driven sync.

All 3,680 optical frames above were live. The replay found no stored optical frames (R238). This checks the decoder against retained traffic. It cannot establish what the band saved internally, and some captures failed other continuity checks.

A convincing offline test would recover a known disconnected interval, verify timestamps and sequence continuity, then confirm that reconnecting leaves one durable copy of each record.

## Signal status

| Signal | Interpretation | Evidence and limits |
|---|---|---|
| Heart rate | Processed beats per minute | Live standard notifications and historical summary fields can be parsed. Approximately one report per second was observed in a test configuration. Physical reference accuracy remains unverified. |
| Beat intervals | Optional timing values | Standard HRS uses units of 1/1024 second. Presence is intermittent. Proprietary interval words require separate timing qualification. Reject gaps and ambiguous timing. |
| Motion | Signed acceleration and rotation axes | Motion packets were decoded at approximately 100 samples/s in a tested configuration. Axis scale and independent physical calibration remain open. |
| Optical | Signed optical sample columns | Populated columns were observed at approximately 25 values/s per column in one configuration. Wavelength assignment and physiological scaling remain unverified. |
| Skin temperature | Candidate temperature fields | Historical fields support experimental Celsius interpretation and Fahrenheit display. Calibration and reference agreement remain unverified. Skin temperature differs from core temperature. |
| Oxygen | Candidate historical code | Experimental overnight estimate from R18 records. The field mapping remains unverified on our MG. |
| ECG | R16 and R17 decoders | Live capture controls tested in simulation. Voltage and rhythm interpretation remain unverified. |
| Blood pressure | Estimation research | No validated measurement or calibration model. Do not use for clinical decisions. |
| Movement counter | Counter changes | Adjacent changes can be summarized with coverage. Counter increments are not established footfalls. |

## Firmware and record routing

The offline study of 50.41.1.0 traced seven packet builders and eleven publication paths. The app checks framing, length and checksums before decoding. Offsets below count from the beginning of the assembled frame. Publication to the history path does not establish retention or successful sync.

| Source | Implementation and limits |
| --- | --- |
| [R18 summary](../firmware/bench/StoredSummary.swift) | Compare bits 5–6 of byte 35 with bits 4–5 of byte 81. The band may select another state source. Wake, still, sleep and up are coarse codes. They cannot distinguish REM, light and deep sleep. Preserve both processing words and raw diagnostics even when a signed value is unavailable. |
| Thermal and power | The image contains AS6221 skin, ambient temperature, battery cell and fuel gauge paths. The signed sensor input uses 128 units per °C. R18 offset 73 instead uses hundredths of °C and can repeat a cached reading. Reject −5000. Fields 69 and 71 are scaled by ten but the exact sources remain uncertain. |
| [Optical routing](../firmware/bench/Streams.swift) | R20 has five output blocks with two detectors each. Flag bit 0 redirects the fourth block to input group 6 in the studied writer. The 25/50 setting applies to optics. R21 carries its own motion counts. |
| [Research records](../firmware/bench/ResearchRecord.swift) | R22 motion summary starts at 129 for tags 1, 2 and 4, 131 for tag 3, 83 for tag 5 and 133 for tag 9. Tags 1–4 carry three more axis fields. Tag 5 has a burst code at 29. Tag 6 samples every fourth motion entry. R26 carries motion at 75 independently of optical clipping. These fields stay in band units. |
| [Electrical diagnostics](../firmware/bench/ElectricalStatus.swift) | R16 has signed 18-bit samples. Bit 7 marks grouped lead state and bit 6 marks per-sample status. Count the marks separately. Signed I/Q pairs describe the lead check. R17 provides filtered samples and status. No standalone diagnostic result follows from these fields. |

### Finding short optical bursts

[Independent research](https://github.com/LeonardSEO/wearable5.0/blob/main/FINDINGS.md) reported a 21-second interval with both middle blocks active. Froop screens **one-based blocks 2 and 3** separately for live and saved packets. Both must have full detector counts, valid codes and distinct single-drive sources. Gain can change. A complete burst requires quiet frames on both sides, stable routing and consecutive header times and indices. A gap cannot establish the end of a burst. Reordered headers invalidate the segment. The duration of a firmware power test is not a schedule for normal wear.

Offline replay on 50.44.1.0 found no such pair across 3,680 optical packets. Of 1,014 motion packets, 997 were full and 17 were partial. The archives contained no R18 records. The 404 matching optical/motion headers do not prove simultaneous sampling or uninterrupted delivery. Synthetic 25 and 50 Hz fixtures exercise the detector including clipping, interruptions and reordered packets.

Run `make -C firmware check-features` and `make sensor-check` to check the public fixtures. Firmware images and personal recordings are excluded.

## ECG and oxygen methods

### ECG · F57

The filtered live path uses R17 records with up to 100 signed samples per packet. The separate R16 decoder reads up to 500 signed 18-bit samples plus status bits from a raw record. These capacities support nominal 100 and 500 Hz interpretations. The band clock and physical voltage scale still need an independent reference.

In the foreground research build, **ECG → Open MG signals → Live ECG** asks for a wrist and explicit confirmation. Froop checks the connection, selects the wrist, enables live output and starts generation once. It requires a matched response and completed write for each step. The trial requests no raw storage or history transfer. Session controls can affect other collectors, so use one collector at a time.

The stop sequence ends generation and closes live output. An unresolved stop can increase battery drain. Froop keeps a local recovery marker until it verifies quiet on a working connection and releases the channels. On interruption, reconnect for stop-only recovery before starting another trial.

The ECG page can plot the last qualifying continuous attempt in unscaled band units. Gaps, clipping, constant traces and incomplete contact attempts can withhold a trace. Individual packets remain separate from continuous recordings. No AFib classification or diagnostic interpretation is performed.

### Overnight oxygen · F50

The inspected firmware sends its oxygen estimator output to R18 byte 82. Status codes can override the result, and a zero input mean can produce 98. Froop cannot distinguish that fallback from a genuine 98 in isolation. Within each complete 30-second report, at least five seconds must have a sleep flag and a code from 70 through 100. A report with only code 98 among eligible seconds is ambiguous and excluded. Froop takes the median of the eligible seconds, then averages those medians with one vote per report. The detail screen also shows a stricter diagnostic that always excludes 98 and requires at least 21 usable seconds.

This adapts a [published single-band comparison](https://github.com/LeonardSEO/wearable5.0/blob/f2963c19c5b159f6b6a4b8ebc9b816e30aa1b870/FINDINGS.md) with additional filtering. Agreement with a vendor summary on a different band does not establish accuracy here. The estimate needs saved records. It cannot be inferred from live heart rate alone and does not identify red or infrared wavelengths.

Run `make sensor-check` for synthetic receiver, decoder, quality, interruption and shutdown checks. These tests never communicate with a band.

## Historical records

A saved record can be replayed and checked for count, ordering and checksum consistency. Matching a stored capture is stronger evidence than matching a count alone. A phone recording is separate from disconnected storage and later retrieval. Automatic offline retrieval remains unverified. Deduplicate identical copies and exclude conflicting seconds. A single reading can mark a date while only contiguous pairs contribute duration. Summaries keep source clocks separate.

## Accuracy and interpretation

| Output | Present evidence | Needed for an accuracy claim |
|---|---|---|
| Heart rate and zones | Parser, replay and gap handling tests | Independent synchronized reference across rest, exercise and motion |
| HRV | Screened interval differences in complete minutes | Matched ECG timing, artifact analysis and participant-level agreement |
| Sleep | Experimental heart-rate-based stages and timing | Polysomnography, held-out nights, confusion matrix and wake specificity |
| Recovery and stress | Independent experimental models with personal baselines | Prospective validation, missing-data analysis and independent outcomes |
| Temperature | Candidate field conversion, unit tests | Calibrated skin-temperature reference and placement controls |
| Oxygen and pressure | Research fields or incomplete models | Independent reference and intended-use validation |

See the [sleep benchmark](SLEEP.md) for the dataset, results and limitations.

For validation, report coverage and exclusions alongside bias, absolute error and agreement limits by participant and activity. For sleep, report stage confusion and sleep/wake sensitivity and specificity separately. Never equate simulated correctness with physiological accuracy.

## Feature inventory

[feature-map.csv](feature-map.csv) lists the 125 researched feature categories and their input categories. It is an inventory of research targets, including external services and historical features. Inclusion does not imply availability, implementation or eligibility.

## Decoder design

The local parser keeps the raw fields alongside source and clock metadata. Historical summary records carry an index, seconds and fractional time, pulse, optional interval words, status fields and candidate thermal and motion fields. Interpretations are qualified independently.

| Field family | Handling |
|---|---|
| Time | Compare device seconds, fractional time and index progression. A receipt timestamp measures transport arrival. |
| Pulse | Reject values outside the supported physiological display range of 30–220 bpm. A valid code alone does not prove accuracy. |
| Interval words | Preserve raw words. Require a coherent consecutive sequence for experimental variability. Do not assume the proprietary scale matches standard HRS. |
| Motion | Preserve signed axis values and source flags. Verify physical orientation and scale independently. |
| Temperature | Candidate signed hundredths of a degree Celsius. The unavailable sentinel is −50 °C. Convert Fahrenheit as Celsius × 1.8 + 32 only for accepted values. |
| Optical | Keep source and detector slots separate. Do not assign red or infrared from slot order alone. |
| Counter | Require comparable consecutive reports. Resets and source switches invalidate a difference. |
| Status | Preserve unknown flag combinations and distinguish unavailable from zero. |

## Reading test results

Unit tests use generated records with known timestamps, gaps, duplicate transfers and conflicts. They establish implementation behavior under those inputs. They do not establish that a particular device delivers the records while disconnected. The live collector and saved-history path have separate tests. Independent physiological validation remains outstanding.

The feature inventory uses input categories such as HR, IBI, MOTION, PPG, TEMP, SPO2, ECG and HISTORY. ENTRY refers to user-entered data. GPS refers to the phone location source. CLOUD and IMPORT require separately authorized services or files.
