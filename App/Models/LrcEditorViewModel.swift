import Foundation
import LrcCore
import SwiftUI

enum EditorMode: String, CaseIterable, Identifiable {
    case simple
    case synced
    case preview

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simple: return "Thô"
        case .synced: return "Đồng bộ"
        case .preview: return "Xem trước"
        }
    }
}

/// Central editor state machine porting Musicolet's `LyricsEditActivity`
/// plus Preview (`LyricsView`), Undo/Redo, global offset shifting, cached indices,
/// and debounced autosave draft (zero hot-path serialization while stamping).
@MainActor
final class LrcEditorViewModel: ObservableObject {
    @Published var mode: EditorMode = .simple
    @Published var rawText: String = "" {
        didSet {
            if mode == .simple {
                scheduleDraftPersist()
            }
        }
    }
    @Published var lines: [LrcLine] = []
    @Published var metadata: LrcMetadata = LrcMetadata()
    @Published var currentFileName: String? = nil
    @Published var statusBanner: String? = nil

    /// Monotonically incremented whenever `lines` mutates so cached indices refresh cleanly.
    @Published private(set) var linesVersion: Int = 0

    /// Cached index for O(log N) active-line lookup in Synced mode (rebuilt ONLY on line edits).
    private(set) var cachedSyncedIndex: LyricsIndex = LyricsIndex(lines: [])

    /// Cached merged index for Preview mode (rebuilt lazily ONLY when entering Preview or lines change).
    private var cachedPreviewIndexStorage: LyricsIndex? = nil
    private var cachedPreviewVersion: Int = -1

    // User-configurable preferences (persisted in UserDefaults)
    @Published var reactionCompensationMs: Int64 {
        didSet { UserDefaults.standard.set(Int(reactionCompensationMs), forKey: Keys.reactionComp) }
    }
    @Published var skipIntervalSeconds: Int {
        didSet { UserDefaults.standard.set(skipIntervalSeconds, forKey: Keys.skipInterval) }
    }
    @Published var includeMetadataOnExport: Bool {
        didSet { UserDefaults.standard.set(includeMetadataOnExport, forKey: Keys.includeMeta) }
    }
    @Published var twoDigitMinutesOnExport: Bool {
        didSet { UserDefaults.standard.set(twoDigitMinutesOnExport, forKey: Keys.twoDigitMin) }
    }

    // Undo / Redo stacks for synced-mode edits
    @Published private(set) var canUndo: Bool = false
    @Published private(set) var canRedo: Bool = false
    private var undoStack: [[LrcLine]] = []
    private var redoStack: [[LrcLine]] = []
    private let maxUndoDepth = 50

    // Preview selection state for A-B Repeat
    @Published var isABSelectionMode: Bool = false
    @Published var selectedPreviewIndices: Set<Int> = []

    private let persistDraftToDefaults: Bool
    private var draftSaveTask: Task<Void, Never>? = nil

    private enum Keys {
        static let draftText = "lrc_editor_draft_text"
        static let reactionComp = "lrc_editor_reaction_comp_ms"
        static let skipInterval = "lrc_editor_skip_seconds"
        static let includeMeta = "lrc_editor_include_meta"
        static let twoDigitMin = "lrc_editor_two_digit_min"
    }

    init(persistDraftToDefaults: Bool = true) {
        self.persistDraftToDefaults = persistDraftToDefaults
        let defaults = UserDefaults.standard
        let savedReaction = defaults.object(forKey: Keys.reactionComp) as? Int ?? 250
        self.reactionCompensationMs = Int64(max(0, min(savedReaction, 1000)))
        let savedSkip = defaults.object(forKey: Keys.skipInterval) as? Int ?? 10
        self.skipIntervalSeconds = max(1, min(savedSkip, 60))
        self.includeMetadataOnExport = defaults.object(forKey: Keys.includeMeta) as? Bool ?? true
        self.twoDigitMinutesOnExport = defaults.object(forKey: Keys.twoDigitMin) as? Bool ?? true

        if persistDraftToDefaults, let draft = defaults.string(forKey: Keys.draftText), !draft.isEmpty {
            loadRawLyricsText(draft, fileName: nil, autoSelectMode: true)
        }
    }

    /// Returns a cached `LyricsIndex` for Preview mode (`mergeSameTimestamp = true`).
    /// Rebuilt ONLY when `linesVersion` advances — never on 250ms audio ticks.
    var cachedPreviewIndex: LyricsIndex {
        if let existing = cachedPreviewIndexStorage, cachedPreviewVersion == linesVersion {
            return existing
        }
        let merged = LrcParser.parse(exportString(), mergeSameTimestamp: true)
        let built = LyricsIndex(lines: merged.lines)
        cachedPreviewIndexStorage = built
        cachedPreviewVersion = linesVersion
        return built
    }

    /// Loads embedded lyrics handed off from Tag Editor (`Tag2Activity` -> `LyricsEditActivity` flow).
    func loadEmbeddedLyrics(
        _ text: String,
        trackTitle: String?,
        artist: String?,
        album: String?,
        fileName: String?
    ) {
        loadRawLyricsText(text, fileName: fileName, autoSelectMode: true)
        if (metadata.title ?? "").isEmpty, let t = trackTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            metadata.title = t
        }
        if (metadata.artist ?? "").isEmpty, let a = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            metadata.artist = a
        }
        if (metadata.album ?? "").isEmpty, let al = album?.trimmingCharacters(in: .whitespacesAndNewlines), !al.isEmpty {
            metadata.album = al
        }
    }

    /// Loads raw LRC text (from file import, paste, LRCLIB, or draft) and optionally auto-selects mode.
    func loadRawLyricsText(_ text: String, fileName: String?, autoSelectMode: Bool = true) {
        rawText = text
        currentFileName = fileName
        let parsed = LrcParser.parse(text, mergeSameTimestamp: false)
        metadata = parsed.metadata
        lines = parsed.lines
        rebuildSyncedIndex()
        clearUndoHistory()
        selectedPreviewIndices.removeAll()
        isABSelectionMode = false

        if autoSelectMode {
            mode = parsed.hasSyncedContent ? .synced : .simple
        }
        scheduleDraftPersist()
    }

    /// Loads an `.lrc` / `.txt` file from a URL with BOM detection (`q3.a`).
    func importLyricsFile(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let decoded = LrcFileDecoder.decode(data)
            loadRawLyricsText(decoded.text, fileName: url.lastPathComponent, autoSelectMode: true)
            showBanner("Đã mở \(url.lastPathComponent) (\(decoded.encoding.rawValue))")
        } catch {
            showBanner("Lỗi đọc tệp LRC: \(error.localizedDescription)")
        }
    }

    /// Switches between `.simple`, `.synced`, and `.preview`, keeping `rawText` and `lines` synchronized.
    func switchMode(to newMode: EditorMode) {
        guard newMode != mode else { return }

        if mode == .simple {
            let parsed = LrcParser.parse(rawText, mergeSameTimestamp: false)
            if !parsed.metadata.isEmpty {
                metadata = parsed.metadata
            }
            lines = parsed.lines
            rebuildSyncedIndex()
            clearUndoHistory()
        } else if newMode == .simple {
            rawText = exportString()
        }

        if newMode != .preview {
            isABSelectionMode = false
            selectedPreviewIndices.removeAll()
        }
        mode = newMode
    }

    /// Returns the serialized `.lrc` text synchronized from whichever mode is currently active (`K0()`).
    func exportString() -> String {
        if mode == .simple {
            return rawText
        }
        let doc = LrcDocument(metadata: metadata, lines: lines)
        return LrcSerializer.serialize(
            document: doc,
            includeMetadata: includeMetadataOnExport,
            twoDigitMinutes: twoDigitMinutesOnExport
        )
    }

    /// Suggested export filename based on loaded audio track or opened LRC filename.
    func suggestedExportFileName(audioBaseName: String?) -> String {
        if let base = audioBaseName, !base.isEmpty {
            return "\(base).lrc"
        }
        if let existing = currentFileName, !existing.isEmpty {
            let ns = existing as NSString
            let stem = ns.deletingPathExtension
            return stem.isEmpty ? "lyrics.lrc" : "\(stem).lrc"
        }
        if let title = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            return "\(title).lrc"
        }
        return "lyrics.lrc"
    }

    /// Stamps the line at `index` with the player's current timestamp.
    /// Zero string serialization on tap — instant response even during active audio playback.
    @discardableResult
    func stampLine(at index: Int, playerTimeMs: Int64, isPlaying: Bool) -> UUID? {
        guard lines.indices.contains(index) else { return nil }
        pushUndoSnapshot()

        var stamped = playerTimeMs
        if isPlaying {
            stamped = max(0, stamped - reactionCompensationMs)
        }
        lines[index].timeMs = stamped
        lines[index].sortTimeMs = stamped
        markLinesMutated()

        var nextIdx = index + 1
        while nextIdx < lines.count && lines[nextIdx].isBlank {
            nextIdx += 1
        }
        return nextIdx < lines.count ? lines[nextIdx].id : nil
    }

    /// Updates a line from the Edit Line Sheet (`d3.S`).
    func updateLine(at index: Int, timeText: String, bodyText: String) -> String? {
        guard lines.indices.contains(index) else { return nil }

        let trimmedTime = timeText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedMs: Int64
        if trimmedTime.isEmpty {
            parsedMs = -1
        } else if let ms = LrcTimeCodec.parseTime(trimmedTime) {
            parsedMs = ms
        } else {
            return "Định dạng thời gian không hợp lệ. Dùng mm:ss.xx hoặc hh:mm:ss"
        }

        let trimmedBody = bodyText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let splitParts = trimmedBody.components(separatedBy: "\n")
        pushUndoSnapshot()

        if splitParts.count <= 1 {
            lines[index].text = trimmedBody
            lines[index].timeMs = parsedMs
            lines[index].sortTimeMs = parsedMs >= 0 ? parsedMs : -1
        } else {
            let replacement = splitParts.map { part in
                LrcLine(text: part, timeMs: parsedMs, sortTimeMs: parsedMs >= 0 ? parsedMs : -1, originalIndex: -1)
            }
            lines.replaceSubrange(index...index, with: replacement)
        }
        markLinesMutated()
        return nil
    }

    /// Removes a line (`u0.S`).
    func removeLine(at index: Int) {
        guard lines.indices.contains(index) else { return }
        pushUndoSnapshot()
        lines.remove(at: index)
        markLinesMutated()
    }

    /// Inserts a blank untimed line after `index` (or at the end).
    func addLine(after index: Int? = nil) {
        pushUndoSnapshot()
        let newLine = LrcLine(text: "", timeMs: -1, sortTimeMs: -1, originalIndex: lines.count)
        if let idx = index, idx >= 0 && idx < lines.count {
            lines.insert(newLine, at: idx + 1)
        } else {
            lines.append(newLine)
        }
        markLinesMutated()
    }

    /// Shifts every timed line by `deltaMs`, clamped at `>= 0`.
    func shiftAllTimestamps(byMs deltaMs: Int64) {
        guard deltaMs != 0 else { return }
        pushUndoSnapshot()
        for i in lines.indices where lines[i].timeMs >= 0 {
            let shifted = max(0, lines[i].timeMs + deltaMs)
            lines[i].timeMs = shifted
            lines[i].sortTimeMs = shifted
        }
        markLinesMutated()
        let sign = deltaMs > 0 ? "+" : ""
        showBanner("Đã dịch toàn bộ timestamp \(sign)\(deltaMs) ms")
    }

    /// Sorts lines chronologically by timestamp while preserving relative order of ties.
    func sortLinesByTimestamp() {
        pushUndoSnapshot()
        let serialized = exportString()
        let reparsed = LrcParser.parse(serialized, mergeSameTimestamp: false)
        lines = reparsed.lines
        markLinesMutated()
        showBanner("Đã sắp xếp lại dòng theo thời gian")
    }

    /// Clears all timestamps, resetting every line back to untimed (`-1`).
    func clearAllTimestamps() {
        pushUndoSnapshot()
        for i in lines.indices {
            lines[i].timeMs = -1
            lines[i].sortTimeMs = -1
        }
        markLinesMutated()
        showBanner("Đã xóa toàn bộ mốc thời gian")
    }

    /// Pre-fills missing metadata from loaded audio track tags if empty.
    func prefillMetadataIfEmpty(from track: LoadedTrackInfo) {
        if (metadata.title ?? "").isEmpty, let t = track.title { metadata.title = t }
        if (metadata.artist ?? "").isEmpty, let a = track.artist { metadata.artist = a }
        if (metadata.album ?? "").isEmpty, let al = track.album { metadata.album = al }
    }

    // MARK: - Undo / Redo

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(lines)
        lines = previous
        refreshUndoFlags()
        markLinesMutated()
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(lines)
        lines = next
        refreshUndoFlags()
        markLinesMutated()
    }

    private func pushUndoSnapshot() {
        undoStack.append(lines)
        if undoStack.count > maxUndoDepth {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        refreshUndoFlags()
    }

    private func clearUndoHistory() {
        undoStack.removeAll()
        redoStack.removeAll()
        refreshUndoFlags()
    }

    private func refreshUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func markLinesMutated() {
        rebuildSyncedIndex()
        scheduleDraftPersist()
    }

    private func rebuildSyncedIndex() {
        cachedSyncedIndex = LyricsIndex(lines: lines)
        cachedPreviewIndexStorage = nil
        linesVersion &+= 1
    }

    /// Debounces standalone draft persistence by 1.5s so rapid stamping never stalls the main thread.
    private func scheduleDraftPersist() {
        guard persistDraftToDefaults else { return }
        draftSaveTask?.cancel()
        draftSaveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let self else { return }
            UserDefaults.standard.set(self.exportString(), forKey: Keys.draftText)
        }
    }

    func showBanner(_ message: String) {
        statusBanner = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.statusBanner == message {
                self?.statusBanner = nil
            }
        }
    }
}
