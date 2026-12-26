import SwiftUI
import SwiftData

/// 「拍摄」Tab（V0.0.048 底栏最左）：无选中文稿时给引导；有文稿（从文稿页进入过）直接进拍摄页。
/// 冷启动到跟读 ≤3 步：打开 App → 文稿页点「▶ 提词」→ 即在此页（PRD 4.2）
struct PrompterTabView: View {
    @AppStorage("lastScriptID") private var lastScriptID: String = ""
    @Query(sort: \ScriptItem.updatedAt, order: .reverse) private var scripts: [ScriptItem]

    var body: some View {
        if let item = scripts.first(where: { $0.id.uuidString == lastScriptID }) {
            PrompterView(item: item)
                // id 含 updatedAt：文稿编辑保存后切到本页自动刷新内容
                .id("\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)")
        } else {
            NavigationStack {
                List {
                    Section("选择一篇文稿开始提词") {
                        ForEach(scripts) { item in
                            Button {
                                lastScriptID = item.id.uuidString
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.headline).foregroundStyle(.primary)
                                    Text(item.content.prefix(40).replacingOccurrences(of: "\n", with: " "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                }
                // 给底部固定栏让出空间（RootView 自绘底栏盖在内容下方 56pt）
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.clear.frame(height: RootChrome.bottomBarHeight)
                }
                .navigationTitle("拍摄")
                .overlay {
                    if scripts.isEmpty {
                        ContentUnavailableView("请先在「文稿」添加文稿", systemImage: "doc.text")
                    }
                }
            }
        }
    }
}
