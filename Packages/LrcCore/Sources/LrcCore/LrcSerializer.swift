import Foundation

/// Serializes an `LrcDocument` or `[LrcLine]` back to standard `.lrc` text.
/// Mirrors Musicolet's `d9.e.J` with optional metadata header preservation.
public enum LrcSerializer {
    public static func serialize(
        document: LrcDocument,
        includeMetadata: Bool = true,
        twoDigitMinutes: Bool = true
    ) -> String {
        var outputLines: [String] = []

        if includeMetadata {
            let meta = document.metadata
            appendTag("ti", meta.title, to: &outputLines)
            appendTag("ar", meta.artist, to: &outputLines)
            appendTag("al", meta.album, to: &outputLines)
            appendTag("au", meta.author, to: &outputLines)
            appendTag("length", meta.length, to: &outputLines)
            appendTag("by", meta.by, to: &outputLines)
            appendTag("re", meta.re, to: &outputLines)
            appendTag("ve", meta.ve, to: &outputLines)
        }

        for line in document.lines {
            let trimmedText = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.timeMs >= 0 {
                let formattedTime = LrcTimeCodec.formatTime(
                    ms: line.timeMs,
                    isHourLong: false,
                    twoDigitMinutes: twoDigitMinutes
                )
                outputLines.append("[\(formattedTime)]\(trimmedText)")
            } else {
                outputLines.append(trimmedText)
            }
        }

        return outputLines.joined(separator: "\n")
    }

    public static func serialize(
        lines: [LrcLine],
        twoDigitMinutes: Bool = true
    ) -> String {
        serialize(
            document: LrcDocument(lines: lines),
            includeMetadata: false,
            twoDigitMinutes: twoDigitMinutes
        )
    }

    private static func appendTag(_ key: String, _ value: String?, to output: inout [String]) {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return
        }
        output.append("[\(key):\(trimmed)]")
    }
}
