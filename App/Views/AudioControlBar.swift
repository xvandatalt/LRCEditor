import LrcCore
import SwiftUI

/// Bottom audio transport dock mirroring Musicolet's `slider`, `iv_play`, `iv_rewind`,
/// `iv_forward`, and `tv_currentPos` + playback speed menu.
struct AudioControlBar: View {
    @ObservedObject var audioPlayer: AudioPlayerController
    let skipSeconds: Int
    let onPickAudio: () -> Void

    @State private var scrubValueMs: Double = 0

    private let availableRates: [Float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    private var displayedTimeMs: Int64 {
        audioPlayer.isScrubbing ? Int64(scrubValueMs) : audioPlayer.currentTimeMs
    }

    var body: some View {
        VStack(spacing: 6) {
            if !audioPlayer.isLoaded {
                HStack {
                    Text("Chưa chọn tệp âm thanh")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Chọn nhạc", action: onPickAudio)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(.vertical, 8)
            } else {
                // Seek slider
                Slider(
                    value: Binding(
                        get: {
                            audioPlayer.isScrubbing
                                ? scrubValueMs
                                : Double(audioPlayer.currentTimeMs)
                        },
                        set: { newVal in
                            scrubValueMs = newVal
                        }
                    ),
                    in: 0...max(1, Double(audioPlayer.durationMs)),
                    onEditingChanged: { editing in
                        audioPlayer.isScrubbing = editing
                        if editing {
                            scrubValueMs = Double(audioPlayer.currentTimeMs)
                        } else {
                            audioPlayer.seek(toMs: Int64(scrubValueMs))
                        }
                    }
                )
                .tint(.accentColor)

                HStack(spacing: 14) {
                    // Play / Pause
                    Button {
                        audioPlayer.togglePlayPause()
                    } label: {
                        Image(systemName: audioPlayer.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3)
                            .frame(width: 40, height: 36)
                    }
                    .buttonStyle(.borderedProminent)

                    // Rewind
                    Button {
                        audioPlayer.rewind(seconds: skipSeconds)
                    } label: {
                        Image(systemName: "gobackward")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Lùi \(skipSeconds) giây")

                    // Forward
                    Button {
                        audioPlayer.forward(seconds: skipSeconds)
                    } label: {
                        Image(systemName: "goforward")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Tua tới \(skipSeconds) giây")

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
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemBackground))
                            .clipShape(Capsule())
                    }

                    Spacer()

                    // Current position / total duration
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(LrcTimeCodec.formatTime(ms: displayedTimeMs, isHourLong: audioPlayer.isHourLong))
                            .font(.system(.subheadline, design: .monospaced).weight(.bold))
                        Text(LrcTimeCodec.formatTime(ms: audioPlayer.durationMs, isHourLong: audioPlayer.isHourLong))
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private func formatRate(_ rate: Float) -> String {
        if rate == floor(rate) {
            return String(format: "%.0fx", rate)
        }
        return String(format: "%.2gx", rate)
    }
}
