import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Custom `.lrc` document type conforming to plain text, declared in `Info.plist`.
    static let lrcLyrics = UTType(exportedAs: "com.lrceditor.lrc", conformingTo: .plainText)
}

/// SwiftUI `FileDocument` wrapper used by `.fileExporter` to save `.lrc` / `.txt` files.
struct LrcTextDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.lrcLyrics, .plainText] }
    static var writableContentTypes: [UTType] { [.lrcLyrics, .plainText] }

    var text: String

    init(text: String = "") {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        if let data = configuration.file.regularFileContents {
            self.text = String(decoding: data, as: UTF8.self)
        } else {
            self.text = ""
        }
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = Data(text.utf8)
        return FileWrapper(regularFileWithContents: data)
    }
}
