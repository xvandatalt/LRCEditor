import Foundation

/// Timestamp formatting, parsing, and quantized nudging.
/// Ports Musicolet's `d9.e.L` (format), `d9.e.I` (parse), and `q4.onClick` (nudge).
public enum LrcTimeCodec {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    public static let hourThresholdMs: Int64 = 3_600_000

    /// Formats milliseconds into either `H:MM:SS` (when `isHourLong == true`)
    /// or `M:SS.cc` / `MM:SS.cc` (when `isHourLong == false`).
    public static func formatTime(
        ms: Int64,
        isHourLong: Bool = false,
        twoDigitMinutes: Bool = false
    ) -> String {
        let clamped = max(0, ms)
        let millisPart = Int(clamped % 1000)
        var totalSeconds = clamped / 1000
        let seconds = Int(totalSeconds % 60)
        totalSeconds /= 60
        let minutes = Int(totalSeconds % 60)
        let hours = Int(totalSeconds / 60)

        if isHourLong {
            return String(format: "%d:%02d:%02d", locale: posixLocale, hours, minutes, seconds)
        } else {
            let totalMinutes = hours * 60 + minutes
            let centiseconds = millisPart / 10
            let pattern = twoDigitMinutes ? "%02d:%02d.%02d" : "%d:%02d.%02d"
            return String(format: pattern, locale: posixLocale, totalMinutes, seconds, centiseconds)
        }
    }

    /// Parses user-entered or tag timestamp strings:
    /// `mm:ss`, `mm:ss.xx`, `mm:ss.xxx`, `hh:mm:ss`, `hh:mm:ss.xx`.
    /// Returns `nil` when invalid.
    public static func parseTime(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let dotParts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard dotParts.count == 1 || dotParts.count == 2 else { return nil }

        var totalMs: Int64 = 0
        let wholePart = String(dotParts[0])

        if dotParts.count == 2 {
            let fracStr = String(dotParts[1])
            guard !fracStr.isEmpty, fracStr.allSatisfy({ $0.isASCII && $0.isNumber }) else {
                return nil
            }
            guard let fracDouble = Double("0." + fracStr) else { return nil }
            totalMs += Int64((fracDouble * 1000.0).rounded(.towardZero))
        }

        let colonParts = wholePart.split(separator: ":", omittingEmptySubsequences: false)
        guard colonParts.count == 2 || colonParts.count == 3 else { return nil }

        var intComponents: [Int64] = []
        for part in colonParts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int64(part), value >= 0 else {
                return nil
            }
            intComponents.append(value)
        }

        if intComponents.count == 3 {
            let h = intComponents[0]
            let m = intComponents[1]
            let s = intComponents[2]
            totalMs += h * 3_600_000 + m * 60_000 + s * 1_000
        } else {
            let m = intComponents[0]
            let s = intComponents[1]
            totalMs += m * 60_000 + s * 1_000
        }

        return totalMs
    }

    /// Quantized +/- nudge mirroring Musicolet's `q4.onClick`:
    /// snaps to a multiple of `step` (`1000ms` when hour-long, else `250ms`),
    /// then increments or decrements by `step`, clamped to `[0, maxDurationMs)`.
    public static func nudgeTime(
        currentMs: Int64,
        direction: Int,
        isHourLong: Bool,
        maxDurationMs: Int64? = nil
    ) -> Int64 {
        let step: Int64 = isHourLong ? 1000 : 250
        let base = max(0, currentMs)
        let snapped = (base / step) * step

        if direction < 0 {
            let candidate = snapped - step
            return candidate >= 0 ? candidate : snapped
        } else if direction > 0 {
            let candidate = snapped + step
            if let limit = maxDurationMs, limit > 0 {
                return candidate < limit ? candidate : snapped
            }
            return candidate
        }
        return snapped
    }
}
