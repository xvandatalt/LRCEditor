import Foundation

/// Song search result returned by Genius public search or official Genius API (`docs.genius.com`).
struct GeniusSongResult: Identifiable, Equatable {
    let id: Int
    let title: String
    let artistNames: String
    let url: URL
    let thumbnailURL: URL?
    let releaseDateDisplay: String?
    let lyricsState: String?

    var isRomanization: Bool {
        artistNames.caseInsensitiveCompare("Genius Romanizations") == .orderedSame
            || artistNames.localizedCaseInsensitiveContains("Genius Romanizations")
    }
}

enum GeniusError: LocalizedError {
    case emptyQuery
    case invalidURL
    case invalidResponse
    case blockedOrChallenge(URL?)
    case httpStatus(Int)
    case lyricsNotFound(URL)

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Vui lòng nhập tên bài hát hoặc nghệ sĩ để tìm trên Genius."
        case .invalidURL:
            return "Không thể tạo đường dẫn truy vấn Genius."
        case .invalidResponse:
            return "Phản hồi từ Genius không hợp lệ."
        case .blockedOrChallenge:
            return "Genius đang yêu cầu xác minh trình duyệt (HTTP 403/Cloudflare). Bạn có thể bấm biểu tượng Safari ở góc trên để mở trực tiếp và chép lời."
        case .httpStatus(let code):
            return "Genius trả về lỗi HTTP \(code)."
        case .lyricsNotFound:
            return "Không trích xuất được lời bài hát từ trang Genius này (có thể bài chưa có lời hoặc bố cục trang đã thay đổi)."
        }
    }
}

/// Pure-Swift client for searching songs on Genius and extracting plain (unsynced) lyrics
/// from `data-lyrics-container="true"` blocks. Compatible with iOS 15.0+.
enum GeniusClient {
    static let accessTokenDefaultsKey = "genius_official_client_access_token"

    private static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.6 Mobile/15E148 Safari/604.1"

    static var savedAccessToken: String {
        get { (UserDefaults.standard.string(forKey: accessTokenDefaultsKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                UserDefaults.standard.removeObject(forKey: accessTokenDefaultsKey)
            } else {
                UserDefaults.standard.set(trimmed, forKey: accessTokenDefaultsKey)
            }
        }
    }

    // MARK: - Search DTOs

    private struct OfficialSearchResponse: Decodable {
        let response: OfficialSearchBody?
    }

    private struct OfficialSearchBody: Decodable {
        let hits: [SearchHit]?
    }

    private struct MultiSearchResponse: Decodable {
        let response: MultiSearchBody?
    }

    private struct MultiSearchBody: Decodable {
        let sections: [SearchSection]?
    }

    private struct SearchSection: Decodable {
        let type: String?
        let hits: [SearchHit]?
    }

    private struct SearchHit: Decodable {
        let type: String?
        let result: SongHitResult?
    }

    private struct SongHitResult: Decodable {
        let id: Int?
        let title: String?
        let title_with_featured: String?
        let artist_names: String?
        let primary_artist: PrimaryArtist?
        let url: String?
        let path: String?
        let song_art_image_thumbnail_url: String?
        let header_image_thumbnail_url: String?
        let release_date_for_display: String?
        let lyrics_state: String?
    }

    private struct PrimaryArtist: Decodable {
        let name: String?
    }

    // MARK: - Public API

    /// Searches Genius songs.
    /// - If the user configured an official Genius API Client Access Token (`https://genius.com/api-clients`),
    ///   uses the documented endpoint `GET https://api.genius.com/search?q=...` with `Authorization: Bearer <token>`.
    /// - Otherwise falls back to Genius's public web search `https://genius.com/api/search/multi?q=...`.
    /// Ranks hits matching `strippedTitle` first and optionally prioritizes `Genius Romanizations`.
    static func searchSongs(
        query: String,
        preferredTitle: String = "",
        preferRomanization: Bool = false
    ) async throws -> [GeniusSongResult] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw GeniusError.emptyQuery
        }

        let token = savedAccessToken
        var results: [GeniusSongResult]
        if !token.isEmpty {
            results = try await searchViaOfficialAPI(query: clean, bearerToken: token)
        } else {
            results = try await searchViaPublicWeb(query: clean)
        }

        // If no results and query contains parentheticals / "- Remastered", retry with stripped query
        if results.isEmpty {
            let strippedQuery = TrackTitleCleaner.strippedTitle(clean)
            if strippedQuery != clean && !strippedQuery.isEmpty {
                if !token.isEmpty {
                    results = try await searchViaOfficialAPI(query: strippedQuery, bearerToken: token)
                } else {
                    results = try await searchViaPublicWeb(query: strippedQuery)
                }
            }
        }

        return rankResults(
            results,
            strippedTitle: TrackTitleCleaner.strippedTitle(preferredTitle.isEmpty ? clean : preferredTitle),
            preferRomanization: preferRomanization
        )
    }

    private static func rankResults(
        _ items: [GeniusSongResult],
        strippedTitle: String,
        preferRomanization: Bool
    ) -> [GeniusSongResult] {
        let cleanTitle = strippedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !items.isEmpty else { return [] }

        return items.enumerated().sorted { lhs, rhs in
            let lMatch = !cleanTitle.isEmpty && lhs.element.title.localizedCaseInsensitiveContains(cleanTitle)
            let rMatch = !cleanTitle.isEmpty && rhs.element.title.localizedCaseInsensitiveContains(cleanTitle)

            if preferRomanization {
                let lRom = lMatch && lhs.element.isRomanization
                let rRom = rMatch && rhs.element.isRomanization
                if lRom != rRom { return lRom }
            }

            if lMatch != rMatch {
                return lMatch
            }
            return lhs.offset < rhs.offset
        }.map { $0.element }
    }

    private static func searchViaOfficialAPI(query: String, bearerToken: String) async throws -> [GeniusSongResult] {
        guard var components = URLComponents(string: "https://api.genius.com/search") else {
            throw GeniusError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = components.url else {
            throw GeniusError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeniusError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw GeniusError.httpStatus(http.statusCode)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GeniusError.httpStatus(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(OfficialSearchResponse.self, from: data)
        let hits = decoded.response?.hits ?? []
        return mapHits(hits)
    }

    private static func searchViaPublicWeb(query: String) async throws -> [GeniusSongResult] {
        guard var components = URLComponents(string: "https://genius.com/api/search/multi") else {
            throw GeniusError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "per_page", value: "10"),
            URLQueryItem(name: "q", value: query)
        ]
        guard let url = components.url else {
            throw GeniusError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://genius.com/", forHTTPHeaderField: "Referer")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeniusError.invalidResponse
        }

        if http.statusCode == 403 || http.statusCode == 429 || http.statusCode == 503 {
            throw GeniusError.blockedOrChallenge(nil)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GeniusError.httpStatus(http.statusCode)
        }

        let decoded = try JSONDecoder().decode(MultiSearchResponse.self, from: data)
        let sections = decoded.response?.sections ?? []

        var allHits: [SearchHit] = []
        for section in sections {
            let sectionType = section.type ?? ""
            guard sectionType == "song" || sectionType == "top_hit" else { continue }
            for hit in section.hits ?? [] {
                if sectionType == "top_hit", let hitType = hit.type, hitType != "song" {
                    continue
                }
                allHits.append(hit)
            }
        }
        return mapHits(allHits)
    }

    private static func mapHits(_ hits: [SearchHit]) -> [GeniusSongResult] {
        var seenIds = Set<Int>()
        var results: [GeniusSongResult] = []

        for hit in hits {
            guard let item = hit.result, let id = item.id, !seenIds.contains(id) else {
                continue
            }

            let songURLString: String?
            if let direct = item.url, !direct.isEmpty {
                songURLString = direct
            } else if let path = item.path, !path.isEmpty {
                songURLString = "https://genius.com\(path)"
            } else {
                songURLString = nil
            }

            guard let urlStr = songURLString, let songURL = URL(string: urlStr) else {
                continue
            }

            let title = (item.title_with_featured ?? item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = (item.artist_names ?? item.primary_artist?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let thumb = (item.song_art_image_thumbnail_url ?? item.header_image_thumbnail_url).flatMap { URL(string: $0) }

            seenIds.insert(id)
            results.append(
                GeniusSongResult(
                    id: id,
                    title: title.isEmpty ? "Không rõ tên bài" : title,
                    artistNames: artist.isEmpty ? "Không rõ nghệ sĩ" : artist,
                    url: songURL,
                    thumbnailURL: thumb,
                    releaseDateDisplay: item.release_date_for_display,
                    lyricsState: item.lyrics_state
                )
            )
        }

        return results
    }

    /// Fetches a Genius song webpage and extracts plain (unsynced) lyrics from `data-lyrics-container`.
    static func fetchPlainLyrics(from songURL: URL) async throws -> String {
        var request = URLRequest(url: songURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.httpMethod = "GET"
        request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("vi-VN,vi;q=0.9,en-US;q=0.8,en;q=0.7", forHTTPHeaderField: "Accept-Language")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GeniusError.invalidResponse
        }

        if http.statusCode == 403 || http.statusCode == 429 || http.statusCode == 503 {
            throw GeniusError.blockedOrChallenge(songURL)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GeniusError.httpStatus(http.statusCode)
        }

        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw GeniusError.invalidResponse
        }

        if html.contains("cf-challenge") || html.contains("Just a moment...") {
            throw GeniusError.blockedOrChallenge(songURL)
        }

        let extracted = extractLyricsFromHTML(html)
        if extracted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw GeniusError.lyricsNotFound(songURL)
        }
        return extracted
    }

    /// Removes Genius section header lines like `[Intro]`, `[Verse 1]`, `[Chorus: Artist]`.
    static func stripSectionHeaders(from lyrics: String) -> String {
        let lines = lyrics
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var output: [String] = []
        var previousBlank = true

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") && trimmed.count <= 80 {
                continue
            }
            if trimmed.isEmpty {
                if !previousBlank {
                    output.append("")
                    previousBlank = true
                }
            } else {
                output.append(trimmed)
                previousBlank = false
            }
        }

        while output.last == "" {
            output.removeLast()
        }
        return output.joined(separator: "\n")
    }

    // MARK: - Pure-Swift HTML Lyrics Extractor

    static func extractLyricsFromHTML(_ html: String) -> String {
        let containers = extractBalancedDivs(in: html, matchingAttribute: "data-lyrics-container=\"true\"")
            + (html.contains("data-lyrics-container='true'")
                ? extractBalancedDivs(in: html, matchingAttribute: "data-lyrics-container='true'")
                : [])

        guard !containers.isEmpty else {
            return ""
        }

        var parts: [String] = []
        for rawContainer in containers {
            // Strip Genius's embedded non-lyric headers ("XX Contributors / Translations / Lyrics")
            var cleaned = removeBalancedDivs(in: rawContainer, matchingAttribute: "data-exclude-from-selection=\"true\"")
            cleaned = removeBalancedDivs(in: cleaned, matchingAttribute: "data-exclude-from-selection='true'")
            cleaned = removeTagBlocks(in: cleaned, tagName: "script")
            cleaned = removeTagBlocks(in: cleaned, tagName: "style")

            // Convert HTML line breaks to newlines before stripping tags
            cleaned = replaceRegex(in: cleaned, pattern: #"(?i)<br\s*/?>"#, with: "\n")
            cleaned = replaceRegex(in: cleaned, pattern: #"(?i)</(p|div|li)>"#, with: "\n")
            cleaned = replaceRegex(in: cleaned, pattern: #"<[^>]+>"#, with: "")

            let decoded = decodeHTMLEntities(cleaned)
            let normalized = normalizeWhitespace(decoded)
            if !normalized.isEmpty {
                parts.append(normalized)
            }
        }

        return normalizeWhitespace(parts.joined(separator: "\n\n"))
    }

    /// Finds every `<div ... matchingAttribute ...> ... </div>` block with proper nested `<div>` balancing.
    private static func extractBalancedDivs(in html: String, matchingAttribute: String) -> [String] {
        var results: [String] = []
        var searchStart = html.startIndex

        while let attrRange = html.range(of: matchingAttribute, options: .caseInsensitive, range: searchStart..<html.endIndex) {
            // Walk back to the opening `<div` of this tag
            guard let openStart = html.range(of: "<div", options: [.backwards, .caseInsensitive], range: searchStart..<attrRange.lowerBound)?.lowerBound,
                  let openTagEnd = html.range(of: ">", range: attrRange.upperBound..<html.endIndex)?.upperBound else {
                searchStart = attrRange.upperBound
                continue
            }

            if let closeRange = findMatchingClosingDiv(in: html, from: openTagEnd) {
                let innerHTML = String(html[openTagEnd..<closeRange.lowerBound])
                results.append(innerHTML)
                searchStart = closeRange.upperBound
            } else {
                searchStart = openTagEnd
            }
        }

        return results
    }

    /// Removes every `<div ... matchingAttribute ...> ... </div>` subtree cleanly.
    private static func removeBalancedDivs(in html: String, matchingAttribute: String) -> String {
        var output = html
        while let attrRange = output.range(of: matchingAttribute, options: .caseInsensitive) {
            guard let openStart = output.range(of: "<div", options: [.backwards, .caseInsensitive], range: output.startIndex..<attrRange.lowerBound)?.lowerBound,
                  let openTagEnd = output.range(of: ">", range: attrRange.upperBound..<output.endIndex)?.upperBound else {
                break
            }
            if let closeRange = findMatchingClosingDiv(in: output, from: openTagEnd) {
                output.removeSubrange(openStart..<closeRange.upperBound)
            } else {
                output.removeSubrange(openStart..<openTagEnd)
            }
        }
        return output
    }

    /// Walks nested `<div` and `</div>` tags starting after an opening `<div ...>` tag until depth reaches 0.
    private static func findMatchingClosingDiv(in html: String, from startIndex: String.Index) -> Range<String.Index>? {
        var depth = 1
        var cursor = startIndex

        while cursor < html.endIndex {
            let nextOpen = html.range(of: "<div", options: .caseInsensitive, range: cursor..<html.endIndex)
            let nextClose = html.range(of: "</div>", options: .caseInsensitive, range: cursor..<html.endIndex)

            guard let closeRange = nextClose else {
                return nil
            }

            if let openRange = nextOpen, openRange.lowerBound < closeRange.lowerBound {
                // Ensure `<div` is followed by whitespace, `>`, or `/` (not `<divider`)
                let afterOpen = openRange.upperBound
                if afterOpen < html.endIndex {
                    let ch = html[afterOpen]
                    if ch == ">" || ch == "/" || ch.isWhitespace {
                        depth += 1
                    }
                }
                cursor = openRange.upperBound
            } else {
                depth -= 1
                if depth == 0 {
                    return closeRange
                }
                cursor = closeRange.upperBound
            }
        }
        return nil
    }

    private static func removeTagBlocks(in html: String, tagName: String) -> String {
        replaceRegex(in: html, pattern: "(?is)<\(tagName)\\b[^>]*>.*?</\(tagName)>", with: "")
    }

    private static func replaceRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func decodeHTMLEntities(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&mdash;", with: "—")
            .replacingOccurrences(of: "&ndash;", with: "–")
            .replacingOccurrences(of: "&hellip;", with: "...")

        // Decode remaining numeric/hex entities like &#8217; or &#x2019;
        guard let regex = try? NSRegularExpression(pattern: #"&#(?:x([0-9A-Fa-f]+)|([0-9]+));"#, options: []) else {
            return result
        }
        let matches = regex.matches(in: result, options: [], range: NSRange(result.startIndex..<result.endIndex, in: result))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result) else { continue }
            var scalarValue: UInt32? = nil
            if let hexRange = Range(match.range(at: 1), in: result) {
                scalarValue = UInt32(result[hexRange], radix: 16)
            } else if let decRange = Range(match.range(at: 2), in: result) {
                scalarValue = UInt32(result[decRange], radix: 10)
            }
            if let val = scalarValue, let scalar = UnicodeScalar(val) {
                result.replaceSubrange(fullRange, with: String(scalar))
            }
        }
        return result
    }

    private static func normalizeWhitespace(_ text: String) -> String {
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
