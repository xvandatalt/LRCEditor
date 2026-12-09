import Foundation

/// Single lyrics record returned by LRCLIB (`https://lrclib.net/api/get` or `/api/search`).
struct LrcLibTrack: Identifiable, Decodable, Equatable {
    let id: Int
    let name: String?
    let trackName: String?
    let artistName: String?
    let albumName: String?
    let duration: Double?
    let instrumental: Bool?
    let plainLyrics: String?
    let syncedLyrics: String?

    var displayTrackName: String {
        let primary = (trackName ?? name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return primary.isEmpty ? "Không rõ tên bài" : primary
    }

    var displayArtistName: String {
        let value = (artistName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? "Không rõ nghệ sĩ" : value
    }

    var displayAlbumName: String? {
        let value = (albumName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    var hasSyncedLyrics: Bool {
        !(syncedLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var hasPlainLyrics: Bool {
        !(plainLyrics?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var isInstrumental: Bool {
        instrumental == true
    }

    var formattedDuration: String? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        let totalSeconds = Int(duration.rounded())
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

enum LrcLibError: LocalizedError {
    case invalidURL
    case invalidResponse
    case httpStatus(Int, String?)
    case emptyQuery

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Không thể tạo đường dẫn truy vấn LRCLIB."
        case .invalidResponse:
            return "Phản hồi từ LRCLIB không hợp lệ."
        case .httpStatus(let code, let detail):
            if let detail, !detail.isEmpty {
                return "LRCLIB trả về lỗi HTTP \(code): \(detail)"
            }
            return "LRCLIB trả về lỗi HTTP \(code)."
        case .emptyQuery:
            return "Vui lòng nhập ít nhất tên bài hát hoặc từ khóa tìm kiếm."
        }
    }
}

/// Async client for LRCLIB public REST API (`https://lrclib.net/api/get` & `/api/search`).
/// Fully compatible with iOS 15.0+.
enum LrcLibClient {
    private static let baseURLString = "https://lrclib.net/api"
    private static let userAgent = "TagAndLRCEditor/1.0 (https://github.com/xvandatalt/LRCEditor)"

    private struct ApiErrorPayload: Decodable {
        let message: String?
        let name: String?
    }

    /// Attempts an exact metadata match via `GET /api/get`. Returns `nil` when HTTP 404 (not found).
    static func fetchExact(
        trackName: String,
        artistName: String,
        albumName: String? = nil,
        durationSeconds: Double? = nil
    ) async throws -> LrcLibTrack? {
        let cleanTrack = trackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTrack.isEmpty, !cleanArtist.isEmpty else { return nil }

        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "track_name", value: cleanTrack),
            URLQueryItem(name: "artist_name", value: cleanArtist)
        ]

        if let album = albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            queryItems.append(URLQueryItem(name: "album_name", value: album))
        }
        if let duration = durationSeconds, duration.isFinite, duration > 0 {
            queryItems.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }

        let request = try makeRequest(endpoint: "get", queryItems: queryItems)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LrcLibError.invalidResponse
        }

        if http.statusCode == 404 {
            return nil
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode(ApiErrorPayload.self, from: data).message
            throw LrcLibError.httpStatus(http.statusCode, detail)
        }

        return try JSONDecoder().decode(LrcLibTrack.self, from: data)
    }

    /// Searches LRCLIB via `GET /api/search` using either free-text `q` or structured fields.
    static func search(
        query: String? = nil,
        trackName: String? = nil,
        artistName: String? = nil,
        albumName: String? = nil
    ) async throws -> [LrcLibTrack] {
        var queryItems: [URLQueryItem] = []

        if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: q))
        } else {
            let cleanTrack = trackName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cleanArtist = artistName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let cleanAlbum = albumName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            if !cleanTrack.isEmpty {
                queryItems.append(URLQueryItem(name: "track_name", value: cleanTrack))
            }
            if !cleanArtist.isEmpty {
                queryItems.append(URLQueryItem(name: "artist_name", value: cleanArtist))
            }
            if !cleanAlbum.isEmpty {
                queryItems.append(URLQueryItem(name: "album_name", value: cleanAlbum))
            }
        }

        guard !queryItems.isEmpty else {
            throw LrcLibError.emptyQuery
        }

        let request = try makeRequest(endpoint: "search", queryItems: queryItems)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw LrcLibError.invalidResponse
        }

        if http.statusCode == 404 {
            return []
        }
        guard (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode(ApiErrorPayload.self, from: data).message
            throw LrcLibError.httpStatus(http.statusCode, detail)
        }

        return try JSONDecoder().decode([LrcLibTrack].self, from: data)
    }

    /// Runs exact match + structured search + fallback free-text query, deduplicates,
    /// and ranks synced & duration-matching results first.
    static func smartSearch(
        freeQuery: String,
        trackName: String,
        artistName: String,
        albumName: String,
        targetDurationSeconds: Double?
    ) async throws -> (exactMatchId: Int?, results: [LrcLibTrack]) {
        let cleanFree = freeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTrack = trackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = artistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = albumName.trimmingCharacters(in: .whitespacesAndNewlines)

        var exactMatch: LrcLibTrack? = nil
        var list: [LrcLibTrack] = []

        if !cleanFree.isEmpty {
            list = try await search(query: cleanFree)
        } else {
            guard !cleanTrack.isEmpty || !cleanArtist.isEmpty else {
                throw LrcLibError.emptyQuery
            }

            if !cleanTrack.isEmpty && !cleanArtist.isEmpty {
                exactMatch = try? await fetchExact(
                    trackName: cleanTrack,
                    artistName: cleanArtist,
                    albumName: cleanAlbum.isEmpty ? nil : cleanAlbum,
                    durationSeconds: targetDurationSeconds
                )
            }

            // Structured search
            if !cleanTrack.isEmpty {
                list = (try? await search(
                    trackName: cleanTrack,
                    artistName: cleanArtist.isEmpty ? nil : cleanArtist,
                    albumName: cleanAlbum.isEmpty ? nil : cleanAlbum
                )) ?? []
            }

            // Relaxed fallback using stripped track title (removes "(feat. ...)", "- Remastered", etc.)
            if list.isEmpty {
                let stripped = TrackTitleCleaner.strippedTitle(cleanTrack)
                let combined = [stripped, cleanArtist]
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                if !combined.isEmpty {
                    list = try await search(query: combined)
                }
            }
        }

        // Deduplicate preserving exactMatch first
        var seen = Set<Int>()
        var combined: [LrcLibTrack] = []
        if let exact = exactMatch {
            seen.insert(exact.id)
            combined.append(exact)
        }
        for item in list where !seen.contains(item.id) {
            seen.insert(item.id)
            combined.append(item)
        }

        let exactId = exactMatch?.id
        combined.sort { lhs, rhs in
            if lhs.id == exactId { return true }
            if rhs.id == exactId { return false }
            if lhs.hasSyncedLyrics != rhs.hasSyncedLyrics {
                return lhs.hasSyncedLyrics
            }
            if lhs.hasPlainLyrics != rhs.hasPlainLyrics {
                return lhs.hasPlainLyrics
            }
            if let target = targetDurationSeconds, target > 0 {
                let dL = lhs.duration.map { abs($0 - target) } ?? Double.greatestFiniteMagnitude
                let dR = rhs.duration.map { abs($0 - target) } ?? Double.greatestFiniteMagnitude
                if abs(dL - dR) > 0.5 {
                    return dL < dR
                }
            }
            return lhs.id < rhs.id
        }

        return (exactMatchId: exactId, results: combined)
    }

    private static func makeRequest(endpoint: String, queryItems: [URLQueryItem]) throws -> URLRequest {
        guard var components = URLComponents(string: "\(baseURLString)/\(endpoint)") else {
            throw LrcLibError.invalidURL
        }
        components.queryItems = queryItems
        guard let url = components.url else {
            throw LrcLibError.invalidURL
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(userAgent, forHTTPHeaderField: "Lrclib-Client")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }
}
