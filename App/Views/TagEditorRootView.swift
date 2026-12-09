import LrcCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Minimalist main screen of the app: Tag Editor with unified copy-and-export flow
/// and on-demand LRC Editor. Does NOT observe `audioPlayer` so playback ticks cause
/// zero background re-renders while editing lyrics.
struct TagEditorRootView: View {
    @ObservedObject var tagVM: TagEditorViewModel
    @ObservedObject var standaloneLrcVM: LrcEditorViewModel
    let audioPlayer: AudioPlayerController
    @Binding var isShowingStandaloneLrc: Bool

    @StateObject private var embeddedLrcVM = LrcEditorViewModel(persistDraftToDefaults: false)

    private enum PendingDiscardAction {
        case openSingleAudio
        case openBatchAudio
        case closeTracks
    }

    private enum ActiveSheet: Identifiable {
        case pickSingleAudio
        case pickBatchAudio
        case pickArtworkFromFiles
        case pickArtworkFromPhotos
        case batchTrackList
        case exportUpdatedAudio
        case searchLrcLib
        case searchOnlineMetadata(artworkFocus: Bool)

        var id: String {
            switch self {
            case .pickSingleAudio: return "pickSingle"
            case .pickBatchAudio: return "pickBatch"
            case .pickArtworkFromFiles: return "pickArtFiles"
            case .pickArtworkFromPhotos: return "pickArtPhotos"
            case .batchTrackList: return "batchList"
            case .exportUpdatedAudio: return "exportAudio"
            case .searchLrcLib: return "searchLrcLib"
            case .searchOnlineMetadata(let artFocus): return "searchMeta_\(artFocus)"
            }
        }
    }

    private enum ActiveCover: Identifiable {
        case embeddedLrc
        case standaloneLrc

        var id: String {
            switch self {
            case .embeddedLrc: return "embeddedLrc"
            case .standaloneLrc: return "standaloneLrc"
            }
        }
    }

    @State private var activeSheet: ActiveSheet? = nil
    @State private var activeCover: ActiveCover? = nil
    @State private var pendingDiscardAction: PendingDiscardAction? = nil
    @State private var isShowingDiscardConfirm = false

    private var navigationTitleText: String {
        if tagVM.isEmpty {
            return ""
        }
        return tagVM.isBatchMode ? "Sửa \(tagVM.tracks.count) bài" : "Chỉnh sửa Tag"
    }

    var body: some View {
        NavigationView {
            mainContentStack
                .navigationTitle(navigationTitleText)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .navigationBarLeading) {
                        leadingToolbarItems
                    }
                    ToolbarItemGroup(placement: .navigationBarTrailing) {
                        trailingToolbarItems
                    }
                }
                .sheet(item: $activeSheet) { sheet in
                    sheetContent(for: sheet)
                }
                .fullScreenCover(item: $activeCover) { cover in
                    coverContent(for: cover)
                }
                .confirmationDialog(
                    "Bạn có thay đổi chưa lưu",
                    isPresented: $isShowingDiscardConfirm,
                    titleVisibility: .visible
                ) {
                    discardConfirmButtons
                } message: {
                    Text("Nếu rời đi bây giờ, các chỉnh sửa chưa lưu sẽ bị mất.")
                }
                .onChange(of: isShowingStandaloneLrc) { shouldShow in
                    if shouldShow {
                        activeCover = .standaloneLrc
                    } else if activeCover == .standaloneLrc {
                        activeCover = nil
                    }
                }
                .onChange(of: tagVM.pendingExportURLs) { urls in
                    if !urls.isEmpty {
                        activeSheet = .exportUpdatedAudio
                    }
                }
        }
        .navigationViewStyle(.stack)
    }

    private var mainContentStack: some View {
        ZStack {
            if tagVM.isEmpty {
                welcomeView
            } else {
                editorFormView
            }

            if tagVM.isBusy {
                busyOverlay
            }
        }
    }

    @ViewBuilder
    private func sheetContent(for sheet: ActiveSheet) -> some View {
        switch sheet {
        case .pickSingleAudio:
            DocumentOpenPicker(
                contentTypes: UTType.supportedAudioPickerTypes,
                allowsMultipleSelection: false,
                asCopy: true,
                onPicked: { urls in
                    activeSheet = nil
                    guard !urls.isEmpty else { return }
                    Task {
                        await tagVM.loadTracks(urls: urls, alreadyCopied: true)
                    }
                },
                onCancel: {
                    activeSheet = nil
                }
            )
            .ignoresSafeArea()

        case .pickBatchAudio:
            DocumentOpenPicker(
                contentTypes: UTType.supportedAudioPickerTypes,
                allowsMultipleSelection: true,
                asCopy: true,
                onPicked: { urls in
                    activeSheet = nil
                    guard !urls.isEmpty else { return }
                    Task {
                        await tagVM.loadTracks(urls: urls, alreadyCopied: true)
                    }
                },
                onCancel: {
                    activeSheet = nil
                }
            )
            .ignoresSafeArea()

        case .pickArtworkFromFiles:
            DocumentOpenPicker(
                contentTypes: [.image],
                allowsMultipleSelection: false,
                asCopy: true,
                onPicked: { urls in
                    activeSheet = nil
                    guard let url = urls.first else { return }
                    if let data = try? Data(contentsOf: url) {
                        tagVM.setPickedArtwork(imageData: data)
                    } else {
                        tagVM.errorBanner = "Không thể đọc tệp ảnh đã chọn."
                    }
                },
                onCancel: {
                    activeSheet = nil
                }
            )
            .ignoresSafeArea()

        case .pickArtworkFromPhotos:
            PhotoLibraryPicker(
                onPickedData: { data in
                    activeSheet = nil
                    tagVM.setPickedArtwork(imageData: data)
                },
                onPickedImage: { image in
                    activeSheet = nil
                    tagVM.setPickedArtwork(image: image)
                },
                onCancel: {
                    activeSheet = nil
                }
            )

        case .batchTrackList:
            batchTrackListSheet

        case .exportUpdatedAudio:
            DocumentExportPicker(
                urls: tagVM.pendingExportURLs,
                onCompleted: { exportedURLs in
                    activeSheet = nil
                    tagVM.cleanupPendingExport()
                    if exportedURLs.count == 1, let first = exportedURLs.first {
                        tagVM.showBanner("Đã lưu \(first.lastPathComponent)")
                    } else if exportedURLs.count > 1 {
                        tagVM.showBanner("Đã lưu \(exportedURLs.count) tệp nhạc")
                    }
                },
                onCancel: {
                    activeSheet = nil
                    tagVM.cleanupPendingExport()
                }
            )
            .ignoresSafeArea()

        case .searchLrcLib:
            makeLrcLibSearchSheet()

        case .searchOnlineMetadata(let artworkFocus):
            makeOnlineMetadataSearchSheet(artworkFocus: artworkFocus)
        }
    }

    private func makeOnlineMetadataSearchSheet(artworkFocus: Bool) -> some View {
        let track = tagVM.primaryTrack
        let draftTitle = tagVM.draftFields.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let origTitle = track?.originalTags.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let titlePart = !draftTitle.isEmpty
            ? draftTitle
            : (!origTitle.isEmpty ? origTitle : (track?.url.deletingPathExtension().lastPathComponent ?? ""))

        let draftArtist = tagVM.draftFields.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let artistPart = !draftArtist.isEmpty
            ? draftArtist
            : (track?.originalTags.artist.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")

        let initialQuery = [titlePart, artistPart]
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        let durationSecs: Double? = (track?.durationMs ?? 0) > 0
            ? Double(track?.durationMs ?? 0) / 1000.0
            : nil

        return MetadataSearchSheet(
            initialQuery: initialQuery,
            targetDurationSeconds: durationSecs,
            artworkFocus: artworkFocus,
            onApply: { meta, artworkData, mode in
                activeSheet = nil
                tagVM.applyOnlineMetadata(meta, artworkData: artworkData, mode: mode)
            },
            onDismiss: {
                activeSheet = nil
            }
        )
    }

    private func makeLrcLibSearchSheet() -> some View {
        let track = tagVM.primaryTrack
        let draftTitle = tagVM.draftFields.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let origTitle = track?.originalTags.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let initTitle = !draftTitle.isEmpty
            ? draftTitle
            : (!origTitle.isEmpty ? origTitle : (track?.url.deletingPathExtension().lastPathComponent ?? ""))

        let draftArtist = tagVM.draftFields.artist.trimmingCharacters(in: .whitespacesAndNewlines)
        let initArtist = draftArtist.isEmpty ? (track?.originalTags.artist ?? "") : draftArtist

        let draftAlbum = tagVM.draftFields.album.trimmingCharacters(in: .whitespacesAndNewlines)
        let initAlbum = draftAlbum.isEmpty ? (track?.originalTags.album ?? "") : draftAlbum

        let durationSecs: Double? = (track?.durationMs ?? 0) > 0
            ? Double(track?.durationMs ?? 0) / 1000.0
            : nil

        return LrcLibSearchSheet(
            initialTrackName: initTitle,
            initialArtistName: initArtist,
            initialAlbumName: initAlbum,
            targetDurationSeconds: durationSecs,
            onSelectLyrics: { lyrics, isSynced, sourceTrack in
                activeSheet = nil
                tagVM.applyLyricsFromEditor(lyrics)
                let kind = isSynced ? "LRC đồng bộ" : "lời thô"
                tagVM.showBanner("Đã tải \(kind) (\(sourceTrack.displayTrackName)) — bấm Lưu để xuất tệp")
            },
            onDismiss: {
                activeSheet = nil
            }
        )
    }

    @ViewBuilder
    private func coverContent(for cover: ActiveCover) -> some View {
        switch cover {
        case .embeddedLrc:
            EditorRootView(
                viewModel: embeddedLrcVM,
                audioPlayer: audioPlayer,
                embeddedTrackName: tagVM.isBatchMode
                    ? "\(tagVM.tracks.count) bài (\(tagVM.primaryTrack?.fileName ?? ""))"
                    : tagVM.primaryTrack?.fileName,
                onApplyEmbeddedLyrics: { updatedLyrics in
                    tagVM.applyLyricsFromEditor(updatedLyrics)
                    activeCover = nil
                },
                onDismiss: {
                    activeCover = nil
                }
            )

        case .standaloneLrc:
            EditorRootView(
                viewModel: standaloneLrcVM,
                audioPlayer: audioPlayer,
                embeddedTrackName: nil,
                onApplyEmbeddedLyrics: nil,
                onDismiss: {
                    activeCover = nil
                    isShowingStandaloneLrc = false
                }
            )
        }
    }

    @ViewBuilder
    private var leadingToolbarItems: some View {
        if !tagVM.isEmpty {
            Menu {
                Button {
                    requestOrPerform(.openSingleAudio)
                } label: {
                    Label("Mở bài hát khác", systemImage: "music.note")
                }

                Button {
                    requestOrPerform(.openBatchAudio)
                } label: {
                    Label("Mở nhiều bài", systemImage: "square.stack.3d.up")
                }

                if tagVM.isBatchMode {
                    Button {
                        activeSheet = .batchTrackList
                    } label: {
                        Label("Danh sách \(tagVM.tracks.count) bài", systemImage: "list.bullet")
                    }
                }

                Divider()

                Button {
                    activeSheet = .searchOnlineMetadata(artworkFocus: false)
                } label: {
                    Label("Tìm ảnh & Metadata online", systemImage: "magnifyingglass")
                }

                Button {
                    isShowingStandaloneLrc = true
                } label: {
                    Label("Sửa tệp .LRC rời", systemImage: "doc.text")
                }

                Divider()

                Button {
                    tagVM.revertAllChanges()
                } label: {
                    Label("Hoàn tác thay đổi", systemImage: "arrow.uturn.backward")
                }
                .disabled(!tagVM.hasUnsavedChanges)

                Button(role: .destructive) {
                    requestOrPerform(.closeTracks)
                } label: {
                    Label("Đóng tệp hiện tại", systemImage: "xmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    @ViewBuilder
    private var trailingToolbarItems: some View {
        if !tagVM.isEmpty {
            Button {
                Task {
                    await tagVM.saveAllChanges(audioPlayer: audioPlayer)
                }
            } label: {
                Text("Lưu")
                    .font(.body.weight(.semibold))
            }
            .disabled(!tagVM.hasUnsavedChanges || tagVM.isBusy)
        }
    }

    private var batchTrackListSheet: some View {
        NavigationView {
            List(tagVM.tracks) { track in
                VStack(alignment: .leading, spacing: 3) {
                    Text(track.originalTags.title.isEmpty ? track.fileName : track.originalTags.title)
                        .font(.subheadline.weight(.medium))
                    HStack(spacing: 8) {
                        Text(track.fileName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(track.formatName)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill))
                            .cornerRadius(4)
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                }
                .padding(.vertical, 2)
            }
            .navigationTitle("Danh sách (\(tagVM.tracks.count) bài)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Xong") {
                        activeSheet = nil
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var discardConfirmButtons: some View {
        Button("Lưu thay đổi") {
            let action = pendingDiscardAction
            pendingDiscardAction = nil
            Task {
                await tagVM.saveAllChanges(audioPlayer: audioPlayer)
                if !tagVM.hasUnsavedChanges, let action {
                    performDiscardAction(action)
                }
            }
        }
        Button("Bỏ qua", role: .destructive) {
            if let action = pendingDiscardAction {
                pendingDiscardAction = nil
                performDiscardAction(action)
            }
        }
        Button("Ở lại", role: .cancel) {
            pendingDiscardAction = nil
        }
    }

    // MARK: - Minimalist Welcome Screen (fits cleanly on 1 compact iPhone screen)

    private var welcomeView: some View {
        VStack(spacing: 24) {
            Spacer()

            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 76, height: 76)
                    Image(systemName: "tag.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundColor(.accentColor)
                }

                Text("Tag & LRC Editor")
                    .font(.title2.bold())

                Text("Sửa thẻ nhạc, ảnh bìa & lời đồng bộ LRC")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }

            if let err = tagVM.errorBanner {
                bannerView(text: err, isError: true)
            }

            VStack(spacing: 10) {
                Button {
                    activeSheet = .pickSingleAudio
                } label: {
                    Label("Mở bài hát", systemImage: "music.note")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                HStack(spacing: 10) {
                    Button {
                        activeSheet = .pickBatchAudio
                    } label: {
                        Label("Nhiều bài", systemImage: "square.stack.3d.up")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        isShowingStandaloneLrc = true
                    } label: {
                        Label("Tệp .LRC", systemImage: "doc.text")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                }
            }

            Spacer()

            Text("MP3 · FLAC · M4A · OGG · OPUS · WAV · AIFF")
                .font(.caption2)
                .foregroundColor(.secondary.opacity(0.75))
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    // MARK: - Minimalist Tag Editor Form

    private var editorFormView: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let banner = tagVM.statusBanner {
                    bannerView(text: banner, isError: false)
                }
                if let err = tagVM.errorBanner {
                    bannerView(text: err, isError: true)
                }

                trackHeaderStrip
                albumArtCard
                embeddedLyricsCard
                metadataFieldsCard
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var trackHeaderStrip: some View {
        Group {
            if tagVM.isBatchMode {
                HStack(spacing: 8) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sửa hàng loạt \(tagVM.tracks.count) bài")
                            .font(.subheadline.weight(.semibold))
                        Text("Ô trống giữ nguyên giá trị riêng của từng bài")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Danh sách") {
                        activeSheet = .batchTrackList
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Color.orange.opacity(0.10))
                .cornerRadius(11)
            } else if let track = tagVM.primaryTrack {
                HStack(spacing: 8) {
                    Image(systemName: "music.note")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.accentColor)
                    Text(track.fileName)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    if track.durationMs > 0 {
                        Text("\(track.formatName) · \(LrcTimeCodec.formatTime(ms: track.durationMs, isHourLong: track.durationMs >= LrcTimeCodec.hourThresholdMs, twoDigitMinutes: true))")
                            .font(.caption2.monospacedDigit())
                            .foregroundColor(.secondary)
                    } else {
                        Text(track.formatName)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    if tagVM.hasUnsavedChanges {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground))
                .cornerRadius(10)
            }
        }
    }

    private var albumArtCard: some View {
        VStack(spacing: 10) {
            ZStack {
                if let uiImage = tagVM.cachedDisplayArtworkImage {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 144, height: 144)
                        .clipped()
                        .cornerRadius(12)
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(.tertiarySystemGroupedBackground))
                        .frame(width: 144, height: 144)
                        .overlay(
                            Image(systemName: "music.note")
                                .font(.system(size: 36))
                                .foregroundColor(.secondary)
                        )
                }
            }

            HStack(spacing: 8) {
                Menu {
                    Button {
                        activeSheet = .searchOnlineMetadata(artworkFocus: true)
                    } label: {
                        Label("Tìm online (iTunes / Deezer)", systemImage: "magnifyingglass")
                    }
                    Button {
                        activeSheet = .pickArtworkFromPhotos
                    } label: {
                        Label("Thư viện Ảnh", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        activeSheet = .pickArtworkFromFiles
                    } label: {
                        Label("Chọn từ Files", systemImage: "folder")
                    }
                } label: {
                    Label("Đổi ảnh", systemImage: "photo")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .cornerRadius(8)
                }

                Button(role: .destructive) {
                    tagVM.removeArtwork()
                } label: {
                    Label("Xóa", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(tagVM.artworkState == .removed || (!tagVM.hasOriginalArtwork && tagVM.artworkState == .unchanged))

                if tagVM.canRevertArtwork {
                    Button {
                        tagVM.revertArtwork()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if let caption = tagVM.artworkStatusCaption {
                Text(caption)
                    .font(.caption2)
                    .foregroundColor(tagVM.artworkState == .removed ? .red : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var embeddedLyricsCard: some View {
        VStack(spacing: 0) {
            Button {
                openEmbeddedLrcEditor()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .frame(width: 34, height: 34)
                        .background(Color.accentColor.opacity(0.14))
                        .cornerRadius(8)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lời bài hát (LRC)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                        HStack(spacing: 5) {
                            Text(tagVM.embeddedLyricsSummary.badgeText)
                                .font(.caption)
                                .foregroundColor(tagVM.embeddedLyricsSummary.isSynced ? .green : .secondary)
                            if tagVM.lyricsEditedInSession {
                                Text("• Đã sửa")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.orange)
                            }
                        }
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
            }
            .buttonStyle(.plain)

            Divider()
                .padding(.horizontal, 12)

            Button {
                activeSheet = .searchLrcLib
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                    Text("Tải lời từ LRCLIB")
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                .foregroundColor(.accentColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
            }
            .buttonStyle(.plain)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private var metadataFieldsCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Metadata")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    activeSheet = .searchOnlineMetadata(artworkFocus: false)
                } label: {
                    Label("Tìm online", systemImage: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .cornerRadius(7)
                }
            }

            tagTextField(label: "Tiêu đề", key: .title, text: $tagVM.draftFields.title, defaultPlaceholder: "Tên bài hát")
            tagTextField(label: "Nghệ sĩ", key: .artist, text: $tagVM.draftFields.artist, defaultPlaceholder: "Tên nghệ sĩ")
            tagTextField(label: "Album", key: .album, text: $tagVM.draftFields.album, defaultPlaceholder: "Tên album")
            tagTextField(label: "Nghệ sĩ Album", key: .albumArtist, text: $tagVM.draftFields.albumArtist, defaultPlaceholder: "Nghệ sĩ album")
            tagTextField(label: "Thể loại", key: .genre, text: $tagVM.draftFields.genre, defaultPlaceholder: "Pop, Ballad, Rock...")
            tagTextField(label: "Nhà soạn nhạc", key: .composer, text: $tagVM.draftFields.composer, defaultPlaceholder: "Nhà soạn nhạc")
            tagTextField(label: "Tác giả lời", key: .lyricist, text: $tagVM.draftFields.lyricist, defaultPlaceholder: "Tác giả lời")

            HStack(spacing: 8) {
                tagTextField(label: "Track", key: .track, text: $tagVM.draftFields.track, defaultPlaceholder: "1", keyboardType: .numbersAndPunctuation)
                tagTextField(label: "Disc", key: .disc, text: $tagVM.draftFields.disc, defaultPlaceholder: "1", keyboardType: .numbersAndPunctuation)
                tagTextField(label: "Năm", key: .year, text: $tagVM.draftFields.year, defaultPlaceholder: "2026", keyboardType: .numberPad)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Ghi chú")
                    .font(.caption.weight(.medium))
                    .foregroundColor(.secondary)

                ZStack(alignment: .topLeading) {
                    if tagVM.draftFields.comment.isEmpty {
                        Text(tagVM.placeholder(for: .comment, defaultPlaceholder: "Ghi chú..."))
                            .font(.subheadline)
                            .foregroundColor(Color(.placeholderText))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $tagVM.draftFields.comment)
                        .font(.subheadline)
                        .frame(minHeight: 72)
                        .padding(4)
                        .modifier(HideScrollBackgroundIfAvailable())
                }
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(8)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private func tagTextField(
        label: String,
        key: TagFieldKey,
        text: Binding<String>,
        defaultPlaceholder: String,
        keyboardType: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundColor(.secondary)

            TextField(
                tagVM.placeholder(for: key, defaultPlaceholder: defaultPlaceholder),
                text: text
            )
            .font(.subheadline)
            .keyboardType(keyboardType)
            .textInputAutocapitalization(.sentences)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.tertiarySystemGroupedBackground))
            .cornerRadius(8)
        }
    }

    private func bannerView(text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            Text(text)
                .font(.caption.weight(.medium))
            Spacer()
            Button {
                if isError {
                    tagVM.errorBanner = nil
                } else {
                    tagVM.statusBanner = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isError ? Color.red.opacity(0.90) : Color.accentColor)
        .cornerRadius(9)
    }

    private var busyOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                if let fraction = tagVM.progressFraction {
                    ProgressView(value: fraction)
                        .frame(width: 180)
                } else {
                    ProgressView()
                }
                Text(tagVM.progressMessage ?? "Đang xử lý...")
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .background(Color(.systemBackground))
            .cornerRadius(14)
            .shadow(radius: 12)
        }
    }

    // MARK: - Actions

    private func openEmbeddedLrcEditor() {
        let track = tagVM.primaryTrack
        embeddedLrcVM.loadEmbeddedLyrics(
            tagVM.draftFields.lyrics,
            trackTitle: tagVM.draftFields.title.isEmpty ? track?.originalTags.title : tagVM.draftFields.title,
            artist: tagVM.draftFields.artist.isEmpty ? track?.originalTags.artist : tagVM.draftFields.artist,
            album: tagVM.draftFields.album.isEmpty ? track?.originalTags.album : tagVM.draftFields.album,
            fileName: track?.fileName
        )

        if let audioURL = track?.url {
            Task {
                if audioPlayer.trackInfo?.url != audioURL {
                    await audioPlayer.loadAudio(from: audioURL)
                }
            }
        }

        activeCover = .embeddedLrc
    }

    private func requestOrPerform(_ action: PendingDiscardAction) {
        if tagVM.hasUnsavedChanges {
            pendingDiscardAction = action
            isShowingDiscardConfirm = true
        } else {
            performDiscardAction(action)
        }
    }

    private func performDiscardAction(_ action: PendingDiscardAction) {
        switch action {
        case .openSingleAudio:
            activeSheet = .pickSingleAudio
        case .openBatchAudio:
            activeSheet = .pickBatchAudio
        case .closeTracks:
            audioPlayer.stopAndRelease()
            tagVM.clearAllTracks()
        }
    }
}
