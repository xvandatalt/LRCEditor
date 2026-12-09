import Foundation

/// Shared track-title normalization helper inspired by EeveeSpotifyReborn's `strippedTrackTitle`.
/// Removes parenthetical/bracketed suffixes like `(feat. ...)`, `(Deluxe)`, `[Explicit]`
/// and trailing `- Remastered ...` tags so lyrics searches match reliably.
enum TrackTitleCleaner {
    static func strippedTitle(_ raw: String) -> String {
        let original = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return "" }

        var cleaned = original
        for pattern in [#"\([^)]*\)"#, #"\[[^\]]*\]"#, #"\s+-\s+.*$"#] {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, options: [], range: range, withTemplate: "")
            }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? original : cleaned
    }
}

enum LyricsOvhError: LocalizedError {
    case missingArtistOrTitle
    case invalidURL
    case notFound
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .missingArtistOrTitle:
            return "Lyrics.ovh cần cả Tên nghệ sĩ và Tên bài hát để tra cứu."
        case .invalidURL:
            return "Không thể tạo đường dẫn truy vấn Lyrics.ovh."
        case .notFound:
            return "Lyrics.ovh không tìm thấy lời cho bài hát này."
        case .invalidResponse:
            return "Phản hồi từ Lyrics.ovh không hợp lệ."
        case .httpStatus(let code):
            return "Lyrics.ovh trả về lỗi HTTP \(code)."
        }
    }
}

/// Free, zero-API-key plain (unsynced) lyrics client for `https://api.lyrics.ovh/v1/{artist}/{title}`.
/// Compatible with iOS 15.0+.
enum LyricsOvhClient {
    private static let userAgent = "TagAndLRCEditor/1.0 (https://github.com/xvandatalt/LRCEditor)"

    private struct ResponsePayload: Decodable {
        let lyrics: String?
        let error: String?
    }

    /// Fetches plain lyrics for `(artist, title)`. Automatically retries with `strippedTitle` if needed.
    static func fetchLyrics(artist: String, title: String) async throws -> String {
        let cleanArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanArtist.isEmpty, !cleanTitle.isEmpty else {
            throw LyricsOvhError.missingArtistOrTitle
        }

        if let direct = try await queryOnce(artist: cleanArtist, title: cleanTitle) {
            return direct
        }

        let stripped = TrackTitleCleaner.strippedTitle(cleanTitle)
        if stripped != cleanTitle, let fallback = try await queryOnce(artist: cleanArtist, title: stripped) {
            return fallback
        }

        throw LyricsOvhError.notFound
    }

    private static func queryOnce(artist: String, title: String) async throws -> String? {
        guard let encArtist = artist.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encTitle = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.lyrics.ovh/v1/\(encArtist)/\(encTitle)") else {
            throw LyricsOvhError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LyricsOvhError.invalidResponse
        }

        if http.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(http.statusCode) else {
            throw LyricsOvhError.httpStatus(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(ResponsePayload.self, from: data)
        guard let rawLyrics = decoded.lyrics else {
            return nil
        }

        let normalized = normalizeLyrics(rawLyrics)
        return normalized.isEmpty ? nil : normalized
    }

    private static func normalizeLyrics(_ text: String) -> String {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var output: [String] = []
        var blankRun = 0
        for line in lines {
            if line.isEmpty {
                if !output.isEmpty && blankRun < 1 {
                    output.append("")
                    blankRun += 1
                }
            } else {
                output.append(line)
                blankRun = 0
            }
        }
        while output.last == "" {
            output.removeLast()
        }
        return output.joined(separator: "\n")
    }
}
