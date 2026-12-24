import SwiftUI
import SwiftData

@main
struct CueLineApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: ScriptItem.self)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var allScripts: [ScriptItem]

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("稿件库", systemImage: "doc.text") }
            PrompterTabView()
                .tabItem { Label("提词", systemImage: "rectangle.and.text.magnifyingglass") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .onAppear { seedSamplesIfNeeded() }
    }

    /// 首次启动预置两篇示例稿，打开即测
    private func seedSamplesIfNeeded() {
        guard allScripts.isEmpty else { return }
        for (title, content) in SampleScripts.items {
            context.insert(ScriptItem(title: title, content: content))
        }
    }
}
