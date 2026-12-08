import LrcCore
import SwiftUI
import UIKit

/// Line-by-line timestamping view mirroring Musicolet's `rv_lrcLines`, `y8.c`, and `y8.d`:
/// - Left pill button: `"Now"` (untimed) or formatted timestamp (timed). Tap stamps current
///   player time (with `-250ms` reaction compensation while playing) and auto-scrolls to next non-blank line.
/// - Long-press timestamp or tap lyric text opens `LineEditSheet`.
/// - Right play icon seeks audio player directly to that line's timestamp.
struct SyncedLyricsListView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController
    let onEditLine: (Int) -> Void

    private var activeIndex: Int? {
        guard audioPlayer.isLoaded else { return nil }
        return LyricsIndex(lines: viewModel.lines).activeLineIndex(at: audioPlayer.currentTimeMs)
    }

    var body: some View {
        if viewModel.lines.isEmpty {
            VStack(spacing: 14) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 42))
                    .foregroundColor(.secondary)
                Text("Chưa có dòng lời nào")
                    .font(.headline)
                Text("Hãy dán lời bài hát ở tab Thô (Simple) hoặc thêm dòng mới bên dưới.")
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
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(viewModel.lines.enumerated()), id: \.element.id) { index, line in
                            LyricLineRowCard(
                                line: line,
                                isActive: activeIndex == index,
                                isHourLong: audioPlayer.isHourLong,
                                canStamp: audioPlayer.isLoaded,
                                onStamp: {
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
                                        withAnimation(.easeInOut(duration: 0.25)) {
                                            proxy.scrollTo(nextID, anchor: .center)
                                        }
                                    }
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
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
            }
        }
    }
}

private struct LyricLineRowCard: View {
    let line: LrcLine
    let isActive: Bool
    let isHourLong: Bool
    let canStamp: Bool
    let onStamp: () -> Void
    let onEdit: () -> Void
    let onSeek: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            // Left: Now / Timestamp button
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
                .frame(width: 78)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.45).onEnded { _ in
                    onEdit()
                }
            )
            .opacity(canStamp || line.isTimed ? 1.0 : 0.6)

            Divider()
                .padding(.vertical, 8)

            // Center: Lyric text (tap to edit)
            Button(action: onEdit) {
                Text(line.text.isEmpty ? " " : line.text)
                    .font(.body.weight(isActive ? .semibold : .regular))
                    .foregroundColor(line.isBlank ? .secondary : (isActive ? .accentColor : .primary))
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Right: Seek/Play button (visible only for timed lines, matching listitem_lyrics_line.xml)
            if line.isTimed {
                Button(action: onSeek) {
                    Image(systemName: "play.fill")
                        .font(.caption)
                        .foregroundColor(.accentColor)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(minHeight: 54)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isActive ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isActive ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
        )
    }
}
