import LrcCore
import SwiftUI

/// Real-time synchronized lyrics preview optimized for 60fps scrolling:
/// - Uses cached `viewModel.cachedPreviewIndex` (zero regex parsing during playback).
/// - Updates `activeIdx` ONLY when the active line actually changes via `.onReceive`.
struct LyricsPreviewView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController

    @State private var activeIdx: Int? = nil

    var body: some View {
        let index = viewModel.cachedPreviewIndex

        VStack(spacing: 0) {
            abRepeatBar(index: index)

            if index.lines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 38))
                        .foregroundColor(.secondary)
                    Text("Chưa có lời để xem trước")
                        .font(.headline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(Array(index.lines.enumerated()), id: \.offset) { idx, line in
                                PreviewLyricRow(
                                    text: line.text,
                                    isTimed: line.isTimed,
                                    isActive: activeIdx == idx,
                                    isSelected: viewModel.selectedPreviewIndices.contains(idx),
                                    onTap: {
                                        if viewModel.isABSelectionMode {
                                            if viewModel.selectedPreviewIndices.contains(idx) {
                                                viewModel.selectedPreviewIndices.remove(idx)
                                            } else {
                                                viewModel.selectedPreviewIndices.insert(idx)
                                            }
                                        } else if line.isTimed && audioPlayer.isLoaded {
                                            audioPlayer.seek(toMs: line.timeMs)
                                        }
                                    }
                                )
                                .equatable()
                                .id(idx)
                            }
                        }
                        .padding(.vertical, 52)
                        .padding(.horizontal, 12)
                    }
                    .onChange(of: activeIdx) { newIdx in
                        guard let newIdx, !viewModel.isABSelectionMode else { return }
                        withAnimation(.easeInOut(duration: 0.28)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
        .onAppear {
            refreshActiveIdx(at: audioPlayer.currentTimeMs)
        }
        .onChange(of: viewModel.linesVersion) { _ in
            refreshActiveIdx(at: audioPlayer.currentTimeMs)
        }
        .onReceive(audioPlayer.playbackClock.$currentTimeMs) { ms in
            refreshActiveIdx(at: ms)
        }
    }

    private func abRepeatBar(index: LyricsIndex) -> some View {
        HStack {
            if let loop = audioPlayer.abLoopRange {
                HStack(spacing: 6) {
                    Image(systemName: "repeat")
                        .foregroundColor(.accentColor)
                    Text("A-B: \(LrcTimeCodec.formatTime(ms: loop.startMs, isHourLong: audioPlayer.isHourLong)) → \(LrcTimeCodec.formatTime(ms: loop.endMs, isHourLong: audioPlayer.isHourLong))")
                        .font(.caption.monospacedDigit().weight(.semibold))
                }
                Spacer()
                Button("Tắt lặp") {
                    audioPlayer.setABLoop(nil)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
            } else {
                Toggle(isOn: $viewModel.isABSelectionMode) {
                    Label("Lặp A-B", systemImage: "repeat")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .onChange(of: viewModel.isABSelectionMode) { enabled in
                    if !enabled {
                        viewModel.selectedPreviewIndices.removeAll()
                    }
                }

                Spacer()

                if viewModel.isABSelectionMode && !viewModel.selectedPreviewIndices.isEmpty {
                    Button("Bật A-B (\(viewModel.selectedPreviewIndices.count))") {
                        if let range = index.abRepeatRange(
                            selectedIndices: viewModel.selectedPreviewIndices,
                            durationMs: audioPlayer.durationMs
                        ) {
                            audioPlayer.setABLoop(range)
                            viewModel.isABSelectionMode = false
                            viewModel.selectedPreviewIndices.removeAll()
                        } else {
                            viewModel.showBanner("Chọn ít nhất 1 dòng có mốc thời gian hợp lệ")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    private func refreshActiveIdx(at ms: Int64) {
        let next: Int? = audioPlayer.isLoaded
            ? viewModel.cachedPreviewIndex.activeLineIndex(at: ms)
            : nil
        if next != activeIdx {
            activeIdx = next
        }
    }
}

private struct PreviewLyricRow: View, Equatable {
    let text: String
    let isTimed: Bool
    let isActive: Bool
    let isSelected: Bool
    let onTap: () -> Void

    static func == (lhs: PreviewLyricRow, rhs: PreviewLyricRow) -> Bool {
        lhs.text == rhs.text
            && lhs.isTimed == rhs.isTimed
            && lhs.isActive == rhs.isActive
            && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        Button(action: onTap) {
            Text(text.isEmpty ? " " : text)
                .font(isActive ? .title3.weight(.bold) : .body)
                .foregroundColor(
                    isActive
                        ? .accentColor
                        : (isTimed ? .primary.opacity(0.65) : .secondary.opacity(0.6))
                )
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            isSelected
                                ? Color.accentColor.opacity(0.22)
                                : (isActive ? Color.accentColor.opacity(0.10) : Color.clear)
                        )
                )
        }
        .buttonStyle(.plain)
    }
}
