import SwiftUI

/// Unified lyrics search sheet supporting 3 sources:
/// - **LRCLIB (`lrclib.net`)**: synced `.lrc` & plain lyrics
/// - **Genius (`genius.com` / official `api.genius.com` with optional Bearer token)**: plain lyrics + Romanized prioritization
/// - **Lyrics.ovh (`api.lyrics.ovh`)**: free, zero-key plain lyrics fallback
/// Compatible with iOS 15.0+.
struct LrcLibSearchSheet: View {
    let targetDurationSeconds: Double?
    let onSelectLyrics: (_ lyrics: String, _ isSynced: Bool, _ sourceLabel: String) -> Void
    let onDismiss: () -> Void

    private enum LyricsProvider: String, CaseIterable, Identifiable {
        case lrclib
        case genius
        case lyricsOvh

        var id: String { rawValue }
        var title: String {
            switch self {
            case .lrclib: return "LRCLIB"
            case .genius: return "Genius"
            case .lyricsOvh: return "Lyrics.ovh"
            }
        }
    }

    private enum SearchMode: String, CaseIterable, Identifiable {
        case metadata
        case freeText

        var id: String { rawValue }
        var title: String {
            switch self {
            case .metadata: return "Theo thẻ"
            case .freeText: return "Từ khóa tự do"
            }
        }
    }

    private struct GeniusLoadedPreview: Identifiable {
        let id: Int
        let song: GeniusSongResult
        let rawLyrics: String
    }

    private enum ActivePreviewSheet: Identifiable {
        case lrclib(LrcLibTrack)
        case genius(GeniusLoadedPreview)
        case geniusTokenConfig

        var id: String {
            switch self {
            case .lrclib(let t): return "lrclib_\(t.id)"
            case .genius(let g): return "genius_\(g.id)"
            case .geniusTokenConfig: return "geniusTokenConfig"
            }
        }
    }

    @State private var provider: LyricsProvider = .lrclib
    @State private var searchMode: SearchMode
    @State private var freeQuery: String
    @State private var trackName: String
    @State private var artistName: String
    @State private var albumName: String

    // LRCLIB state
    @State private var isLoadingLrcLib: Bool = false
    @State private var hasSearchedLrcLib: Bool = false
    @State private var lrcLibError: String? = nil
    @State private var exactMatchId: Int? = nil
    @State private var lrcLibResults: [LrcLibTrack] = []

    // Genius state
    @State private var isLoadingGenius: Bool = false
    @State private var isFetchingGeniusLyrics: Bool = false
    @State private var hasSearchedGenius: Bool = false
    @State private var geniusError: String? = nil
    @State private var geniusErrorFallbackURL: URL? = nil
    @State private var geniusResults: [GeniusSongResult] = []
    @State private var preferRomanization: Bool = false
    @State private var hasGeniusToken: Bool = !GeniusClient.savedAccessToken.isEmpty

    // Lyrics.ovh state
    @State private var isLoadingOvh: Bool = false
    @State private var hasSearchedOvh: Bool = false
    @State private var ovhError: String? = nil
    @State private var ovhLyrics: String? = nil

    @State private var activePreview: ActivePreviewSheet? = nil

    init(
        initialTrackName: String = "",
        initialArtistName: String = "",
        initialAlbumName: String = "",
        targetDurationSeconds: Double? = nil,
        onSelectLyrics: @escaping (_ lyrics: String, _ isSynced: Bool, _ sourceLabel: String) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        let cleanTrack = initialTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = initialArtistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = initialAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        let strippedTrack = TrackTitleCleaner.strippedTitle(cleanTrack)

        self.targetDurationSeconds = targetDurationSeconds
        self.onSelectLyrics = onSelectLyrics
        self.onDismiss = onDismiss

        let startInFreeText = cleanTrack.isEmpty && cleanArtist.isEmpty
        _searchMode = State(initialValue: startInFreeText ? .freeText : .metadata)
        _freeQuery = State(initialValue: [strippedTrack, cleanArtist].filter { !$0.isEmpty }.joined(separator: " "))
        _trackName = State(initialValue: cleanTrack)
        _artistName = State(initialValue: cleanArtist)
        _albumName = State(initialValue: cleanAlbum)
    }

    var body: some View {
        NavigationView {
            ZStack {
                VStack(spacing: 0) {
                    providerAndSearchControls
                    Divider()
                    resultsBody
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())

                if isFetchingGeniusLyrics {
                    fetchingOverlay
                }
            }
            .navigationTitle("Tìm lời bài hát")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onDismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if provider == .genius {
                        Button {
                            activePreview = .geniusTokenConfig
                        } label: {
                            Image(systemName: hasGeniusToken ? "key.fill" : "key")
                                .foregroundColor(hasGeniusToken ? .green : .accentColor)
                        }
                        .accessibilityLabel("Cấu hình Genius API Token")
                    }
                }
            }
            .sheet(item: $activePreview) { preview in
                previewSheetContent(for: preview)
            }
            .onChange(of: provider) { newProvider in
                switch newProvider {
                case .lrclib:
                    if !hasSearchedLrcLib && (!trackName.isEmpty || !freeQuery.isEmpty) {
                        Task { await runLrcLibSearch() }
                    }
                case .genius:
                    if !hasSearchedGenius && !effectiveGeniusQuery.isEmpty {
                        Task { await runGeniusSearch() }
                    }
                case .lyricsOvh:
                    if !hasSearchedOvh && !artistName.isEmpty && !trackName.isEmpty {
                        Task { await runLyricsOvhFetch() }
                    }
                }
            }
            .onChange(of: preferRomanization) { _ in
                if provider == .genius && hasSearchedGenius && !effectiveGeniusQuery.isEmpty {
                    Task { await runGeniusSearch() }
                }
            }
            .task {
                if !hasSearchedLrcLib && (!trackName.isEmpty || !freeQuery.isEmpty) {
                    await runLrcLibSearch()
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @ViewBuilder
    private var resultsBody: some View {
        switch provider {
        case .lrclib:
            lrcLibResultsSection
        case .genius:
            geniusResultsSection
        case .lyricsOvh:
            lyricsOvhResultsSection
        }
    }

    @ViewBuilder
    private func previewSheetContent(for preview: ActivePreviewSheet) -> some View {
        switch preview {
        case .lrclib(let track):
            LrcLibPreviewSheet(
                track: track,
                onApplySynced: { synced in
                    activePreview = nil
                    onSelectLyrics(synced, true, "LRCLIB · \(track.displayTrackName)")
                },
                onApplyPlain: { plain in
                    activePreview = nil
                    onSelectLyrics(plain, false, "LRCLIB · \(track.displayTrackName)")
                },
                onClose: {
                    activePreview = nil
                }
            )
        case .genius(let loaded):
            GeniusLyricsPreviewSheet(
                song: loaded.song,
                rawLyrics: loaded.rawLyrics,
                onApply: { finalLyrics in
                    activePreview = nil
                    onSelectLyrics(finalLyrics, false, "Genius · \(loaded.song.title)")
                },
                onClose: {
                    activePreview = nil
                }
            )
        case .geniusTokenConfig:
            GeniusTokenConfigSheet(
                onSaved: {
                    hasGeniusToken = !GeniusClient.savedAccessToken.isEmpty
                    activePreview = nil
                },
                onClose: {
                    activePreview = nil
                }
            )
        }
    }

    private var effectiveGeniusQuery: String {
        let q = freeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { return q }
        let stripped = TrackTitleCleaner.strippedTitle(trackName)
        return [stripped, artistName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Controls

    private var providerAndSearchControls: some View {
        VStack(spacing: 9) {
            Picker("Nguồn lời", selection: $provider) {
                ForEach(LyricsProvider.allCases) { src in
                    Text(src.title).tag(src)
                }
            }
            .pickerStyle(.segmented)

            switch provider {
            case .lrclib:
                lrcLibSearchInputs
            case .genius:
                geniusSearchInputs
            case .lyricsOvh:
                lyricsOvhSearchInputs
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var lrcLibSearchInputs: some View {
        VStack(spacing: 8) {
            Picker("Kiểu tìm", selection: $searchMode) {
                ForEach(SearchMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if searchMode == .freeText {
                searchQueryBar(placeholder: "Nhập tên bài hát, nghệ sĩ...", text: $freeQuery) {
                    Task { await runLrcLibSearch() }
                }
            } else {
                VStack(spacing: 7) {
                    compactField(placeholder: "Tên bài hát", text: $trackName) {
                        Task { await runLrcLibSearch() }
                    }
                    HStack(spacing: 7) {
                        compactField(placeholder: "Nghệ sĩ", text: $artistName) {
                            Task { await runLrcLibSearch() }
                        }
                        compactField(placeholder: "Album (tùy chọn)", text: $albumName) {
                            Task { await runLrcLibSearch() }
                        }
                    }
                }
            }

            HStack {
                if let targetDur = targetDurationSeconds, targetDur > 0 {
                    Label("Thời lượng: \(formatSeconds(targetDur))", systemImage: "clock")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    Task { await runLrcLibSearch() }
                } label: {
                    Label("Tìm kiếm", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isLoadingLrcLib)
            }
        }
    }

    private var geniusSearchInputs: some View {
        VStack(spacing: 8) {
            searchQueryBar(placeholder: "Tên bài hát, nghệ sĩ trên Genius...", text: $freeQuery) {
                Task { await runGeniusSearch() }
            }

            HStack(spacing: 8) {
                Toggle(isOn: $preferRomanization) {
                    Text("Ưu tiên Romanized")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)

                if hasGeniusToken {
                    Text("API Token")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Color.green.opacity(0.16))
                        .foregroundColor(.green)
                        .cornerRadius(5)
                }

                Spacer()

                Button {
                    Task { await runGeniusSearch() }
                } label: {
                    Label("Tìm", systemImage: "magnifyingglass")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isLoadingGenius || isFetchingGeniusLyrics)
            }
        }
    }

    private var lyricsOvhSearchInputs: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                compactField(placeholder: "Nghệ sĩ (bắt buộc)", text: $artistName) {
                    Task { await runLyricsOvhFetch() }
                }
                compactField(placeholder: "Tên bài hát (bắt buộc)", text: $trackName) {
                    Task { await runLyricsOvhFetch() }
                }
            }

            HStack {
                Text("Lời thô công khai, không cần API key")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    Task { await runLyricsOvhFetch() }
                } label: {
                    Label("Tải lời", systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isLoadingOvh)
            }
        }
    }

    private func searchQueryBar(
        placeholder: String,
        text: Binding<String>,
        onSubmit: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(.secondary)
            TextField(placeholder, text: text)
                .font(.subheadline)
                .submitLabel(.search)
                .onSubmit(onSubmit)
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(9)
    }

    private func compactField(
        placeholder: String,
        text: Binding<String>,
        onSubmit: @escaping () -> Void
    ) -> some View {
        TextField(placeholder, text: text)
            .font(.subheadline)
            .submitLabel(.search)
            .onSubmit(onSubmit)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(9)
    }

    // MARK: - LRCLIB Results

    private var lrcLibResultsSection: some View {
        Group {
            if isLoadingLrcLib {
                loadingState("Đang tìm trên LRCLIB...")
            } else if let lrcLibError {
                errorState(message: lrcLibError, fallbackURL: nil) {
                    Task { await runLrcLibSearch() }
                }
            } else if lrcLibResults.isEmpty {
                emptyState(
                    hasSearched: hasSearchedLrcLib,
                    hint: "Không thấy bản LRC? Thử chuyển sang tab Genius hoặc Lyrics.ovh để lấy lời thô."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(lrcLibResults) { item in
                            lrcLibResultCard(for: item)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func lrcLibResultCard(for item: LrcLibTrack) -> some View {
        let isExact = item.id == exactMatchId
        let isDurationClose: Bool = {
            guard let target = targetDurationSeconds, target > 0, let d = item.duration else { return false }
            return abs(d - target) <= 3.0
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayTrackName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                    Text(item.displayArtistName)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                    if let album = item.displayAlbumName {
                        Text(album)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    if let dur = item.formattedDuration {
                        Text(dur)
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(isDurationClose ? Color.green.opacity(0.16) : Color(.tertiarySystemFill))
                            .foregroundColor(isDurationClose ? .green : .secondary)
                            .cornerRadius(6)
                    }
                    if isExact {
                        Text("Khớp chuẩn")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.16))
                            .foregroundColor(.accentColor)
                            .cornerRadius(5)
                    }
                }
            }

            HStack(spacing: 6) {
                if item.hasSyncedLyrics {
                    badgeLabel("LRC Đồng bộ", icon: "waveform", color: .green)
                }
                if item.hasPlainLyrics {
                    badgeLabel("Lời thô", icon: "doc.text", color: .blue)
                }
                if item.isInstrumental && !item.hasSyncedLyrics && !item.hasPlainLyrics {
                    badgeLabel("Nhạc không lời", icon: "music.note", color: .secondary)
                }
            }

            if let snippet = lyricsSnippet(for: item) {
                Text(snippet)
                    .font(.caption2.monospaced())
                    .foregroundColor(.secondary)
                    .lineLimit(3)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .cornerRadius(7)
            }

            HStack(spacing: 8) {
                if item.hasSyncedLyrics, let synced = item.syncedLyrics {
                    Button {
                        onSelectLyrics(synced, true, "LRCLIB · \(item.displayTrackName)")
                    } label: {
                        Label("Dùng LRC", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if item.hasPlainLyrics, let plain = item.plainLyrics {
                    Button {
                        onSelectLyrics(plain, false, "LRCLIB · \(item.displayTrackName)")
                    } label: {
                        Label("Lời thô", systemImage: "doc.text")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if item.hasSyncedLyrics || item.hasPlainLyrics {
                    Button("Xem trước") {
                        activePreview = .lrclib(item)
                    }
                    .font(.caption.weight(.medium))
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    // MARK: - Genius Results

    private var geniusResultsSection: some View {
        Group {
            if isLoadingGenius {
                loadingState("Đang tìm trên Genius...")
            } else if let geniusError {
                errorState(message: geniusError, fallbackURL: geniusErrorFallbackURL) {
                    Task { await runGeniusSearch() }
                }
            } else if geniusResults.isEmpty {
                emptyState(
                    hasSearched: hasSearchedGenius,
                    hint: "Mẹo: rút gọn từ khóa hoặc thử tab Lyrics.ovh."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(geniusResults) { song in
                            geniusResultCard(for: song)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private func geniusResultCard(for song: GeniusSongResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.tertiarySystemGroupedBackground))
                    if let url = song.thumbnailURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fill)
                            default:
                                Image(systemName: "music.note")
                                    .foregroundColor(.secondary)
                            }
                        }
                    } else {
                        Image(systemName: "music.note")
                            .foregroundColor(.secondary)
                    }
                }
                .frame(width: 54, height: 54)
                .clipped()
                .cornerRadius(8)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(song.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .lineLimit(2)
                        if song.isRomanization {
                            Text("Romanized")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.purple.opacity(0.16))
                                .foregroundColor(.purple)
                                .cornerRadius(4)
                        }
                    }
                    Text(song.artistNames)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if let date = song.releaseDateDisplay, !date.isEmpty {
                        Text(date)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await fetchGeniusSongLyrics(song) }
                } label: {
                    Label("Tải lời thô", systemImage: "arrow.down.circle.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isFetchingGeniusLyrics)

                Spacer()

                Link(destination: song.url) {
                    Label("Safari", systemImage: "safari")
                        .font(.caption.weight(.medium))
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    // MARK: - Lyrics.ovh Results

    private var lyricsOvhResultsSection: some View {
        Group {
            if isLoadingOvh {
                loadingState("Đang tải lời từ Lyrics.ovh...")
            } else if let ovhError {
                errorState(message: ovhError, fallbackURL: nil) {
                    Task { await runLyricsOvhFetch() }
                }
            } else if let lyrics = ovhLyrics {
                VStack(spacing: 0) {
                    ScrollView {
                        Text(lyrics)
                            .font(.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                    }

                    Divider()

                    Button {
                        let label = "Lyrics.ovh · \(TrackTitleCleaner.strippedTitle(trackName))"
                        onSelectLyrics(lyrics, false, label)
                    } label: {
                        Label("Áp dụng lời thô (Lyrics.ovh)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground))
                }
            } else {
                emptyState(
                    hasSearched: hasSearchedOvh,
                    hint: "Nhập chính xác Nghệ sĩ + Tên bài hát rồi bấm Tải lời."
                )
            }
        }
    }

    // MARK: - Shared States & Helpers

    private func loadingState(_ text: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundColor(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(
        message: String,
        fallbackURL: URL?,
        onRetry: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundColor(.orange)
            Text(message)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            HStack(spacing: 10) {
                Button("Thử lại", action: onRetry)
                    .buttonStyle(.borderedProminent)
                if let fallbackURL {
                    Link(destination: fallbackURL) {
                        Label("Mở Safari", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyState(hasSearched: Bool, hint: String) -> some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: hasSearched ? "music.note" : "magnifyingglass")
                .font(.system(size: 34))
                .foregroundColor(.secondary)
            Text(hasSearched ? "Không tìm thấy lời bài hát phù hợp" : "Nhập thông tin rồi bấm Tìm kiếm")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.secondary)
            if hasSearched {
                Text(hint)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var fetchingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("Đang tải lời từ Genius...")
                    .font(.subheadline.weight(.medium))
            }
            .padding(20)
            .background(Color(.systemBackground))
            .cornerRadius(14)
            .shadow(radius: 10)
        }
    }

    private func badgeLabel(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
            Text(title)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(color.opacity(0.14))
        .foregroundColor(color)
        .cornerRadius(5)
    }

    private func lyricsSnippet(for item: LrcLibTrack) -> String? {
        let raw = item.syncedLyrics ?? item.plainLyrics ?? ""
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }
        return lines.prefix(3).joined(separator: "\n")
    }

    private func formatSeconds(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Networking Actions

    private func runLrcLibSearch() async {
        isLoadingLrcLib = true
        lrcLibError = nil

        do {
            let response = try await LrcLibClient.smartSearch(
                freeQuery: searchMode == .freeText ? freeQuery : "",
                trackName: searchMode == .metadata ? trackName : "",
                artistName: searchMode == .metadata ? artistName : "",
                albumName: searchMode == .metadata ? albumName : "",
                targetDurationSeconds: targetDurationSeconds
            )
            exactMatchId = response.exactMatchId
            lrcLibResults = response.results
            hasSearchedLrcLib = true
        } catch {
            lrcLibError = error.localizedDescription
            lrcLibResults = []
            exactMatchId = nil
            hasSearchedLrcLib = true
        }

        isLoadingLrcLib = false
    }

    private func runGeniusSearch() async {
        let q = effectiveGeniusQuery
        if freeQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !q.isEmpty {
            freeQuery = q
        }
        isLoadingGenius = true
        geniusError = nil
        geniusErrorFallbackURL = nil

        do {
            geniusResults = try await GeniusClient.searchSongs(
                query: q,
                preferredTitle: trackName,
                preferRomanization: preferRomanization
            )
            hasSearchedGenius = true
        } catch {
            geniusError = error.localizedDescription
            if case GeniusError.blockedOrChallenge(let url) = error {
                geniusErrorFallbackURL = url ?? URL(string: "https://genius.com/search?q=\(q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")
            }
            geniusResults = []
            hasSearchedGenius = true
        }

        isLoadingGenius = false
    }

    private func fetchGeniusSongLyrics(_ song: GeniusSongResult) async {
        isFetchingGeniusLyrics = true
        geniusError = nil
        geniusErrorFallbackURL = nil

        do {
            let plain = try await GeniusClient.fetchPlainLyrics(from: song.url)
            isFetchingGeniusLyrics = false
            activePreview = .genius(GeniusLoadedPreview(id: song.id, song: song, rawLyrics: plain))
        } catch {
            isFetchingGeniusLyrics = false
            geniusError = error.localizedDescription
            geniusErrorFallbackURL = song.url
        }
    }

    private func runLyricsOvhFetch() async {
        isLoadingOvh = true
        ovhError = nil
        ovhLyrics = nil

        do {
            ovhLyrics = try await LyricsOvhClient.fetchLyrics(artist: artistName, title: trackName)
            hasSearchedOvh = true
        } catch {
            ovhError = error.localizedDescription
            hasSearchedOvh = true
        }

        isLoadingOvh = false
    }
}

/// Optional settings sheet allowing the user to configure their official Genius Client Access Token
/// (created free at https://genius.com/api-clients per https://docs.genius.com).
private struct GeniusTokenConfigSheet: View {
    let onSaved: () -> Void
    let onClose: () -> Void

    @State private var tokenInput: String = GeniusClient.savedAccessToken

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("Genius Client Access Token (tùy chọn)"),
                    footer: Text("Khi nhập token chính thức từ genius.com/api-clients, app sẽ tìm bài qua API chuẩn api.genius.com/search với Authorization: Bearer.")
                ) {
                    SecureField("Dán Client Access Token...", text: $tokenInput)
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.never)

                    if let apiURL = URL(string: "https://genius.com/api-clients") {
                        Link(destination: apiURL) {
                            Label("Tạo token miễn phí trên genius.com/api-clients", systemImage: "safari")
                        }
                    }
                }

                if !GeniusClient.savedAccessToken.isEmpty {
                    Section {
                        Button("Xóa token đã lưu", role: .destructive) {
                            tokenInput = ""
                            GeniusClient.savedAccessToken = ""
                            onSaved()
                        }
                    }
                }
            }
            .navigationTitle("Genius API Token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Hủy") {
                        onClose()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Lưu") {
                        GeniusClient.savedAccessToken = tokenInput
                        onSaved()
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

/// Preview modal for LRCLIB results (Synced / Plain).
private struct LrcLibPreviewSheet: View {
    let track: LrcLibTrack
    let onApplySynced: (String) -> Void
    let onApplyPlain: (String) -> Void
    let onClose: () -> Void

    @State private var showSyncedTab: Bool

    init(
        track: LrcLibTrack,
        onApplySynced: @escaping (String) -> Void,
        onApplyPlain: @escaping (String) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.track = track
        self.onApplySynced = onApplySynced
        self.onApplyPlain = onApplyPlain
        self.onClose = onClose
        _showSyncedTab = State(initialValue: track.hasSyncedLyrics)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                if track.hasSyncedLyrics && track.hasPlainLyrics {
                    Picker("Định dạng lời", selection: $showSyncedTab) {
                        Text("Đồng bộ (LRC)").tag(true)
                        Text("Lời thô").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                ScrollView {
                    Text(displayedText)
                        .font(.system(.callout, design: showSyncedTab ? .monospaced : .default))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }

                Divider()

                HStack(spacing: 12) {
                    if let synced = track.syncedLyrics, track.hasSyncedLyrics {
                        Button {
                            onApplySynced(synced)
                        } label: {
                            Label("Áp dụng LRC đồng bộ", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    } else if let plain = track.plainLyrics, track.hasPlainLyrics {
                        Button {
                            onApplyPlain(plain)
                        } label: {
                            Label("Áp dụng lời thô", systemImage: "checkmark.circle.fill")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground))
            }
            .navigationTitle(track.displayTrackName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onClose()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if track.hasSyncedLyrics && track.hasPlainLyrics, let plain = track.plainLyrics {
                        Button("Dùng lời thô") {
                            onApplyPlain(plain)
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var displayedText: String {
        if showSyncedTab, let synced = track.syncedLyrics, track.hasSyncedLyrics {
            return synced
        }
        return track.plainLyrics ?? track.syncedLyrics ?? "(Không có nội dung lời)"
    }
}

/// Preview modal for Genius plain (unsynced) lyrics with 1-tap `[Verse]`/`[Chorus]` header stripping.
private struct GeniusLyricsPreviewSheet: View {
    let song: GeniusSongResult
    let rawLyrics: String
    let onApply: (String) -> Void
    let onClose: () -> Void

    @State private var stripSectionTags: Bool = false

    private var displayedLyrics: String {
        stripSectionTags ? GeniusClient.stripSectionHeaders(from: rawLyrics) : rawLyrics
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Toggle(isOn: $stripSectionTags) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bỏ tiêu đề đoạn ([Verse], [Chorus]...)")
                            .font(.subheadline.weight(.medium))
                        Text("Giúp gắn mốc timestamp nhanh hơn")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(.secondarySystemGroupedBackground))

                Divider()

                ScrollView {
                    Text(displayedLyrics)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                }

                Divider()

                Button {
                    onApply(displayedLyrics)
                } label: {
                    Label("Áp dụng lời thô (Genius)", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground))
            }
            .navigationTitle(song.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onClose()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Link(destination: song.url) {
                        Image(systemName: "safari")
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}
