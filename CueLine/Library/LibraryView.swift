import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// 文稿页（原「稿件库」，V0.0.048 改名；F-01/F-02：新建、编辑、删除、搜索、导入 .txt / .md）
///
/// 交互定稿（V0.0.048 第三轮界面改版）：
/// - 整行点按 = 进编辑页（ScriptEditorView，isNew: false）；行尾「▶ 提词」小胶囊 = 直接用这篇开拍
///   （沿用 lastScriptID + .cuelineSwitchToPrompter 跨 tab 跳到拍摄页）
/// - 行 = HStack：主体按钮（id scriptRow）+ 行尾独立按钮（id scriptRowPrompt）——按钮不能嵌在整行 Button 里
/// - 按压立即有反馈：高亮 + 轻微缩放（ScriptRowButtonStyle）+ 轻触感（UIImpactFeedbackGenerator .light）
/// - 编辑 / 删除：左滑 actions（编辑蓝 / 删除红 destructive），长按 contextMenu 作为补充入口
/// - 空库、搜索无结果都有空态；底部给 RootView 自绘的固定底栏让出 56pt
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ScriptItem.updatedAt, order: .reverse) private var scripts: [ScriptItem]
    @AppStorage("lastScriptID") private var lastScriptID = ""
    @State private var searchText = ""
    @State private var showImporter = false
    @State private var importError: String?
    @State private var editorRoute: EditorRoute?
    /// 编辑页点「▶ 开始提词」：等 sheet 完全收起后（onDismiss）再切到拍摄页，避免 sheet 还在收起就切 tab
    @State private var pendingPrompterItem: ScriptItem?

    /// 编辑器 sheet 的目标：区分「新建草稿」（取消 / 下滑关闭要删掉空壳）与已有文稿
    private struct EditorRoute: Identifiable {
        let item: ScriptItem
        let isNew: Bool
        var id: UUID { item.id }
    }

    /// 可导入类型：.txt / .md 都 conform 到 .plainText（.md = net.daringfireball.markdown），
    /// 这里再显式补一次 .md 兜底；不放 .text（它会把 .rtf 等富文本也放进选择器，读出来是标记源码）。
    private static let importTypes: [UTType] = {
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md"), !types.contains(md) { types.append(md) }
        return types
    }()

    var body: some View {
        NavigationStack {
            Group {
                if scripts.isEmpty {
                    ContentUnavailableView(
                        "还没有文稿",
                        systemImage: "doc.text",
                        description: Text("点右上角 + 新建或导入")
                    )
                } else if filtered.isEmpty {
                    // 搜索无结果也要有空态（旧版直接渲染空 List，像「点了没动静」）
                    ContentUnavailableView(
                        "没有匹配的文稿",
                        systemImage: "magnifyingglass",
                        description: Text("换个关键词试试")
                    )
                } else {
                    scriptList
                }
            }
            // 给底部固定栏让出空间（RootView 自绘底栏盖在内容下方 56pt）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: RootChrome.bottomBarHeight)
            }
            .navigationTitle("文稿")
            // 旧版默认 placement 在 iOS 26/27 上把搜索框藏在「下拉才出现」里，改为常驻显示
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "搜索文稿"
            )
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { addNew() } label: { Label("新建空白文稿", systemImage: "square.and.pencil") }
                        Button { showImporter = true } label: { Label("导入 .txt / .md 文件", systemImage: "square.and.arrow.down") }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("新建或导入")
                    .accessibilityIdentifier("libraryAddMenu")
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: Self.importTypes, allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .alert("导入失败", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
            .sheet(item: $editorRoute, onDismiss: {
                // 编辑页点过「▶ 开始提词」：sheet 收起后再切到拍摄页（跨 tab 跳转沿用 .cuelineSwitchToPrompter）
                if let pending = pendingPrompterItem {
                    pendingPrompterItem = nil
                    openInPrompter(pending)
                }
            }) { route in
                ScriptEditorView(item: route.item, isNew: route.isNew, onStartPrompt: { item in
                    pendingPrompterItem = item
                })
            }
        }
    }

    private var filtered: [ScriptItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return scripts }
        return scripts.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.content.localizedCaseInsensitiveContains(query)
        }
    }

    private var scriptList: some View {
        List {
            ForEach(filtered) { item in
                // 一行两个独立命中区（不能把按钮嵌在整行 Button 里）：
                // 主体整行 = 打开编辑页；行尾「▶ 提词」= 直接开拍
                HStack(spacing: 8) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        edit(item)
                    } label: {
                        ScriptRowLabel(item: item)
                    }
                    .buttonStyle(ScriptRowButtonStyle())
                    .accessibilityIdentifier("scriptRow")
                    .accessibilityHint("打开编辑页")

                    Button {
                        openInPrompter(item)
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "play.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("提词")
                                .font(.system(size: 12, weight: .bold))
                                .kerning(0.3)
                        }
                        .foregroundStyle(Color(red: 1.0, green: 0.58, blue: 0.53))
                        .padding(.leading, 9)
                        .padding(.trailing, 11)
                        .frame(height: 30)
                        .background(Capsule().fill(PrompterPalette.accentRed.opacity(0.16)))
                        .overlay(Capsule().strokeBorder(PrompterPalette.accentRed.opacity(0.46), lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressableControlStyle())
                    .accessibilityIdentifier("scriptRowPrompt")
                    .accessibilityLabel("提词")
                    .accessibilityHint("直接开始提词")
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        delete(item)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    Button {
                        edit(item)
                    } label: {
                        Label("编辑", systemImage: "square.and.pencil")
                    }
                    .tint(.blue)
                }
                .contextMenu {
                    Button {
                        edit(item)
                    } label: {
                        Label("编辑", systemImage: "square.and.pencil")
                    }
                    Button(role: .destructive) {
                        delete(item)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
    }

    /// 行尾「▶ 提词」/ 编辑页「▶ 开始提词」：设为当前提词稿并切到拍摄页（跨 tab 跳转沿用 lastScriptID + 通知）
    private func openInPrompter(_ item: ScriptItem) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        lastScriptID = item.id.uuidString
        NotificationCenter.default.post(name: .cuelineSwitchToPrompter, object: nil)
    }

    private func addNew() {
        // 先插草稿再进编辑器；取消 / 下滑关闭时由 ScriptEditorView 把草稿删掉（不留「未命名稿件」空壳）
        let item = ScriptItem(title: "", content: "")
        context.insert(item)
        editorRoute = EditorRoute(item: item, isNew: true)
    }

    /// 整行点按 / 左滑「编辑」/ 长按「编辑」→ 打开编辑页（V0.0.048：不再直接跳拍摄）
    private func edit(_ item: ScriptItem) {
        editorRoute = EditorRoute(item: item, isNew: false)
    }

    private func delete(_ item: ScriptItem) {
        // 删的是正在提词的稿子：清掉 lastScriptID，拍摄页自动回落「选择一篇文稿开始提词」列表
        if lastScriptID == item.id.uuidString { lastScriptID = "" }
        context.delete(item)
        // 显式落盘：SwiftData 自动保存要等 App 退后台才触发，被系统杀掉前可能丢删除（实测）
        try? context.save()
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            importError = e.localizedDescription
        case .success(let urls):
            guard let url = urls.first else { return }
            let secured = url.startAccessingSecurityScopedResource()
            defer { if secured { url.stopAccessingSecurityScopedResource() } }
            do {
                let raw = try readText(from: url)
                let name = url.deletingPathExtension().lastPathComponent
                let item = ScriptItem(title: name, content: raw)
                context.insert(item)
                do {
                    try context.save()
                } catch {
                    context.delete(item)
                    importError = "无法保存文稿：\(error.localizedDescription)"
                }
            } catch {
                importError = "无法读取文件：\(error.localizedDescription)"
            }
        }
    }

    /// 编码自动识别（F-02）：BOM → 无 BOM UTF-16 → UTF-8 → GB18030（GBK 超集）；
    /// 都解不开就抛错（旧版返回「(无法识别的编码)」把乱码静默导入成稿件）。
    /// 注意：Foundation 的 `.utf16` 解码极宽松（GBK 字节也能解成韩文乱码），
    /// 无脑放进候选会让 GBK 永远轮不到，所以必须先按 BOM / NUL 分布判断。
    private func readText(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let text = Self.decode(data) { return text }
        throw ImportEncodingError.unsupported
    }

    private enum ImportEncodingError: LocalizedError {
        case unsupported
        var errorDescription: String? { "无法识别的文件编码（支持 UTF-8 / UTF-16 / GBK）" }
    }

    private static let gb18030 = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
        )
    )

    /// 纯函数：字节 → 文本（无副作用，便于独立验证）
    static func decode(_ data: Data) -> String? {
        if data.isEmpty { return "" }
        // 1) BOM 优先
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(data: data.dropFirst(3), encoding: .utf8)
        }
        if data.starts(with: [0xFF, 0xFE]) {
            return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
        }
        if data.starts(with: [0xFE, 0xFF]) {
            return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
        }
        // 2) 无 BOM 的 UTF-16：ASCII 为主时每隔一个字节是 0x00
        if let utf16 = decodeBOMLessUTF16(data) { return utf16 }
        // 3) UTF-8（非法序列返回 nil，严格）
        if let s = String(data: data, encoding: .utf8) { return s }
        // 4) GB18030（GBK 超集）兜底；非法字节序列返回 nil
        return String(data: data, encoding: gb18030)
    }

    /// 无 BOM 的 UTF-16 粗判：采样前 4KB，看偶数 / 奇数位置上的 0x00 哪边占多数
    private static func decodeBOMLessUTF16(_ data: Data) -> String? {
        guard data.count >= 2, data.count % 2 == 0 else { return nil }
        let sample = data.prefix(4096)
        var evenZero = 0
        var oddZero = 0
        var index = 0
        for byte in sample {
            if byte == 0 {
                if index % 2 == 0 { evenZero += 1 } else { oddZero += 1 }
            }
            index += 1
        }
        let pairs = sample.count / 2
        guard pairs > 0 else { return nil }
        // UTF-16LE：ASCII 字符低字节在前，0x00 落在奇数位；UTF-16BE 反之
        if oddZero * 2 >= pairs && oddZero > evenZero * 4 {
            return String(data: data, encoding: .utf16LittleEndian)
        }
        if evenZero * 2 >= pairs && evenZero > oddZero * 4 {
            return String(data: data, encoding: .utf16BigEndian)
        }
        return nil
    }
}

/// 文稿行主体内容：标题 + 约 40 字单行预览（行尾留给独立的「▶ 提词」按钮，不再放 chevron）
private struct ScriptRowLabel: View {
    let item: ScriptItem

    /// 预览：换行压成空格、去掉空行，最多 40 字后加省略号；空稿显示「暂无内容」
    private var preview: String {
        let flat = item.content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !flat.isEmpty else { return "暂无内容" }
        return flat.count > 40 ? String(flat.prefix(40)) + "…" : flat
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 整行按压反馈：高亮 + 轻微缩放。
/// 旧版 `.buttonStyle(.plain)` 按下去没有任何视觉变化，用户会觉得「点了没动静、不丝滑」。
private struct ScriptRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(configuration.isPressed ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
