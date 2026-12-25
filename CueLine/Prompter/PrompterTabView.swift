import SwiftUI
import SwiftData

/// 「提词」Tab：无选中稿件时给引导；有稿件（从稿件库进入过）直接进提词页。
/// 冷启动到跟读 ≤3 步：打开 App → 稿件库点稿件 → 即在此页（PRD 4.2）
struct PrompterTabView: View {
    @AppStorage("lastScriptID") private var lastScriptID: String = ""
    @Query(sort: \ScriptItem.updatedAt, order: .reverse) private var scripts: [ScriptItem]

    var body: some View {
        if let item = scripts.first(where: { $0.id.uuidString == lastScriptID }) {
            PrompterView(item: item)
                // id 含 updatedAt：稿件编辑保存后切到本页自动刷新内容
                .id("\(item.id.uuidString)-\(item.updatedAt.timeIntervalSince1970)")
        } else {
            NavigationStack {
                List {
                    Section("选择一篇稿件开始提词") {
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
                .navigationTitle("提词")
                .overlay {
                    if scripts.isEmpty {
                        ContentUnavailableView("请先在「稿件库」添加稿件", systemImage: "doc.text")
                    }
                }
            }
        }
    }
}
