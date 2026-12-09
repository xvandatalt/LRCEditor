# Tag & LRC Editor (iOS SwiftUI + Rust `lofty`)

Ứng dụng **Audio Tag Editor + Synchronized LRC Lyrics Editor** thuần iOS (**SwiftUI**, **iOS 15.0+**) được thiết kế theo kiến trúc luồng làm việc `Tag2Activity` → `LyricsEditActivity` của Musicolet 6.9.

## Tính năng chính

### 1. Màn hình chính — Tag Editor đa định dạng (`TagEditorRootView`)
- **Đọc & ghi tag thật đa định dạng** bằng engine Rust `lofty` (`Native/TagEngineRust` → `TagEngine.xcframework`): **MP3 (ID3v2), FLAC, M4A/MP4/ALAC, OGG, OPUS, WAV, AIFF**.
- **11 trường Metadata đầy đủ**: Title, Album, Artist, Album Artist, Composer, Genre, Lyricist, Comment (nhiều dòng), Track No, Disc No, Year.
- **Chỉnh sửa hàng loạt (Batch Editing)**: chọn nhiều bài cùng lúc — trường có giá trị khác nhau tự để trống (*"Không đổi"*), khi lưu không ghi đè mất tag riêng của từng bài.
- **Ảnh bìa Album**: đổi ảnh từ Thư viện Ảnh (`PHPickerViewController`, hỗ trợ iOS 15+), Files hoặc **tải trực tuyến độ phân giải cao từ Apple iTunes (VN/Quốc tế) & Deezer**; xóa ảnh, hoàn tác; tự động chuẩn hóa EXIF, thu nhỏ tối đa **800×800 px** và nén **JPEG 90%**.
- **Tìm & điền Metadata tự động online**: tìm theo tên bài/nghệ sĩ trên **iTunes (VN/Quốc tế)** và **Deezer**, so khớp thời lượng (`±3s`), cho chọn *Áp dụng tất cả*, *Chỉ điền các trường trống* hoặc *Chỉ tải ảnh bìa*.
- **Ghi tệp an toàn trên iOS Sandbox**: kiểm tra dung lượng trống `>= 1.2×` kích thước tệp, ghi trên bản sao tạm rồi thay thế atomic qua `NSFileCoordinator` (tự động đề xuất xuất bản sao qua `.fileExporter` nếu thư mục gốc chỉ đọc).

### 2. Màn hình theo yêu cầu — LRC Editor (`EditorRootView`)
- Mở trực tiếp từ nút **"Chỉnh sửa Lời bài hát nhúng (LRC)"** trong Tag Editor (tự động nạp lời nhúng + nạp sẵn bài nhạc vào trình phát để gắn timestamp ngay), hoặc mở trình sửa tệp `.lrc` rời độc lập.
- **3 chế độ**: **Thô (Simple)** · **Đồng bộ (Synced)** · **Xem trước (Preview Karaoke + A-B Repeat)**.
- **Tìm & tải lời trực tiếp từ LRCLIB (`lrclib.net`)**: tự điền sẵn Tiêu đề/Nghệ sĩ/Album/Thời lượng để khớp chính xác (`/api/get`) hoặc tìm mở rộng (`/api/search`), xem trước và tải ngay lời đồng bộ `.lrc` hoặc lời thô vào Tag Editor / LRC Editor.
- **Trình phát âm thanh offline** (`AVPlayer`): tốc độ `0.5×–2.0×`, tua `±skipSeconds`, tự giữ sáng màn hình khi phát, tự dừng khi ghi lại file nhạc.
- **Bù độ trễ phản xạ mặc định `250 ms`** (tùy chỉnh `0–1000 ms`), dịch toàn bộ mốc thời gian (`-500 / -100 / +100 / +500 ms`), Undo/Redo, hỗ trợ đọc/xuất UTF-8 / UTF-16 BOM.

## Cấu trúc thư mục

```text
LRCEditor/
├── Native/TagEngineRust/      # Rust lofty C-FFI staticlib + unit tests -> TagEngine.xcframework
├── Packages/LrcCore/          # Swift Package thuần (Parser, TimeCodec, Serializer, LyricsIndex + XCTest)
├── App/
│   ├── LRCEditorApp.swift     # Entry point (TagEditorRootView làm root + onOpenURL audio/lrc)
│   ├── Tagging/               # AudioTagModels, TagEngineBridge, ArtworkProcessor
│   ├── Audio/                 # AudioPlayerController (AVPlayer)
│   ├── Models/                # TagEditorViewModel, LrcEditorViewModel, LrcTextDocument
│   └── Views/                 # TagEditorRootView, PhotoLibraryPicker, EditorRootView & LRC views
├── project.yml                # Cấu hình XcodeGen (iOS 15.0+)
└── .github/workflows/ios-build.yml  # GitHub Actions macos-15: cargo test + xcframework + swift test + unsigned .ipa
```

## Build trên GitHub Actions (`macos-15`)

Mỗi lần push lên `main` hoặc chạy thủ công **Workflow Dispatch** trên GitHub Actions:
1. Chạy `cargo test` cho `Native/TagEngineRust`.
2. Biên dịch `TagEngine.xcframework` (iOS device `arm64` + Simulator universal `arm64`/`x86_64`, target iOS 15.0).
3. Chạy `swift test` cho `Packages/LrcCore`.
4. Chạy `xcodegen generate`, kiểm tra biên dịch Simulator và đóng gói artifact **`LRCEditor-unsigned.ipa`**.
