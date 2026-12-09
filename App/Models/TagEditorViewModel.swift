import Foundation
import LrcCore
import SwiftUI
import UIKit

/// Central state machine for the main Tag Editor screen, faithfully porting
/// Musicolet's `Tag2Activity` (single + batch editing, common-field intersection,
/// artwork replace/remove/revert, embedded LRC round-trip, dirty-check, safe write-back).
@MainActor
final class TagEditorViewModel: ObservableObject {
    @Published private(set) var tracks: [LoadedAudioTrack] = []
    @Published private(set) var baselineFields: AudioTagFields = AudioTagFields()
    @Published private(set) var differingFields: Set<TagFieldKey> = []

    @Published var draftFields: AudioTagFields = AudioTagFields()
    @Published var artworkState: ArtworkEditState = .unchanged
    @Published private(set) var lyricsEditedInSession: Bool = false

    @Published private(set) var isBusy: Bool = false
    @Published var progressMessage: String? = nil
    @Published var progressFraction: Double? = nil

    @Published var statusBanner: String? = nil
    @Published var errorBanner: String? = nil
    @Published var pendingExportURLs: [URL] = []

    private var activeSecurityScopedURLs: [URL] = []
    private var temporaryExportCleanupURLs: [URL] = []

    var isEmpty: Bool { tracks.isEmpty }
    var isBatchMode: Bool { tracks.count > 1 }
    var primaryTrack: LoadedAudioTrack? { tracks.first }

    /// Displays the effective album artwork preview in the header card.
    var displayArtworkData: Data? {
        switch artworkState {
        case .replaced(let data):
            return data
        case .removed:
            return nil
        case .unchanged:
            return tracks.first(where: { $0.artworkData != nil })?.artworkData
        }
    }

    var hasOriginalArtwork: Bool {
        tracks.contains { $0.hasArtwork && $0.artworkData != nil }
    }

    var canRevertArtwork: Bool {
        artworkState != .unchanged
    }

    /// Status caption matching Musicolet's `Tag2Activity.S0()`.
    var artworkStatusCaption: String? {
        switch artworkState {
        case .unchanged:
            if isBatchMode && hasOriginalArtwork {
                let withArt = tracks.filter { $0.hasArtwork }.count
                if withArt < tracks.count {
                    return "\(withArt)/\(tracks.count) bài hát hiện có ảnh bìa"
                }
                return "Giữ nguyên ảnh bìa hiện tại của \(tracks.count) bài hát"
            }
            return nil
        case .replaced:
            return isBatchMode
                ? "Ảnh bìa mới sẽ áp dụng cho tất cả \(tracks.count) bài hát"
                : "Ảnh bìa mới (800×800 JPEG) sẽ được lưu vào tệp"
        case .removed:
            return isBatchMode
                ? "Ảnh bìa sẽ bị xóa khỏi tất cả \(tracks.count) bài hát"
                : "Ảnh bìa sẽ bị xóa khi bấm Lưu"
        }
    }

    /// Embedded lyrics badge summary shown on the "Chỉnh sửa Lời bài hát nhúng (LRC)" CTA.
    var embeddedLyricsSummary: EmbeddedLyricsSummary {
        if isBatchMode && !lyricsEditedInSession && differingFields.contains(.lyrics) {
            return .multipleDifferent
        }
        let text = draftFields.lyrics.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            return .empty
        }
        let parsed = LrcParser.parse(text, mergeSameTimestamp: false)
        let timedCount = parsed.lines.filter { $0.isTimed }.count
        if timedCount > 0 {
            return .syncedLrc(timedCount: timedCount, totalCount: parsed.lines.count)
        }
        let nonBlank = parsed.lines.filter { !$0.isBlank }.count
        return .plainText(lineCount: max(1, nonBlank))
    }

    /// Dirty-check porting `Tag2Activity.P0()`.
    var hasUnsavedChanges: Bool {
        guard !tracks.isEmpty else { return false }
        if artworkState != .unchanged { return true }
        if lyricsEditedInSession { return true }

        for key in TagFieldKey.allCases where key != .lyrics {
            let lhs = draftFields[key].trimmingCharacters(in: .whitespacesAndNewlines)
            let rhs = baselineFields[key].trimmingCharacters(in: .whitespacesAndNewlines)
            if lhs != rhs {
                return true
            }
        }
        return false
    }

    deinit {
        for url in activeSecurityScopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
    }

    /// Placeholder text for metadata fields (`"Không đổi"` in batch mode when values differ).
    func placeholder(for key: TagFieldKey, defaultPlaceholder: String) -> String {
        if isBatchMode && differingFields.contains(key) {
            return "Không đổi (nhiều giá trị)"
        }
        return defaultPlaceholder
    }

    /// Loads one or more selected audio files and computes common baseline tags.
    func loadTracks(urls: [URL], isCopiedImport: Bool = false) async {
        guard !urls.isEmpty else { return }

        isBusy = true
        errorBanner = nil
        progressFraction = 0
        progressMessage = "Đang đọc metadata (0/\(urls.count))..."

        releaseSecurityScopes()

        if !isCopiedImport {
            var acquiredURLs: [URL] = []
            for url in urls {
                if url.startAccessingSecurityScopedResource() {
                    acquiredURLs.append(url)
                }
            }
            activeSecurityScopedURLs = acquiredURLs
        }

        var loaded: [LoadedAudioTrack] = []
        var failedCount = 0
        var lastError: String?

        for (index, url) in urls.enumerated() {
            progressMessage = "Đang đọc metadata (\(index + 1)/\(urls.count))..."
            progressFraction = Double(index + 1) / Double(urls.count)

            let result: Result<LoadedAudioTrack, Error> = await Task.detached(priority: .userInitiated) {
                Result { try TagEngineBridge.readTrack(url: url, isCopiedImport: isCopiedImport) }
            }.value

            switch result {
            case .success(let track):
                loaded.append(track)
            case .failure(let error):
                failedCount += 1
                lastError = error.localizedDescription
            }
        }

        isBusy = false
        progressMessage = nil
        progressFraction = nil

        if loaded.isEmpty {
            releaseSecurityScopes()
            errorBanner = lastError ?? "Không thể đọc metadata từ tệp đã chọn."
            return
        }

        tracks = loaded
        recomputeBaselineAndResetDraft()

        if failedCount > 0 {
            showBanner("Đã nạp \(loaded.count) bài (\(failedCount) tệp không đọc được)")
        } else if loaded.count == 1 {
            let suffix = isCopiedImport ? " • Chế độ bản sao" : ""
            showBanner("Đã mở \(loaded[0].fileName) (\(loaded[0].formatName))\(suffix)")
        } else {
            showBanner("Đã nạp \(loaded.count) bài hát (Chế độ chỉnh sửa hàng loạt)")
        }
    }

    /// Updates artwork draft after resizing & JPEG 90% compression (`Tag2Activity.K0`).
    func setPickedArtwork(imageData: Data) {
        guard let processed = ArtworkProcessor.process(imageData: imageData) else {
            errorBanner = "Không thể xử lý tệp ảnh đã chọn."
            return
        }
        artworkState = .replaced(processed)
        let kb = processed.count / 1024
        showBanner("Đã chuẩn hóa ảnh bìa (≤800px JPEG, \(kb) KB)")
    }

    func setPickedArtwork(image: UIImage) {
        guard let processed = ArtworkProcessor.process(image: image) else {
            errorBanner = "Không thể xử lý ảnh từ Thư viện."
            return
        }
        artworkState = .replaced(processed)
        let kb = processed.count / 1024
        showBanner("Đã chuẩn hóa ảnh bìa (≤800px JPEG, \(kb) KB)")
    }

    func removeArtwork() {
        artworkState = .removed
    }

    func revertArtwork() {
        artworkState = .unchanged
    }

    /// Receives updated LRC/plain lyrics from `EditorRootView` without writing to disk yet
    /// (matches Musicolet's `Tag2Activity` draft flow).
    func applyLyricsFromEditor(_ newLyrics: String) {
        draftFields.lyrics = newLyrics
        lyricsEditedInSession = true
        showBanner("Đã cập nhật lời bài hát vào nháp — bấm Lưu để ghi vào tệp")
    }

    /// Applies online-fetched metadata and/or cover art into the current draft without writing to disk yet.
    func applyOnlineMetadata(
        _ meta: OnlineTrackMetadata,
        artworkData: Data?,
        mode: MetadataApplyMode
    ) {
        var appliedArtwork = false
        var updatedFieldsCount = 0

        let shouldApplyArtwork: Bool = {
            switch mode {
            case .artworkOnly, .allFieldsAndArtwork:
                return true
            case .fillEmptyFieldsOnly:
                return displayArtworkData == nil
            }
        }()

        if shouldApplyArtwork, let artworkData, let processed = ArtworkProcessor.process(imageData: artworkData) {
            artworkState = .replaced(processed)
            appliedArtwork = true
        }

        if mode != .artworkOnly {
            let mappings: [(TagFieldKey, String)] = [
                (.title, meta.title),
                (.artist, meta.artist),
                (.album, meta.album),
                (.albumArtist, meta.albumArtist),
                (.genre, meta.genre),
                (.year, meta.year),
                (.track, meta.trackNumber),
                (.disc, meta.discNumber)
            ]

            for (key, value) in mappings {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let existing = draftFields[key].trimmingCharacters(in: .whitespacesAndNewlines)

                if mode == .fillEmptyFieldsOnly && !existing.isEmpty {
                    continue
                }
                if existing != clean {
                    draftFields[key] = clean
                    updatedFieldsCount += 1
                }
            }
        }

        switch mode {
        case .artworkOnly:
            if appliedArtwork {
                showBanner("Đã tải ảnh bìa từ \(meta.source.title) (≤800px JPEG) — bấm Lưu để ghi vào tệp")
            } else {
                errorBanner = "Không thể xử lý ảnh bìa tải về."
            }
        case .fillEmptyFieldsOnly:
            if appliedArtwork || updatedFieldsCount > 0 {
                let artNote = appliedArtwork ? " + ảnh bìa" : ""
                showBanner("Đã điền \(updatedFieldsCount) trường trống\(artNote) từ \(meta.source.title) — bấm Lưu để ghi")
            } else {
                showBanner("Tất cả các trường và ảnh bìa đều đã có dữ liệu")
            }
        case .allFieldsAndArtwork:
            let artNote = appliedArtwork ? " + ảnh bìa" : ""
            showBanner("Đã áp dụng \(updatedFieldsCount) trường\(artNote) từ \(meta.source.title) — bấm Lưu để ghi")
        }
    }

    /// Reverts all unsaved edits back to disk baseline.
    func revertAllChanges() {
        draftFields = baselineFields
        artworkState = .unchanged
        lyricsEditedInSession = false
        showBanner("Đã hoàn tác toàn bộ thay đổi")
    }

    /// Clears currently opened tracks and returns to the welcome state.
    func clearAllTracks() {
        tracks = []
        baselineFields = AudioTagFields()
        draftFields = AudioTagFields()
        differingFields = []
        artworkState = .unchanged
        lyricsEditedInSession = false
        errorBanner = nil
        releaseSecurityScopes()
    }

    /// Saves all dirty tag & artwork edits across all loaded tracks safely.
    func saveAllChanges(audioPlayer: AudioPlayerController) async {
        guard !tracks.isEmpty, hasUnsavedChanges else { return }

        isBusy = true
        errorBanner = nil
        progressFraction = 0

        let wasPlayingTrackURL = audioPlayer.trackInfo?.url
        if let activeURL = wasPlayingTrackURL, tracks.contains(where: { $0.url == activeURL }) {
            // Release file handle on iOS before atomic rewrite (mirrors Musicolet release-before-write)
            audioPlayer.stopAndRelease()
        }

        let currentTracks = tracks
        let batch = currentTracks.count > 1
        let draft = draftFields
        let baseline = baselineFields
        let artState = artworkState
        let lyricsModified = lyricsEditedInSession

        var successCount = 0
        var lastErrorMsg: String?
        var urlsToExport: [URL] = []
        var tempCleanupURLs: [URL] = []

        for (index, track) in currentTracks.enumerated() {
            progressMessage = "Đang áp dụng thay đổi (\(index + 1)/\(currentTracks.count))..."
            progressFraction = Double(index + 1) / Double(currentTracks.count)

            let patch = buildPatch(
                for: track,
                draft: draft,
                baseline: baseline,
                isBatchMode: batch,
                lyricsEdited: lyricsModified
            )

            guard patch.hasAnyFieldChange || artState != .unchanged else {
                successCount += 1
                continue
            }

            let writeResult: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    try TagEngineBridge.writeTrack(
                        url: track.url,
                        patch: patch,
                        artworkState: artState,
                        isCopiedImport: track.isCopiedImport
                    )
                }
            }.value

            switch writeResult {
            case .success:
                successCount += 1
                if track.isCopiedImport {
                    urlsToExport.append(track.url)
                }
            case .failure(let error):
                if case TagWriteError.readOnlyDestination(let tempURL, _) = error {
                    urlsToExport.append(tempURL)
                    tempCleanupURLs.append(tempURL)
                }
                lastErrorMsg = error.localizedDescription
            }
        }

        // Reload tracks from disk so UI reflects exact persisted state
        var refreshed: [LoadedAudioTrack] = []
        for track in currentTracks {
            let reread: Result<LoadedAudioTrack, Error> = await Task.detached(priority: .userInitiated) {
                Result { try TagEngineBridge.readTrack(url: track.url, isCopiedImport: track.isCopiedImport) }
            }.value
            switch reread {
            case .success(let updated):
                refreshed.append(updated)
            case .failure:
                refreshed.append(track)
            }
        }

        tracks = refreshed
        if successCount == currentTracks.count {
            recomputeBaselineAndResetDraft()
        }

        isBusy = false
        progressMessage = nil
        progressFraction = nil

        if !urlsToExport.isEmpty {
            temporaryExportCleanupURLs = tempCleanupURLs
            pendingExportURLs = urlsToExport
            if let lastErrorMsg {
                errorBanner = lastErrorMsg
            } else {
                showBanner("Đã cập nhật tag — hãy chọn thư mục để lưu tệp nhạc đã sửa")
            }
        } else if successCount == currentTracks.count {
            showBanner(
                currentTracks.count == 1
                    ? "Đã lưu tag thành công vào \(currentTracks[0].fileName)"
                    : "Đã cập nhật thành công \(successCount)/\(currentTracks.count) bài hát"
            )
        } else {
            errorBanner = "Đã cập nhật \(successCount)/\(currentTracks.count) bài. Lỗi: \(lastErrorMsg ?? "Không xác định")"
        }
    }

    func cleanupPendingExport() {
        for tempURL in temporaryExportCleanupURLs {
            try? FileManager.default.removeItem(at: tempURL)
        }
        temporaryExportCleanupURLs.removeAll()
        pendingExportURLs.removeAll()
    }

    // MARK: - Helpers

    /// Ports Musicolet `Tag2Activity.J0` & `F0`:
    /// Computes shared baseline values across selected tracks; differing fields become blank.
    private func recomputeBaselineAndResetDraft() {
        guard let first = tracks.first else {
            baselineFields = AudioTagFields()
            draftFields = AudioTagFields()
            differingFields = []
            artworkState = .unchanged
            lyricsEditedInSession = false
            return
        }

        var common = first.originalTags
        var diffs: Set<TagFieldKey> = []

        if tracks.count > 1 {
            for key in TagFieldKey.allCases {
                let firstVal = first.originalTags[key].trimmingCharacters(in: .whitespacesAndNewlines)
                let allMatch = tracks.dropFirst().allSatisfy {
                    $0.originalTags[key].trimmingCharacters(in: .whitespacesAndNewlines) == firstVal
                }
                if !allMatch {
                    common[key] = ""
                    diffs.insert(key)
                }
            }
        }

        baselineFields = common
        draftFields = common
        differingFields = diffs
        artworkState = .unchanged
        lyricsEditedInSession = false
    }

    /// Ports Musicolet `Tag2Activity.Q0`:
    /// - Single mode: any modified field is written (empty string deletes the tag).
    /// - Batch mode: empty text fields are NEVER written so distinct per-track tags are preserved.
    private func buildPatch(
        for track: LoadedAudioTrack,
        draft: AudioTagFields,
        baseline: AudioTagFields,
        isBatchMode: Bool,
        lyricsEdited: Bool
    ) -> TagPatchPayload {
        var patch = TagPatchPayload()

        for key in TagFieldKey.allCases {
            if key == .lyrics {
                if lyricsEdited {
                    let normalizedDraft = draft.lyrics
                    if isBatchMode {
                        if !normalizedDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            patch.set(.lyrics, value: normalizedDraft)
                        }
                    } else {
                        patch.set(.lyrics, value: normalizedDraft)
                    }
                }
                continue
            }

            let draftVal = draft[key].trimmingCharacters(in: .whitespacesAndNewlines)
            let baseVal = baseline[key].trimmingCharacters(in: .whitespacesAndNewlines)

            if isBatchMode {
                // Only apply non-empty fields that were changed from baseline
                if !draftVal.isEmpty && draftVal != baseVal {
                    patch.set(key, value: key == .comment ? draft[key].trimmingCharacters(in: .newlines) : draftVal)
                }
            } else {
                let origVal = track.originalTags[key].trimmingCharacters(in: .whitespacesAndNewlines)
                if draftVal != origVal {
                    patch.set(key, value: key == .comment ? draft[key].trimmingCharacters(in: .newlines) : draftVal)
                }
            }
        }

        return patch
    }

    private func releaseSecurityScopes() {
        for url in activeSecurityScopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        activeSecurityScopedURLs.removeAll()
    }

    func showBanner(_ message: String) {
        statusBanner = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self?.statusBanner == message {
                self?.statusBanner = nil
            }
        }
    }
}
