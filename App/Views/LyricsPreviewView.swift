import LrcCore
import SwiftUI

/// Real-time synchronized lyrics preview mirroring Musicolet's `LyricsView`:
/// - Merges identical timestamps (bilingual lyrics support)
/// - Auto-scrolls active line to vertical center
/// - Tap a line to seek directly to it
/// - Optional A-B Repeat selection mode matching `LyricsView.getABRepeatTimesArrayMs`
struct LyricsPreviewView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @ObservedObject var audioPlayer: AudioPlayerController

    private var previewIndex: LyricsIndex {
        viewModel.buildPreviewIndex()
    }

    var body: some View {
        let index = previewIndex
        let activeIdx = audioPlayer.isLoaded ? index.activeLineIndex(at: audioPlayer.currentTimeMs) : nil

        VStack(spacing: 0) {
            // Top bar for A-B Repeat selection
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
                        Label("Chọn dòng lặp A-B", systemImage: "repeat")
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
                                viewModel.showBanner("Vui lòng chọn ít nhất 1 dòng có mốc thời gian hợp lệ")
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemBackground))

            if index.lines.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 40))
                        .foregroundColor(.secondary)
                    Text("Chưa có lời để xem trước")
                        .font(.headline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            ForEach(Array(index.lines.enumerated()), id: \.offset) { idx, line in
                                let isActive = activeIdx == idx
                                let isSelected = viewModel.selectedPreviewIndices.contains(idx)

                                Button {
                                    if viewModel.isABSelectionMode {
                                        if isSelected {
                                            viewModel.selectedPreviewIndices.remove(idx)
                                        } else {
                                            viewModel.selectedPreviewIndices.insert(idx)
                                        }
                                    } else if line.isTimed && audioPlayer.isLoaded {
                                        audioPlayer.seek(toMs: line.timeMs)
                                    }
                                } label: {
                                    Text(line.text.isEmpty ? " " : line.text)
                                        .font(isActive ? .title3.weight(.bold) : .body)
                                        .foregroundColor(
                                            isActive
                                                ? .accentColor
                                                : (line.isTimed ? .primary.opacity(0.65) : .secondary.opacity(0.6))
                                        )
                                        .multilineTextAlignment(.center)
                                        .frame(maxWidth: .infinity)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 10)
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
                                .id(idx)
                            }
                        }
                        .padding(.vertical, 60)
                        .padding(.horizontal, 12)
                    }
                    .onChange(of: activeIdx) { newIdx in
                        guard let newIdx, !viewModel.isABSelectionMode else { return }
                        withAnimation(.easeInOut(duration: 0.3)) {
                            proxy.scrollTo(newIdx, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
