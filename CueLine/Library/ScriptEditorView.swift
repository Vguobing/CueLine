import SwiftUI
import SwiftData

/// 稿件编辑页（粘贴导入 / 手写，标题+正文）
struct ScriptEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: ScriptItem
    /// 新建草稿：还没保存过；取消 / 下滑关闭时把空壳从库中删掉，不留「未命名稿件」垃圾
    private let isNew: Bool
    @State private var title: String
    @State private var content: String
    @State private var didSave = false
    @State private var didDiscard = false
    @State private var saveError: String?

    init(item: ScriptItem, isNew: Bool = false) {
        self.item = item
        self.isNew = isNew
        // 新建草稿标题从空开始（占位符「标题」），保存时为空才回落「未命名稿件」
        _title = State(initialValue: isNew ? "" : item.title)
        _content = State(initialValue: item.content)
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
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
                    Button("保存") { save() }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        discardDraftIfNeeded()
                        dismiss()
                    }
                }
            }
            .alert("保存失败", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }
        // 下滑关闭（没点保存）也走草稿清理；保存过的 / 已有稿件不受影响
        .onDisappear { discardDraftIfNeeded() }
    }

    private func save() {
        guard !didSave else { return } // 快速连点「保存」只生效一次
        item.title = trimmedTitle.isEmpty ? "未命名稿件" : trimmedTitle
        item.content = content
        item.updatedAt = Date()
        // 显式落盘：只靠 SwiftData 自动保存的话，App 被系统杀掉前可能还没写盘（实测丢修改）
        do {
            try context.save()
            didSave = true
            dismiss()
        } catch {
            saveError = "保存失败：\(error.localizedDescription)"
        }
    }

    private func discardDraftIfNeeded() {
        guard isNew, !didSave, !didDiscard else { return }
        didDiscard = true
        context.delete(item)
        try? context.save()
    }
}
