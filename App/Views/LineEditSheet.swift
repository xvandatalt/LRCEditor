import LrcCore
import SwiftUI

/// Edit single LRC line modal mirroring Musicolet's `dialog_lyrics_line_edit.xml`, `q4`, `d3`, and `u0`:
/// - Quantized `-` / `+` buttons (`250ms` or `1000ms` for hour-long tracks)
/// - Direct timestamp editing (`mm:ss.xx` or `hh:mm:ss`) or clear to untimed
/// - Multiline text editor (newlines automatically split into multiple LRC lines on Save)
/// - Delete line action
struct LineEditSheet: View {
    let line: LrcLine
    let isHourLong: Bool
    let maxDurationMs: Int64?
    let onSave: (String, String) -> String?
    let onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var timeText: String
    @State private var bodyText: String
    @State private var validationError: String? = nil

    init(
        line: LrcLine,
        isHourLong: Bool,
        maxDurationMs: Int64?,
        onSave: @escaping (String, String) -> String?,
        onRemove: @escaping () -> Void
    ) {
        self.line = line
        self.isHourLong = isHourLong
        self.maxDurationMs = maxDurationMs
        self.onSave = onSave
        self.onRemove = onRemove
        _timeText = State(
            initialValue: line.isTimed
                ? LrcTimeCodec.formatTime(ms: line.timeMs, isHourLong: isHourLong)
                : ""
        )
        _bodyText = State(initialValue: line.text)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 10) {
                        Button {
                            nudge(direction: -1)
                        } label: {
                            Image(systemName: "minus")
                                .font(.headline)
                                .frame(width: 44, height: 40)
                        }
                        .buttonStyle(.bordered)

                        TextField(isHourLong ? "hh:mm:ss" : "mm:ss.xx", text: $timeText)
                            .font(.system(.body, design: .monospaced))
                            .multilineTextAlignment(.center)
                            .keyboardType(.numbersAndPunctuation)
                            .textFieldStyle(.roundedBorder)

                        Button {
                            nudge(direction: 1)
                        } label: {
                            Image(systemName: "plus")
                                .font(.headline)
                                .frame(width: 44, height: 40)
                        }
                        .buttonStyle(.bordered)
                    }

                    if !timeText.isEmpty {
                        Button(role: .destructive) {
                            timeText = ""
                            validationError = nil
                        } label: {
                            Label("Xóa mốc thời gian (chuyển thành dòng thô)", systemImage: "xmark.circle")
                                .font(.footnote)
                        }
                    }

                    if let validationError {
                        Text(validationError)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                } header: {
                    Text("Mốc thời gian (bước \(isHourLong ? "1000ms" : "250ms"))")
                }

                Section {
                    TextEditor(text: $bodyText)
                        .frame(minHeight: 110)
                        .font(.body)
                } header: {
                    Text("Nội dung lời")
                } footer: {
                    Text("Nếu nhập nhiều dòng (xuống dòng), app sẽ tự tách thành nhiều dòng LRC giữ cùng mốc thời gian.")
                }

                Section {
                    Button(role: .destructive) {
                        onRemove()
                        dismiss()
                    } label: {
                        Label("Xóa dòng này", systemImage: "trash")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                }
            }
            .navigationTitle("Chỉnh sửa dòng")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Hủy") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Lưu") {
                        if let err = onSave(timeText, bodyText) {
                            validationError = err
                        } else {
                            dismiss()
                        }
                    }
                    .font(.body.weight(.semibold))
                }
            }
        }
        .navigationViewStyle(.stack)
        .modifier(MediumLargeSheetDetentsIfAvailable())
    }

    private func nudge(direction: Int) {
        validationError = nil
        let trimmed = timeText.trimmingCharacters(in: .whitespacesAndNewlines)

        let baseMs: Int64
        if trimmed.isEmpty {
            baseMs = max(0, line.timeMs)
        } else if let parsed = LrcTimeCodec.parseTime(trimmed) {
            baseMs = parsed
        } else {
            // Reset to original valid timestamp and show format hint (mirrors q4.onClick)
            if line.isTimed {
                timeText = LrcTimeCodec.formatTime(ms: line.timeMs, isHourLong: isHourLong)
            }
            validationError = "Định dạng hợp lệ: mm:ss.xx hoặc hh:mm:ss"
            return
        }

        let updated = LrcTimeCodec.nudgeTime(
            currentMs: baseMs,
            direction: direction,
            isHourLong: isHourLong,
            maxDurationMs: maxDurationMs
        )
        timeText = LrcTimeCodec.formatTime(ms: updated, isHourLong: isHourLong)
    }
}
