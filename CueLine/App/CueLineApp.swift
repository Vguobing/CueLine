import SwiftUI
import SwiftData

extension Notification.Name {
    static let cuelineSwitchToPrompter = Notification.Name("cuelineSwitchToPrompter")
}

@main
struct CueLineApp: App {
    /// 稿件数据库容器：通过 ScriptMigrationPlan（ScriptSchemaV1 版本化壳子）打开，以后加字段/改结构走正规迁移。
    /// 说明：SwiftUI 的 `.modelContainer(for:)` 修饰器没有 migrationPlan 参数，故手动建容器再 `.modelContainer(container)` 挂上；
    /// 存储位置与原来完全一致（ModelConfiguration 默认 default.store）。
    private let container: ModelContainer

    init() {
        // 外观迁移（V0.0.047）：旧版默认「不透明度 80%」叠在毛玻璃上近乎全黑（用户反馈变成黑框）→ 新默认 35%；
        // 存的是旧默认值（0.80，或本版试装过的 0.55 中间默认）时自动换成新默认，用户手动调过的值不动
        if let v = UserDefaults.standard.object(forKey: "panelOpacity") as? Double,
           abs(v - 0.80) < 0.001 || abs(v - 0.55) < 0.001 {
            UserDefaults.standard.set(0.35, forKey: "panelOpacity")
        }
        #if DEBUG
        // UI 测试卫生：`-resetSettings` 启动参数把 13 个 @AppStorage 设置键还原为默认值
        // （XCUITest 拖滑杆落点有偏差，无法精确拖回默认档；仅 DEBUG 生效）
        // 注意：不重置 panelOpacity——外观浓度属于用户偏好，测试不动它
        if CommandLine.arguments.contains("-resetSettings") {
            for key in ["fontSize", "lineHeightRatio", "textMargin", "textAlign", "autoLineBreak", "featherFraction",
                        "readLineFraction", "autoSpeed", "recordCountdown", "panelHeightLevel",
                        "panelTopOffset", "mirrorH", "mirrorV"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        #endif
        let schema = Schema(versionedSchema: ScriptSchemaV1.self)
        let config = ModelConfiguration(schema: schema)
        do {
            container = try ModelContainer(for: schema, migrationPlan: ScriptMigrationPlan.self, configurations: [config])
        } catch {
            fatalError("无法打开稿件数据库：\(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(container)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query private var allScripts: [ScriptItem]
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            LibraryView()
                .tabItem { Label("稿件库", systemImage: "doc.text") }
                .tag(0)
            PrompterTabView()
                .tabItem { Label("提词", systemImage: "rectangle.and.text.magnifyingglass") }
                .tag(1)
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(2)
        }
        // 提词页（Tab 1）使用自绘状态行（QCam 同款）：隐藏系统状态栏，避免与顶部状态行重叠
        .statusBarHidden(tab == 1)
        .onAppear {
            seedSamplesIfNeeded()
            #if DEBUG
            if VoiceTestHarness.isActive {
                VoiceTestHarness.prepareAndSelect(context)
                tab = 1 // 自动验证：直接进提词页
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: .cuelineSwitchToPrompter)) { _ in
            withAnimation(.easeInOut(duration: 0.2)) { tab = 1 }
        }
    }

    /// 首次启动预置两篇示例稿，打开即测
    private func seedSamplesIfNeeded() {
        guard allScripts.isEmpty else { return }
        for (title, content) in SampleScripts.items {
            context.insert(ScriptItem(title: title, content: content))
        }
    }
}
