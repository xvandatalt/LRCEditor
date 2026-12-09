import Foundation

/// Supported free, zero-API-key online metadata & cover art sources.
enum MetadataSource: String, CaseIterable, Identifiable {
    case itunesVN
    case itunesUS
    case deezer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .itunesVN: return "iTunes (VN)"
        case .itunesUS: return "iTunes (Quốc tế)"
        case .deezer: return "Deezer"
        }
    }
}

/// How online fetched metadata should be applied to the Tag Editor draft.
enum MetadataApplyMode {
    case allFieldsAndArtwork
    case fillEmptyFieldsOnly
    case artworkOnly
}

/// Normalized track metadata & cover art URLs fetched from iTunes or Deezer.
struct OnlineTrackMetadata: Identifiable, Equatable {
    let id: String
    let source: MetadataSource
    var title: String
    var artist: String
    var album: String
    var albumArtist: String
    var genre: String
    var year: String
    var trackNumber: String
    var discNumber: String
    var durationSeconds: Double?
    var thumbnailURL: URL?
    var highResArtworkURL: URL?
    var deezerTrackId: Int?

    var formattedDuration: String? {
        guard let durationSeconds, durationSeconds.isFinite, durationSeconds > 0 else { return nil }
        let total = Int(durationSeconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

enum MetadataFetchError: LocalizedError {
    case emptyQuery
    case invalidURL
    case invalidResponse
    case httpStatus(Int)
    case artworkDownloadFailed

    var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Vui lòng nhập tên bài hát hoặc nghệ sĩ để tìm kiếm."
        case .invalidURL:
            return "Không thể tạo đường dẫn truy vấn."
        case .invalidResponse:
            return "Phản hồi từ máy chủ không hợp lệ."
        case .httpStatus(let code):
            return "Máy chủ trả về lỗi HTTP \(code)."
        case .artworkDownloadFailed:
            return "Không thể tải ảnh bìa từ máy chủ."
        }
    }
}

/// Async client fetching song metadata & high-resolution cover art from Apple iTunes Search API
/// and Deezer Public API (both free, HTTPS, zero API keys, iOS 15.0+ compatible).
enum MusicMetadataClient {
    private static let userAgent = "TagAndLRCEditor/1.0 (https://github.com/xvandatalt/LRCEditor)"

    // MARK: - iTunes DTOs

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrack]
    }

    private struct ITunesTrack: Decodable {
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let collectionArtistName: String?
        let primaryGenreName: String?
        let releaseDate: String?
        let trackNumber: Int?
        let trackCount: Int?
        let discNumber: Int?
        let discCount: Int?
        let trackTimeMillis: Double?
        let artworkUrl100: String?
        let artworkUrl60: String?
    }

    // MARK: - Deezer DTOs

    private struct DeezerSearchResponse: Decodable {
        let data: [DeezerTrack]?
    }

    private struct DeezerTrack: Decodable {
        let id: Int
        let title: String?
        let duration: Double?
        let artist: DeezerArtist?
        let album: DeezerAlbum?
    }

    private struct DeezerTrackDetail: Decodable {
        let id: Int
        let title: String?
        let duration: Double?
        let release_date: String?
        let track_position: Int?
        let disk_number: Int?
        let artist: DeezerArtist?
        let album: DeezerAlbum?
    }

    private struct DeezerArtist: Decodable {
        let name: String?
    }

    private struct DeezerAlbum: Decodable {
        let id: Int?
        let title: String?
        let cover_medium: String?
        let cover_big: String?
        let cover_xl: String?
        let release_date: String?
    }

    // MARK: - Public API

    static func search(
        query: String,
        source: MetadataSource,
        targetDurationSeconds: Double?
    ) async throws -> [OnlineTrackMetadata] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            throw MetadataFetchError.emptyQuery
        }

        var items: [OnlineTrackMetadata]
        switch source {
        case .itunesVN:
            items = try await searchITunes(query: clean, country: "VN", source: .itunesVN)
        case .itunesUS:
            items = try await searchITunes(query: clean, country: "US", source: .itunesUS)
        case .deezer:
            items = try await searchDeezer(query: clean)
        }

        // Prioritize results matching the audio track's duration closely (±3s)
        if let target = targetDurationSeconds, target > 0 {
            items.sort { lhs, rhs in
                let dL = lhs.durationSeconds.map { abs($0 - target) } ?? Double.greatestFiniteMagnitude
                let dR = rhs.durationSeconds.map { abs($0 - target) } ?? Double.greatestFiniteMagnitude
                let closeL = dL <= 3.0
                let closeR = dR <= 3.0
                if closeL != closeR { return closeL }
                return false
            }
        }

        return items
    }

    /// Fetches extra fields (track position, disc number, release year) for Deezer items on demand.
    static func enrichIfNeeded(_ item: OnlineTrackMetadata) async -> OnlineTrackMetadata {
        guard item.source == .deezer, let trackId = item.deezerTrackId else {
            return item
        }
        guard let url = URL(string: "https://api.deezer.com/track/\(trackId)") else {
            return item
        }

        do {
            let data = try await performGET(url: url)
            let detail = try JSONDecoder().decode(DeezerTrackDetail.self, from: data)
            var updated = item
            if let pos = detail.track_position, pos > 0 {
                updated.trackNumber = String(pos)
            }
            if let disc = detail.disk_number, disc > 0 {
                updated.discNumber = String(disc)
            }
            let rawDate = detail.release_date ?? detail.album?.release_date
            if let year = extractYear(from: rawDate), !year.isEmpty {
                updated.year = year
            }
            return updated
        } catch {
            return item
        }
    }

    /// Downloads cover art bytes (preferring high-res URL, falling back to thumbnail if needed).
    static func downloadArtwork(from primaryURL: URL?, fallbackURL: URL?) async throws -> Data {
        if let primaryURL, let data = try? await performGET(url: primaryURL), !data.isEmpty {
            return data
        }
        if let fallbackURL, let data = try? await performGET(url: fallbackURL), !data.isEmpty {
            return data
        }
        throw MetadataFetchError.artworkDownloadFailed
    }

    // MARK: - Private Implementations

    private static func searchITunes(
        query: String,
        country: String,
        source: MetadataSource
    ) async throws -> [OnlineTrackMetadata] {
        guard var components = URLComponents(string: "https://itunes.apple.com/search") else {
            throw MetadataFetchError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "term", value: query),
            URLQueryItem(name: "media", value: "music"),
            URLQueryItem(name: "entity", value: "song"),
            URLQueryItem(name: "limit", value: "25"),
            URLQueryItem(name: "country", value: country)
        ]
        guard let url = components.url else {
            throw MetadataFetchError.invalidURL
        }

        let data = try await performGET(url: url)
        let decoded = try JSONDecoder().decode(ITunesSearchResponse.self, from: data)

        return decoded.results.enumerated().map { index, track in
            let thumbStr = track.artworkUrl100 ?? track.artworkUrl60
            let highResStr = thumbStr.map { upgradeITunesArtworkURL($0) }

            let trackNumStr: String = {
                guard let num = track.trackNumber, num > 0 else { return "" }
                if let total = track.trackCount, total >= num {
                    return "\(num)/\(total)"
                }
                return "\(num)"
            }()

            let discNumStr: String = {
                guard let disc = track.discNumber, disc > 0 else { return "" }
                if let total = track.discCount, total > 1 {
                    return "\(disc)/\(total)"
                }
                return "\(disc)"
            }()

            let artist = (track.artistName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let albumArtistRaw = (track.collectionArtistName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let albumArtist = albumArtistRaw.isEmpty ? artist : albumArtistRaw

            return OnlineTrackMetadata(
                id: "itunes_\(country)_\(track.trackId ?? index)_\(index)",
                source: source,
                title: (track.trackName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                artist: artist,
                album: (track.collectionName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                albumArtist: albumArtist,
                genre: (track.primaryGenreName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                year: extractYear(from: track.releaseDate) ?? "",
                trackNumber: trackNumStr,
                discNumber: discNumStr,
                durationSeconds: track.trackTimeMillis.map { $0 / 1000.0 },
                thumbnailURL: thumbStr.flatMap { URL(string: $0) },
                highResArtworkURL: highResStr.flatMap { URL(string: $0) },
                deezerTrackId: nil
            )
        }
    }

    private static func searchDeezer(query: String) async throws -> [OnlineTrackMetadata] {
        guard var components = URLComponents(string: "https://api.deezer.com/search") else {
            throw MetadataFetchError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "25")
        ]
        guard let url = components.url else {
            throw MetadataFetchError.invalidURL
        }

        let data = try await performGET(url: url)
        let decoded = try JSONDecoder().decode(DeezerSearchResponse.self, from: data)
        let tracks = decoded.data ?? []

        return tracks.enumerated().map { index, track in
            let artist = (track.artist?.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let thumbStr = track.album?.cover_medium ?? track.album?.cover_big
            let highResStr = track.album?.cover_xl ?? track.album?.cover_big ?? track.album?.cover_medium

            return OnlineTrackMetadata(
                id: "deezer_\(track.id)_\(index)",
                source: .deezer,
                title: (track.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                artist: artist,
                album: (track.album?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                albumArtist: artist,
                genre: "",
                year: extractYear(from: track.album?.release_date) ?? "",
                trackNumber: "",
                discNumber: "",
                durationSeconds: track.duration,
                thumbnailURL: thumbStr.flatMap { URL(string: $0) },
                highResArtworkURL: highResStr.flatMap { URL(string: $0) },
                deezerTrackId: track.id
            )
        }
    }

    private static func upgradeITunesArtworkURL(_ urlString: String) -> String {
        if urlString.contains("100x100bb") {
            return urlString.replacingOccurrences(of: "100x100bb", with: "800x800bb")
        }
        if urlString.contains("100x100") {
            return urlString.replacingOccurrences(of: "100x100", with: "800x800")
        }
        if urlString.contains("60x60bb") {
            return urlString.replacingOccurrences(of: "60x60bb", with: "800x800bb")
        }
        return urlString
    }

    private static func extractYear(from dateString: String?) -> String? {
        guard let raw = dateString?.trimmingCharacters(in: .whitespacesAndNewlines), raw.count >= 4 else {
            return nil
        }
        let prefix4 = String(raw.prefix(4))
        return prefix4.allSatisfy({ $0.isNumber }) ? prefix4 : nil
    }

    private static func performGET(url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MetadataFetchError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MetadataFetchError.httpStatus(http.statusCode)
        }
        return data
    }
}
