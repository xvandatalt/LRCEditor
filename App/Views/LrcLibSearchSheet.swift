import SwiftUI

/// Sheet for searching and fetching synced (`.lrc`) or plain lyrics from LRCLIB (`lrclib.net`).
/// Compatible with iOS 15.0+.
struct LrcLibSearchSheet: View {
    let targetDurationSeconds: Double?
    let onSelectLyrics: (_ lyrics: String, _ isSynced: Bool, _ sourceTrack: LrcLibTrack) -> Void
    let onDismiss: () -> Void

    private enum SearchMode: String, CaseIterable, Identifiable {
        case metadata
        case freeText

        var id: String { rawValue }
        var title: String {
            switch self {
            case .metadata: return "Theo thẻ bài hát"
            case .freeText: return "Tìm nhanh tự do"
            }
        }
    }

    @State private var searchMode: SearchMode
    @State private var freeQuery: String
    @State private var trackName: String
    @State private var artistName: String
    @State private var albumName: String

    @State private var isLoading: Bool = false
    @State private var hasSearched: Bool = false
    @State private var errorMessage: String? = nil
    @State private var exactMatchId: Int? = nil
    @State private var results: [LrcLibTrack] = []
    @State private var previewingTrack: LrcLibTrack? = nil

    init(
        initialTrackName: String = "",
        initialArtistName: String = "",
        initialAlbumName: String = "",
        targetDurationSeconds: Double? = nil,
        onSelectLyrics: @escaping (_ lyrics: String, _ isSynced: Bool, _ sourceTrack: LrcLibTrack) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        let cleanTrack = initialTrackName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArtist = initialArtistName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAlbum = initialAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)

        self.targetDurationSeconds = targetDurationSeconds
        self.onSelectLyrics = onSelectLyrics
        self.onDismiss = onDismiss

        let startInFreeText = cleanTrack.isEmpty && cleanArtist.isEmpty
        _searchMode = State(initialValue: startInFreeText ? .freeText : .metadata)
        _freeQuery = State(initialValue: [cleanTrack, cleanArtist].filter { !$0.isEmpty }.joined(separator: " "))
        _trackName = State(initialValue: cleanTrack)
        _artistName = State(initialValue: cleanArtist)
        _albumName = State(initialValue: cleanAlbum)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                searchControlsSection
                Divider()
                resultsSection
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("Tìm lời trên LRCLIB")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onDismiss()
                    }
                }
            }
            .sheet(item: $previewingTrack) { track in
                LrcLibPreviewSheet(
                    track: track,
                    onApplySynced: { synced in
                        previewingTrack = nil
                        onSelectLyrics(synced, true, track)
                    },
                    onApplyPlain: { plain in
                        previewingTrack = nil
                        onSelectLyrics(plain, false, track)
                    },
                    onClose: {
                        previewingTrack = nil
                    }
                )
            }
            .task {
                if !hasSearched && (!trackName.isEmpty || !freeQuery.isEmpty) {
                    await runSearch()
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Search Controls

    private var searchControlsSection: some View {
        VStack(spacing: 10) {
            Picker("Kiểu tìm kiếm", selection: $searchMode) {
                ForEach(SearchMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            if searchMode == .freeText {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                    TextField("Nhập tên bài hát, nghệ sĩ...", text: $freeQuery)
                        .submitLabel(.search)
                        .onSubmit {
                            Task { await runSearch() }
                        }
                    if !freeQuery.isEmpty {
                        Button {
                            freeQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(Color(.secondarySystemGroupedBackground))
                .cornerRadius(10)
            } else {
                VStack(spacing: 8) {
                    compactField(placeholder: "Tên bài hát (bắt buộc)", text: $trackName)
                    HStack(spacing: 8) {
                        compactField(placeholder: "Nghệ sĩ", text: $artistName)
                        compactField(placeholder: "Album (tùy chọn)", text: $albumName)
                    }
                }
            }

            HStack {
                if let targetDur = targetDurationSeconds, targetDur > 0 {
                    Label("Thời lượng bài: \(formatSeconds(targetDur))", systemImage: "clock")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    Task { await runSearch() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                        Text("Tìm kiếm")
                            .fontWeight(.semibold)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLoading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    private func compactField(placeholder: String, text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .font(.subheadline)
            .submitLabel(.search)
            .onSubmit {
                Task { await runSearch() }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(9)
    }

    // MARK: - Results List

    private var resultsSection: some View {
        Group {
            if isLoading {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text("Đang tìm lời trên LRCLIB...")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundColor(.orange)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                    Button("Thử lại") {
                        Task { await runSearch() }
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if results.isEmpty {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: hasSearched ? "music.note" : "magnifyingglass")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text(hasSearched ? "Không tìm thấy lời bài hát phù hợp" : "Nhập thông tin bài hát rồi bấm Tìm kiếm")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.secondary)
                    if hasSearched {
                        Text("Mẹo: thử chuyển sang \"Tìm nhanh tự do\" và rút gọn tên bài (bỏ chữ Remix, Feat, Official...).")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(results) { item in
                            resultCard(for: item)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func resultCard(for item: LrcLibTrack) -> some View {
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

            // Badges row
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

            // Short snippet preview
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

            // Action buttons
            HStack(spacing: 8) {
                if item.hasSyncedLyrics, let synced = item.syncedLyrics {
                    Button {
                        onSelectLyrics(synced, true, item)
                    } label: {
                        Label("Dùng LRC", systemImage: "arrow.down.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if item.hasPlainLyrics, let plain = item.plainLyrics {
                    Button {
                        onSelectLyrics(plain, false, item)
                    } label: {
                        Label("Dùng lời thô", systemImage: "doc.text")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Spacer()

                if item.hasSyncedLyrics || item.hasPlainLyrics {
                    Button("Xem trước") {
                        previewingTrack = item
                    }
                    .font(.caption.weight(.medium))
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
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

    private func runSearch() async {
        isLoading = true
        errorMessage = nil

        do {
            let response = try await LrcLibClient.smartSearch(
                freeQuery: searchMode == .freeText ? freeQuery : "",
                trackName: searchMode == .metadata ? trackName : "",
                artistName: searchMode == .metadata ? artistName : "",
                albumName: searchMode == .metadata ? albumName : "",
                targetDurationSeconds: targetDurationSeconds
            )
            exactMatchId = response.exactMatchId
            results = response.results
            hasSearched = true
        } catch {
            errorMessage = error.localizedDescription
            results = []
            exactMatchId = nil
            hasSearched = true
        }

        isLoading = false
    }
}

/// Full lyrics preview modal before applying an LRCLIB result.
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
                        Text("Lời thô (Plain)").tag(false)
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
