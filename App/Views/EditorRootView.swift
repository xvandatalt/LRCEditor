import LrcCore
import SwiftUI
import UniformTypeIdentifiers

struct EditorRootView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController
    var embeddedTrackName: String? = nil
    var onApplyEmbeddedLyrics: ((String) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    private var isEmbeddedMode: Bool {
        onApplyEmbeddedLyrics != nil
    }

    private enum ActiveEditorSheet: Identifiable {
        case pickAudio
        case pickLyrics
        case searchLrcLib
        case settings
        case editLine(Int)

        var id: String {
            switch self {
            case .pickAudio: return "pickAudio"
            case .pickLyrics: return "pickLyrics"
            case .searchLrcLib: return "searchLrcLib"
            case .settings: return "settings"
            case .editLine(let idx): return "editLine_\(idx)"
            }
        }
    }

    @State private var activeSheet: ActiveEditorSheet? = nil
    @State private var isShowingExporter = false
    @State private var exportDocument = LrcTextDocument()

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Mode toggle (Simple | Synced | Preview)
                Picker(
                    "Chế độ",
                    selection: Binding(
                        get: { viewModel.mode },
                        set: { newMode in
                            if newMode == .simple {
                                audioPlayer.pause()
                            }
                            viewModel.switchMode(to: newMode)
                        }
                    )
                ) {
                    ForEach(EditorMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)
                .padding(.bottom, 6)

                // Track / File status bar
                fileStatusBar

                if let banner = viewModel.statusBanner ?? audioPlayer.errorMessage {
                    Text(banner)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(audioPlayer.errorMessage != nil ? Color.red.opacity(0.88) : Color.accentColor)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                Divider()

                // Main content per mode
                Group {
                    switch viewModel.mode {
                    case .simple:
                        SimpleLyricsView(
                            viewModel: viewModel,
                            onImportLyrics: {
                                activeSheet = .pickLyrics
                            },
                            onSearchLrcLib: {
                                activeSheet = .searchLrcLib
                            }
                        )
                    case .synced:
                        SyncedLyricsListView(
                            viewModel: viewModel,
                            audioPlayer: audioPlayer,
                            onEditLine: { idx in
                                activeSheet = .editLine(idx)
                            }
                        )
                    case .preview:
                        LyricsPreviewView(
                            viewModel: viewModel,
                            audioPlayer: audioPlayer
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Audio control bar visible in Synced & Preview modes (like Musicolet's group_syncedLrc)
                if viewModel.mode != .simple {
                    Divider()
                    AudioControlBar(
                        audioPlayer: audioPlayer,
                        skipSeconds: viewModel.skipIntervalSeconds,
                        onPickAudio: {
                            activeSheet = .pickAudio
                        }
                    )
                }
            }
            .navigationTitle(isEmbeddedMode ? "Sửa lời nhúng (LRC)" : "Trình sửa .LRC")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarLeading) {
                    if let onDismiss {
                        Button(isEmbeddedMode ? "Hủy" : "Đóng") {
                            audioPlayer.pause()
                            onDismiss()
                        }
                    }

                    Menu {
                        if !isEmbeddedMode {
                            Button {
                                activeSheet = .pickAudio
                            } label: {
                                Label("Mở tệp nhạc (MP3/M4A/FLAC/WAV)", systemImage: "music.note")
                            }
                        }

                        Button {
                            activeSheet = .pickLyrics
                        } label: {
                            Label("Nhập từ tệp .LRC / .TXT", systemImage: "doc.text")
                        }

                        Button {
                            activeSheet = .searchLrcLib
                        } label: {
                            Label("Tìm & tải lời từ LRCLIB", systemImage: "magnifyingglass")
                        }

                        if isEmbeddedMode {
                            Button {
                                exportDocument = LrcTextDocument(text: viewModel.exportString())
                                isShowingExporter = true
                            } label: {
                                Label("Xuất thêm tệp .LRC rời", systemImage: "square.and.arrow.up")
                            }
                        }

                        Divider()

                        if viewModel.mode == .synced {
                            Button {
                                viewModel.sortLinesByTimestamp()
                            } label: {
                                Label("Sắp xếp theo thời gian", systemImage: "arrow.up.arrow.down")
                            }

                            Button(role: .destructive) {
                                viewModel.clearAllTimestamps()
                            } label: {
                                Label("Xóa toàn bộ timestamp", systemImage: "xmark.circle")
                            }
                        }

                        Button {
                            activeSheet = .settings
                        } label: {
                            Label("Cài đặt & Metadata", systemImage: "slider.horizontal.3")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }

                    if viewModel.mode == .synced {
                        Button {
                            viewModel.undo()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                        }
                        .disabled(!viewModel.canUndo)

                        Button {
                            viewModel.redo()
                        } label: {
                            Image(systemName: "arrow.uturn.forward")
                        }
                        .disabled(!viewModel.canRedo)
                    }
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        activeSheet = .searchLrcLib
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }

                    Button {
                        activeSheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                    }

                    if let onApplyEmbeddedLyrics {
                        Button {
                            audioPlayer.pause()
                            onApplyEmbeddedLyrics(viewModel.exportString())
                        } label: {
                            Text("Áp dụng")
                                .font(.body.weight(.semibold))
                        }
                    } else {
                        Button {
                            exportDocument = LrcTextDocument(text: viewModel.exportString())
                            isShowingExporter = true
                        } label: {
                            Label("Lưu", systemImage: "square.and.arrow.down")
                        }
                        .font(.body.weight(.semibold))
                    }
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .pickAudio:
                    DocumentOpenPicker(
                        contentTypes: UTType.supportedAudioPickerTypes,
                        allowsMultipleSelection: false,
                        asCopy: true,
                        onPicked: { urls in
                            activeSheet = nil
                            guard let url = urls.first else { return }
                            Task {
                                await audioPlayer.loadAudio(from: url)
                                if let track = audioPlayer.trackInfo {
                                    viewModel.prefillMetadataIfEmpty(from: track)
                                    viewModel.showBanner("Đã tải: \(track.fileName)")
                                }
                            }
                        },
                        onCancel: {
                            activeSheet = nil
                        }
                    )
                    .ignoresSafeArea()

                case .pickLyrics:
                    DocumentOpenPicker(
                        contentTypes: UTType.supportedLyricsPickerTypes,
                        allowsMultipleSelection: false,
                        asCopy: true,
                        onPicked: { urls in
                            activeSheet = nil
                            guard let url = urls.first else { return }
                            viewModel.importLyricsFile(from: url)
                        },
                        onCancel: {
                            activeSheet = nil
                        }
                    )
                    .ignoresSafeArea()

                case .searchLrcLib:
                    makeLrcLibSearchSheet()

                case .settings:
                    EditorSettingsSheet(viewModel: viewModel)

                case .editLine(let idx):
                    if viewModel.lines.indices.contains(idx) {
                        LineEditSheet(
                            line: viewModel.lines[idx],
                            isHourLong: audioPlayer.isHourLong,
                            maxDurationMs: audioPlayer.durationMs > 0 ? audioPlayer.durationMs : nil,
                            onSave: { timeText, bodyText in
                                let err = viewModel.updateLine(at: idx, timeText: timeText, bodyText: bodyText)
                                if err == nil {
                                    activeSheet = nil
                                }
                                return err
                            },
                            onRemove: {
                                viewModel.removeLine(at: idx)
                                activeSheet = nil
                            }
                        )
                    }
                }
            }
            .fileExporter(
                isPresented: $isShowingExporter,
                document: exportDocument,
                contentType: .lrcLyrics,
                defaultFilename: viewModel.suggestedExportFileName(audioBaseName: audioPlayer.trackInfo?.baseName)
            ) { result in
                switch result {
                case .success(let url):
                    viewModel.currentFileName = url.lastPathComponent
                    viewModel.showBanner("Đã lưu \(url.lastPathComponent)")
                case .failure(let error):
                    viewModel.showBanner("Lỗi lưu tệp: \(error.localizedDescription)")
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func makeLrcLibSearchSheet() -> some View {
        let metaTitle = (viewModel.metadata.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let trackTitle = (audioPlayer.trackInfo?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let initTitle = !metaTitle.isEmpty
            ? metaTitle
            : (!trackTitle.isEmpty ? trackTitle : (audioPlayer.trackInfo?.baseName ?? ""))

        let metaArtist = (viewModel.metadata.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let initArtist = !metaArtist.isEmpty ? metaArtist : (audioPlayer.trackInfo?.artist ?? "")

        let metaAlbum = (viewModel.metadata.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let initAlbum = !metaAlbum.isEmpty ? metaAlbum : (audioPlayer.trackInfo?.album ?? "")

        let durationSecs: Double? = audioPlayer.durationMs > 0
            ? Double(audioPlayer.durationMs) / 1000.0
            : nil

        return LrcLibSearchSheet(
            initialTrackName: initTitle,
            initialArtistName: initArtist,
            initialAlbumName: initAlbum,
            targetDurationSeconds: durationSecs,
            onSelectLyrics: { lyrics, isSynced, sourceTrack in
                activeSheet = nil
                viewModel.loadRawLyricsText(
                    lyrics,
                    fileName: viewModel.currentFileName,
                    autoSelectMode: true
                )
                let kind = isSynced ? "LRC đồng bộ" : "lời thô"
                viewModel.showBanner("Đã tải \(kind) từ LRCLIB (\(sourceTrack.displayTrackName))")
            },
            onDismiss: {
                activeSheet = nil
            }
        )
    }

    private var fileStatusBar: some View {
        HStack(spacing: 10) {
            if isEmbeddedMode {
                HStack(spacing: 5) {
                    Image(systemName: "music.note")
                        .foregroundColor(.accentColor)
                    Text(embeddedTrackName ?? audioPlayer.trackInfo?.fileName ?? "Bài hát đang sửa")
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(.secondarySystemBackground))
                .clipShape(Capsule())
            } else {
                Button {
                    activeSheet = .pickAudio
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: audioPlayer.isLoaded ? "music.note" : "plus.circle")
                        Text(audioPlayer.trackInfo?.fileName ?? "Chọn tệp nhạc")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(Capsule())
                }
            }

            Spacer()

            if isEmbeddedMode {
                Text("\(viewModel.lines.count) dòng")
                    .font(.caption)
                    .foregroundColor(.secondary)
            } else if let lrcName = viewModel.currentFileName {
                Label(lrcName, systemImage: "doc.text")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            } else {
                Text("\(viewModel.lines.count) dòng")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }
}
