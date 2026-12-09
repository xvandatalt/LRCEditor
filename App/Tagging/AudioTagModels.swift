import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Keys identifying each editable text metadata field in Musicolet's Tag Editor.
enum TagFieldKey: Hashable, CaseIterable {
    case title
    case album
    case artist
    case albumArtist
    case composer
    case genre
    case lyricist
    case comment
    case track
    case disc
    case year
    case lyrics
}

/// Complete set of 12 text metadata fields (11 form fields + embedded lyrics).
struct AudioTagFields: Equatable, Codable {
    var title: String = ""
    var album: String = ""
    var artist: String = ""
    var albumArtist: String = ""
    var composer: String = ""
    var genre: String = ""
    var lyricist: String = ""
    var comment: String = ""
    var track: String = ""
    var disc: String = ""
    var year: String = ""
    var lyrics: String = ""

    subscript(key: TagFieldKey) -> String {
        get {
            switch key {
            case .title: return title
            case .album: return album
            case .artist: return artist
            case .albumArtist: return albumArtist
            case .composer: return composer
            case .genre: return genre
            case .lyricist: return lyricist
            case .comment: return comment
            case .track: return track
            case .disc: return disc
            case .year: return year
            case .lyrics: return lyrics
            }
        }
        set {
            switch key {
            case .title: title = newValue
            case .album: album = newValue
            case .artist: artist = newValue
            case .albumArtist: albumArtist = newValue
            case .composer: composer = newValue
            case .genre: genre = newValue
            case .lyricist: lyricist = newValue
            case .comment: comment = newValue
            case .track: track = newValue
            case .disc: disc = newValue
            case .year: year = newValue
            case .lyrics: lyrics = newValue
            }
        }
    }
}

/// JSON patch sent to Rust `tag_engine_write_json`.
/// `nil` = leave untouched, `""` = clear/delete tag, non-empty = set value.
struct TagPatchPayload: Codable, Equatable {
    var title: String?
    var album: String?
    var artist: String?
    var albumArtist: String?
    var composer: String?
    var genre: String?
    var lyricist: String?
    var comment: String?
    var track: String?
    var disc: String?
    var year: String?
    var lyrics: String?

    var hasAnyFieldChange: Bool {
        title != nil || album != nil || artist != nil || albumArtist != nil
            || composer != nil || genre != nil || lyricist != nil || comment != nil
            || track != nil || disc != nil || year != nil || lyrics != nil
    }

    mutating func set(_ key: TagFieldKey, value: String?) {
        switch key {
        case .title: title = value
        case .album: album = value
        case .artist: artist = value
        case .albumArtist: albumArtist = value
        case .composer: composer = value
        case .genre: genre = value
        case .lyricist: lyricist = value
        case .comment: comment = value
        case .track: track = value
        case .disc: disc = value
        case .year: year = value
        case .lyrics: lyrics = value
        }
    }
}

/// A loaded audio file and its parsed metadata + embedded artwork snapshot.
struct LoadedAudioTrack: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let fileName: String
    let formatName: String
    let durationMs: Int64
    var originalTags: AudioTagFields
    var hasArtwork: Bool
    var artworkData: Data?
    var isCopiedImport: Bool

    init(
        id: UUID = UUID(),
        url: URL,
        fileName: String,
        formatName: String,
        durationMs: Int64,
        originalTags: AudioTagFields,
        hasArtwork: Bool,
        artworkData: Data?,
        isCopiedImport: Bool = false
    ) {
        self.id = id
        self.url = url
        self.fileName = fileName
        self.formatName = formatName
        self.durationMs = durationMs
        self.originalTags = originalTags
        self.hasArtwork = hasArtwork
        self.artworkData = artworkData
        self.isCopiedImport = isCopiedImport
    }
}

/// Artwork edit state matching Musicolet's `Tag2Activity` (`unchanged` / `replace` / `remove`).
enum ArtworkEditState: Equatable {
    case unchanged
    case replaced(Data)
    case removed
}

/// Summary of embedded lyrics status displayed on the Tag Editor CTA card.
enum EmbeddedLyricsSummary: Equatable {
    case empty
    case plainText(lineCount: Int)
    case syncedLrc(timedCount: Int, totalCount: Int)
    case multipleDifferent

    var badgeText: String {
        switch self {
        case .empty:
            return "Chưa có lời"
        case .plainText(let lines):
            return "Lời thô (\(lines) dòng)"
        case .syncedLrc(let timed, _):
            return "Lời đồng bộ LRC (\(timed) mốc)"
        case .multipleDifferent:
            return "Khác nhau giữa các bài"
        }
    }

    var isSynced: Bool {
        if case .syncedLrc = self { return true }
        return false
    }
}

/// Errors thrown during safe tag read/write operations.
enum TagWriteError: LocalizedError {
    case insufficientSpace(requiredBytes: Int64, availableBytes: Int64)
    case readOnlyDestination(tempOutputURL: URL, suggestedFileName: String)
    case engineFailure(String)
    case ioFailure(String)

    var errorDescription: String? {
        switch self {
        case .insufficientSpace(let required, let available):
            let reqMB = String(format: "%.1f", Double(required) / 1_048_576.0)
            let availMB = String(format: "%.1f", Double(available) / 1_048_576.0)
            return "Không đủ dung lượng trống (cần ~\(reqMB) MB, còn \(availMB) MB)."
        case .readOnlyDestination(_, let name):
            return "Không thể ghi đè trực tiếp tệp \"\(name)\" (thư mục chỉ đọc). Bạn có thể lưu bản sao đã cập nhật."
        case .engineFailure(let msg):
            return msg
        case .ioFailure(let msg):
            return msg
        }
    }
}

/// Fallback document used by `.fileExporter` when the original audio provider is read-only.
struct ExportedAudioDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.audio, .data] }

    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
