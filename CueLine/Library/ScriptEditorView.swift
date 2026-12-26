import SwiftUI
import SwiftData

/// 文稿编辑页（粘贴导入 / 手写，标题+正文）
/// V0.0.048：底部新增红色主按钮「▶ 开始提词」（id editorStartPrompt）——先保存（含新建草稿）→ 关闭编辑页 →
/// 回到文稿列表后由 LibraryView 触发 openInPrompter；键盘弹起时按钮跟到键盘上方（safeAreaInset）。
/// 「保存」仍只是保存回列表；「取消」仍走 discardDraftIfNeeded()（新建草稿删掉空壳）。
struct ScriptEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let item: ScriptItem
    /// 新建草稿：还没保存过；取消 / 下滑关闭时把空壳从库中删掉，不留「未命名稿件」垃圾
    private let isNew: Bool
    /// 点「▶ 开始提词」保存成功后回调（LibraryView 记下来，等 sheet 收起后再切到拍摄页）；nil = 只保存并关闭（如从拍摄页编辑）
    private let onStartPrompt: ((ScriptItem) -> Void)?
    @State private var title: String
    @State private var content: String
    @State private var didSave = false
    @State private var didDiscard = false
    @State private var saveError: String?

    init(item: ScriptItem, isNew: Bool = false, onStartPrompt: ((ScriptItem) -> Void)? = nil) {
        self.item = item
        self.isNew = isNew
        self.onStartPrompt = onStartPrompt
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
            // 底部红色主按钮：safeAreaInset 让它在键盘弹起时自动跟到键盘上方
            .safeAreaInset(edge: .bottom, spacing: 0) {
                startPromptBar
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

    /// 底部主按钮「▶ 开始提词」（V0.0.048）：保存后直接进场拍摄
    private var startPromptBar: some View {
        Button {
            saveAndStartPrompt()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .bold))
                Text("开始提词")
                    .font(.system(size: 15, weight: .bold))
                    .kerning(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(
                Capsule().fill(
                    LinearGradient(colors: [Color(red: 1.0, green: 0.40, blue: 0.34),
                                            Color(red: 0.90, green: 0.23, blue: 0.18)],
                                   startPoint: .top, endPoint: .bottom))
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: Color(red: 0.90, green: 0.23, blue: 0.18).opacity(0.45), radius: 10, y: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableControlStyle())
        .accessibilityIdentifier("editorStartPrompt")
        .accessibilityLabel("开始提词")
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }

    private func save() {
        guard !didSave else { return } // 快速连点「保存」只生效一次
        guard persist() else { return }
        dismiss()
    }

    /// 「▶ 开始提词」：先保存（新建草稿也存，显式 try context.save() 与「保存」同一逻辑）→ 通知列表 → 关闭编辑页
    private func saveAndStartPrompt() {
        guard !didSave else { return }
        guard persist() else { return }
        onStartPrompt?(item)
        dismiss()
    }

    /// 保存（校验 + 显式落盘）：成功置 didSave 并返回 true；失败弹「保存失败」不关闭
    @discardableResult
    private func persist() -> Bool {
        item.title = trimmedTitle.isEmpty ? "未命名稿件" : trimmedTitle
        item.content = content
        item.updatedAt = Date()
        // 显式落盘：只靠 SwiftData 自动保存的话，App 被系统杀掉前可能还没写盘（实测丢修改）
        do {
            try context.save()
            didSave = true
            return true
        } catch {
            saveError = "保存失败：\(error.localizedDescription)"
            return false
        }
    }

    private func discardDraftIfNeeded() {
        guard isNew, !didSave, !didDiscard else { return }
        didDiscard = true
        context.delete(item)
        try? context.save()
    }
}
