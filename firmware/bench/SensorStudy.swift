import Foundation

// B17. Bounded RAM only. No waveform, pulse, device time or personal identifier in reports.
struct SensorStudy {
    typealias Vector = SIMD3<Double>
    typealias Sample = SIMD3<Int16>
    struct Record {
        let index, seconds: UInt32
        let ms: Int
        let codes: LiveCodes
    }
    var motion: [Record] = [], optical: [Record] = []
    var brokenPairs = Set<Int>() // Destination record of an incomplete B30 pair.
    var rates: [(Int, UInt16)] = []
    var overflow = false

    mutating func add(_ codes: LiveCodes, _ pair: (UInt32, UInt32), _ ms: Int) {
        guard motion.count < 150, optical.count < 128 else { overflow = true; return }
        let record = Record(index: pair.0, seconds: pair.1, ms: ms, codes: codes)
        switch codes {
        case .motion: motion.append(record)
        case .optical: optical.append(record)
        }
    }

    // Fit receiver time against record ordinal. Header seconds and index must independently agree.
    static func period(_ rows: [Record], minimum: Int = 60) -> Double? {
        guard rows.count >= max(2, minimum), let first = rows.first, first.seconds > 0 else { return nil }
        let center = Double(rows.count - 1) / 2
        var xx = 0.0, xy = 0.0
        for (i, row) in rows.enumerated() {
            guard Int(row.index) - Int(first.index) == i, Int(row.seconds) - Int(first.seconds) == i,
                  row.seconds < .max, i == 0 || row.ms >= rows[i - 1].ms else { return nil }
            let x = Double(i) - center
            xx += x * x
            xy += x * Double(row.ms - first.ms)
        }
        let seconds = xy / xx / 1000
        return (0.97...1.03).contains(seconds) ? seconds : nil
    }

    // B207 candidate scales for the checked R21 range codes 3 and 5.
    // No bias, mounting or sample order is inferred.
    static let candidateCountsPerG = 32768.0 / 8
    static func candidateAxes(_ acceleration: [Sample], _ gyro: [Sample]) -> (a: [Vector], g: [Vector]) {
        (acceleration.map { Vector($0) / candidateCountsPerG }, gyro.map { Vector($0) * (2000.0 / 32768) })
    }

    static func norm(_ v: Vector) -> Double { (v * v).sum().squareRoot() }

    // B327/328. Compare both packet orders to jumps immediately inside the two packets.
    static func sampleOrder<T>(_ packets: [[T]], width: Int, distance: (T, T) -> Double) -> String? {
        guard width > 1, packets.count >= 60, packets.allSatisfy({ $0.count == width }) else { return nil }
        var forward = 0, reverse = 0, larger = 0
        for (a, b) in zip(packets, packets.dropFirst()) {
            let jump = distance(a[width - 1], b[0]), flipped = distance(a[0], b[width - 1])
            if jump < flipped { forward += 1 }
            if jump > flipped { reverse += 1 }
            if jump > max(distance(a[width - 1], a[width - 2]), distance(b[1], b[0])) { larger += 1 }
        }
        let count = packets.count - 1
        return "smaller forward/reversed/tied \(forward)/\(reverse)/\(count - forward - reverse)" +
            " larger than both neighbors \(larger)/\(count)"
    }

    // B28/B32 raw-count stillness limits, applied to every complete disjoint four-frame window.
    static func quietNorm(_ rows: ArraySlice<SensorStudy.Record>) -> Double? {
        var acceleration = [SensorStudy.Sample](), gyro = [SensorStudy.Sample]()
        for row in rows {
            guard case let .motion(a, g, _) = row.codes else { return nil }
            acceleration += a
            gyro += g
        }
        let gravity = SensorStudy.mean(acceleration), bias = SensorStudy.mean(gyro)
        let norm = SensorStudy.norm(gravity)
        func dispersion(_ samples: [SensorStudy.Sample], around center: SensorStudy.Vector) -> Double {
            let squared = samples.reduce(0.0) { sum, sample in
                let delta = SensorStudy.Vector(Double(sample.x), Double(sample.y), Double(sample.z)) - center
                return sum + (delta * delta).sum()
            }
            return (squared / Double(samples.count)).squareRoot()
        }
        guard norm > 0, dispersion(acceleration, around: gravity) <= 0.05 * norm,
              dispersion(gyro, around: bias) <= 50, SensorStudy.norm(bias) <= 33 else { return nil }
        return norm
    }

    static func mean(_ samples: [Sample]) -> Vector {
        samples.reduce(Vector.zero) { $0 + Vector(Double($1.x), Double($1.y), Double($1.z)) } / Double(samples.count)
    }

    static func angle(_ u: Vector, _ v: Vector) -> Double {
        let cosine = (u * v).sum() / (norm(u) * norm(v))
        return acos(max(-1, min(1, cosine))) * 180 / .pi
    }

    private static func fullMotion(_ codes: LiveCodes) -> Bool {
        guard case let .motion(a, g, fraction) = codes, a.count == 100, g.count == 100,
              fraction <= 32440 else { return false }
        return (a + g).allSatisfy { v in (0..<3).allSatisfy { v[$0] != .min && v[$0] != .max } }
    }

    // A single-axis forearm roll. Integrate signed axes after static bias subtraction.
    // Compare each integral to the change in gravity direction, never assume a perfect half-turn.
    func inertial(_ period: Double) -> String {
        var a: [Vector] = [], g: [Vector] = [], noise: [Double] = []
        for row in motion {
            guard Self.fullMotion(row.codes), case let .motion(x, y, _) = row.codes
            else { return "motion incomplete or at limit" }
            let gravity = Self.mean(x)
            a.append(gravity)
            g.append(Self.mean(y))
            let variance = x.reduce(0.0) { sum, v in
                let d = Vector(Double(v.x), Double(v.y), Double(v.z)) - gravity
                return sum + (d * d).sum()
            }
            noise.append((variance / Double(x.count)).squareRoot())
        }
        let holds = [8000..<26000, 40000..<51000, 62000..<76000]
        var centers: [Int] = [], gravity: [Vector] = [], bias: [Vector] = []
        var diagnostics: [String] = []
        for span in holds {
            let indices = motion.indices.filter { span.contains(motion[$0].ms) }
            guard indices.count >= 4 else { return "hold missing" }
            // Choose solely by stillness, never by agreement with an expected scale.
            var best = Double.infinity, center = 0, avg = Vector.zero, zero = Vector.zero
            for start in 0...(indices.count - 4) {
                let part = indices[start..<(start + 4)]
                let v = part.reduce(Vector.zero) { $0 + a[$1] } / 4
                let w = part.reduce(Vector.zero) { $0 + g[$1] } / 4
                guard Self.norm(v) > 0 else { continue }
                var score = 0.0
                for j in part {
                    let scatter = max(Self.norm(a[j] - v), noise[j]) / (0.05 * Self.norm(v))
                    score = max(score, scatter, Self.norm(g[j] - w) / 50)
                }
                if score < best {
                    best = score; center = indices[start + 2]; avg = v; zero = w
                }
            }
            diagnostics.append(best < 1 ? "stable" : "unstable")
            centers.append(center); gravity.append(avg); bias.append(zero)
        }
        let scales = gravity.map { Self.norm($0) }
        let staticReport = "holds \(diagnostics) norm counts \(scales.map { Int($0.rounded()) })"
        guard !diagnostics.contains("unstable") else { return staticReport + " units withheld" }
        let gravityOK = scales.allSatisfy { abs($0 / 4096 - 1) <= 0.05 }
        var result = staticReport + " 4096 fit \(gravityOK)"
        var rotations: [Vector] = [], close = true
        for i in 0..<2 {
            let turn = Self.angle(gravity[i], gravity[i + 1])
            let zero = (bias[i] + bias[i + 1]) / 2
            let integral = (centers[i]..<centers[i+1]).reduce(Vector.zero) { $0 + g[$1] - zero } * period
            let estimate = Self.norm(integral) / 16.384
            rotations.append(integral)
            result += " gravity/gyro deg \(Int(turn.rounded()))/\(Int(estimate.rounded()))"
            close = close && turn >= 120 && abs(estimate - turn) <= 0.10 * turn
        }
        let back = Self.angle(gravity[0], gravity[2])
        let reversed = close && Self.angle(rotations[0], rotations[1]) >= 165 && back <= 15
        return result + " return error deg \(Int(back.rounded())) 16.384 fit \(gravityOK && reversed)"
    }

    static let poses = ["flat", "lift from flat", "flat", "thumb up", "lift from side", "thumb up", "flat"]
    static let poseMS = 20000

    // B28. A fixed world vector turns in the opposite direction in sensor coordinates.
    private static func rotateGravity(_ v: Vector, by step: Vector) -> Vector {
        let theta = norm(step)
        guard theta > 0 else { return v }
        let u = step / theta
        let cross = Vector(u.y*v.z - u.z*v.y, u.z*v.x - u.x*v.z, u.x*v.y - u.y*v.x)
        let c = cos(theta)
        return v * c - cross * sin(theta) + u * ((u * v).sum() * (1 - c))
    }

    // Receipt intervals only. A shared stall need not originate on the band.
    func gapReport() -> String {
        guard rates.count >= 2, rates.count < 160 else { return "HR overlap unavailable" }
        let gaps = zip(rates, rates.dropFirst()).filter { $1.0 - $0.0 > 2000 }
        var stalls = 0, pairs = 0
        for i in motion.indices.dropFirst() {
            let a = motion[i-1].ms, b = motion[i].ms
            guard b > a, gaps.contains(where: { $0.0 < b && $1.0 > a }) else { continue }
            if b - a > 2000 { stalls += 1 }
            if brokenPairs.contains(i) { pairs += 1 }
        }
        return "HR gaps \(gaps.count) overlapping R21 stalls \(stalls) incomplete pairs \(pairs)"
    }

    private typealias Hold = (center: Int, gravity: Vector, bias: Vector)

    private func hold(_ i: Int, full: [Bool]) -> (pose: Hold?, reason: String) {
        let end = (i + 1) * Self.poseMS
        // Fixed selection before looking at orientation or agreement.
        let span = (end - 6000)..<(end - 1000)
        let indices = motion.indices.filter { span.contains(motion[$0].ms) }.prefix(4)
        guard indices.count == 4, let start = indices.first, indices.last == start + 3 else { return (nil, "coverage") }
        guard (start + 1 ... start + 3).allSatisfy({ !brokenPairs.contains($0) &&
            (1...2000).contains(motion[$0].ms - motion[$0-1].ms) &&
            Int(motion[$0].index) - Int(motion[$0-1].index) == 1 &&
            Int(motion[$0].seconds) - Int(motion[$0-1].seconds) == 1 })
        else { return (nil, "timing") }
        var a: [Sample] = [], g: [Sample] = []
        for j in indices {
            guard full[j], case let .motion(x, y, _) = motion[j].codes else { return (nil, "partial/limit") }
            a += x
            g += y
        }
        let gravity = Self.mean(a), bias = Self.mean(g)
        func spread(_ samples: [Sample], _ center: Vector) -> Double {
            let sum = samples.reduce(0.0) { partial, sample in
                let d = Vector(Double(sample.x), Double(sample.y), Double(sample.z)) - center
                return partial + (d * d).sum()
            }
            return (sum / Double(samples.count)).squareRoot()
        }
        var faults: [String] = []
        if abs(Self.norm(gravity) / 4096 - 1) > 0.05 { faults.append("norm") }
        if spread(a, gravity) > 0.05 * 4096 { faults.append("accel scatter") }
        if spread(g, bias) > 50 { faults.append("gyro scatter") }
        if Self.norm(bias) > 33 { faults.append("gyro bias") }
        guard faults.isEmpty else { return (nil, faults.joined(separator: "+")) }
        return ((start + 2, gravity, bias), "stable")
    }

    // B32. Replay the first three B28 hold gates without requesting any turns.
    func checkRest() -> (passed: Bool, report: String) {
        guard !overflow else { return (false, "study bounds exceeded") }
        let full = motion.map { Self.fullMotion($0.codes) }
        let holds = (0..<3).map { hold($0, full: full) }
        let paired = !motion.isEmpty && optical.count == motion.count &&
            zip(motion, optical).allSatisfy { $0.index == $1.index && $0.seconds == $1.seconds }
        let timing = [motion, optical].allSatisfy { rows in
            guard let first = rows.first, let last = rows.last else { return false }
            return (0...2000).contains(first.ms) && (75000...77000).contains(last.ms) && Self.period(rows) != nil
        }
        let valid = paired && timing && !full.contains(false) && brokenPairs.isEmpty
        let report = "rest holds \(holds.map(\.reason)) paired headers \(paired) complete timing \(valid) \(gapReport())"
        return (valid && holds.allSatisfy { $0.pose != nil }, report)
    }

    func checkAxes() -> (passed: Bool, report: String) {
        let duration = Self.poses.count * Self.poseMS
        guard !overflow, optical.isEmpty, let first = motion.first, let last = motion.last
        else { return (false, "incomplete motion") }
        let period = Self.period(motion)
        let full = motion.map { Self.fullMotion($0.codes) }
        let complete = period != nil && brokenPairs.isEmpty && !full.contains(false) &&
            (0...2000).contains(first.ms) && (0...2000).contains(duration - last.ms)
        let holds = Self.poses.indices.map { hold($0, full: full) }
        let poses = holds.map(\.pose)
        var turns: [String] = [], assessed = 0, ok = complete
        for (start, end) in zip(poses, poses.dropFirst()) {
            guard let first = start, let last = end, first.center < last.center else {
                turns.append("hold"); continue
            }
            // Include both four-record holds. Never integrate across an unobserved boundary.
            let span = (first.center - 2)..<(last.center + 2)
            guard !full[span].contains(false) else { turns.append("partial/limit"); continue }
            guard brokenPairs.isDisjoint(with: span.dropFirst()),
                  span.dropFirst().allSatisfy({ (1...2000).contains(motion[$0].ms - motion[$0-1].ms) }),
                  let local = Self.period(Array(motion[span]), minimum: 15)
            else { turns.append("timing"); continue }
            let turn = Self.angle(first.gravity, last.gravity)
            let bias = (first.bias + last.bias) / 2
            let scale = (period ?? local) * Double.pi / (100 * 180 * 16.384)
            var predicted = first.gravity
            for j in first.center..<last.center {
                guard case let .motion(_, rates, _) = motion[j].codes else { return (false, "invalid turn") }
                for rate in rates {
                    let w = Vector(Double(rate.x), Double(rate.y), Double(rate.z)) - bias
                    predicted = Self.rotateGravity(predicted, by: w * scale)
                }
            }
            let error = Self.angle(predicted, last.gravity)
            turns.append("\(Self.rounded(turn))/\(Self.rounded(error))")
            assessed += 1
            ok = ok && (70...110).contains(turn) && error <= 15
        }
        let returns = [(0,2), (0,6), (1,4), (3,5)].map { i, j -> String in
            guard let a = poses[i], let b = poses[j] else { return "hold" }
            let error = Self.angle(a.gravity, b.gravity)
            ok = ok && error <= 15
            return String(Self.rounded(error))
        }
        let report = "assessed \(assessed)/6 turn/error deg \(turns) repeats \(returns) global period \(period != nil) \(gapReport())"
        return (ok && assessed == 6, report + " holds \(holds.map(\.reason))")
    }

    // Relative agreement only. Search the entire band before comparing with the MG's own HR.
    static func pulseMatch(_ samples: [Int32], hz: Double, bpm: Double, removeDrift: Bool = false) -> Bool {
        guard let peak = pulsePeak(samples, hz: hz, removeDrift: removeDrift) else { return false }
        return abs(peak - bpm / 60) <= 0.10
    }

    static func pulsePeak(_ samples: [Int32], hz: Double, removeDrift: Bool) -> Double? {
        let n = Double(samples.count)
        guard n >= 240, hz.isFinite, hz > 0,
              samples.allSatisfy({ (-524287...524286).contains($0) }) else { return nil }
        let avg = samples.reduce(0.0) { $0 + Double($1) } / n
        let x = samples.indices.map { Double($0) - (n - 1) / 2 }
        let slope = samples.indices.reduce(0.0) { $0 + x[$1] * (Double(samples[$1]) - avg) }
                  / x.reduce(0.0) { $0 + $1 * $1 }
        var y = samples.indices.map { Double(samples[$0]) - avg - slope * x[$0] }
        if removeDrift {
            guard hz >= 2, hz < n else { return nil }
            // Centered one-second local baseline. Discard both half windows at the edges.
            let k = Int(hz / 2)
            y = (k..<(samples.count - k)).map { i in
                y[i] - y[(i-k)...(i+k)].reduce(0, +) / Double(2 * k + 1)
            }
        }
        let energy = y.reduce(0.0) { $0 + $1 * $1 }
        guard energy > 0 else { return nil }
        var best = 0.0, peak = 0.0
        for bin in 26...120 {
            let f = Double(bin) / 40
            var c = 0.0, s = 0.0
            for i in y.indices {
                let phase = 2 * Double.pi * f * Double(i) / hz
                c += y[i] * cos(phase)
                s += y[i] * sin(phase)
            }
            let power = 2 * (c * c + s * s) / (Double(y.count) * energy)
            if power > best { best = power; peak = f }
        }
        return best >= 0.20 ? peak : nil
    }

    // B101. Exclude both copies of a duplicate key. Compare source headers independently
    // of phone receipt times. A full pair is a layout check, never proof of exposure time.
    func sourcePairs() -> (motion: Int, optical: [Int], motionRuns: [Range<Int>])? {
        guard !overflow else { return nil }
        func pairs(_ rows: [Record], check: (Int, LiveCodes, LiveCodes) -> Void) {
            let indices = Dictionary(grouping: rows, by: \.index)
            let seconds = Dictionary(grouping: rows, by: \.seconds)
            func unique(_ row: Record) -> Bool {
                row.seconds > 0 && row.seconds < .max && indices[row.index]?.count == 1 && seconds[row.seconds]?.count == 1
            }
            for i in rows.indices.dropFirst() {
                let a = rows[i-1], b = rows[i]
                guard unique(a), unique(b), Int(b.index) - Int(a.index) == 1,
                      Int(b.seconds) - Int(a.seconds) == 1 else { continue }
                check(i, a.codes, b.codes)
            }
        }
        var motionPairs = 0, opticalPairs = [Int](repeating: 0, count: 10)
        var runs = [Range<Int>]()
        pairs(motion) { i, a, b in
            guard case let .motion(_, _, f) = a, case let .motion(_, _, g) = b,
                  f == g, Self.gridPhase(f), Self.fullMotion(a), Self.fullMotion(b) else { return }
            motionPairs += 1
            // B116. Only join adjacent full records within the same uninterrupted source.
            guard !brokenPairs.contains(i) else { return }
            if let last = runs.last, last.upperBound == i {
                runs[runs.count - 1] = last.lowerBound..<(i + 1)
            } else {
                runs.append((i - 1)..<(i + 1))
            }
        }
        pairs(optical) { _, a, b in
            guard case let .optical(left, f) = a, case let .optical(right, g) = b,
                  left.count == 5, right.count == 5, f == g, Self.gridPhase(f) else { return }
            let previous = OpticalFrame.screened(left), current = OpticalFrame.screened(right)
            for i in current.indices where current[i] != nil && current[i] == previous[i] {
                opticalPairs[i] += 1
            }
        }
        return (motionPairs, opticalPairs, runs)
    }

    // B120. Independent motion hypothesis only. Require calibration from the caller.
    func motionCount(start: Int, countsPerG: Double) -> Int? {
        guard countsPerG.isFinite, countsPerG > 0, start >= 0, start <= motion.count - 60,
              let pairs = sourcePairs(), pairs.motionRuns.contains(where: {
                  $0.contains(start) && $0.contains(start + 59)
              }) else { return nil }
        let rows = Array(motion[start..<(start + 60)])
        guard Self.period(rows) != nil else { return nil }
        var magnitude = [Double]()
        for row in rows {
            guard case let .motion(samples, _, _) = row.codes else { return nil }
            for v in samples {
                magnitude.append(Self.norm(Vector(Double(v.x), Double(v.y), Double(v.z))) / countsPerG)
            }
        }
        return Self.gaitCount(magnitude)
    }

    // One contiguous minute of 100 Hz acceleration magnitude in g, independent of the counter.
    static func gaitCount(_ g: [Double]) -> Int? {
        guard g.count == 6000, g.allSatisfy({ $0.isFinite && (0...14).contains($0) }) else { return nil }
        var sum = [0.0]
        for x in g { sum.append(sum.last! + x) }
        guard (0.7...1.4).contains(sum[g.count] / Double(g.count)) else { return nil }
        func average(_ i: Int, _ radius: Int) -> Double {
            let lo = max(0, i - radius), hi = min(g.count, i + radius + 1)
            return (sum[hi] - sum[lo]) / Double(hi - lo)
        }
        // Remove the local gravity baseline. Keep the larger peak within 300 ms.
        let signal = g.indices.map { average($0, 7) - average($0, 50) }
        var peaks = [Int]()
        for i in 1..<(signal.count - 1) where signal[i] >= 0.09 &&
            signal[i] > signal[i-1] && signal[i] >= signal[i+1] {
            if let last = peaks.last, i - last < 30 {
                if signal[i] > signal[last] { peaks[peaks.count - 1] = i }
            } else { peaks.append(i) }
        }
        // A candidate needs three successive, similarly spaced intervals.
        var supported = Set<Int>()
        for i in peaks.indices.dropFirst(3) {
            let gaps = (i-2...i).map { peaks[$0] - peaks[$0-1] }
            if gaps.max()! <= 110 && 2 * gaps.max()! <= 3 * gaps.min()! {
                supported.formUnion((i-3)...i)
            }
        }
        return supported.count
    }

    static func gridPhase(_ fraction: UInt16) -> Bool {
        (0..<100).contains { $0 * 32768 / 100 == Int(fraction) }
    }

    func light(_ period: Double?) -> [String] {
        var reports: [String] = []
        // B80. Keep receipt rates even when a window crosses a candidate clock change.
        let spans = [2000..<14000, 14000..<26000]
        let windows = spans.map { span in optical.indices.filter { span.contains(optical[$0].ms) } }
        let validClock = windows.map { indices in
            guard let start = indices.first, case let .optical(_, phase) = optical[start].codes,
                  Self.gridPhase(phase) else { return false }
            return indices.allSatisfy { i in
                guard case let .optical(_, current) = optical[i].codes else { return false }
                return current == phase
            }
        }
        for i in 0..<10 {
            let blocks = optical.compactMap { row -> LiveCodes.Block? in
                guard case let .optical(blocks, _) = row.codes, blocks.count == 5 else { return nil }
                return blocks[i/2]
            }
            let slots = blocks.map { i % 2 == 0 ? $0.a : $0.b }
            let label = "\(i / 2 + 1)\(i % 2 == 0 ? "A" : "B")"
            guard let first = slots.first, slots.count == optical.count else { continue }
            if slots.allSatisfy({ $0.samples.isEmpty }) { continue }
            guard !first.samples.isEmpty, slots.allSatisfy({ $0.samples.count == first.samples.count &&
                $0.source == first.source && $0.detector == first.detector }) else {
                reports.append(label + " count or route changed")
                continue
            }
            // B41. A change to either emitter may affect both detector paths.
            let peer = blocks.map { i % 2 == 0 ? $0.b : $0.a }
            let sharedChange = peer.contains {
                $0.source != peer[0].source || $0.settings.drive != peer[0].settings.drive
            }
            let zeroDrive = blocks.filter { $0.a.settings.drive == 0 && $0.b.settings.drive == 0 }.count
            let rate = period.map { String(Self.rounded(Double(first.samples.count) / $0)) } ?? "withheld"
            let summary = "\(label) source/detector \(first.source)/\(first.detector) codes/s \(rate)"
            guard slots.allSatisfy({ $0.settings.configuration == 0 }) else {
                reports.append("\(summary) unqualified configuration, pulse withheld")
                continue
            }
            guard !sharedChange, slots.allSatisfy({ $0.settings == first.settings }) else {
                let f = first.settings
                var fields: [String] = []
                if sharedChange { fields.append("paired source or drive") }
                if slots.contains(where: { $0.settings.drive != f.drive }) { fields.append("drive") }
                if slots.contains(where: { $0.settings.range != f.range }) { fields.append("range") }
                if slots.contains(where: { $0.settings.offset != f.offset }) { fields.append("offset") }
                if slots.contains(where: { $0.settings.routeBit != f.routeBit }) { fields.append("route") }
                reports.append("\(summary) configuration changed \(fields), pulse withheld, both drives zero \(zeroDrive)/\(slots.count)")
                continue
            }
            guard let period else {
                reports.append("\(summary) settings unchanged, pulse withheld, both drives zero \(zeroDrive)/\(slots.count)")
                continue
            }
            let hz = Double(first.samples.count) / period
            var matches = 0, filtered = 0, tested = 0
            for (j, span) in spans.enumerated() where validClock[j] {
                let indices = windows[j]
                let words = indices.flatMap { slots[$0].samples }
                let controls = rates.filter { span.contains($0.0) }.map { $0.1 }.sorted()
                guard controls.count >= 9, indices.count >= 10, words.count >= 240,
                      words.allSatisfy({ (-524287...524286).contains($0) }) else { continue }
                tested += 1
                if Self.pulseMatch(words, hz: hz, bpm: Double(controls[controls.count / 2])) { matches += 1 }
                if Self.pulseMatch(words, hz: hz, bpm: Double(controls[controls.count / 2]), removeDrift: true) {
                    filtered += 1
                }
            }
            reports.append("\(summary) pulse agreement \(matches)/\(tested) local baseline \(filtered)/\(tested) both drives zero \(zeroDrive)/\(slots.count) stable phase windows \(validClock.filter { $0 }.count)/\(spans.count)")
        }
        return reports
    }

    static func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

    func report() -> [String] {
        guard !overflow else { return ["study bounds exceeded"] }
        var result: [String] = []
        if let t = Self.period(motion) {
            let complete = motion.allSatisfy {
                guard case let .motion(a, g, _) = $0.codes else { return false }
                return a.count == 100 && g.count == 100
            }
            if complete { result.append("ACC and GYR triples/s each \(Self.rounded(100 / t))") }
            result.append(inertial(t))
        } else { result.append("motion clock or continuity failed") }
        if let t = Self.period(optical) { result += light(t) }
        else { result.append("optical clock or continuity failed") }
        return result
    }
}

// B183 shared by archive replay and Pulse. Only compare screened, stable four-frame groups.
enum OpticalShape {
    struct Comparison {
        let same, shifted, darkA, darkB, peerA, peerB: Double
        var advantage: Double { same - max(abs(shifted), abs(darkA), abs(darkB)) }
    }

    static func stable(_ frames: [OpticalFrame]) -> Bool {
        guard !frames.isEmpty else { return false }
        let blocks = frames[0].blocks
        func dark(_ block: LiveCodes.Block) -> Bool { block.a.settings.drive == 0 && block.b.settings.drive == 0 }
        guard !dark(blocks[0]), dark(blocks[3]), !dark(blocks[4]) else { return false }
        let routes = OpticalFrame.screened(blocks)
        let slots = [0, 1, 6, 7, 8, 9]
        return slots.allSatisfy { routes[$0] != nil } && frames.dropFirst().allSatisfy { frame in
            let next = OpticalFrame.screened(frame.blocks)
            return frame.context == frames[0].context && slots.allSatisfy { next[$0] == routes[$0] }
        }
    }

    static func compare(_ frames: [OpticalFrame]) -> Comparison? {
        guard frames.count == 4 else { return nil }
        // Center 74 differences from 75 codes. A constant slope has no defined correlation.
        func unit(_ block: Int, _ side: KeyPath<LiveCodes.Block, LiveCodes.Block.Slot>, shift: Int = 0) -> [Double]? {
            let codes = frames.dropFirst(shift).prefix(3).flatMap { $0.blocks[block][keyPath: side].samples }
            let differences = zip(codes.dropFirst(), codes).map { Double($0 - $1) }
            let mean = differences.reduce(0, +) / Double(differences.count)
            let centered = differences.map { $0 - mean }
            let norm = centered.reduce(0.0) { $0 + $1 * $1 }.squareRoot()
            guard norm > 0 else { return nil }
            return centered.map { $0 / norm }
        }
        guard let a = unit(0, \.a), let b = unit(0, \.b), let shifted = unit(0, \.b, shift: 1),
              let darkA = unit(3, \.a), let darkB = unit(3, \.b), let peerA = unit(4, \.a), let peerB = unit(4, \.b)
        else { return nil }
        func correlation(_ other: [Double]) -> Double {
            zip(a, other).reduce(0.0) { $0 + $1.0 * $1.1 }
        }
        return Comparison(same: correlation(b), shifted: correlation(shifted), darkA: correlation(darkA),
                          darkB: correlation(darkB), peerA: correlation(peerA), peerB: correlation(peerB))
    }

    static func median(_ rows: [Comparison], _ key: KeyPath<Comparison, Double>) -> Double {
        let sorted = rows.map { $0[keyPath: key] }.sorted()
        return (sorted[(rows.count - 1) / 2] + sorted[rows.count / 2]) / 2
    }
}
