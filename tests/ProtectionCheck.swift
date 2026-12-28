import Foundation
import SQLite3

@main @MainActor
struct ProtectionCheck {
    private final class Protection {
        var available = true
        var lockAfterCheck = false
        func check() -> Bool {
            defer { if lockAfterCheck { available = false } }
            return available
        }
    }

    static func main() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let state = Protection()
        let db = LiveDatabase(folder: folder)
        let live = LiveRecorder(database: db, isProtectedDataAvailable: state.check)
        let start = ContinuousClock.now
        func send(_ second: Int, split: Bool = false) {
            live.receive(HeartRate(Data([0, 74]))!, at: start + .seconds(second), startsSegment: split)
        }
        func waitUntil(_ test: () -> Bool) async throws {
            for _ in 0..<400 where !test() { try await Task.sleep(for: .milliseconds(5)) }
            precondition(test() && live.failure == nil)
        }
        live.enableBackground(true)
        live.start()
        send(0)
        try await waitUntil { live.prepared && live.saved == 1 }
        live.enteredBackground()
        send(1)
        try await waitUntil { live.pending == 1 }
        precondition(live.protectedSpan == nil && live.longestProtectedSpan == nil)
        state.available = false
        send(2)
        send(3)
        send(5)
        try await waitUntil { live.pending == 4 }
        precondition(live.protectedSpan?.count == 3 && live.protectedSpan?.duration == 3 &&
                     live.protectedSpan?.largestGap == 2)
        send(8)
        try await waitUntil { live.pending == 5 }
        precondition(live.protectedSpan?.count == 1)
        send(9, split: true)
        try await waitUntil { live.pending == 6 }
        precondition(live.protectedSpan?.count == 1 && live.longestProtectedSpan?.duration == 3)
        state.available = true
        live.protectedDataBecameAvailable()
        state.available = false
        send(10)
        try await waitUntil { live.pending == 7 }
        precondition(live.protectedSpan?.count == 1 && live.longestProtectedSpan?.count == 1)
        live.enteredForeground()
        send(11)
        try await waitUntil { live.pending == 8 }
        state.available = true
        live.protectedDataBecameAvailable()
        try await waitUntil { live.pending == 0 && live.saved == 9 }
        let firstTransfer = await db.lastTransfer
        precondition(live.recoveryRevision == 1 && firstTransfer?.added == 8 && firstTransfer?.alreadySaved == 0)

        // Queue a recovery but relock and disconnect before the writer gets a turn.
        live.enteredBackground()
        send(12)
        live.enteredForeground()
        live.enteredBackground()
        state.available = false
        send(13)
        let writer = live.finish()
        live.enableBackground(false)
        await writer?.value
        precondition(live.pending == 2 && live.saved == 9 && live.failure == nil)
        state.available = true
        let recovery = live.enteredForeground()
        state.available = false
        await recovery?.value
        precondition(live.pending == 2)
        state.available = true
        live.protectedDataBecameAvailable()
        try await waitUntil { live.saved == 11 && live.pending == 0 }
        let finalTransfer = await db.lastTransfer
        precondition(live.recoveryRevision == 2 && finalTransfer?.added == 2 && finalTransfer?.alreadySaved == 0)
        let records = try await db.recordings()
        precondition(records.count == 1 && records[0].count == 11 && records[0].breaks == 1)

        // An exclusive lock on the synthetic archive forces an in-flight write error.
        for relock in [true, false] {
            live.enableBackground(true)
            live.start()
            try await waitUntil { live.prepared }
            var other: OpaquePointer?
            let path = folder.appending(path: "receipts-v1.sqlite").path
            precondition(sqlite3_open(path, &other) == SQLITE_OK)
            precondition(sqlite3_exec(other, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
            state.lockAfterCheck = relock
            send(0)
            await live.finish()?.value
            sqlite3_close(other)
            state.lockAfterCheck = false
            state.available = true
            if relock {
                precondition(live.pending == 1 && live.failure == nil && live.protectedSpan == nil)
                live.protectedDataBecameAvailable()
                try await waitUntil { live.saved == 1 && live.pending == 0 }
            } else {
                precondition(live.pending == 0 && live.failure != nil)
            }
        }
        let final = try await db.recordings()
        precondition(final.map(\.count).sorted() == [1, 11])

        // A prepared staging file must survive handoff if the archive becomes unavailable.
        live.start()
        send(0)
        try await waitUntil { live.prepared && live.saved == 1 }
        live.enteredBackground()
        state.available = false
        send(1)
        try await waitUntil { live.pending == 1 }
        var block: OpaquePointer?
        precondition(sqlite3_open(folder.appending(path: "receipts-v1.sqlite").path, &block) == SQLITE_OK)
        precondition(sqlite3_exec(block, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        let earlier = live.finish()
        live.start()
        precondition(live.longestProtectedSpan == nil)
        send(2)
        send(3)
        await earlier?.value
        try await waitUntil { live.pending == 2 || live.failure != nil }
        sqlite3_close(block)
        state.available = true
        live.enteredForeground()
        await live.finish()?.value
        let afterRestart = try await db.recordings()
        precondition(afterRestart.map(\.count).sorted() == [1, 2, 2, 11] && live.failure == nil)

        // Two protected spans with opposite unlock/foreground order, then an unlocked control.
        let revision = live.recoveryRevision
        live.enableBackground(true)
        live.start()
        send(0)
        try await waitUntil { live.prepared && live.saved == 1 }
        let earlierIDs = Set(afterRestart.map(\.id))
        let fresh = try await db.recordings().filter { !earlierIDs.contains($0.id) }
        precondition(fresh.count == 1)
        let recording = fresh[0].id
        for (trial, seconds) in [(1, 1...61), (2, 62...124), (3, 125...185)] {
            live.enteredBackground()
            precondition(live.protectedSpan == nil && live.longestProtectedSpan == nil)
            state.available = trial == 3
            for (index, second) in seconds.enumerated() {
                // A final queued write proves the early foreground event still defers transfer.
                if trial == 2 && second == seconds.upperBound {
                    try await waitUntil { live.pending == index }
                    live.enteredForeground()
                }
                send(second)
                // Keep the accelerated fixture within the bounded writer queue.
                if (index + 1).isMultiple(of: 16) || second == seconds.upperBound {
                    try await waitUntil { live.pending == index + 1 }
                }
            }
            precondition(live.saved == seconds.lowerBound)
            if !state.available {
                state.available = true
                live.protectedDataBecameAvailable()
            }
            if trial != 2 { live.enteredForeground() }
            try await waitUntil { live.pending == 0 && live.saved == seconds.upperBound + 1 }
            let transfer = await db.lastTransfer
            precondition(live.recoveryRevision == revision + trial)
            precondition(transfer?.added == Int64(seconds.count) && transfer?.alreadySaved == 0)
            let rows = try await db.recent(in: recording).prefix(seconds.count)
            precondition(rows.count == seconds.count && zip(rows, seconds.reversed()).allSatisfy {
                $0.id == Int64($1 + 1) && $0.elapsed == Double($1) && !$0.startsSegment
            })
            if trial == 3 {
                precondition(live.protectedSpan == nil && live.longestProtectedSpan == nil)
            } else {
                let protectedCount = seconds.count - (trial == 2 ? 1 : 0)
                precondition(live.protectedSpan?.count == protectedCount &&
                             live.protectedSpan?.duration == Double(protectedCount - 1) &&
                             live.longestProtectedSpan?.count == protectedCount &&
                             live.protectedSpan?.largestGap == 1)
            }
        }
        await live.finish()?.value
        let reopened = LiveDatabase(folder: folder)
        let restored = try await reopened.recordings().first { $0.id == recording }
        precondition(restored?.count == 186 && restored?.breaks == 0 && restored?.elapsed == 185)

        // A late gap must not hide a confirmed minute. The next queued row crosses unlock.
        live.start()
        try await waitUntil { live.prepared }
        live.enteredBackground()
        state.available = false
        for n in 0...30 {
            send(n * 2)
            if n == 15 || n == 30 { try await waitUntil { live.pending == n + 1 } }
        }
        send(64)
        send(65)
        try await waitUntil { live.pending == 33 }
        precondition(live.protectedSpan?.count == 2 && live.protectedSpan?.duration == 1)
        send(66)
        state.available = true
        live.protectedDataBecameAvailable()
        live.enteredForeground()
        try await waitUntil { live.pending == 0 && live.saved == 34 }
        precondition(live.protectedSpan?.count == 2 && live.longestProtectedSpan?.count == 31 &&
                     live.longestProtectedSpan?.duration == 60 && live.longestProtectedSpan?.largestGap == 2)
        await live.finish()?.value
        print("Simulated protection transitions passed for unlock, rapid relock, disconnect and archive write failure")
    }
}
