import Foundation

/// Indexed lyrics structure for real-time playback synchronization and A-B Repeat.
/// Ports Musicolet's `m4` and `LyricsView.getABRepeatTimesArrayMs`, upgraded to O(log N) lookup.
public struct LyricsIndex: Equatable, Sendable {
    public struct TimedEntry: Equatable, Sendable {
        public let timeMs: Int64
        public let lineIndex: Int
    }

    public let lines: [LrcLine]
    public let timedEntries: [TimedEntry]

    public init(lines: [LrcLine]) {
        self.lines = lines
        var entries: [TimedEntry] = []
        entries.reserveCapacity(lines.count)
        for (idx, line) in lines.enumerated() where line.timeMs >= 0 {
            entries.append(TimedEntry(timeMs: line.timeMs, lineIndex: idx))
        }
        entries.sort { lhs, rhs in
            if lhs.timeMs != rhs.timeMs { return lhs.timeMs < rhs.timeMs }
            return lhs.lineIndex < rhs.lineIndex
        }
        self.timedEntries = entries
    }

    public var isSynced: Bool {
        !timedEntries.isEmpty
    }

    /// Returns the index in `lines` of the active lyric line at `positionMs`,
    /// using binary search in O(log N). Returns `nil` if unsynced or before first timestamp.
    public func activeLineIndex(at positionMs: Int64) -> Int? {
        guard !timedEntries.isEmpty else { return nil }
        guard positionMs >= timedEntries[0].timeMs else { return nil }

        var low = 0
        var high = timedEntries.count - 1
        var answer = 0

        while low <= high {
            let mid = low + (high - low) / 2
            if timedEntries[mid].timeMs <= positionMs {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        return timedEntries[answer].lineIndex
    }

    /// Returns the timestamp (ms) of the next timed line strictly after `positionMs`, if any.
    public func nextTimestamp(after positionMs: Int64) -> Int64? {
        guard !timedEntries.isEmpty else { return nil }
        var low = 0
        var high = timedEntries.count - 1
        var result: Int64? = nil

        while low <= high {
            let mid = low + (high - low) / 2
            if timedEntries[mid].timeMs > positionMs {
                result = timedEntries[mid].timeMs
                high = mid - 1
            } else {
                low = mid + 1
            }
        }
        return result
    }

    /// Computes an A-B Repeat range (in ms) from selected line indices.
    /// Faithfully mirrors Musicolet's `LyricsView.getABRepeatTimesArrayMs`:
    /// - `startMs` = timestamp of first selected timed line
    /// - `endMs` = next timed line after last selected line (or `durationMs - 500` if last line), minus `150ms`
    /// - Valid only when `startMs >= 0` and `startMs + 150 < endMsRaw`.
    public func abRepeatRange(
        selectedIndices: Set<Int>,
        durationMs: Int64
    ) -> (startMs: Int64, endMs: Int64)? {
        let sortedSelected = selectedIndices.sorted().filter { $0 >= 0 && $0 < lines.count }
        guard let firstSelected = sortedSelected.first,
              let lastSelected = sortedSelected.last else {
            return nil
        }

        // Find first timed line from firstSelected..lastSelected
        var startMs: Int64 = -1
        for idx in firstSelected...lastSelected {
            if lines[idx].timeMs >= 0 {
                startMs = lines[idx].timeMs
                break
            }
        }
        guard startMs >= 0 else { return nil }

        // Find first timed line strictly after lastSelected
        var rawEndMs: Int64 = -1
        var cursor = lastSelected
        while cursor < lines.count - 1 {
            cursor += 1
            if lines[cursor].timeMs >= 0 {
                rawEndMs = lines[cursor].timeMs
                break
            }
        }

        if rawEndMs == -1 {
            rawEndMs = max(0, durationMs - 500)
        }

        guard startMs + 150 < rawEndMs else { return nil }
        return (startMs: startMs, endMs: rawEndMs - 150)
    }
}
