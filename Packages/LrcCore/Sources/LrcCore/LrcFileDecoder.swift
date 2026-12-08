import Foundation

/// Decodes raw `.lrc` / `.txt` file bytes with BOM detection.
/// Mirrors Musicolet's `q3.a` (UTF-8 BOM `EF BB BF`, UTF-16BE `FE FF`, UTF-16LE `FF FE`).
public enum LrcFileDecoder {
    public enum DetectedEncoding: String, Equatable, Sendable {
        case utf8BOM
        case utf16BE
        case utf16LE
        case utf8
        case isoLatin1
    }

    public struct DecodedFile: Equatable, Sendable {
        public let text: String
        public let encoding: DetectedEncoding
    }

    public static func decode(_ data: Data) -> DecodedFile {
        let bytes = [UInt8](data.prefix(4))
        var rawText: String
        let detected: DetectedEncoding

        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            detected = .utf8BOM
            rawText = String(data: data.dropFirst(3), encoding: .utf8) ?? ""
        } else if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF {
            detected = .utf16BE
            rawText = String(data: data.dropFirst(2), encoding: .utf16BigEndian) ?? ""
        } else if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE {
            detected = .utf16LE
            rawText = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) ?? ""
        } else if let utf8 = String(data: data, encoding: .utf8) {
            detected = .utf8
            rawText = utf8
        } else {
            detected = .isoLatin1
            rawText = String(data: data, encoding: .isoLatin1) ?? ""
        }

        if rawText.hasPrefix("\u{FEFF}") {
            rawText.removeFirst()
        }

        let normalized = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        return DecodedFile(text: normalized, encoding: detected)
    }
}
