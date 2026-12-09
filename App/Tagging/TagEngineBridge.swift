import Foundation
import TagEngine

/// Swift wrapper around the Rust `TagEngine` (`lofty`) C-FFI library,
/// implementing Musicolet's `Tag2Activity.A0` safe write-back protocol
/// (1.2x free-space guard, temp-file rewrite, NSFileCoordinator atomic replacement).
enum TagEngineBridge {
    private struct RawReadPayload: Decodable {
        let title: String
        let album: String
        let artist: String
        let albumArtist: String
        let composer: String
        let genre: String
        let lyricist: String
        let comment: String
        let track: String
        let disc: String
        let year: String
        let lyrics: String
        let hasArtwork: Bool
        let durationMs: Int64
        let formatName: String
    }

    private struct RawReadResponse: Decodable {
        let ok: Bool
        let tags: RawReadPayload?
        let error: String?
    }

    private struct RawWriteResponse: Decodable {
        let ok: Bool
        let error: String?
    }

    /// Reads tags, audio format, duration, and primary embedded artwork from `url`.
    static func readTrack(url: URL, isCopiedImport: Bool = false) throws -> LoadedAudioTrack {
        if isCopiedImport {
            return try readTrackDirect(at: url, originalURL: url, isCopiedImport: true)
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        var coordinatorError: NSError?
        var innerResult: Result<LoadedAudioTrack, Error>?

        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readableURL in
            innerResult = Result {
                try readTrackDirect(at: readableURL, originalURL: url, isCopiedImport: false)
            }
        }

        if let innerResult, case .success(let track) = innerResult {
            return track
        }

        // Fallback: some iOS File Providers & sideloaded sandboxes block NSFileCoordinator
        // even when direct POSIX read works on the security-scoped URL.
        if let directTrack = try? readTrackDirect(at: url, originalURL: url, isCopiedImport: false) {
            return directTrack
        }

        if let coordinatorError {
            throw TagWriteError.ioFailure("Không thể đọc tệp từ hệ thống: \(coordinatorError.localizedDescription)")
        }

        guard let innerResult else {
            throw TagWriteError.ioFailure("Không thể truy cập tệp âm thanh.")
        }

        return try innerResult.get()
    }

    private static func readTrackDirect(
        at fileURL: URL,
        originalURL: URL,
        isCopiedImport: Bool
    ) throws -> LoadedAudioTrack {
        let path = fileURL.path
        let jsonStr: String = try path.withCString { cPath in
            guard let ptr = tag_engine_read_json(cPath) else {
                throw TagWriteError.engineFailure("TagEngine trả về kết quả rỗng.")
            }
            defer { tag_engine_free_string(ptr) }
            return String(cString: ptr)
        }

        guard let jsonData = jsonStr.data(using: .utf8) else {
            throw TagWriteError.engineFailure("Không thể giải mã UTF-8 từ TagEngine.")
        }

        let response = try JSONDecoder().decode(RawReadResponse.self, from: jsonData)
        guard response.ok, let raw = response.tags else {
            throw TagWriteError.engineFailure(response.error ?? "Không thể đọc metadata tệp nhạc.")
        }

        var artworkData: Data? = nil
        if raw.hasArtwork {
            artworkData = path.withCString { cPath -> Data? in
                var length: Int = 0
                guard let bytesPtr = tag_engine_read_artwork(cPath, &length), length > 0 else {
                    return nil
                }
                defer { tag_engine_free_bytes(bytesPtr, length) }
                return Data(bytes: bytesPtr, count: length)
            }
        }

        let fields = AudioTagFields(
            title: raw.title,
            album: raw.album,
            artist: raw.artist,
            albumArtist: raw.albumArtist,
            composer: raw.composer,
            genre: raw.genre,
            lyricist: raw.lyricist,
            comment: raw.comment,
            track: raw.track,
            disc: raw.disc,
            year: raw.year,
            lyrics: raw.lyrics
        )

        return LoadedAudioTrack(
            url: originalURL,
            fileName: originalURL.lastPathComponent,
            formatName: raw.formatName,
            durationMs: raw.durationMs,
            originalTags: fields,
            hasArtwork: raw.hasArtwork && artworkData != nil,
            artworkData: artworkData,
            isCopiedImport: isCopiedImport
        )
    }

    /// Writes `patch` and `artworkState` safely to `url` using a temporary copy + atomic replacement.
    static func writeTrack(
        url: URL,
        patch: TagPatchPayload,
        artworkState: ArtworkEditState,
        isCopiedImport: Bool = false
    ) throws {
        guard patch.hasAnyFieldChange || artworkState != .unchanged else {
            return
        }

        let accessed = !isCopiedImport && url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        let fm = FileManager.default

        // 1. Inspect source size & enforce Musicolet's 1.2x free-space safety guard
        let fileSize = try readFileSize(at: url)
        let artworkOverhead: Int64 = {
            if case .replaced(let data) = artworkState {
                return Int64(data.count)
            }
            return 0
        }()
        let requiredBytes = Int64((Double(fileSize) * 1.2).rounded(.up)) + artworkOverhead + 131_072

        try ensureFreeSpace(at: fm.temporaryDirectory, requiredBytes: requiredBytes)
        try ensureFreeSpace(at: url.deletingLastPathComponent(), requiredBytes: requiredBytes)

        // 2. Copy original file into a unique temp file preserving its extension
        let ext = url.pathExtension
        let tempName = ext.isEmpty
            ? "tag_tmp_\(UUID().uuidString)"
            : "tag_tmp_\(UUID().uuidString).\(ext)"
        let tempURL = fm.temporaryDirectory.appendingPathComponent(tempName)
        var keepTempForExport = false
        defer {
            if !keepTempForExport {
                try? fm.removeItem(at: tempURL)
            }
        }

        if isCopiedImport {
            try fm.copyItem(at: url, to: tempURL)
        } else {
            try copySourceToTemp(sourceURL: url, tempURL: tempURL)
        }

        // 3. Invoke Rust lofty TagEngine on the temporary copy
        try writeTagsDirect(at: tempURL, patch: patch, artworkState: artworkState)

        // 4. Atomically replace local copy or original via NSFileCoordinator
        if isCopiedImport {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL, backupItemName: nil, options: [])
            return
        }
        var coordinatorError: NSError?
        var replaceError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { destURL in
            do {
                if fm.fileExists(atPath: destURL.path) {
                    _ = try fm.replaceItemAt(destURL, withItemAt: tempURL, backupItemName: nil, options: [])
                } else {
                    try fm.copyItem(at: tempURL, to: destURL)
                }
            } catch {
                // Secondary fallback: direct atomic write (handles some third-party iOS File Providers)
                do {
                    let updatedData = try Data(contentsOf: tempURL)
                    try updatedData.write(to: destURL, options: .atomic)
                } catch let fallbackError {
                    replaceError = fallbackError
                }
            }
        }

        if let err = coordinatorError ?? replaceError {
            if fm.fileExists(atPath: tempURL.path) {
                keepTempForExport = true
                throw TagWriteError.readOnlyDestination(
                    tempOutputURL: tempURL,
                    suggestedFileName: url.lastPathComponent
                )
            }
            throw TagWriteError.ioFailure("Ghi đè tệp thất bại: \(err.localizedDescription)")
        }
    }

    private static func writeTagsDirect(
        at tempURL: URL,
        patch: TagPatchPayload,
        artworkState: ArtworkEditState
    ) throws {
        let patchData = try JSONEncoder().encode(patch)
        guard let patchJSON = String(data: patchData, encoding: .utf8) else {
            throw TagWriteError.engineFailure("Không thể mã hóa JSON patch.")
        }

        let actionCode: Int32
        let artData: Data?
        switch artworkState {
        case .unchanged:
            actionCode = Int32(TAG_ENGINE_ARTWORK_UNCHANGED.rawValue)
            artData = nil
        case .replaced(let data):
            actionCode = Int32(TAG_ENGINE_ARTWORK_REPLACE.rawValue)
            artData = data
        case .removed:
            actionCode = Int32(TAG_ENGINE_ARTWORK_REMOVE.rawValue)
            artData = nil
        }

        let responseStr: String = try tempURL.path.withCString { cPath in
            try patchJSON.withCString { cPatch in
                let rawPtr: UnsafeMutablePointer<CChar>?
                if let artData, !artData.isEmpty {
                    rawPtr = artData.withUnsafeBytes { rawBuffer in
                        let bytePtr = rawBuffer.bindMemory(to: UInt8.self).baseAddress
                        return tag_engine_write_json(cPath, cPatch, bytePtr, artData.count, actionCode)
                    }
                } else {
                    rawPtr = tag_engine_write_json(cPath, cPatch, nil, 0, actionCode)
                }

                guard let ptr = rawPtr else {
                    throw TagWriteError.engineFailure("TagEngine không phản hồi khi ghi tag.")
                }
                defer { tag_engine_free_string(ptr) }
                return String(cString: ptr)
            }
        }

        guard let respData = responseStr.data(using: .utf8) else {
            throw TagWriteError.engineFailure("Không thể giải mã phản hồi từ TagEngine.")
        }

        let response = try JSONDecoder().decode(RawWriteResponse.self, from: respData)
        if !response.ok {
            throw TagWriteError.engineFailure(response.error ?? "Ghi tag thất bại.")
        }
    }

    private static func copySourceToTemp(sourceURL: URL, tempURL: URL) throws {
        var coordinatorError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: sourceURL, options: [], error: &coordinatorError) { readableURL in
            do {
                try FileManager.default.copyItem(at: readableURL, to: tempURL)
            } catch {
                copyError = error
            }
        }
        if coordinatorError != nil || copyError != nil {
            // Direct copy fallback if FileCoordinator fails on security-scoped URL
            try? FileManager.default.removeItem(at: tempURL)
            do {
                try FileManager.default.copyItem(at: sourceURL, to: tempURL)
                return
            } catch {
                let err = coordinatorError ?? copyError ?? error
                throw TagWriteError.ioFailure("Không thể tạo bản sao tạm để chỉnh sửa: \(err.localizedDescription)")
            }
        }
    }

    private static func readFileSize(at url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        if let size = values.fileSize {
            return Int64(size)
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.size] as? NSNumber)?.int64Value ?? 0
    }

    private static func ensureFreeSpace(at directoryURL: URL, requiredBytes: Int64) throws {
        guard let values = try? directoryURL.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        ) else {
            return
        }

        let available: Int64?
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            available = important
        } else if let standard = values.volumeAvailableCapacity {
            available = Int64(standard)
        } else {
            available = nil
        }

        if let available, available < requiredBytes {
            throw TagWriteError.insufficientSpace(requiredBytes: requiredBytes, availableBytes: available)
        }
    }
}
