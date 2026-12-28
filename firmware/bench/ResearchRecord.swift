// One complete inbound history frame after header and payload CRC validation.
// Layouts from Maverick 50.41.1.0. Retain the original payload across revisions.
struct ResearchRecord {
    typealias Column = CandidateRecord.DeltaColumn

    let index, seconds: UInt32
    let fraction: UInt16
    let flags, subtype: UInt8
    let rawPayload: [UInt8]
    private(set) var optical = [Column]()
    private(set) var acceleration = [SIMD3<Int16>]()
    private(set) var embeddedSeconds: UInt32?
    private(set) var embeddedFraction, embeddedIndexLow, stepCount, cadence: UInt16?
    private(set) var source, activity: UInt8?
    private(set) var signChanges: SIMD3<UInt8>?
    var recognized: Bool { !optical.isEmpty || !acceleration.isEmpty }

    init?(_ frame: ArraySlice<UInt8>) {
        guard frame.startIndex == 0, frame.count == 188, frame[8] == 47, frame[9] == 22 else { return nil }
        func word(_ i: Int) -> UInt16 { UInt16(frame[i]) | UInt16(frame[i + 1]) << 8 }
        func wide(_ i: Int) -> UInt32 { UInt32(word(i)) | UInt32(word(i + 2)) << 16 }
        func signed(_ i: Int) -> Int16 { Int16(bitPattern: word(i)) }
        func column(_ offset: Int, samples: Int) -> Column {
            Column(frame, at: offset, samples: samples)
        }

        index = wide(11)
        seconds = wide(15)
        fraction = word(19)
        flags = frame[10]
        subtype = frame[21]
        rawPayload = Array(frame[21..<184])
        guard frame[22] == 0, flags == 0 || flags == 0x80 else { return }
        switch subtype {
        case 1, 2, 4:
            // The 25 Hz profile can carry an unused rail and stale slots after sample 25.
            optical = [column(23, samples: flags == 0x80 ? 25 : 50)]
            if subtype == 4 { stepCount = word(167) }
        case 3:
            // Each loop writes 23 differences. Two untouched bytes precede the next anchor.
            optical = [column(23, samples: 24), column(75, samples: 24)]
        case 5:
            embeddedSeconds = wide(23)
            embeddedFraction = word(27)
            optical = [column(31, samples: 25)]
        case 6:
            stepCount = word(23)
            activity = frame[25]
            acceleration = stride(from: 26, to: 76, by: 2).map {
                SIMD3(signed($0), signed($0 + 50), signed($0 + 100))
            }
            signChanges = SIMD3(frame[176], frame[177], frame[178])
            cadence = word(180)
        case 9:
            embeddedSeconds = wide(23)
            embeddedFraction = word(27)
            embeddedIndexLow = word(29)
            source = frame[141]
            optical = [column(31, samples: 50)]
        default:
            break
        }
    }
}
