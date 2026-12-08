# LRCEditor (SwiftUI iOS)

Ứng dụng biên tập lời bài hát đồng bộ `.lrc` viết bằng **Swift 5.9 + SwiftUI (iOS 15+)**, port kiến trúc và trải nghiệm UX từ **LRC Editor** & **LyricsView** của Musicolet 6.9, kèm một số cải tiến thực tế.

## Tính năng chính
- **3 chế độ đồng bộ mượt mà**:
  - **Thô (Simple)**: Soạn/dán/sao chép/mở tệp `.lrc` hoặc `.txt` (hỗ trợ tự nhận diện BOM UTF-8, UTF-16LE, UTF-16BE).
  - **Đồng bộ (Synced)**: Danh sách từng dòng lời với nút **Now** gắn timestamp theo thời điểm phát nhạc, tự trừ độ trễ phản xạ (mặc định `-250ms`, có thể tùy chỉnh `0..600ms`) khi nhạc đang chạy, tự cuộn tới dòng không trống kế tiếp, chạm nội dung hoặc giữ lâu timestamp để mở bảng chỉnh sửa chi tiết (`-`/`+` theo bước lượng tử `250ms` hoặc `1000ms` cho file ≥ 1 giờ, hỗ trợ nhập `\n` để tách dòng).
  - **Xem trước (Preview)**: Tự gộp các dòng trùng timestamp (lời song ngữ), highlight và tự cuộn dòng đang hát vào giữa màn hình, chạm dòng để tua, hỗ trợ chọn nhiều dòng để đặt vòng lặp **A-B Repeat**.
- **Trình phát nhạc offline (`AVPlayer`)**: Hỗ trợ MP3, M4A, WAV, FLAC, AIFF qua iOS Files app; có thanh tua (slider), lùi/tiến (mặc định 10s), tốc độ phát `0.5x–2.0x`, giữ sáng màn hình khi đang phát và tự tạm dừng khi mất audio session.
- **Tiện ích nâng cao**: Undo/Redo, Dịch toàn bộ timestamp (±ms), Sắp xếp theo thời gian, bảo toàn và chỉnh sửa Metadata Header (`[ti:]`, `[ar:]`, `[al:]`, `[au:]`, `[by:]`), tự lưu nháp.

## Cấu trúc thư mục
```text
LRCEditor/
├── Packages/LrcCore/           # Swift Package thuần (parse, serialize, BOM, binary search, A-B Repeat + XCTest)
├── App/
│   ├── LRCEditorApp.swift
│   ├── Info.plist              # Khai báo UTType .lrc, Files app, Background Audio
│   ├── Audio/AudioPlayerController.swift
│   ├── Models/
│   │   ├── LrcEditorViewModel.swift
│   │   └── LrcTextDocument.swift
│   ├── Views/                  # EditorRootView, SimpleLyricsView, SyncedLyricsListView, LineEditSheet, LyricsPreviewView, AudioControlBar, EditorSettingsSheet
│   └── Resources/Assets.xcassets/
├── project.yml                 # Cấu hình XcodeGen tự sinh LRCEditor.xcodeproj
└── .github/workflows/ios-build.yml
```

## Build `.ipa` tự động bằng GitHub Actions (từ máy Windows)
1. Khởi tạo Git repo **ngay bên trong thư mục `LRCEditor/`** và đẩy lên GitHub:
   ```powershell
   cd c:\Users\Admin\Documents\REA\LRCEditor
   git init
   git add .
   git commit -m "Initial SwiftUI LRCEditor port"
   git branch -M main
   git remote add origin https://github.com/<username>/<repo>.git
   git push -u origin main
   ```
2. Vào tab **Actions** trên GitHub → workflow **iOS Build & Test (SwiftUI)** sẽ tự động:
   - Chạy toàn bộ unit test của `LrcCore` (`swift test`)
   - Sinh `LRCEditor.xcodeproj` bằng `XcodeGen`
   - Kiểm tra compile trên iOS Simulator
   - Đóng gói và upload file **`LRCEditor-unsigned.ipa`** trong mục **Artifacts**
3. Tải `LRCEditor-unsigned.ipa` về Windows và cài lên iPhone bằng **Sideloadly**, **AltStore**, hoặc **SideStore**.

## Mở trực tiếp trên macOS (nếu có Xcode)
```bash
brew install xcodegen
xcodegen generate
open LRCEditor.xcodeproj
```
