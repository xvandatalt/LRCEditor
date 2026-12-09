import LrcCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Main screen of the app: full-featured Tag Editor (porting Musicolet `Tag2Activity`),
/// launching `EditorRootView` on demand when the user chooses to edit embedded LRC lyrics
/// or open a standalone `.lrc` file.
struct TagEditorRootView: View {
    @ObservedObject var tagVM: TagEditorViewModel
    @ObservedObject var standaloneLrcVM: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController
    @Binding var isShowingStandaloneLrc: Bool

    @StateObject private var embeddedLrcVM = LrcEditorViewModel(persistDraftToDefaults: false)

    /// Persisted user preference: open files in-place (`false`, overwrites directly on Save)
    /// vs open as sandbox copy (`true`, works everywhere including Recents / iCloud / Drive & exports on Save).
    @AppStorage("tag_editor_open_as_copy") private var openAsCopyMode: Bool = false

    private enum PendingDiscardAction {
        case openSingleAudio(asCopy: Bool)
        case openBatchAudio(asCopy: Bool)
        case closeTracks
    }

    private enum ActiveSheet: Identifiable {
        case pickSingleAudio(asCopy: Bool)
        case pickBatchAudio(asCopy: Bool)
        case pickArtworkFromFiles
        case pickArtworkFromPhotos
        case batchTrackList
        case exportUpdatedAudio
        case searchLrcLib
        case searchOnlineMetadata(artworkFocus: Bool)

        var id: String {
            switch self {
            case .pickSingleAudio(let copy): return "pickSingle_\(copy)"
            case .pickBatchAudio(let copy): return "pickBatch_\(copy)"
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
            return "Tag & LRC Editor"
        }
        return tagVM.isBatchMode ? "Sửa \(tagVM.tracks.count) bài hát" : "Chỉnh sửa Tag"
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
                    Text("Nếu rời khỏi bây giờ, các chỉnh sửa tag và lời nhúng chưa lưu sẽ bị mất.")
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
        case .pickSingleAudio(let asCopy):
            DocumentOpenPicker(
                contentTypes: UTType.supportedAudioPickerTypes,
                allowsMultipleSelection: false,
                asCopy: asCopy,
                onPicked: { urls in
                    activeSheet = nil
                    guard !urls.isEmpty else { return }
                    Task {
                        await tagVM.loadTracks(urls: urls, isCopiedImport: asCopy)
                    }
                },
                onCancel: {
                    activeSheet = nil
                }
            )
            .ignoresSafeArea()

        case .pickBatchAudio(let asCopy):
            DocumentOpenPicker(
                contentTypes: UTType.supportedAudioPickerTypes,
                allowsMultipleSelection: true,
                asCopy: asCopy,
                onPicked: { urls in
                    activeSheet = nil
                    guard !urls.isEmpty else { return }
                    Task {
                        await tagVM.loadTracks(urls: urls, isCopiedImport: asCopy)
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
                        tagVM.showBanner("Đã lưu tệp tại \(first.lastPathComponent)")
                    } else if exportedURLs.count > 1 {
                        tagVM.showBanner("Đã lưu \(exportedURLs.count) tệp nhạc đã cập nhật")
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
                let kind = isSynced ? "đồng bộ LRC" : "thô"
                tagVM.showBanner("Đã tải lời \(kind) từ LRCLIB (\(sourceTrack.displayTrackName)) — bấm Lưu để ghi vào tệp")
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
                    ? "\(tagVM.tracks.count) bài hát (mẫu: \(tagVM.primaryTrack?.fileName ?? ""))"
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
                    requestOrPerform(.openSingleAudio(asCopy: openAsCopyMode))
                } label: {
                    Label("Mở 1 bài hát khác...", systemImage: "music.note")
                }

                Button {
                    requestOrPerform(.openBatchAudio(asCopy: openAsCopyMode))
                } label: {
                    Label("Mở nhiều bài (Hàng loạt)...", systemImage: "square.stack.3d.up")
                }

                Button {
                    requestOrPerform(.openSingleAudio(asCopy: true))
                } label: {
                    Label("Mở bản sao (iCloud / Drive / Gần đây)...", systemImage: "doc.on.doc")
                }

                if tagVM.isBatchMode {
                    Button {
                        activeSheet = .batchTrackList
                    } label: {
                        Label("Xem danh sách \(tagVM.tracks.count) bài", systemImage: "list.bullet")
                    }
                }

                Button {
                    activeSheet = .searchOnlineMetadata(artworkFocus: false)
                } label: {
                    Label("Tìm ảnh bìa & Metadata online...", systemImage: "magnifyingglass")
                }

                Button {
                    isShowingStandaloneLrc = true
                } label: {
                    Label("Mở trình sửa tệp .LRC rời", systemImage: "doc.text")
                }

                Divider()

                Button {
                    tagVM.revertAllChanges()
                } label: {
                    Label("Hoàn tác tất cả thay đổi", systemImage: "arrow.uturn.backward")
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
        } else {
            Button {
                isShowingStandaloneLrc = true
            } label: {
                Label("LRC rời", systemImage: "doc.text")
            }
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
            .navigationTitle("Danh sách bài hát (\(tagVM.tracks.count))")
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
        Button("Bỏ qua thay đổi", role: .destructive) {
            if let action = pendingDiscardAction {
                pendingDiscardAction = nil
                performDiscardAction(action)
            }
        }
        Button("Ở lại", role: .cancel) {
            pendingDiscardAction = nil
        }
    }

    // MARK: - Welcome / Empty Screen

    private var welcomeView: some View {
        ScrollView {
            VStack(spacing: 20) {
                Spacer(minLength: 20)

                ZStack {
                    Circle()
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 92, height: 92)
                    Image(systemName: "tag.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundColor(.accentColor)
                }

                VStack(spacing: 8) {
                    Text("Tag & LRC Editor")
                        .font(.title2.bold())
                    Text("Chỉnh sửa thẻ thông tin nhạc, ảnh bìa và lời bài hát đồng bộ LRC ngay trên thiết bị (MP3, FLAC, M4A, OGG, OPUS, WAV, AIFF).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                }

                if let err = tagVM.errorBanner {
                    bannerView(text: err, isError: true)
                }

                // File open mode selector (In-place vs Copy for iCloud / Drive / Recents)
                VStack(spacing: 6) {
                    Picker("Chế độ mở tệp", selection: $openAsCopyMode) {
                        Text("Sửa trực tiếp (Trên iPhone)").tag(false)
                        Text("Mở bản sao (iCloud / Drive)").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Text(
                        openAsCopyMode
                            ? "Mở bản sao: luôn chọn được ở mọi thư mục (Gần đây, iCloud, Drive); khi bấm Lưu sẽ chọn nơi xuất tệp."
                            : "Sửa trực tiếp: ghi đè thẳng lên tệp gốc trong mục Trên iPhone (nếu thư mục bị chặn hãy chuyển sang Mở bản sao)."
                    )
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 4)

                VStack(spacing: 10) {
                    Button {
                        activeSheet = .pickSingleAudio(asCopy: openAsCopyMode)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "music.note")
                                .font(.headline)
                            Text("Chọn 1 bài hát (1 chạm mở ngay)")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        activeSheet = .pickBatchAudio(asCopy: openAsCopyMode)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.stack.3d.up")
                                .font(.subheadline.weight(.semibold))
                            Text("Chọn nhiều bài (Sửa hàng loạt)")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        isShowingStandaloneLrc = true
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc.text")
                                .font(.subheadline.weight(.semibold))
                            Text("Mở trình sửa tệp .LRC rời")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 4)

                VStack(alignment: .leading, spacing: 10) {
                    featureRow(
                        icon: "photo",
                        title: "Ảnh bìa chuẩn hóa tự động",
                        detail: "Chuẩn hóa EXIF, tối đa 800×800 px, nén JPEG 90% như Musicolet."
                    )
                    featureRow(
                        icon: "waveform",
                        title: "Sửa lời nhúng LRC theo yêu cầu",
                        detail: "Nạp sẵn bài hát & lời nhúng vào trình gắn timestamp khi bạn bấm sửa lời."
                    )
                    featureRow(
                        icon: "square.stack.3d.up",
                        title: "Chỉnh sửa hàng loạt an toàn",
                        detail: "Chọn nhiều bài để sửa chung Album, Nghệ sĩ hoặc Ảnh bìa mà không ghi đè trường riêng."
                    )
                }
                .padding(16)
                .background(Color(.secondarySystemGroupedBackground))
                .cornerRadius(14)
                .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func featureRow(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundColor(.accentColor)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Tag Editor Form Screen

    private var editorFormView: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let banner = tagVM.statusBanner {
                    bannerView(text: banner, isError: false)
                }
                if let err = tagVM.errorBanner {
                    bannerView(text: err, isError: true)
                }

                // Track header or Batch Mode warning banner
                trackHeaderCard

                // Album Art Card
                albumArtCard

                // Prominent CTA to open LRC Editor on demand
                embeddedLyricsCard

                // 11 Metadata Fields (Musicolet Tag2Activity order)
                metadataFieldsCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var trackHeaderCard: some View {
        Group {
            if tagVM.isBatchMode {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label("Đang chỉnh sửa hàng loạt (\(tagVM.tracks.count) bài)", systemImage: "square.stack.3d.up.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.orange)
                        Spacer()
                        Button("Danh sách") {
                            activeSheet = .batchTrackList
                        }
                        .font(.caption.weight(.semibold))
                    }
                    Text("Các trường có giá trị khác nhau giữa các bài sẽ để trống (\"Không đổi\"). Chỉ những trường bạn nhập giá trị mới được áp dụng cho tất cả bài hát.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.orange.opacity(0.30), lineWidth: 1)
                )
                .cornerRadius(12)
            } else if let track = tagVM.primaryTrack {
                HStack(spacing: 10) {
                    Image(systemName: "music.note")
                        .foregroundColor(.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.fileName)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 8) {
                            Text(track.formatName)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundColor(.accentColor)
                                .cornerRadius(4)
                            if track.isCopiedImport {
                                Text("Bản sao")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.14))
                                    .foregroundColor(.purple)
                                    .cornerRadius(4)
                            }
                            if track.durationMs > 0 {
                                Text(LrcTimeCodec.formatTime(ms: track.durationMs, isHourLong: track.durationMs >= LrcTimeCodec.hourThresholdMs, twoDigitMinutes: true))
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            if tagVM.hasUnsavedChanges {
                                Text("• Chưa lưu")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.orange)
                            }
                        }
                    }
                    Spacer()
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground))
                .cornerRadius(12)
            }
        }
    }

    private var albumArtCard: some View {
        VStack(spacing: 12) {
            ZStack {
                if let artData = tagVM.displayArtworkData, let uiImage = UIImage(data: artData) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 172, height: 172)
                        .clipped()
                        .cornerRadius(14)
                        .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 3)
                } else {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(Color(.tertiarySystemGroupedBackground))
                        .frame(width: 172, height: 172)
                        .overlay(
                            VStack(spacing: 8) {
                                Image(systemName: "music.note")
                                    .font(.system(size: 42))
                                    .foregroundColor(.secondary)
                                Text("Chưa có ảnh bìa")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        )
                }
            }

            HStack(spacing: 10) {
                Menu {
                    Button {
                        activeSheet = .searchOnlineMetadata(artworkFocus: true)
                    } label: {
                        Label("Tìm ảnh bìa online (iTunes / Deezer)", systemImage: "magnifyingglass")
                    }
                    Button {
                        activeSheet = .pickArtworkFromPhotos
                    } label: {
                        Label("Chọn từ Thư viện Ảnh", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        activeSheet = .pickArtworkFromFiles
                    } label: {
                        Label("Chọn tệp ảnh từ Files", systemImage: "folder")
                    }
                } label: {
                    Label("Đổi ảnh", systemImage: "photo")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .cornerRadius(9)
                }

                Button(role: .destructive) {
                    tagVM.removeArtwork()
                } label: {
                    Label("Xóa ảnh", systemImage: "trash")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(tagVM.artworkState == .removed || (!tagVM.hasOriginalArtwork && tagVM.artworkState == .unchanged))

                if tagVM.canRevertArtwork {
                    Button {
                        tagVM.revertArtwork()
                    } label: {
                        Label("Hoàn tác", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let caption = tagVM.artworkStatusCaption {
                Text(caption)
                    .font(.caption)
                    .foregroundColor(tagVM.artworkState == .removed ? .red : .secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private var embeddedLyricsCard: some View {
        VStack(spacing: 0) {
            Button {
                openEmbeddedLrcEditor()
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.accentColor.opacity(0.15))
                            .frame(width: 44, height: 44)
                        Image(systemName: "waveform")
                            .font(.title3.weight(.semibold))
                            .foregroundColor(.accentColor)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Chỉnh sửa Lời bài hát nhúng (LRC)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)

                        HStack(spacing: 6) {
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
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.secondary)
                }
                .padding(14)
            }
            .buttonStyle(.plain)

            Divider()
                .padding(.horizontal, 14)

            Button {
                activeSheet = .searchLrcLib
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                    Text("Tìm & tải lời từ LRCLIB")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("lrclib.net")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .foregroundColor(.accentColor)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .buttonStyle(.plain)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.accentColor.opacity(0.28), lineWidth: 1)
        )
        .cornerRadius(14)
    }

    private var metadataFieldsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Thông tin Metadata")
                    .font(.headline)
                Spacer()
                Button {
                    activeSheet = .searchOnlineMetadata(artworkFocus: false)
                } label: {
                    Label("Tìm online", systemImage: "magnifyingglass")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.accentColor.opacity(0.14))
                        .foregroundColor(.accentColor)
                        .cornerRadius(8)
                }
            }

            tagTextField(
                label: "Tiêu đề (Title)",
                key: .title,
                text: $tagVM.draftFields.title,
                defaultPlaceholder: "Nhập tiêu đề bài hát"
            )
            tagTextField(
                label: "Album",
                key: .album,
                text: $tagVM.draftFields.album,
                defaultPlaceholder: "Nhập tên album"
            )
            tagTextField(
                label: "Nghệ sĩ (Artist)",
                key: .artist,
                text: $tagVM.draftFields.artist,
                defaultPlaceholder: "Nhập tên nghệ sĩ"
            )
            tagTextField(
                label: "Nghệ sĩ Album (Album Artist)",
                key: .albumArtist,
                text: $tagVM.draftFields.albumArtist,
                defaultPlaceholder: "Nhập nghệ sĩ album"
            )
            tagTextField(
                label: "Nhà soạn nhạc (Composer)",
                key: .composer,
                text: $tagVM.draftFields.composer,
                defaultPlaceholder: "Nhập nhà soạn nhạc"
            )
            tagTextField(
                label: "Thể loại (Genre)",
                key: .genre,
                text: $tagVM.draftFields.genre,
                defaultPlaceholder: "Ví dụ: Pop, Ballad, Rock"
            )
            tagTextField(
                label: "Tác giả lời (Lyricist)",
                key: .lyricist,
                text: $tagVM.draftFields.lyricist,
                defaultPlaceholder: "Nhập tác giả lời bài hát"
            )

            // Numeric row: Track No, Disc No, Year
            HStack(spacing: 10) {
                tagTextField(
                    label: "Số bài (Track)",
                    key: .track,
                    text: $tagVM.draftFields.track,
                    defaultPlaceholder: "1",
                    keyboardType: .numbersAndPunctuation
                )
                tagTextField(
                    label: "Số đĩa (Disc)",
                    key: .disc,
                    text: $tagVM.draftFields.disc,
                    defaultPlaceholder: "1",
                    keyboardType: .numbersAndPunctuation
                )
                tagTextField(
                    label: "Năm (Year)",
                    key: .year,
                    text: $tagVM.draftFields.year,
                    defaultPlaceholder: "2026",
                    keyboardType: .numberPad
                )
            }

            // Multiline Comment field (iOS 15.0 safe TextEditor)
            VStack(alignment: .leading, spacing: 5) {
                Text("Ghi chú (Comment)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)

                ZStack(alignment: .topLeading) {
                    if tagVM.draftFields.comment.isEmpty {
                        Text(tagVM.placeholder(for: .comment, defaultPlaceholder: "Nhập ghi chú (hỗ trợ nhiều dòng)..."))
                            .font(.body)
                            .foregroundColor(Color(.placeholderText))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }

                    TextEditor(text: $tagVM.draftFields.comment)
                        .font(.body)
                        .frame(minHeight: 84)
                        .padding(4)
                        .modifier(HideScrollBackgroundIfAvailable())
                }
                .background(Color(.tertiarySystemGroupedBackground))
                .cornerRadius(9)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private func tagTextField(
        label: String,
        key: TagFieldKey,
        text: Binding<String>,
        defaultPlaceholder: String,
        keyboardType: UIKeyboardType = .default
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)

            TextField(
                tagVM.placeholder(for: key, defaultPlaceholder: defaultPlaceholder),
                text: text
            )
            .keyboardType(keyboardType)
            .textInputAutocapitalization(.sentences)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color(.tertiarySystemGroupedBackground))
            .cornerRadius(9)
        }
    }

    private func bannerView(text: String, isError: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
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

            if isError && !openAsCopyMode && tagVM.isEmpty {
                Button {
                    openAsCopyMode = true
                    tagVM.errorBanner = nil
                    activeSheet = .pickSingleAudio(asCopy: true)
                } label: {
                    Text("Thử mở bằng chế độ Bản sao (iCloud / Drive)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.22))
                        .cornerRadius(7)
                }
            }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(isError ? Color.red.opacity(0.90) : Color.accentColor)
        .cornerRadius(10)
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
        case .openSingleAudio(let asCopy):
            activeSheet = .pickSingleAudio(asCopy: asCopy)
        case .openBatchAudio(let asCopy):
            activeSheet = .pickBatchAudio(asCopy: asCopy)
        case .closeTracks:
            audioPlayer.stopAndRelease()
            tagVM.clearAllTracks()
        }
    }
}
