import SwiftUI

@main
struct LRCEditorApp: App {
    @StateObject private var viewModel = LrcEditorViewModel()
    @StateObject private var audioPlayer = AudioPlayerController()

    var body: some Scene {
        WindowGroup {
            EditorRootView(viewModel: viewModel, audioPlayer: audioPlayer)
                .onOpenURL { url in
                    let ext = url.pathExtension.lowercased()
                    if ext == "lrc" || ext == "txt" {
                        viewModel.importLyricsFile(from: url)
                    } else {
                        Task {
                            await audioPlayer.loadAudio(from: url)
                            if let track = audioPlayer.trackInfo {
                                viewModel.prefillMetadataIfEmpty(from: track)
                            }
                        }
                    }
                }
        }
    }
}
