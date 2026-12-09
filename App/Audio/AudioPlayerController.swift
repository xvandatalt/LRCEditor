import AVFoundation
import Foundation
import LrcCore
import UIKit

/// Metadata extracted from a loaded audio file via `AVAsset`.
struct LoadedTrackInfo: Equatable {
    let url: URL
    let fileName: String
    let baseName: String
    var title: String?
    var artist: String?
    var album: String?
}

/// Isolated high-frequency playback clock (updates ~4x/sec while playing).
/// Keeping `currentTimeMs` out of `AudioPlayerController` prevents full-tree
/// SwiftUI re-renders of TagEditorRootView, EditorRootView, and open sheets while playing.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var currentTimeMs: Int64 = 0
    @Published var isScrubbing: Bool = false
}

/// Manages offline audio playback, 250ms clock ticks, A-B Repeat looping,
/// playback speed, AVAudioSession interruptions, and screen keep-awake.
/// Only publishes LOW-FREQUENCY state changes (play/pause/load/rate/loop/error).
@MainActor
final class AudioPlayerController: ObservableObject {
    @Published private(set) var trackInfo: LoadedTrackInfo?
    @Published private(set) var isLoaded: Bool = false
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var durationMs: Int64 = 0
    @Published private(set) var playbackRate: Float = 1.0
    @Published var abLoopRange: (startMs: Int64, endMs: Int64)? = nil
    @Published var errorMessage: String? = nil

    /// Dedicated high-frequency clock observed ONLY by leaf scrubber/active-line views.
    let playbackClock = PlaybackClock()

    var currentTimeMs: Int64 {
        playbackClock.currentTimeMs
    }

    var isHourLong: Bool {
        durationMs >= LrcTimeCodec.hourThresholdMs
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var securityScopedURL: URL?

    init() {
        setupInterruptionObserver()
    }

    func loadAudio(from url: URL) async {
        stopAndRelease()
        errorMessage = nil

        let accessed = url.startAccessingSecurityScopedResource()
        if accessed {
            securityScopedURL = url
        }

        do {
            try configureAudioSession()
            let asset = AVURLAsset(url: url)
            let loadedDuration = try await asset.load(.duration)
            let seconds = CMTimeGetSeconds(loadedDuration)
            let computedDurationMs: Int64 = seconds.isFinite && seconds > 0
                ? Int64((seconds * 1000.0).rounded())
                : 0

            var info = LoadedTrackInfo(
                url: url,
                fileName: url.lastPathComponent,
                baseName: url.deletingPathExtension().lastPathComponent
            )

            if let commonMetadata = try? await asset.load(.commonMetadata) {
                for item in commonMetadata {
                    guard let key = item.commonKey else { continue }
                    let val: String?
                    if #available(iOS 16.0, *) {
                        val = try? await item.load(.stringValue)
                    } else {
                        val = item.stringValue
                    }
                    switch key {
                    case .commonKeyTitle:
                        if info.title == nil { info.title = val }
                    case .commonKeyArtist:
                        if info.artist == nil { info.artist = val }
                    case .commonKeyAlbumName:
                        if info.album == nil { info.album = val }
                    default:
                        break
                    }
                }
            }

            let playerItem = AVPlayerItem(asset: asset)
            let avPlayer = AVPlayer(playerItem: playerItem)
            avPlayer.automaticallyWaitsToMinimizeStalling = false

            self.player = avPlayer
            self.trackInfo = info
            self.durationMs = computedDurationMs
            self.playbackClock.currentTimeMs = 0
            self.playbackClock.isScrubbing = false
            self.isLoaded = true
            self.isPlaying = false

            attachObservers(to: avPlayer, item: playerItem)
        } catch {
            releaseSecurityScope()
            self.errorMessage = "Không thể mở tệp âm thanh: \(error.localizedDescription)"
        }
    }

    func play() {
        guard let player, isLoaded else { return }
        do {
            try configureAudioSession()
        } catch {
            // Continue attempting playback even if session reactivation fails
        }
        player.play()
        player.rate = playbackRate
        isPlaying = true
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func pause() {
        player?.pause()
        isPlaying = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func seek(toMs targetMs: Int64) {
        guard let player, isLoaded else { return }
        let clamped: Int64
        if durationMs > 0 {
            clamped = max(0, min(targetMs, durationMs))
        } else {
            clamped = max(0, targetMs)
        }
        let cmTime = CMTime(value: clamped, timescale: 1000)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        playbackClock.currentTimeMs = clamped
    }

    func rewind(seconds: Int) {
        seek(toMs: playbackClock.currentTimeMs - Int64(seconds) * 1000)
    }

    func forward(seconds: Int) {
        seek(toMs: playbackClock.currentTimeMs + Int64(seconds) * 1000)
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.rate = rate
        }
    }

    func setABLoop(_ range: (startMs: Int64, endMs: Int64)?) {
        abLoopRange = range
        if let range {
            seek(toMs: range.startMs)
            if !isPlaying {
                play()
            }
        }
    }

    /// Reads the live player position directly in milliseconds for exact stamping.
    func exactCurrentTimeMs() -> Int64 {
        guard let player, isLoaded else { return playbackClock.currentTimeMs }
        let secs = CMTimeGetSeconds(player.currentTime())
        guard secs.isFinite && secs >= 0 else { return playbackClock.currentTimeMs }
        return Int64((secs * 1000.0).rounded())
    }

    func stopAndRelease() {
        pause()
        if let token = timeObserver, let player {
            player.removeTimeObserver(token)
        }
        timeObserver = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
        endObserver = nil
        player = nil
        isLoaded = false
        playbackClock.currentTimeMs = 0
        playbackClock.isScrubbing = false
        durationMs = 0
        abLoopRange = nil
        trackInfo = nil
        releaseSecurityScope()
    }

    private func configureAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default)
        try session.setActive(true)
    }

    private func attachObservers(to avPlayer: AVPlayer, item: AVPlayerItem) {
        // 250ms periodic poll dispatched directly on main queue (no Task hop per tick)
        let interval = CMTime(value: 250, timescale: 1000)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let secs = CMTimeGetSeconds(time)
                guard secs.isFinite && secs >= 0 else { return }
                let ms = Int64((secs * 1000.0).rounded())

                if !self.playbackClock.isScrubbing && self.playbackClock.currentTimeMs != ms {
                    self.playbackClock.currentTimeMs = ms
                }

                if let loop = self.abLoopRange, self.isPlaying, ms >= loop.endMs {
                    self.seek(toMs: loop.startMs)
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let loop = self.abLoopRange {
                    self.seek(toMs: loop.startMs)
                    self.play()
                } else {
                    self.pause()
                    self.seek(toMs: 0)
                }
            }
        }
    }

    private func setupInterruptionObserver() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let info = notification.userInfo,
                  let typeRaw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            if type == .began {
                MainActor.assumeIsolated {
                    self?.pause()
                }
            }
        }
    }

    private func releaseSecurityScope() {
        if let url = securityScopedURL {
            url.stopAccessingSecurityScopedResource()
            securityScopedURL = nil
        }
    }
}
