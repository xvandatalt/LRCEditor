import SwiftUI
import UIKit

/// Plain-text editing mode mirroring Musicolet's `group_simpleLrc`
/// (`et_lyrics`, `iv_selectAll`, `iv_paste`, plus Load `.lrc` & Clear).
struct SimpleLyricsView: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    let onImportLyrics: () -> Void
    let onSearchLrcLib: () -> Void

    @FocusState private var isEditorFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $viewModel.rawText)
                    .font(.system(.body, design: .monospaced))
                    .padding(10)
                    .focused($isEditorFocused)
                    .modifier(HideScrollBackgroundIfAvailable())
                    .background(Color(.systemBackground))

                if viewModel.rawText.isEmpty {
                    Text("Dán hoặc gõ lời bài hát vào đây…\nSau đó chuyển sang tab Đồng bộ (Synced) để gắn mốc thời gian.")
                        .font(.body)
                        .foregroundColor(.secondary.opacity(0.7))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 18)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        onSearchLrcLib()
                    } label: {
                        Label("Tải lời online", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)

                    Button {
                        onImportLyrics()
                    } label: {
                        Label("Mở .LRC", systemImage: "folder")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        if let clip = UIPasteboard.general.string {
                            let trimmed = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                            if viewModel.rawText.isEmpty {
                                viewModel.rawText = trimmed
                            } else {
                                viewModel.rawText += "\n" + trimmed
                            }
                            viewModel.showBanner("Đã dán từ bảng nhớ tạm")
                        } else {
                            viewModel.showBanner("Bảng nhớ tạm trống")
                        }
                    } label: {
                        Label("Dán", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        UIPasteboard.general.string = viewModel.rawText
                        viewModel.showBanner("Đã sao chép toàn bộ lời")
                    } label: {
                        Label("Sao chép", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.rawText.isEmpty)

                    Button(role: .destructive) {
                        viewModel.rawText = ""
                        viewModel.lines = []
                        viewModel.currentFileName = nil
                    } label: {
                        Label("Xóa", systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .disabled(viewModel.rawText.isEmpty)

                    if isEditorFocused {
                        Button("Ẩn bàn phím") {
                            isEditorFocused = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
            }
            .background(Color(.secondarySystemBackground))
        }
    }
}
