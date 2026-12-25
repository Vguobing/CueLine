import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// 稿件库（F-01/F-02：新建、编辑、删除、搜索、导入 .txt / .md）
struct LibraryView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ScriptItem.updatedAt, order: .reverse) private var scripts: [ScriptItem]
    @AppStorage("lastScriptID") private var lastScriptID = ""
    @State private var searchText = ""
    @State private var showImporter = false
    @State private var importError: String?
    @State private var editingItem: ScriptItem?

    var body: some View {
        NavigationStack {
            Group {
                if scripts.isEmpty {
                    ContentUnavailableView(
                        "还没有稿件",
                        systemImage: "doc.text",
                        description: Text("点右上角 + 新建或导入")
                    )
                } else {
                    scriptList
                }
            }
            .navigationTitle("稿件库")
            .searchable(text: $searchText, prompt: "搜索稿件")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { addNew() } label: { Label("新建空白稿件", systemImage: "square.and.pencil") }
                        Button { showImporter = true } label: { Label("导入 .txt / .md 文件", systemImage: "square.and.arrow.down") }
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.text, .plainText], allowsMultipleSelection: false) { result in
                handleImport(result)
            }
            .alert("导入失败", isPresented: .init(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(importError ?? "") }
            .sheet(item: $editingItem) { item in ScriptEditorView(item: item) }
        }
    }

    private var filtered: [ScriptItem] {
        searchText.isEmpty ? scripts : scripts.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.content.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var scriptList: some View {
        List {
            ForEach(filtered) { item in
                NavigationLink(value: item.id) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.headline)
                            Text(item.content.prefix(40).replacingOccurrences(of: "\n", with: " ") + (item.content.count > 40 ? "…" : ""))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        // 明确的「使用脚本」入口：一键设为当前提词稿并切到提词页
                        Button {
                            lastScriptID = item.id.uuidString
                            NotificationCenter.default.post(name: .cuelineSwitchToPrompter, object: nil)
                        } label: {
                            Label("使用脚本", systemImage: "play.rectangle")
                                .labelStyle(.iconOnly)
                                .font(.body)
                                .foregroundStyle(.green)
                                .frame(width: 40, height: 44)
                        }
                        .buttonStyle(.borderless)
                        // 可见的编辑按钮（编辑不再藏在左滑手势里）
                        Button {
                            editingItem = item
                        } label: {
                            Label("编辑", systemImage: "square.and.pencil")
                                .labelStyle(.iconOnly)
                                .font(.body)
                                .foregroundStyle(.blue)
                                .frame(width: 40, height: 44)
                        }
                        .buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                }
                .navigationDestination(for: UUID.self) { id in
                    if let item = scripts.first(where: { $0.id == id }) {
                        PrompterView(item: item)
                            .onAppear { lastScriptID = item.id.uuidString }
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { delete(item) } label: { Label("删除", systemImage: "trash") }
                }
            }
        }
    }

    private func addNew() {
        let item = ScriptItem(title: "未命名稿件", content: "")
        context.insert(item)
        editingItem = item
    }

    private func delete(_ item: ScriptItem) {
        context.delete(item)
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
            } catch {
                importError = "无法读取文件：\(error.localizedDescription)"
            }
        }
    }

    /// 编码自动识别：UTF-8 → UTF-16 → GBK 兜底（F-02）
    private func readText(from url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        let encodings: [String.Encoding] = [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian]
        for enc in encodings {
            if let s = String(data: data, encoding: enc) { return s }
        }
        let gbk = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
        return gbk ?? "(无法识别的编码)"
    }
}
