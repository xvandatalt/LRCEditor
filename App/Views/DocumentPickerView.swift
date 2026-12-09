import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension UTType {
    /// Strictly Apple system UTTypes (no dynamic `dyn.*` UTTypes that break `UIDocumentPickerViewController` on iOS).
    /// Including `.data` ensures `.mp3`, `.flac`, `.ogg`, `.opus`, `.m4a`, `.wav`, `.aiff` are NEVER greyed out
    /// regardless of how iOS Files / Downloads / Google Drive / Telegram classifies them.
    static var supportedAudioPickerTypes: [UTType] {
        [.audio, .mp3, .mpeg4Audio, .wav, .aiff, .mpeg4Movie, .data]
    }

    static var supportedLyricsPickerTypes: [UTType] {
        [.lrcLyrics, .plainText, .utf8PlainText, .text, .data]
    }
}

/// Rock-solid UIKit `UIDocumentPickerViewController` wrapper for opening files on iOS 14/15+.
/// Avoids SwiftUI `.fileImporter` callback drops and supports both in-place (`asCopy: false`)
/// and sandbox-copy (`asCopy: true`) opening for Recents / iCloud / third-party File Providers.
struct DocumentOpenPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    let allowsMultipleSelection: Bool
    let asCopy: Bool
    let onPicked: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentOpenPicker
        private var didDeliver = false

        init(parent: DocumentOpenPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didDeliver else { return }
            didDeliver = true

            // When `asCopy: true`, iOS may purge Inbox temp files right after delegate returns.
            // Copy them immediately into our own working directory so editing & playback remain valid.
            let finalURLs: [URL]
            if parent.asCopy {
                finalURLs = urls.compactMap { Self.persistCopiedImport($0) }
            } else {
                finalURLs = urls
            }

            DispatchQueue.main.async {
                self.parent.onPicked(finalURLs)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !didDeliver else { return }
            didDeliver = true
            DispatchQueue.main.async {
                self.parent.onCancel()
            }
        }

        private static func persistCopiedImport(_ sourceURL: URL) -> URL? {
            let fm = FileManager.default
            let sessionDir = fm.temporaryDirectory
                .appendingPathComponent("TagEditorWorking", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try fm.createDirectory(at: sessionDir, withIntermediateDirectories: true)
                let destURL = sessionDir.appendingPathComponent(sourceURL.lastPathComponent)
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                try fm.copyItem(at: sourceURL, to: destURL)
                return destURL
            } catch {
                return sourceURL
            }
        }
    }
}

/// Rock-solid UIKit `UIDocumentPickerViewController` wrapper for exporting updated audio files
/// (used when files were imported via `asCopy: true` or when the original provider is read-only).
struct DocumentExportPicker: UIViewControllerRepresentable {
    let urls: [URL]
    let onCompleted: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentExportPicker
        private var didDeliver = false

        init(parent: DocumentExportPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !didDeliver else { return }
            didDeliver = true
            DispatchQueue.main.async {
                self.parent.onCompleted(urls)
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            guard !didDeliver else { return }
            didDeliver = true
            DispatchQueue.main.async {
                self.parent.onCancel()
            }
        }
    }
}
