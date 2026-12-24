import SwiftUI
import SwiftData

/// 稿件编辑页（粘贴导入 / 手写，标题+正文）
struct ScriptEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: ScriptItem
    @State private var title: String
    @State private var content: String

    init(item: ScriptItem) {
        self.item = item
        _title = State(initialValue: item.title)
        _content = State(initialValue: item.content)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("标题", text: $title)
                Section("正文（可直接粘贴）") {
                    TextEditor(text: $content)
                        .frame(minHeight: 320)
                        .font(.body)
                }
                Section {
                    Text("\(content.count) 字 · 分段以空行分隔")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("编辑稿件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        item.title = title.isEmpty ? "未命名稿件" : title
                        item.content = content
                        item.updatedAt = Date()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
