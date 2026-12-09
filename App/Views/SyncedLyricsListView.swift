import LrcCore
import SwiftUI
import UIKit

/// Line-by-line timestamping view optimized for smooth 60fps editing during active playback:
/// - Does NOT observe `PlaybackClock` in body; listens via `.onReceive` and updates
///   `activeLineIndex` ONLY when the active line actually changes (~once every 3-5s).
/// - Uses cached `viewModel.cachedSyncedIndex` (O(log N) lookup, zero per-tick allocations).
/// - Uses `Equatable` row cards so only the 2 transitioning rows re-render on line advance.
struct SyncedLyricsListView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController
    let onEditLine: (Int) -> Void

    @State private var activeLineIndex: Int? = nil

    var body: some View {
        Group {
            if viewModel.lines.isEmpty {
                emptyStateView
            } else {
                linesScrollView
            }
        }
        .onAppear {
            refreshActiveLine(at: audioPlayer.currentTimeMs)
        }
        .onChange(of: viewModel.linesVersion) { _ in
            refreshActiveLine(at: audioPlayer.currentTimeMs)
        }
        .onReceive(audioPlayer.playbackClock.$currentTimeMs) { ms in
            refreshActiveLine(at: ms)
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 38))
                .foregroundColor(.secondary)
            Text("Chưa có dòng lời nào")
                .font(.headline)
            Text("Dán lời ở tab Thô, tải từ LRCLIB hoặc thêm dòng mới.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                viewModel.addLine()
            } label: {
                Label("Thêm dòng đầu tiên", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var linesScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 7) {
                    ForEach(Array(viewModel.lines.enumerated()), id: \.element.id) { index, line in
                        LyricLineRowCard(
                            line: line,
                            isActive: activeLineIndex == index,
                            isHourLong: audioPlayer.isHourLong,
                            canStamp: audioPlayer.isLoaded,
                            onStamp: {
                                handleStamp(at: index, proxy: proxy)
                            },
                            onEdit: {
                                onEditLine(index)
                            },
                            onSeek: {
                                if line.isTimed && audioPlayer.isLoaded {
                                    audioPlayer.seek(toMs: line.timeMs)
                                }
                            }
                        )
                        .equatable()
                        .id(line.id)
                        .contextMenu {
                            Button {
                                onEditLine(index)
                            } label: {
                                Label("Chỉnh sửa dòng", systemImage: "pencil")
                            }
                            Button {
                                viewModel.addLine(after: index)
                            } label: {
                                Label("Chèn dòng mới bên dưới", systemImage: "plus")
                            }
                            Button(role: .destructive) {
                                viewModel.removeLine(at: index)
                            } label: {
                                Label("Xóa dòng", systemImage: "trash")
                            }
                        }
                    }

                    Button {
                        viewModel.addLine()
                    } label: {
                        Label("Thêm dòng mới", systemImage: "plus.circle")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
    }

    private func handleStamp(at index: Int, proxy: ScrollViewProxy) {
        guard audioPlayer.isLoaded else {
            viewModel.showBanner("Hãy chọn tệp nhạc trước khi gắn mốc thời gian")
            return
        }
        let liveMs = audioPlayer.exactCurrentTimeMs()
        let nextID = viewModel.stampLine(
            at: index,
            playerTimeMs: liveMs,
            isPlaying: audioPlayer.isPlaying
        )
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let nextID {
            withAnimation(.easeInOut(duration: 0.22)) {
                proxy.scrollTo(nextID, anchor: .center)
            }
        }
    }

    private func refreshActiveLine(at ms: Int64) {
        let next: Int? = audioPlayer.isLoaded
            ? viewModel.cachedSyncedIndex.activeLineIndex(at: ms)
            : nil
        if next != activeLineIndex {
            activeLineIndex = next
        }
    }
}

private struct LyricLineRowCard: View, Equatable {
    let line: LrcLine
    let isActive: Bool
    let isHourLong: Bool
    let canStamp: Bool
    let onStamp: () -> Void
    let onEdit: () -> Void
    let onSeek: () -> Void

    static func == (lhs: LyricLineRowCard, rhs: LyricLineRowCard) -> Bool {
        lhs.line == rhs.line
            && lhs.isActive == rhs.isActive
            && lhs.isHourLong == rhs.isHourLong
            && lhs.canStamp == rhs.canStamp
    }

    var body: some View {
        HStack(spacing: 0) {
            // Left: Now / Timestamp stamp button
            Button(action: onStamp) {
                VStack(spacing: 2) {
                    if line.isTimed {
                        Text(LrcTimeCodec.formatTime(ms: line.timeMs, isHourLong: isHourLong))
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundColor(.accentColor)
                    } else {
                        Image(systemName: "timer")
                            .font(.caption)
                        Text("Now")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .foregroundColor(line.isTimed ? .accentColor : .secondary)
                .frame(width: 74)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(canStamp || line.isTimed ? 1.0 : 0.6)

            Divider()
                .padding(.vertical, 8)

            // Center: Lyric text (tap to edit)
            Button(action: onEdit) {
                Text(line.text.isEmpty ? " " : line.text)
                    .font(.subheadline.weight(isActive ? .semibold : .regular))
                    .foregroundColor(line.isBlank ? .secondary : (isActive ? .accentColor : .primary))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Right: Seek/Play button (visible only for timed lines)
            if line.isTimed {
                Button(action: onSeek) {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 48)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isActive ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(isActive ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
        )
    }
}
