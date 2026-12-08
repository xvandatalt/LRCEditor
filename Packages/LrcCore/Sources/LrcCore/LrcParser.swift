import Foundation

/// Core LRC parser faithfully porting Musicolet's `d9.e.M` algorithm
/// with two clean-room improvements:
/// 1. Preserves ID header metadata (`[ti:]`, `[ar:]`, `[al:]`, etc.) in `LrcDocument.metadata`.
/// 2. Applies `[offset:]` only to timed lines (`timeMs >= 0`), avoiding accidental mutation of untimed lines.
public enum LrcParser {
    // Exact regex patterns recovered from Musicolet `d9.e.M`
    private static let tagMMSSRegex = try! NSRegularExpression(
        pattern: #" *\[(\d+):(\d+(?:\.\d+)?)\]"#
    )
    private static let tagHHMMSSRegex = try! NSRegularExpression(
        pattern: #" *\[(\d+):(\d+):(\d+(?:\.\d+)?)\]"#
    )
    private static let lineMMSSRegex = try! NSRegularExpression(
        pattern: #"^((?: *\[(\d+):(\d+(?:\.\d+)?)\])+)(.*)"#
    )
    private static let lineHHMMSSRegex = try! NSRegularExpression(
        pattern: #"^((?: *\[(\d+):(\d+):(\d+(?:\.\d+)?)\])+)(.*)"#
    )
    private static let idTagRegex = try! NSRegularExpression(
        pattern: #"^ *\[([a-zA-Z]+) *:((?: *(?:\S)+ *)+)\] *$"#
    )

    /// Parses raw LRC text into an `LrcDocument`.
    /// - Parameters:
    ///   - rawText: Raw lyric text (normalized or CRLF).
    ///   - mergeSameTimestamp: Pass `false` for the LRC Editor (keep lines separate)
    ///     and `true` for Lyrics Preview (merge bilingual/duplicate timestamps with `\n`).
    public static func parse(_ rawText: String, mergeSameTimestamp: Bool = false) -> LrcDocument {
        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let rawLines = normalized.components(separatedBy: "\n")
        var tempLines: [LrcLine] = []
        tempLines.reserveCapacity(rawLines.count)

        var metadata = LrcMetadata()
        var offsetMs: Int64 = 0
        var hasSeenContent = false

        for rawLine in rawLines {
            if rawLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if hasSeenContent {
                    tempLines.append(
                        LrcLine(text: "", timeMs: -1, sortTimeMs: -1, originalIndex: tempLines.count)
                    )
                }
                continue
            }

            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let nsTrimmed = trimmed as NSString
            let fullRange = NSRange(location: 0, length: nsTrimmed.length)

            if let match = lineMMSSRegex.firstMatch(in: trimmed, range: fullRange) {
                let tagsBlock = nsTrimmed.substring(with: match.range(at: 1))
                let textRaw = nsTrimmed.substring(with: match.range(at: 4))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let lyricText = textRaw.isEmpty ? " " : textRaw

                let timestamps = extractMMSS(from: tagsBlock)
                if !timestamps.isEmpty {
                    appendTimedLines(timestamps: timestamps, text: lyricText, into: &tempLines)
                    hasSeenContent = true
                }
                continue
            }

            if let match = lineHHMMSSRegex.firstMatch(in: trimmed, range: fullRange) {
                let tagsBlock = nsTrimmed.substring(with: match.range(at: 1))
                let textRaw = nsTrimmed.substring(with: match.range(at: 5))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let lyricText = textRaw.isEmpty ? " " : textRaw

                let timestamps = extractHHMMSS(from: tagsBlock)
                if !timestamps.isEmpty {
                    appendTimedLines(timestamps: timestamps, text: lyricText, into: &tempLines)
                    hasSeenContent = true
                }
                continue
            }

            if !hasSeenContent, let match = idTagRegex.firstMatch(in: trimmed, range: fullRange) {
                let key = nsTrimmed.substring(with: match.range(at: 1))
                    .lowercased()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let value = nsTrimmed.substring(with: match.range(at: 2))
                    .trimmingCharacters(in: .whitespacesAndNewlines)

                switch key {
                case "ar": metadata.artist = value; continue
                case "al": metadata.album = value; continue
                case "ti": metadata.title = value; continue
                case "au": metadata.author = value; continue
                case "length": metadata.length = value; continue
                case "by": metadata.by = value; continue
                case "re": metadata.re = value; continue
                case "ve": metadata.ve = value; continue
                case "offset":
                    if let parsedOffset = Int64(value) {
                        offsetMs = parsedOffset
                        metadata.offsetMs = parsedOffset
                        continue
                    }
                default:
                    break
                }
            }

            tempLines.append(
                LrcLine(text: trimmed, timeMs: -1, sortTimeMs: -1, originalIndex: tempLines.count)
            )
            hasSeenContent = true
        }

        // Apply [offset:...] to timed lines (and back-filled sort keys)
        if offsetMs != 0 {
            for i in tempLines.indices {
                if tempLines[i].timeMs >= 0 {
                    let shifted = tempLines[i].timeMs + offsetMs
                    if shifted >= 0 {
                        tempLines[i].timeMs = shifted
                    }
                }
                if tempLines[i].sortTimeMs != -1 {
                    let shiftedSort = tempLines[i].sortTimeMs + offsetMs
                    if shiftedSort >= 0 {
                        tempLines[i].sortTimeMs = shiftedSort
                    }
                }
            }
        }

        // Strict weak ordering equivalent to Musicolet's `l0.b` case 14:
        // timed/back-filled lines first sorted by (sortTimeMs, originalIndex),
        // followed by trailing untimed lines (sortTimeMs == -1) in originalIndex order.
        tempLines.sort { lhs, rhs in
            let lhsRank = lhs.sortTimeMs == -1 ? 1 : 0
            let rhsRank = rhs.sortTimeMs == -1 ? 1 : 0
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            if lhs.sortTimeMs != rhs.sortTimeMs { return lhs.sortTimeMs < rhs.sortTimeMs }
            return lhs.originalIndex < rhs.originalIndex
        }

        let finalLines: [LrcLine]
        if mergeSameTimestamp {
            var merged: [LrcLine] = []
            merged.reserveCapacity(tempLines.count)
            var lastTimedOutputIndex: Int? = nil

            for line in tempLines {
                if line.timeMs != -1,
                   let prevIdx = lastTimedOutputIndex,
                   merged[prevIdx].timeMs == line.timeMs {
                    merged[prevIdx].text += "\n" + line.text
                } else {
                    merged.append(line)
                    if line.timeMs != -1 {
                        lastTimedOutputIndex = merged.count - 1
                    }
                }
            }
            finalLines = merged
        } else {
            finalLines = tempLines
        }

        return LrcDocument(metadata: metadata, lines: finalLines)
    }

    private static func extractMMSS(from tagsBlock: String) -> [Int64] {
        let ns = tagsBlock as NSString
        let matches = tagMMSSRegex.matches(in: tagsBlock, range: NSRange(location: 0, length: ns.length))
        var result: [Int64] = []
        result.reserveCapacity(matches.count)

        for m in matches {
            let minStr = ns.substring(with: m.range(at: 1))
            let secStr = ns.substring(with: m.range(at: 2))
            if let minutes = Int64(minStr), let seconds = Double(secStr) {
                let ms = minutes * 60_000 + Int64((seconds * 1000.0).rounded(.towardZero))
                result.append(ms)
            }
        }
        return result
    }

    private static func extractHHMMSS(from tagsBlock: String) -> [Int64] {
        let ns = tagsBlock as NSString
        let matches = tagHHMMSSRegex.matches(in: tagsBlock, range: NSRange(location: 0, length: ns.length))
        var result: [Int64] = []
        result.reserveCapacity(matches.count)

        for m in matches {
            let hrStr = ns.substring(with: m.range(at: 1))
            let minStr = ns.substring(with: m.range(at: 2))
            let secStr = ns.substring(with: m.range(at: 3))
            if let hours = Int64(hrStr), let minutes = Int64(minStr), let seconds = Double(secStr) {
                let ms = hours * 3_600_000 + minutes * 60_000 + Int64((seconds * 1000.0).rounded(.towardZero))
                result.append(ms)
            }
        }
        return result
    }

    private static func appendTimedLines(
        timestamps: [Int64],
        text: String,
        into lines: inout [LrcLine]
    ) {
        for ms in timestamps {
            lines.append(LrcLine(text: text, timeMs: ms, sortTimeMs: ms, originalIndex: lines.count))
            // Back-fill sortTimeMs on immediately preceding untimed/blank lines
            var backIdx = lines.count - 2
            while backIdx >= 0 && lines[backIdx].sortTimeMs == -1 {
                lines[backIdx].sortTimeMs = ms
                backIdx -= 1
            }
        }
    }
}
