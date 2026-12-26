import SwiftUI
import SwiftData

extension Notification.Name {
    static let cuelineSwitchToPrompter = Notification.Name("cuelineSwitchToPrompter")
}

/// 底部固定栏与拍摄页工具栏共用的尺寸（V0.0.048）：
/// RootView 自绘底栏画在这里，PrompterView 的工具栏底边偏移用同一组常量，保证工具栏正好贴在底栏上方。
enum RootChrome {
    /// 底部固定栏内容区高度（不含底部安全区 / 指示条）
    static let bottomBarHeight: CGFloat = 56
    /// 拍摄页工具栏底边与底栏顶部的间隙
    static let dockGap: CGFloat = 7
    /// 拍摄页工具栏高度（五键等距、录制键居中）
    static let prompterDockHeight: CGFloat = 72
    /// 拍摄页工具栏左右留白
    static let prompterDockSideMargin: CGFloat = 10
}

/// 根容器共享的界面状态：全屏提词台（StageModeView）显示时隐藏底部固定栏
@MainActor
@Observable
final class RootChromeState {
    var isStageMode = false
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
        // 比例迁移（V0.0.048）：提词框默认高度「大」→「中」（panelHeightLevel 2 → 1）。
        // 一次性迁移（带标记）：只把「旧默认 2」改掉一次，之后用户再手动选「大」不会被反复改回；其它值不动
        let heightMigrationKey = "panelHeightLevelDefaultMigrated048"
        if !UserDefaults.standard.bool(forKey: heightMigrationKey) {
            if let level = UserDefaults.standard.object(forKey: "panelHeightLevel") as? Int, level == 2 {
                UserDefaults.standard.set(1, forKey: "panelHeightLevel")
            }
            UserDefaults.standard.set(true, forKey: heightMigrationKey)
        }
        #if DEBUG
        // UI 测试卫生：`-resetSettings` 启动参数把 17 个 @AppStorage 设置键还原为默认值
        // （XCUITest 拖滑杆落点有偏差，无法精确拖回默认档；仅 DEBUG 生效）
        // 注意：不重置 panelOpacity——外观浓度属于用户偏好，测试不动它
        if CommandLine.arguments.contains("-resetSettings") {
            for key in ["fontSize", "lineHeightRatio", "textMargin", "textAlign", "autoLineBreak", "featherFraction",
                        "readLineFraction", "autoSpeed", "recordCountdown", "panelHeightLevel",
                        "panelTopOffset", "mirrorH", "mirrorV",
                        "beautyEnabled", "beautySmooth", "beautyBright", "beautyClear"] {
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
    /// tag 约定（勿改）：0 = 文稿（LibraryView）· 1 = 拍摄（PrompterTabView）· 2 = 设置
    /// —— `statusBarHidden(tab == 1)`、VoiceTestHarness 的 `tab = 1`、`.cuelineSwitchToPrompter` 都依赖「1 = 拍摄」
    /// 默认页 = 拍摄（V0.0.049，用户 D1 反馈：打开 App 直接进拍摄界面，不再先落在文稿页）
    @State private var tab = 1
    @State private var chrome = RootChromeState()

    var body: some View {
        ZStack(alignment: .bottom) {
            // 系统 TabView 只当页面容器（保留各页状态）；系统 tabBar 外观隐藏，底部固定栏由 BottomTabBar 自绘
            TabView(selection: $tab) {
                LibraryView()
                    .tabItem { Label("文稿", systemImage: "doc.text") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(0)
                PrompterTabView()
                    .tabItem { Label("拍摄", systemImage: "camera.fill") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(1)
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(2)
            }
            // 拍摄页（Tab 1）使用自绘状态行（QCam 同款）：隐藏系统状态栏，避免与顶部状态行重叠
            .statusBarHidden(tab == 1)
            .environment(chrome)
            .onAppear {
                seedSamplesIfNeeded()
                #if DEBUG
                if VoiceTestHarness.isActive {
                    VoiceTestHarness.prepareAndSelect(context)
                    tab = 1 // 自动验证：直接进拍摄页
                }
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(for: .cuelineSwitchToPrompter)) { _ in
                withAnimation(.easeInOut(duration: 0.2)) { tab = 1 }
            }

            // 自绘全宽固定底栏（不缩在中间、贴底铺满）：拍摄（最左）· 文稿 · 设置；全屏提词台时隐藏
            if !chrome.isStageMode {
                BottomTabBar(selection: $tab)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // 键盘弹起时底栏仍贴屏幕最底（不跟着键盘往上顶）
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    /// 首次启动预置两篇示例稿，打开即测
    private func seedSamplesIfNeeded() {
        guard allScripts.isEmpty else { return }
        for (title, content) in SampleScripts.items {
            context.insert(ScriptItem(title: title, content: content))
        }
    }
}

/// 底部固定栏（V0.0.048 自绘）：全宽贴底、左右铺满，顶部细分隔线 + 深色玻璃底，底部安全区由背景延伸铺满。
/// 三项等距：拍摄（最左，红色相机图标）· 文稿 · 设置；选中项白色加粗，其余灰。
/// 高 = RootChrome.bottomBarHeight（56）+ 底部安全区（Home 指示条 34）。
struct BottomTabBar: View {
    @Binding var selection: Int

    private static let idleColor = Color(red: 139 / 255, green: 147 / 255, blue: 160 / 255)

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.15))
                .frame(height: 0.5)
            HStack(spacing: 0) {
                tabButton(id: "tabShoot", title: "拍摄", icon: "camera.fill", tag: 1,
                          iconTint: PrompterPalette.accentRed)
                tabButton(id: "tabScripts", title: "文稿", icon: "doc.text", tag: 0)
                tabButton(id: "tabSettings", title: "设置", icon: "gearshape", tag: 2)
            }
            .frame(height: RootChrome.bottomBarHeight)
            .padding(.horizontal, 10)
        }
        .padding(.bottom, ScreenInsets.bottom)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [Color(red: 22 / 255, green: 24 / 255, blue: 30 / 255).opacity(0.95),
                             Color(red: 7 / 255, green: 8 / 255, blue: 10 / 255)],
                    startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func tabButton(id: String, title: String, icon: String, tag: Int, iconTint: Color? = nil) -> some View {
        let selected = selection == tag
        return Button {
            guard selection != tag else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            selection = tag
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: selected ? .bold : .semibold))
                    .frame(height: 22)
                    .foregroundStyle(iconTint ?? (selected ? Color.white : Self.idleColor))
                Text(title)
                    .font(.system(size: 10.5, weight: selected ? .bold : .semibold))
                    .kerning(0.5)
                    .foregroundStyle(selected ? Color.white : Self.idleColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableControlStyle())
        .accessibilityIdentifier(id)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
