import LrcCore
import SwiftUI

/// Settings, global timestamp shift tool, and LRC ID header metadata editor.
struct EditorSettingsSheet: View {
    @ObservedObject var viewModel: LrcEditorViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var shiftInputMs: String = "0"

    var body: some View {
        NavigationView {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Bù độ trễ phản xạ khi bấm Now")
                            Spacer()
                            Text("-\(viewModel.reactionCompensationMs) ms")
                                .font(.body.monospacedDigit().weight(.semibold))
                                .foregroundColor(.accentColor)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(viewModel.reactionCompensationMs) },
                                set: { viewModel.reactionCompensationMs = Int64($0.rounded()) }
                            ),
                            in: 0...600,
                            step: 25
                        )
                    }

                    Stepper(
                        "Bước tua nhanh / lùi: \(viewModel.skipIntervalSeconds) giây",
                        value: $viewModel.skipIntervalSeconds,
                        in: 2...30
                    )
                } header: {
                    Text("Đồng bộ & Điều khiển")
                } footer: {
                    Text("Musicolet mặc định trừ 250 ms khi bạn bấm gắn mốc lúc nhạc đang phát để bù thời gian phản xạ tay.")
                }

                Section {
                    HStack {
                        TextField("Ví dụ: -500 hoặc 250", text: $shiftInputMs)
                            .keyboardType(.numbersAndPunctuation)
                            .font(.system(.body, design: .monospaced))

                        Button("Áp dụng") {
                            let cleaned = shiftInputMs.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let delta = Int64(cleaned), delta != 0 {
                                viewModel.shiftAllTimestamps(byMs: delta)
                                shiftInputMs = "0"
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        ForEach([-500, -250, 250, 500], id: \.self) { delta in
                            Button(delta > 0 ? "+\(delta)ms" : "\(delta)ms") {
                                viewModel.shiftAllTimestamps(byMs: Int64(delta))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                } header: {
                    Text("Dịch toàn bộ timestamp (±ms)")
                }

                Section {
                    Toggle("Giữ thẻ Metadata khi xuất (.lrc)", isOn: $viewModel.includeMetadataOnExport)
                    Toggle("Định dạng phút 2 chữ số ([00:05.25])", isOn: $viewModel.twoDigitMinutesOnExport)
                } header: {
                    Text("Định dạng xuất tệp")
                }

                Section {
                    metaField("Tên bài hát [ti:]", binding: \.title)
                    metaField("Nghệ sĩ [ar:]", binding: \.artist)
                    metaField("Album [al:]", binding: \.album)
                    metaField("Tác giả lời [au:]", binding: \.author)
                    metaField("Người tạo LRC [by:]", binding: \.by)
                } header: {
                    Text("Thẻ Metadata LRC")
                }
            }
            .navigationTitle("Cài đặt & Metadata")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") {
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func metaField(_ placeholder: String, binding keyPath: WritableKeyPath<LrcMetadata, String?>) -> some View {
        TextField(
            placeholder,
            text: Binding(
                get: { viewModel.metadata[keyPath: keyPath] ?? "" },
                set: { newVal in
                    viewModel.metadata[keyPath: keyPath] = newVal.isEmpty ? nil : newVal
                }
            )
        )
    }
}
