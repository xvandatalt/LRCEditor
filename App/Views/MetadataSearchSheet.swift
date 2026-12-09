import SwiftUI

/// Sheet for searching and fetching high-resolution album artwork and song metadata
/// from Apple iTunes Search (VN / Global) and Deezer. Compatible with iOS 15.0+.
struct MetadataSearchSheet: View {
    let targetDurationSeconds: Double?
    let artworkFocus: Bool
    let onApply: (_ metadata: OnlineTrackMetadata, _ artworkData: Data?, _ mode: MetadataApplyMode) -> Void
    let onDismiss: () -> Void

    @State private var source: MetadataSource = .itunesVN
    @State private var query: String
    @State private var isLoading: Bool = false
    @State private var isDownloading: Bool = false
    @State private var downloadMessage: String = "Đang tải ảnh bìa..."
    @State private var hasSearched: Bool = false
    @State private var errorMessage: String? = nil
    @State private var results: [OnlineTrackMetadata] = []
    @State private var selectedForPreview: OnlineTrackMetadata? = nil

    init(
        initialQuery: String,
        targetDurationSeconds: Double?,
        artworkFocus: Bool = false,
        onApply: @escaping (_ metadata: OnlineTrackMetadata, _ artworkData: Data?, _ mode: MetadataApplyMode) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.targetDurationSeconds = targetDurationSeconds
        self.artworkFocus = artworkFocus
        self.onApply = onApply
        self.onDismiss = onDismiss
        _query = State(initialValue: initialQuery.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        NavigationView {
            ZStack {
                VStack(spacing: 0) {
                    searchHeader
                    Divider()
                    resultsBody
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())

                if isDownloading {
                    downloadingOverlay
                }
            }
            .navigationTitle(artworkFocus ? "Tìm ảnh bìa online" : "Tìm ảnh bìa & Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onDismiss()
                    }
                }
            }
            .sheet(item: $selectedForPreview) { track in
                MetadataApplyPreviewSheet(
                    initialTrack: track,
                    onApply: { enrichedTrack, artData, mode in
                        selectedForPreview = nil
                        onApply(enrichedTrack, artData, mode)
                    },
                    onClose: {
                        selectedForPreview = nil
                    }
                )
            }
            .onChange(of: source) { _ in
                if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Task { await runSearch() }
                }
            }
            .task {
                if !hasSearched && !query.isEmpty {
                    await runSearch()
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        VStack(spacing: 10) {
            Picker("Nguồn dữ liệu", selection: $source) {
                ForEach(MetadataSource.allCases) { src in
                    Text(src.title).tag(src)
                }
            }
            .pickerStyle(.segmented)

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Nhập tên bài hát, nghệ sĩ hoặc album...", text: $query)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await runSearch() }
                    }
                if !query.isEmpty {
                    Button {
                        query = ""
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

            HStack {
                if let dur = targetDurationSeconds, dur > 0 {
                    Label("Thời lượng bài: \(formatSeconds(dur))", systemImage: "clock")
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
                .disabled(isLoading || isDownloading)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Results Body

    private var resultsBody: some View {
        Group {
            if isLoading {
                VStack(spacing: 12) {
                    Spacer()
                    ProgressView()
                    Text("Đang tìm trên \(source.title)...")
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
                    Image(systemName: hasSearched ? "music.note" : "photo")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text(hasSearched ? "Không tìm thấy kết quả phù hợp" : "Nhập tên bài hát hoặc nghệ sĩ rồi bấm Tìm kiếm")
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.secondary)
                    if hasSearched {
                        Text("Mẹo: thử đổi nguồn giữa iTunes (VN), iTunes (Quốc tế) hoặc Deezer, hoặc rút gọn từ khóa.")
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
                            resultRow(for: item)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
        }
    }

    private func resultRow(for item: OnlineTrackMetadata) -> some View {
        let isDurationClose: Bool = {
            guard let target = targetDurationSeconds, target > 0, let d = item.durationSeconds else { return false }
            return abs(d - target) <= 3.0
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                thumbnailView(url: item.thumbnailURL, size: 64)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title.isEmpty ? "Không rõ tên bài" : item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(2)

                    Text(item.artist.isEmpty ? "Không rõ nghệ sĩ" : item.artist)
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                        .lineLimit(1)

                    if !item.album.isEmpty {
                        Text(item.album)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        if !item.year.isEmpty {
                            metaPill(item.year, highlighted: false)
                        }
                        if !item.genre.isEmpty {
                            metaPill(item.genre, highlighted: false)
                        }
                        if let dur = item.formattedDuration {
                            metaPill(dur, highlighted: isDurationClose)
                        }
                    }
                    .padding(.top, 2)
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                if artworkFocus {
                    Button {
                        Task { await quickApplyArtworkOnly(item) }
                    } label: {
                        Label("Dùng ảnh bìa này", systemImage: "photo")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isDownloading)

                    Button {
                        selectedForPreview = item
                    } label: {
                        Text("Xem & Metadata")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isDownloading)
                } else {
                    Button {
                        selectedForPreview = item
                    } label: {
                        Label("Xem & Chọn áp dụng", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isDownloading)

                    Button {
                        Task { await quickApplyArtworkOnly(item) }
                    } label: {
                        Label("Chỉ lấy ảnh", systemImage: "photo")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isDownloading)
                }

                Spacer()
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }

    private func thumbnailView(url: URL?, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(.tertiarySystemGroupedBackground))
            if let url {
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
        .frame(width: size, height: size)
        .clipped()
        .cornerRadius(8)
    }

    private func metaPill(_ text: String, highlighted: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(highlighted ? Color.green.opacity(0.16) : Color(.tertiarySystemFill))
            .foregroundColor(highlighted ? .green : .secondary)
            .cornerRadius(5)
    }

    private var downloadingOverlay: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text(downloadMessage)
                    .font(.subheadline.weight(.medium))
            }
            .padding(20)
            .background(Color(.systemBackground))
            .cornerRadius(14)
            .shadow(radius: 10)
        }
    }

    // MARK: - Actions

    private func runSearch() async {
        isLoading = true
        errorMessage = nil

        do {
            results = try await MusicMetadataClient.search(
                query: query,
                source: source,
                targetDurationSeconds: targetDurationSeconds
            )
            hasSearched = true
        } catch {
            errorMessage = error.localizedDescription
            results = []
            hasSearched = true
        }

        isLoading = false
    }

    private func quickApplyArtworkOnly(_ item: OnlineTrackMetadata) async {
        isDownloading = true
        downloadMessage = "Đang tải ảnh bìa độ phân giải cao..."
        errorMessage = nil

        do {
            let data = try await MusicMetadataClient.downloadArtwork(
                from: item.highResArtworkURL,
                fallbackURL: item.thumbnailURL
            )
            isDownloading = false
            onApply(item, data, .artworkOnly)
        } catch {
            isDownloading = false
            errorMessage = error.localizedDescription
        }
    }

    private func formatSeconds(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Preview sheet showing high-res cover art & all fetched metadata fields with 3 flexible apply modes.
private struct MetadataApplyPreviewSheet: View {
    let initialTrack: OnlineTrackMetadata
    let onApply: (_ metadata: OnlineTrackMetadata, _ artworkData: Data?, _ mode: MetadataApplyMode) -> Void
    let onClose: () -> Void

    @State private var track: OnlineTrackMetadata
    @State private var isEnriching: Bool = false
    @State private var isDownloading: Bool = false
    @State private var errorMessage: String? = nil

    init(
        initialTrack: OnlineTrackMetadata,
        onApply: @escaping (_ metadata: OnlineTrackMetadata, _ artworkData: Data?, _ mode: MetadataApplyMode) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.initialTrack = initialTrack
        self.onApply = onApply
        self.onClose = onClose
        _track = State(initialValue: initialTrack)
    }

    var body: some View {
        NavigationView {
            ZStack {
                ScrollView {
                    VStack(spacing: 16) {
                        coverPreviewCard
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption.weight(.medium))
                                .foregroundColor(.white)
                                .padding(10)
                                .frame(maxWidth: .infinity)
                                .background(Color.red.opacity(0.9))
                                .cornerRadius(9)
                        }
                        fieldsSummaryCard
                        applyButtonsCard
                    }
                    .padding(16)
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())

                if isDownloading {
                    ZStack {
                        Color.black.opacity(0.35).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("Đang tải ảnh bìa chất lượng cao...")
                                .font(.subheadline.weight(.medium))
                        }
                        .padding(20)
                        .background(Color(.systemBackground))
                        .cornerRadius(14)
                        .shadow(radius: 10)
                    }
                }
            }
            .navigationTitle("Xem trước Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Đóng") {
                        onClose()
                    }
                }
            }
            .task {
                if track.source == .deezer && track.deezerTrackId != nil {
                    isEnriching = true
                    track = await MusicMetadataClient.enrichIfNeeded(track)
                    isEnriching = false
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private var coverPreviewCard: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color(.tertiarySystemGroupedBackground))
                if let artURL = track.highResArtworkURL ?? track.thumbnailURL {
                    AsyncImage(url: artURL) { phase in
                        switch phase {
                        case .success(let image):
                            image
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                        case .empty:
                            ProgressView()
                        default:
                            Image(systemName: "photo")
                                .font(.largeTitle)
                                .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundColor(.secondary)
                }
            }
            .frame(width: 200, height: 200)
            .clipped()
            .cornerRadius(14)
            .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 3)

            Text("Nguồn: \(track.source.title) • Tự chuẩn hóa ≤800×800 JPEG 90%")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    private var fieldsSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Thông tin tìm được")
                    .font(.headline)
                Spacer()
                if isEnriching {
                    ProgressView()
                        .scaleEffect(0.8)
                }
            }

            infoRow("Tiêu đề", track.title)
            infoRow("Nghệ sĩ", track.artist)
            infoRow("Album", track.album)
            infoRow("Nghệ sĩ Album", track.albumArtist)
            infoRow("Thể loại", track.genre)
            infoRow("Năm phát hành", track.year)
            infoRow("Số bài (Track)", track.trackNumber)
            infoRow("Số đĩa (Disc)", track.discNumber)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(14)
    }

    @ViewBuilder
    private func infoRow(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .top, spacing: 10) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                    .frame(width: 108, alignment: .leading)
                Text(value)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
        }
    }

    private var applyButtonsCard: some View {
        VStack(spacing: 10) {
            Button {
                Task { await applyWithMode(.allFieldsAndArtwork) }
            } label: {
                Label("Áp dụng tất cả (Ảnh bìa + Metadata)", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(isDownloading)

            Button {
                Task { await applyWithMode(.fillEmptyFieldsOnly) }
            } label: {
                Label("Chỉ điền các trường đang trống", systemImage: "plus.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isDownloading)

            Button {
                Task { await applyWithMode(.artworkOnly) }
            } label: {
                Label("Chỉ tải Ảnh bìa", systemImage: "photo")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(isDownloading)
        }
    }

    private func applyWithMode(_ mode: MetadataApplyMode) async {
        isDownloading = true
        errorMessage = nil

        var downloadedArt: Data? = nil
        if track.highResArtworkURL != nil || track.thumbnailURL != nil {
            do {
                downloadedArt = try await MusicMetadataClient.downloadArtwork(
                    from: track.highResArtworkURL,
                    fallbackURL: track.thumbnailURL
                )
            } catch {
                if mode == .artworkOnly {
                    isDownloading = false
                    errorMessage = error.localizedDescription
                    return
                }
            }
        }

        isDownloading = false
        onApply(track, downloadedArt, mode)
    }
}
