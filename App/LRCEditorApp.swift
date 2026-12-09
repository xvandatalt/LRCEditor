import SwiftUI

@main
struct LRCEditorApp: App {
    @StateObject private var tagViewModel = TagEditorViewModel()
    @StateObject private var standaloneLrcViewModel = LrcEditorViewModel(persistDraftToDefaults: true)
    @StateObject private var audioPlayer = AudioPlayerController()
    @State private var isShowingStandaloneLrc = false

    var body: some Scene {
        WindowGroup {
            TagEditorRootView(
                tagVM: tagViewModel,
                standaloneLrcVM: standaloneLrcViewModel,
                audioPlayer: audioPlayer,
                isShowingStandaloneLrc: $isShowingStandaloneLrc
            )
            .onOpenURL { url in
                let ext = url.pathExtension.lowercased()
                if ext == "lrc" || ext == "txt" {
                    standaloneLrcViewModel.importLyricsFile(from: url)
                    isShowingStandaloneLrc = true
                } else {
                    isShowingStandaloneLrc = false
                    Task {
                        await tagViewModel.loadTracks(urls: [url], alreadyCopied: false)
                    }
                }
            }
        }
    }
}
