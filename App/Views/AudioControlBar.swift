import LrcCore
import SwiftUI

/// Compact bottom audio transport dock.
/// Only observes low-frequency player state (play/pause/load/rate);
/// the 250ms playback clock is isolated inside `PlaybackScrubberRow`.
struct AudioControlBar: View {
    @ObservedObject var audioPlayer: AudioPlayerController
    let skipSeconds: Int
    let onPickAudio: () -> Void

    private let availableRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    var body: some View {
        VStack(spacing: 4) {
            if !audioPlayer.isLoaded {
                HStack {
                    Text("Chưa có tệp âm thanh")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Chọn nhạc", action: onPickAudio)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.vertical, 6)
            } else {
                // Isolated high-frequency leaf view (only Slider + time label re-render at 4Hz)
                PlaybackScrubberRow(
                    clock: audioPlayer.playbackClock,
                    durationMs: audioPlayer.durationMs,
                    isHourLong: audioPlayer.isHourLong,
                    onSeek: { ms in
                        audioPlayer.seek(toMs: ms)
                    }
                )

                HStack(spacing: 10) {
                    // Play / Pause
                    Button {
                        audioPlayer.togglePlayPause()
                    } label: {
                        Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 42, height: 32)
                    }
                    .buttonStyle(.borderedProminent)

                    // Rewind
                    Button {
                        audioPlayer.rewind(seconds: skipSeconds)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "gobackward")
                            Text("\(skipSeconds)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                        }
                        .frame(height: 32)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Lùi \(skipSeconds) giây")

                    // Forward
                    Button {
                        audioPlayer.forward(seconds: skipSeconds)
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(skipSeconds)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                            Image(systemName: "goforward")
                        }
                        .frame(height: 32)
                        .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Tua tới \(skipSeconds) giây")

                    Spacer()

                    // Playback speed picker
                    Menu {
                        ForEach(availableRates, id: \.self) { rate in
                            Button {
                                audioPlayer.setRate(rate)
                            } label: {
                                if audioPlayer.playbackRate == rate {
                                    Label(formatRate(rate), systemImage: "checkmark")
                                } else {
                                    Text(formatRate(rate))
                                }
                            }
                        }
                    } label: {
                        Text(formatRate(audioPlayer.playbackRate))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemBackground))
    }

    private func formatRate(_ rate: Float) -> String {
        if rate == floor(rate) {
            return String(format: "%.0fx", rate)
        }
        return String(format: "%.2gx", rate)
    }
}

/// Dedicated leaf view observing ONLY `PlaybackClock` so 250ms ticks never re-render parent screens.
private struct PlaybackScrubberRow: View {
    @ObservedObject var clock: PlaybackClock
    let durationMs: Int64
    let isHourLong: Bool
    let onSeek: (Int64) -> Void

    @State private var scrubValueMs: Double = 0

    private var displayedTimeMs: Int64 {
        clock.isScrubbing ? Int64(scrubValueMs) : clock.currentTimeMs
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(LrcTimeCodec.formatTime(ms: displayedTimeMs, isHourLong: isHourLong))
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundColor(.primary)
                .frame(minWidth: 58, alignment: .leading)

            Slider(
                value: Binding(
                    get: {
                        clock.isScrubbing ? scrubValueMs : Double(clock.currentTimeMs)
                    },
                    set: { newVal in
                        scrubValueMs = newVal
                    }
                ),
                in: 0...max(1, Double(durationMs)),
                onEditingChanged: { editing in
                    clock.isScrubbing = editing
                    if editing {
                        scrubValueMs = Double(clock.currentTimeMs)
                    } else {
                        onSeek(Int64(scrubValueMs))
                    }
                }
            )
            .tint(.accentColor)

            Text(LrcTimeCodec.formatTime(ms: durationMs, isHourLong: isHourLong))
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(minWidth: 54, alignment: .trailing)
        }
    }
}
