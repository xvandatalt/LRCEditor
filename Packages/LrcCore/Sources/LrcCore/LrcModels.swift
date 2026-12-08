import Foundation

/// A single lyric line in an LRC document.
/// Mirrors Musicolet's `y8.b` data model (`timeMs`, `text`, `sortTimeMs`, `originalIndex`)
/// with a stable `UUID` identifier for SwiftUI `List` / `ForEach` diffing.
public struct LrcLine: Identifiable, Equatable, Hashable, Sendable {
    public let id: UUID
    /// Timestamp in milliseconds, or `-1` for untimed/blank lines.
    public var timeMs: Int64
    /// Lyric text for this line.
    public var text: String
    /// Effective sort key in milliseconds. Back-filled during parsing for untimed
    /// lines preceding a timed line so section headers/blank lines stay anchored.
    public var sortTimeMs: Int64
    /// Original line order index from parsing for deterministic tie-breaking.
    public var originalIndex: Int

    public init(
        id: UUID = UUID(),
        text: String,
        timeMs: Int64 = -1,
        sortTimeMs: Int64? = nil,
        originalIndex: Int = 0
    ) {
        self.id = id
        self.text = text
        self.timeMs = timeMs
        self.sortTimeMs = sortTimeMs ?? (timeMs >= 0 ? timeMs : -1)
        self.originalIndex = originalIndex
    }

    public var isTimed: Bool {
        timeMs >= 0
    }

    public var isBlank: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Standard LRC ID metadata header tags (`[ti:]`, `[ar:]`, `[al:]`, etc.).
public struct LrcMetadata: Equatable, Hashable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var author: String?
    public var length: String?
    public var by: String?
    public var re: String?
    public var ve: String?
    /// Global timestamp offset in milliseconds parsed from `[offset:...]`.
    public var offsetMs: Int64

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        author: String? = nil,
        length: String? = nil,
        by: String? = nil,
        re: String? = nil,
        ve: String? = nil,
        offsetMs: Int64 = 0
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.author = author
        self.length = length
        self.by = by
        self.re = re
        self.ve = ve
        self.offsetMs = offsetMs
    }

    public var isEmpty: Bool {
        [title, artist, album, author, length, by, re, ve]
            .allSatisfy { ($0?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").isEmpty }
    }
}

/// Complete parsed LRC document holding preserved metadata and ordered lines.
public struct LrcDocument: Equatable, Hashable, Sendable {
    public var metadata: LrcMetadata
    public var lines: [LrcLine]

    public init(metadata: LrcMetadata = LrcMetadata(), lines: [LrcLine] = []) {
        self.metadata = metadata
        self.lines = lines
    }

    /// Mirrors Musicolet's `LyricsEditActivity.onCreate` auto-mode detection:
    /// returns `true` when at least one non-blank line has `timeMs > 0`.
    public var hasSyncedContent: Bool {
        lines.contains { $0.timeMs > 0 && !$0.isBlank }
    }
}
