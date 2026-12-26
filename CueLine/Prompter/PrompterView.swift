import SwiftUI
import AVFoundation
import CueCore
import UIKit

// MARK: - 共享配色 / 屏幕安全区 / 小控件（PrompterView 与 StageModeView 共用）

enum PrompterPalette {
    /// QCam 式红（语音跟踪开 / 工具条激活键 / 对齐选中）
    static let accentRed = Color(red: 0.89, green: 0.31, blue: 0.25)
    /// 语音跟踪关闭时的米白底（保留旧名兼容）
    static let ivory = Color(red: 0.94, green: 0.92, blue: 0.88)
    /// 语音跟踪关闭态的米白灰（V0.0.048：不再暗红；关 = 灰白，绿只给写文稿）
    static let voiceOff = Color(red: 0.86, green: 0.85, blue: 0.82)
    /// 美颜键 / 美颜面板的暖粉（#F58BB0）
    static let beautyPink = Color(red: 245 / 255, green: 139 / 255, blue: 176 / 255)
    /// 写文稿键的绿色（#2FA36B）
    static let editGreen = Color(red: 47 / 255, green: 163 / 255, blue: 107 / 255)
}

/// 屏幕安全区：全屏 GeometryReader 忽略安全区后，用它兜底取刘海 / 灵动岛 / 底部横条高度
@MainActor
enum ScreenInsets {
    static var keyWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? scenes.flatMap { $0.windows }.first
    }
    static var top: CGFloat { keyWindow?.safeAreaInsets.top ?? 44 }
    static var bottom: CGFloat { keyWindow?.safeAreaInsets.bottom ?? 34 }
}

/// 白色胶囊 Toast（QCam 风格）：点语音跟踪等操作后的短提示
struct PrompterToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.bold())
            .foregroundStyle(Color.black.opacity(0.9))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(0.96)))
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
            .accessibilityIdentifier("toast")
            .allowsHitTesting(false)
    }
}

/// 按压反馈：按下去缩到 94%、略变暗，松手回弹（主控胶囊 / 菜单键 / 录制键共用）
struct PressableControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// 主控胶囊 / 提词台小工具条的小圆键（48×48 触控区）：白 0.95 图标；dimmed 变暗；
/// highlighted = 白 0.18 圆底（菜单开 / 自动滚动中）
struct ControlKey: View {
    let icon: String
    let id: String
    let label: String
    var dimmed: Bool = false
    var highlighted: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(dimmed ? Color.white.opacity(0.28) : Color.white.opacity(0.95))
                .frame(width: 48, height: 48)
                .background(Circle().fill(Color.white.opacity(highlighted ? 0.18 : 0.001)))
                .contentShape(Circle())
        }
        .buttonStyle(PressableControlStyle())
        .disabled(dimmed)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}

/// 五根声波条（待办 3）：语音跟踪开启时随麦克风音量（0…1）实时起伏，静音时低矮；
/// 关闭时是静态小波形。红色圆钮（开）/ 米白圆钮（关）底不变。
struct WaveformIcon: View {
    var level: CGFloat   // 0...1 麦克风音量
    var active: Bool
    /// 每根条的高度权重：中间高两边低、略错开（像真实波形）
    private static let weights: [CGFloat] = [0.50, 0.82, 1.0, 0.72, 0.55]

    var body: some View {
        HStack(alignment: .center, spacing: 2.6) {
            ForEach(Array(Self.weights.enumerated()), id: \.offset) { _, w in
                Capsule()
                    .fill(active ? Color.white : Color(red: 0.42, green: 0.41, blue: 0.38))
                    .frame(width: 3, height: barHeight(w))
            }
        }
        .frame(width: 40, height: 40)
        .animation(.easeOut(duration: 0.10), value: level)
        .animation(.easeOut(duration: 0.18), value: active)
    }

    private func barHeight(_ w: CGFloat) -> CGFloat {
        let l = min(1, max(0, level))
        if active { return 4 + w * (2 + 16 * l) }   // 静音 5~6pt → 最大声约 22pt
        return 4 + w * 10                            // 关闭：静态 9~14pt
    }
}

/// 红色圆形声波按钮（QCam 位置：方框内右侧中下边缘）：
/// 红 = 语音跟踪开；米白/灰 = 关。点按切换并弹白色胶囊 Toast；图标是随音量跳动的声波。
struct VoiceToggleButton: View {
    let vm: PrompterViewModel

    var body: some View {
        let on = vm.isRunning || vm.isVoicePreparing
        let level: CGFloat = on ? CGFloat(min(1, max(0, vm.micLevel))) : 0
        Button {
            if vm.isRunning || vm.isVoicePreparing {
                vm.stopVoice()
                vm.showToast("语音跟踪已关闭")
            } else {
                vm.startVoice()
                // DEBUG UI 测试模式下 startVoice 同步就绪；真机异步准备中
                vm.showToast(vm.isRunning ? "语音跟踪已开启" : "正在启动语音跟踪…")
            }
        } label: {
            WaveformIcon(level: level, active: on)
                .background(Circle().fill(on ? PrompterPalette.accentRed : PrompterPalette.voiceOff))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("voiceToggle")
        .accessibilityLabel(on ? "关闭语音跟踪" : "开启语音跟踪")
    }
}

// MARK: - 提词播放页（Phase 2：QCam 对齐界面）

/// 提词页（拍摄页）：全屏相机预览 + 顶部自绘状态行（隐藏系统状态栏）+ QCam 式提词浮窗（左下角绿色写文稿键 + 右下角声波钮）+
/// 底栏上方的五键工具栏（复位 / 美颜 / 录制 / 排版 / 更多；更多横排六格：全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起）+
/// 全屏提词台（原「文稿模式」，V0.0.048 起叫「全屏」）
struct PrompterView: View {
    let item: ScriptItem
    // 默认值与 SettingsView / PrompterViewModel 统一（QCam：字号 33、行高 1.15、速度档位 13）
    @AppStorage("fontSize") private var storedFontSize = 33.0
    @AppStorage("lineHeightRatio") private var storedLineHeightRatio = 1.15
    @AppStorage("textMargin") private var storedTextMargin = 0.10
    @AppStorage("textAlign") private var storedTextAlign = "left"
    @AppStorage("autoLineBreak") private var storedAutoLineBreak = true
    @AppStorage("autoSpeed") private var storedAutoSpeed = 78.0
    @AppStorage("recordCountdown") private var storedRecordCountdown = 3   // 拍摄倒计时（秒；0=关闭）
    @AppStorage("featherFraction") private var storedFeatherFraction = 0.13
    @AppStorage("readLineFraction") private var storedReadLineFraction = 0.56
    @AppStorage("panelOpacity") private var storedPanelOpacity = 0.35   // V0.0.047：默认 80% 压得近乎全黑 → 35% 通透玻璃
    @AppStorage("panelHeightLevel") private var storedPanelHeightLevel = 1   // V0.0.048：默认「大」→「中」
    @AppStorage("panelTopOffset") private var storedPanelTopOffset = 0.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    @Environment(RootChromeState.self) private var chrome: RootChromeState?
    @State private var vm: PrompterViewModel?
    @State private var camera = CameraManager.shared
    @State private var editingItem: ScriptItem?     // 写文稿键打开的稿件编辑器
    @State private var isStageMode = false          // 全屏提词台（原文稿模式）
    @State private var skipAutoVoiceOnReturn = false // 从全屏提词台返回时不再自动开跟读（尊重用户在台内关掉的选择）
    @State private var resumeVoiceAfterEditor = false // 打开编辑页前跟读是否开着：sheet 关闭后按原状恢复
    @State private var countdownValue: Int? = nil   // 拍摄倒计时剩余秒数（nil=未在倒计时）
    @State private var countdownTask: Task<Void, Never>? = nil

    var body: some View {
        // 主体拆成 baseContent + 用一份设置快照 onChange（而不是十多个 onChange 链）：
        // 表达式太长 Swift 类型检查会超时（编译报错），拆开各自独立推断
        baseContent
            // 稿件被编辑保存后自动刷新内容
            .onChange(of: item.updatedAt) { _, _ in vm?.reloadScript() }
            // 设置页 / 面板共用的 @AppStorage 键：外部改动（如设置页滑杆、预设、镜像）同步到当前 VM
            .onChange(of: settingsSnapshot) { old, new in applySettingsChange(from: old, to: new) }
            .sheet(item: $editingItem, onDismiss: { handleEditorDismiss() }) { script in
                ScriptEditorView(item: script)
            }
            .onDisappear {
                cancelCountdown()
                vm?.stopTicking()
                vm?.stopVoice()
                // 离开拍摄页（切到文稿/设置）：停掉相机会话，避免后台空转拖慢其它页面（设计稿 §6-B）
                camera.stopRunning()
                // 保险：离开拍摄页时保证底部固定栏恢复显示
                chrome?.isStageMode = false
            }
        // 系统状态栏在 RootView 统一隐藏（tab == 1，拍摄页）；此处自绘顶部状态行（QCam 同款）
    }

    /// 设置页 / 面板共用的 @AppStorage 键快照：任一变化触发 applySettingsChange
    private struct SettingsSnapshot: Equatable {
        var fontSize: Double
        var lineHeightRatio: Double
        var textMargin: Double
        var textAlign: String
        var autoLineBreak: Bool
        var autoSpeed: Double
        var featherFraction: Double
        var readLineFraction: Double
        var panelOpacity: Double
        var panelHeightLevel: Int
        var mirrorH: Bool
        var mirrorV: Bool
    }

    private var settingsSnapshot: SettingsSnapshot {
        SettingsSnapshot(
            fontSize: storedFontSize,
            lineHeightRatio: storedLineHeightRatio,
            textMargin: storedTextMargin,
            textAlign: storedTextAlign,
            autoLineBreak: storedAutoLineBreak,
            autoSpeed: storedAutoSpeed,
            featherFraction: storedFeatherFraction,
            readLineFraction: storedReadLineFraction,
            panelOpacity: storedPanelOpacity,
            panelHeightLevel: storedPanelHeightLevel,
            mirrorH: mirrorH,
            mirrorV: mirrorV
        )
    }

    /// 设置改动即时生效：只把发生变化的项同步给当前 VM
    private func applySettingsChange(from old: SettingsSnapshot, to new: SettingsSnapshot) {
        guard let vm else { return }
        if new.fontSize != old.fontSize { vm.setFontSize(CGFloat(new.fontSize)) }
        if new.lineHeightRatio != old.lineHeightRatio { vm.setLineHeightRatio(CGFloat(new.lineHeightRatio)) }
        if new.textMargin != old.textMargin { vm.setTextMargin(CGFloat(new.textMargin)) }
        if new.textAlign != old.textAlign { vm.setTextAlign(TextAlign(rawValue: new.textAlign) ?? .left) }
        if new.autoLineBreak != old.autoLineBreak { vm.setAutoLineBreak(new.autoLineBreak) }
        if new.autoSpeed != old.autoSpeed { vm.setAutoSpeed(CGFloat(new.autoSpeed)) }
        if new.featherFraction != old.featherFraction { vm.setFeatherFraction(CGFloat(new.featherFraction)) }
        if new.readLineFraction != old.readLineFraction { vm.setReadLineFraction(CGFloat(new.readLineFraction)) }
        if new.panelOpacity != old.panelOpacity { vm.setPanelOpacity(CGFloat(new.panelOpacity)) }
        if new.panelHeightLevel != old.panelHeightLevel { vm.setPanelHeightLevel(new.panelHeightLevel) }
        if new.mirrorH != old.mirrorH { vm.mirrorH = new.mirrorH }
        if new.mirrorV != old.mirrorV { vm.mirrorV = new.mirrorV }
    }

    private var baseContent: some View {
        // 注意用 ZStack 而不是 Group：Group 会把 .onDisappear 透传给条件分支，
        // 导致「普通提词页 ↔ 全屏提词台」切换时误触发 onDisappear 把语音/帧驱动停掉。
        ZStack {
            if let vm {
                if isStageMode {
                    StageModeView(vm: vm, onExit: {
                        vm.setStageMode(false)
                        isStageMode = false
                        // 退出全屏：恢复相机预览（进入全屏时已停掉）
                        camera.resumeIfConfigured()
                    })
                } else {
                    prompter(vm)
                }
            } else {
                // 开拍准备异步化（设计稿 §6-2）：先让黑色底渲染出一帧，下一个主线程回合再建 VM（分词 / 拼音键），
                // 不让「点提词 → 切页」第一帧卡住
                Color.black
                    .task {
                        await Task.yield()
                        guard vm == nil else { return }
                        makeViewModel()
                    }
            }
        }
    }

    private func makeViewModel() {
        #if DEBUG
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { print("[CueLine] makeViewModel 耗时 \(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000))ms") }
        #endif
        // 旧调参预设已随 FollowEngine.params 一起删除（FollowMatcher 不需要调参）
        let model = PrompterViewModel(script: item)
        #if DEBUG
        if let f = VoiceTestHarness.preferredFontSize {
            model.fontSize = f // 启动参数指定字号（排版验证用）
        } else {
            model.fontSize = CGFloat(storedFontSize)
        }
        #else
        model.fontSize = CGFloat(storedFontSize)
        #endif
        model.lineHeightRatio = CGFloat(storedLineHeightRatio)
        model.textMargin = CGFloat(storedTextMargin)
        model.textAlign = TextAlign(rawValue: storedTextAlign) ?? .left
        model.autoLineBreak = storedAutoLineBreak
        model.autoSpeed = CGFloat(storedAutoSpeed)
        model.setFeatherFraction(CGFloat(storedFeatherFraction))
        model.setReadLineFraction(CGFloat(storedReadLineFraction))
        model.panelOpacity = CGFloat(storedPanelOpacity)
        model.panelHeightLevel = storedPanelHeightLevel
        model.panelTopOffset = CGFloat(storedPanelTopOffset)
        model.mirrorH = mirrorH
        model.mirrorV = mirrorV
        vm = model
    }

    // MARK: - 普通提词页

    private func prompter(_ vm: PrompterViewModel) -> some View {
        ZStack(alignment: .bottom) {
            // 全屏相机预览 + 顶部状态行 + 提词浮窗（坐标 = 整屏坐标；浮窗左下角写文稿键 → 编辑页）
            teleprompterArea(vm, onEdit: { openEditor() })
            // 底栏上方的五键工具栏（复位 / 美颜 / 录制 / 排版 / 更多）+ 更多横排六格 + 设置面板：
            // 底边贴在底部固定栏上方（底栏内容高 + 间隙，与 RootView 共用 RootChrome；底部安全区取窗口实测值）
            BottomControlBar(vm: vm, camera: camera,
                             countdownValue: countdownValue,
                             onRecordTap: { handleRecordTap() },
                             onEnterStage: { enterStage(vm) })
            .padding(.bottom, ScreenInsets.bottom + RootChrome.bottomBarHeight + RootChrome.dockGap)
        }
        // 拍摄倒计时中心浮层（不拦点击：倒计时中仍可点录制键取消）
        .overlay {
            if let n = countdownValue {
                RecordCountdownOverlay(value: n)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: countdownValue)
        .overlay(alignment: .top) { toastOverlay(vm) }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // 整屏坐标：工具栏 bottom padding 从屏幕物理底边算（含 Home 指示条安全区）
        .ignoresSafeArea()
    }

    // MARK: - 全屏提词台 / 编辑页（卡顿修复：离开拍摄页、进全屏、编辑时都停相机）

    /// 进入全屏提词台（原「文稿」）：只显示大字滚动，不需要相机 → 先停相机，退出时恢复
    private func enterStage(_ vm: PrompterViewModel) {
        skipAutoVoiceOnReturn = true
        vm.setStageMode(true)
        isStageMode = true
        camera.stopRunning()
    }

    /// 点方框左下角「写文稿」：编辑不再压在实时相机 + 跟读上（设计稿 §6-C）→ 先停跟读与相机，sheet 关闭后恢复
    private func openEditor() {
        cancelCountdown()
        resumeVoiceAfterEditor = (vm?.isRunning ?? false) || (vm?.isVoicePreparing ?? false)
        vm?.stopVoice()
        vm?.stopTicking()
        camera.stopRunning()
        editingItem = item
    }

    /// 编辑页关闭（保存 / 取消 / 下滑）：恢复相机预览；之前跟读开着的话重新开启（回到拍摄页状态与离开时一致）
    private func handleEditorDismiss() {
        camera.resumeIfConfigured()
        guard resumeVoiceAfterEditor else { return }
        resumeVoiceAfterEditor = false
        vm?.startVoice()
    }

    // MARK: 拍摄倒计时（V0.0.047：按下录制键 → 3/5/7 秒倒计时 → 自动开录；倒计时中再点录制键 = 取消）

    /// 录制键点击：配置了倒计时（默认 3 秒）→ 先显示大号数字再开录；关闭（0）→ 立即开录
    private func handleRecordTap() {
        if countdownValue != nil {
            cancelCountdown()
            vm?.showToast("已取消倒计时")
            return
        }
        let seconds = storedRecordCountdown
        guard seconds > 0 else {
            camera.startRecording()
            return
        }
        countdownTask?.cancel()
        countdownValue = seconds
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        countdownTask = Task { @MainActor in
            var remaining = seconds
            while remaining > 0 {
                do { try await Task.sleep(for: .seconds(1)) } catch { return } // 被取消：安静退出
                guard !Task.isCancelled, countdownValue != nil else { return }
                remaining -= 1
                if remaining > 0 {
                    countdownValue = remaining
                    UIImpactFeedbackGenerator(style: remaining == 1 ? .medium : .light).impactOccurred()
                } else {
                    // 最后 1 秒走完：数字消失，开始真正录制（前几秒不进视频）
                    countdownValue = nil
                    countdownTask = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    camera.startRecording()
                }
            }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownValue = nil
    }

    // MARK: 顶部状态行（屏幕最顶一行，与灵动岛同一行；左右两端避开灵动岛）

    private func statusRow(_ vm: PrompterViewModel, safeTop: CGFloat) -> some View {
        HStack(spacing: 10) {
            // 左：录制计时（● 00:00；录制时红点红字）
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 6) {
                    Circle()
                        .fill(camera.isRecording ? Color.red : Color.white.opacity(0.6))
                        .frame(width: 8, height: 8)
                    Text(recordingElapsed(context.date))
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(camera.isRecording ? Color.red : Color.white.opacity(0.9))
                }
            }
            Spacer(minLength: 8)
            // 右：麦克风图标 + 绿色音量条（带一条小刻度线）
            HStack(spacing: 8) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(vm.micLevel > 0.02 ? Color.green : Color.white.opacity(0.7))
                    .scaleEffect(1 + CGFloat(vm.micLevel) * 0.3)
                levelBar(vm)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .frame(height: max(safeTop, 28))
        .background(
            LinearGradient(colors: [Color.black.opacity(0.55), Color.black.opacity(0.0)],
                           startPoint: .top, endPoint: .bottom)
        )
        .allowsHitTesting(false)
    }

    private func levelBar(_ vm: PrompterViewModel) -> some View {
        Capsule()
            .fill(Color.white.opacity(0.28))
            .frame(width: 64, height: 5)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.green)
                    .frame(width: max(2, 64 * CGFloat(vm.micLevel)), height: 5)
            }
            .overlay(alignment: .trailing) {
                // QCam 同款小刻度线
                Capsule()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 1.5, height: 9)
                    .offset(x: -10)
            }
            .animation(.linear(duration: 0.08), value: vm.micLevel)
    }

    private func recordingElapsed(_ now: Date) -> String {
        guard camera.isRecording else { return "00:00" }
        // 已录时长扣除暂停区间（暂停时数字冻结）
        let sec = Int(camera.elapsed(now: now))
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }

    /// 状态消息：语音准备中 > 引擎 > 相机（单行）
    private func statusNotice(_ vm: PrompterViewModel) -> String? {
        if vm.isVoicePreparing { return "正在准备语音识别…" }
        if !vm.statusMessage.isEmpty { return vm.statusMessage }
        if !camera.statusText.isEmpty { return camera.statusText }
        return nil
    }

    /// 顶部浮层：有 Toast 显示白色胶囊（QCam 同款）；否则有状态消息时显示深色小胶囊
    @ViewBuilder
    private func toastOverlay(_ vm: PrompterViewModel) -> some View {
        if !vm.toast.isEmpty {
            PrompterToastView(text: vm.toast)
                .padding(.top, vm.statusAreaHeight + 4)
                .transition(.opacity)
        } else if let notice = statusNotice(vm) {
            Text(notice)
                .font(.caption.weight(.semibold))
                .foregroundStyle(notice.contains("失败") || notice.contains("被拒") ? Color.yellow : Color.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.black.opacity(0.62)))
                .accessibilityIdentifier("statusNotice")
                .allowsHitTesting(false)
                .padding(.top, vm.statusAreaHeight + 4)
        }
    }

    // MARK: 提词区（全屏坐标：相机 + 浮窗 + 顶部状态行）

    private func teleprompterArea(_ vm: PrompterViewModel, onEdit: @escaping () -> Void) -> some View {
        GeometryReader { geo in
            // 全屏 GeometryReader 忽略安全区后 safeAreaInsets 可能为 0，用窗口安全区兜底
            let safeTop = geo.safeAreaInsets.top > 1 ? geo.safeAreaInsets.top : ScreenInsets.top
            ZStack(alignment: .topLeading) {
                CameraPreviewView()
                    .ignoresSafeArea()
                Color.black.opacity(0.22)
                    .ignoresSafeArea()

                // 提词浮窗：顶部对齐 + offset 平移（offset 不触发父布局重排，拖动无残影/抖动）
                TeleprompterPanel(vm: vm, onEdit: onEdit)
                    .offset(x: vm.panelLeadingPadding, y: vm.panelTopPadding)
            }
            .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
            .overlay(alignment: .top) {
                // 顶部状态行：不随镜像翻转
                statusRow(vm, safeTop: safeTop)
            }
            .onAppear {
                vm.updateLayout(size: geo.size, safeTop: safeTop)
                vm.startTicking() // 启动滚动驱动定时器（替代 TimelineView，避免打断手势）
                if skipAutoVoiceOnReturn {
                    skipAutoVoiceOnReturn = false // 从提词台返回：尊重用户在台内的语音开关选择
                } else {
                    // 跟读固定常驻：进入提词页即自动开启，无需手动点
                    vm.startVoice()
                }
                #if DEBUG
                VoiceTestHarness.autoStartIfNeeded(vm)
                VoiceTestHarness.autoRecordIfNeeded(camera, vm: vm)
                #endif
            }
            .onChange(of: geo.size) { _, newSize in
                vm.updateLayout(size: newSize, safeTop: safeTop)
            }
        }
        .ignoresSafeArea()
    }

}

// MARK: - 提词浮窗（拖动把手 + 文本区 + 红色声波圆钮）

/// 底部工具栏可展开的 4 个设置面板（V0.0.048 起 2 字命名；美颜面板 V0.0.049 起经 beautySettings 实时驱动相机滤镜）
private enum PrompterPanelKind {
    case layout         // 排版：字号 / 行高 / 边距 / 对齐 / 断行
    case beauty         // 美颜：美颜开关 / 磨皮 / 美白 / 清晰
    case speed          // 速度：档位
    case appearance     // 外观：浓度 / 高度
}

struct TeleprompterPanel: View {
    let vm: PrompterViewModel
    /// 方框左下角「编辑稿件」小玻璃圆钮（用户要求：编辑不进底部菜单，放方框左下角）
    let onEdit: () -> Void

    /// 浮窗位置记忆（用户拖把手下移量 0...180pt，重启后保留）
    @AppStorage("panelTopOffset") private var storedPanelTopOffset = 0.0

    var body: some View {
        panel
    }

    // MARK: 提词框（毛玻璃 + 把手 + 画布 + 语音跟踪圆钮）

    private var panel: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // 顶部胶囊把手：整个顶部条都是拖拽热区（往下最多约 180pt，往上到顶不可再上）
                Capsule()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 43, height: 5)
                    .padding(.vertical, 5.5)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture()
                            .onChanged { value in vm.movePanel(by: value.translation) }
                            .onEnded { _ in
                                vm.panelDragBase = nil
                                storedPanelTopOffset = Double(vm.panelTopOffset) // 位置记忆
                            }
                    )
                    .accessibilityIdentifier("panelHandle")
                // Phase 1 丝滑引擎：UIKit 画布（UIScrollView 原生跟手拖动/惯性/回弹 + CoreText 绘制 + 双向渐隐）
                PrompterCanvasRepresentable(vm: vm)
                    .frame(height: vm.canvasHeight)
                    .clipped() // 文字绝不溢出浮窗
            }
            .frame(width: vm.panelSize.width, height: vm.panelSize.height, alignment: .top)
            .background {
                // 深色半透明毛玻璃（对标 QCam）：毛玻璃底 + 黑底按「不透明度」设置叠色
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color.black.opacity(Double(vm.panelOpacity)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
            )
            // 写文稿（V0.0.048）：方框左下角 40pt 绿色圆底（#2FA36B）+ 白色铅笔，与右下角 40pt 跟读钮同尺寸、padding 对称
            .overlay(alignment: .bottomLeading) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onEdit()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(width: 40, height: 40)
                        .background(
                            Circle().fill(
                                LinearGradient(colors: [Color(red: 72 / 255, green: 187 / 255, blue: 135 / 255),
                                                        PrompterPalette.editGreen],
                                               startPoint: .top, endPoint: .bottom))
                        )
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.42), lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                        .contentShape(Circle())
                }
                .buttonStyle(PressableControlStyle())
                .accessibilityIdentifier("editScriptButton")
                .accessibilityLabel("写文稿")
                .padding(.leading, 8)
                .padding(.bottom, 6)
            }

            // 智能跟读钮：方框内右下角 40pt（QCam 位置）；红=开、米白灰=关（V0.0.048 不再暗红）
            VoiceToggleButton(vm: vm)
                .padding(.trailing, 8)
                .padding(.bottom, 6)
        }
    }
}

// MARK: - 底部五键工具栏 + 更多横排六格 + 设置面板（V0.0.048 定稿：2 字命名）

/// 底部工具栏当前状态（V0.0.048）
enum BottomMenuKind: Equatable {
    case closed      // 五键常态：复位 / 美颜 / 录制 / 排版 / 更多
    case tools       // 点「更多」后原地横排展开：全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起
    case layout      // 排版面板：字号 / 行高 / 边距 / 对齐 / 断行（主行第 4 键直达）
    case beauty      // 美颜面板：美颜开关 / 磨皮 / 美白 / 清晰（主行第 2 键直达）
    case speed       // 速度面板：档位（从「更多」横排进）
    case appearance  // 外观面板：浓度 / 高度（从「更多」横排进）

    /// 是否正在显示某个调节面板
    var isPanelOpen: Bool { self == .layout || self == .beauty || self == .speed || self == .appearance }
    /// 是否显示「更多」横排六格（含其上的 速度 / 外观 面板）
    var showsToolsRow: Bool { self == .tools || self == .speed || self == .appearance }
}

/// 工具栏键（V0.0.047 起 2 字命名）：上图标 + 下 2 字标签，统一触控区；高亮 = 浅白圆角底 + 高亮色图标/文字
struct DockKey: View {
    let icon: String
    let title: String
    let id: String
    var width: CGFloat = 56
    var highlighted: Bool = false
    var dimmed: Bool = false
    /// 高亮色（默认红；美颜键用暖粉 #F58BB0）
    var highlightColor: Color = PrompterPalette.accentRed
    /// 图标常驻色（nil = 跟随高亮/白色；美颜键常驻暖粉）
    var iconTint: Color? = nil
    let action: () -> Void

    private var iconColor: Color {
        if dimmed { return Color.white.opacity(0.28) }
        if highlighted { return highlightColor }
        if let iconTint { return iconTint }
        return Color.white.opacity(0.92)
    }

    private var textColor: Color {
        if dimmed { return Color.white.opacity(0.28) }
        if highlighted { return highlightColor }
        return Color.white.opacity(0.92)
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .kerning(0.5)
                    .lineLimit(1)
                    .foregroundStyle(textColor)
            }
            .frame(width: width, height: 54)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(highlighted ? 0.16 : 0.001)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressableControlStyle())
        .disabled(dimmed)
        .accessibilityIdentifier(id)
        .accessibilityLabel(title)
    }
}

/// 录制主键（54pt 白环红芯 + 「录制/停止」小字）：录制中红芯形变为圆角方块、外环变红、轻微呼吸；
/// 按下有触感反馈。位置在四键托盘的正中偏左（拇指自然可达）。
struct RecordButton: View {
    let isRecording: Bool
    let isPaused: Bool
    let onStart: () -> Void
    let onStop: () -> Void

    @State private var breathing = false

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            if isRecording { onStop() } else { onStart() }
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    Circle()
                        .strokeBorder(isRecording ? PrompterPalette.accentRed.opacity(0.85) : Color.white.opacity(0.95),
                                      lineWidth: 3)
                        .frame(width: 54, height: 54)
                    RoundedRectangle(cornerRadius: isRecording ? 6 : 22, style: .continuous)
                        .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.36, blue: 0.30),
                                                      Color(red: 0.90, green: 0.19, blue: 0.16)],
                                             startPoint: .top, endPoint: .bottom))
                        .frame(width: isRecording ? 22 : 44, height: isRecording ? 22 : 44)
                        .scaleEffect(isRecording && !isPaused ? (breathing ? 1.0 : 0.88) : 1.0)
                        .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
                }
                .frame(width: 54, height: 54)
                .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isRecording)
                Text(isRecording ? "停止" : "录制")
                    .font(.system(size: 10.5, weight: .semibold))
                    .kerning(0.5)
                    .foregroundStyle(isRecording ? PrompterPalette.accentRed : Color.white.opacity(0.92))
            }
            .frame(width: 62, height: 70)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableControlStyle())
        .accessibilityIdentifier("recordButton")
        .accessibilityLabel(isRecording ? "停止并保存录制" : "开始录制")
        .onChange(of: isRecording) { _, rec in
            if rec {
                breathing = false
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { breathing = true }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { breathing = false }
            }
        }
    }
}

/// 拍摄倒计时浮层（3 → 2 → 1）：屏幕中央大号玻璃圆盘；最后 1 秒红色放大；不拦截点击（仍可点录制键取消）
struct RecordCountdownOverlay: View {
    let value: Int
    private var isFinal: Bool { value <= 1 }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.ultraThinMaterial)
                Circle().fill(Color.black.opacity(0.35))
                Circle().strokeBorder(isFinal ? PrompterPalette.accentRed : Color.white.opacity(0.9), lineWidth: 4)
                Text("\(value)")
                    .font(.system(size: 88, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isFinal ? PrompterPalette.accentRed : Color.white)
                    .contentTransition(.numericText(countsDown: true))
            }
            .frame(width: 168, height: 168)
            .scaleEffect(isFinal ? 1.06 : 1.0)
            .animation(.spring(response: 0.3, dampingFraction: 0.65), value: value)
            Text("轻点录制键可取消")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.white.opacity(0.88))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.4)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("countdownOverlay")
        .accessibilityLabel("倒计时 \(value) 秒")
        .allowsHitTesting(false)
    }
}

/// 底部五键工具栏 + 更多横排六格 + 设置面板（V0.0.048 定稿）：
/// - 常态（5 键等宽列，统一 2 字）：[复位] [美颜] [录制 54pt 白环红芯] [排版] [更多] —— 录制键正好居中
/// - 录制态（3 键）：[暂停/继续] [停止（红芯形变方块 + 呼吸）] [拍照]（不变）
/// - 点「更多」→ 同栏原地横排展开六格：[全屏] [速度] [外观] [匀速] [结尾] [收起]
///   点 速度/外观 → 对应面板从工具栏上方升起（再点同键或「收起」收回五键）；匀速/结尾/全屏 执行后自动收起
/// - 主行「排版」「美颜」直达对应面板（再点同键收起，点另一键切换）
/// - 外形：圆角长条（圆角 26），左右各留 10pt、高 72pt，贴在底部固定栏上方（间隙 RootChrome.dockGap）
/// - 材质：通透玻璃（ultraThinMaterial + 薄黑底 0.30 + 顶部高光 + 渐变白描边）
struct BottomControlBar: View {
    let vm: PrompterViewModel
    let camera: CameraManager
    let countdownValue: Int?
    let onRecordTap: () -> Void
    let onEnterStage: () -> Void

    @State private var menu: BottomMenuKind = .closed

    // 美颜面板数值（V0.0.048 面板；V0.0.049 经 beautySettings 同步到相机引擎，实时生效）
    @AppStorage("beautyEnabled") private var beautyEnabled = true
    @AppStorage("beautySmooth") private var beautySmooth = 30
    @AppStorage("beautyBright") private var beautyBright = 15
    @AppStorage("beautyClear") private var beautyClear = 20

    /// 美颜 4 键快照：任一项变化（面板点按 / 关总开关 / 重启后初值）→ 同步到相机引擎，下一帧即时生效（录制中同样生效）
    private var beautySettings: BeautySettings {
        BeautySettings(enabled: beautyEnabled, smooth: beautySmooth, bright: beautyBright, clear: beautyClear)
    }

    var body: some View {
        VStack(spacing: 8) {
            if menu.isPanelOpen { panelCard }
            bar
        }
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: menu)
        .onChange(of: menu) { _, _ in syncExpandedReserve() }
        .onChange(of: camera.isRecording) { _, rec in
            if rec { menu = .closed } // 开录即收起菜单，不挡录制造型
        }
        .onChange(of: countdownValue) { _, v in
            if v != nil { menu = .closed } // 倒计时开始即收起菜单
        }
        .onAppear { camera.setBeauty(beautySettings) }
        .onChange(of: beautySettings) { _, new in camera.setBeauty(new) }
        .onDisappear { vm.setExpandedPanelReserve(0) }
    }

    // MARK: 工具栏（五键常态 / 录制三键 / 更多横排六格）

    private var bar: some View {
        Group {
            if camera.isRecording {
                recordingRow
            } else if menu.showsToolsRow {
                toolsRow
            } else {
                mainRow
            }
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: RootChrome.prompterDockHeight)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.black.opacity(0.30))
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.02)],
                                         startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(
                LinearGradient(colors: [Color.white.opacity(0.38), Color.white.opacity(0.08)],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
        )
        // 左右各留 RootChrome.prompterDockSideMargin（10pt），全宽贴底栏上方
        .padding(.horizontal, RootChrome.prompterDockSideMargin)
        // 注意：不要给容器加 accessibilityIdentifier——SwiftUI 会把容器标识覆盖到所有子按钮上
    }

    /// 常态五键（等宽列，统一 2 字）：复位 / 美颜 / 录制（居中）/ 排版 / 更多
    private var mainRow: some View {
        HStack(spacing: 0) {
            DockKey(icon: "arrow.counterclockwise", title: "复位", id: "jumpUp") {
                vm.jumpToTop()
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "sparkles", title: "美颜", id: "menuBeauty",
                    highlighted: menu == .beauty,
                    highlightColor: PrompterPalette.beautyPink,
                    iconTint: PrompterPalette.beautyPink) {
                togglePanelFromMain(.beauty)
            }
            .frame(maxWidth: .infinity)

            RecordButton(isRecording: false, isPaused: false,
                         onStart: onRecordTap, onStop: {})
                .frame(maxWidth: .infinity)

            DockKey(icon: "textformat.size", title: "排版", id: "menuLayout",
                    highlighted: menu == .layout) {
                togglePanelFromMain(.layout)
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "ellipsis", title: "更多", id: "moreButton",
                    highlighted: menu.showsToolsRow) {
                toggleMenu()
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// 录制态三键：暂停/继续 · 停止（红芯形变方块）· 拍照
    private var recordingRow: some View {
        HStack(spacing: 14) {
            DockKey(icon: camera.isPaused ? "play.fill" : "pause.fill",
                    title: camera.isPaused ? "继续" : "暂停",
                    id: "recordPause") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                camera.togglePause()
            }
            RecordButton(isRecording: true, isPaused: camera.isPaused,
                         onStart: {}, onStop: { camera.stopRecording() })
            DockKey(icon: "camera.fill", title: "拍照", id: "recordPhoto") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                camera.capturePhoto()
            }
        }
    }

    /// 点「更多」后的横排六格（统一 2 字）：全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起
    private var toolsRow: some View {
        HStack(spacing: 0) {
            DockKey(icon: "arrow.up.left.and.arrow.down.right", title: "全屏", id: "menuFullscreen", width: 46) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                menu = .closed
                onEnterStage()
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "gauge.with.needle", title: "速度", id: "menuSpeed", width: 46,
                    highlighted: menu == .speed) {
                togglePanel(.speed)
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "circle.lefthalf.filled", title: "外观", id: "menuAppearance", width: 46,
                    highlighted: menu == .appearance) {
                togglePanel(.appearance)
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: vm.isAutoScrolling ? "pause.fill" : "play.fill", title: "匀速",
                    id: "menuAutoScroll", width: 46, highlighted: vm.isAutoScrolling) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                menu = .closed
                vm.toggleAutoScroll()
                vm.showToast(vm.isAutoScrolling ? "开始匀速自动滚动" : "已停止自动滚动")
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "arrow.down.to.line", title: "结尾", id: "menuJumpEnd", width: 46) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                menu = .closed
                vm.jumpToEnd()
            }
            .frame(maxWidth: .infinity)

            DockKey(icon: "chevron.down", title: "收起", id: "menuCollapse", width: 46) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                menu = .closed
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// 「更多」：五键 ↔ 横排六格（若当前开着 排版/美颜 面板，点更多 = 收起面板、展开六格）
    private func toggleMenu() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu = menu.showsToolsRow ? .closed : .tools
    }

    /// 主行上的 排版 / 美颜：再点同键 = 收起；点另一键 = 直接切换面板
    private func togglePanelFromMain(_ kind: BottomMenuKind) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu = (menu == kind) ? .closed : kind
    }

    /// 横排六格里点 速度 / 外观：再点同一项 = 收起面板（留在横排），点另一项 = 直接切换面板
    private func togglePanel(_ kind: BottomMenuKind) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu = (menu == kind) ? .tools : kind
    }

    /// 面板展开会多出高度：通知 VM 给底部留空间，避免压到提词浮窗
    private func syncExpandedReserve() {
        switch menu {
        case .closed, .tools: vm.setExpandedPanelReserve(0)
        case .layout: vm.setExpandedPanelReserve(230)       // 5 行：字号 / 行高 / 边距 / 对齐 / 断行
        case .beauty: vm.setExpandedPanelReserve(188)       // 4 行：美颜 / 磨皮 / 美白 / 清晰（5 行 230 − 1 行 42）
        case .speed: vm.setExpandedPanelReserve(60)         // 1 行：档位
        case .appearance: vm.setExpandedPanelReserve(100)   // 2 行：浓度 / 高度
        }
    }

    // MARK: 设置面板卡片（工具栏上方升起，底边 = 工具栏顶 + 8；无返回行——再点所选键或「收起」收回）

    private var panelCard: some View {
        VStack(spacing: 0) {
            switch menu {
            case .layout:
                panelRows(.layout)
            case .beauty:
                panelRows(.beauty)
            case .speed:
                panelRows(.speed)
            case .appearance:
                panelRows(.appearance)
            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(width: min(max(vm.panelSize.width - 56, 300), 340))
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.black.opacity(0.45))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
    }

    // MARK: 四组设置行（统一 2 字行名；子控件 id 与旧面板保持一致；美颜面板为 V0.0.048 新增）

    @ViewBuilder
    private func panelRows(_ panel: PrompterPanelKind) -> some View {
        VStack(spacing: 4) {
            switch panel {
            case .layout:
                settingRow(icon: "textformat.size", title: "字号",
                           value: "\(Int(vm.fontSize.rounded()))",
                           minusID: "fontMinus", plusID: "fontPlus",
                           onMinus: { vm.setFontSize(vm.fontSize - 1) },
                           onPlus: { vm.setFontSize(vm.fontSize + 1) })
                settingRow(icon: "arrow.up.and.down.text.horizontal", title: "行高",
                           value: String(format: "%.2f", vm.lineHeightRatio),
                           minusID: "lineHeightMinus", plusID: "lineHeightPlus",
                           onMinus: { vm.setLineHeightRatio(vm.lineHeightRatio - 0.05) },
                           onPlus: { vm.setLineHeightRatio(vm.lineHeightRatio + 0.05) })
                settingRow(icon: "arrow.left.and.right", title: "边距",
                           value: "\(Int((vm.textMargin * 100).rounded()))%",
                           minusID: "marginMinus", plusID: "marginPlus",
                           onMinus: { vm.setTextMargin(vm.textMargin - 0.01) },
                           onPlus: { vm.setTextMargin(vm.textMargin + 0.01) })
                alignRow
                smartBreakRow
            case .beauty:
                beautyToggleRow
                beautySettingRow(icon: "wand.and.stars", title: "磨皮", value: $beautySmooth,
                                 minusID: "beautySmoothMinus", plusID: "beautySmoothPlus",
                                 valueID: "beautySmoothValue")
                beautySettingRow(icon: "sun.max.fill", title: "美白", value: $beautyBright,
                                 minusID: "beautyBrightMinus", plusID: "beautyBrightPlus",
                                 valueID: "beautyBrightValue")
                beautySettingRow(icon: "camera.filters", title: "清晰", value: $beautyClear,
                                 minusID: "beautyClearMinus", plusID: "beautyClearPlus",
                                 valueID: "beautyClearValue")
            case .appearance:
                settingRow(icon: "circle.lefthalf.filled", title: "浓度",
                           value: "\(Int((vm.panelOpacity * 100).rounded()))%",
                           minusID: "opacityMinus", plusID: "opacityPlus",
                           onMinus: { vm.setPanelOpacity(vm.panelOpacity - 0.05) },
                           onPlus: { vm.setPanelOpacity(vm.panelOpacity + 0.05) })
                settingRow(icon: "arrow.up.and.down", title: "高度",
                           value: panelHeightTitle(vm.panelHeightLevel),
                           minusID: "panelHeightMinus", plusID: "panelHeightPlus",
                           minusDisabled: vm.panelHeightLevel <= 0, plusDisabled: vm.panelHeightLevel >= 2,
                           onMinus: { vm.setPanelHeightLevel(vm.panelHeightLevel - 1) },
                           onPlus: { vm.setPanelHeightLevel(vm.panelHeightLevel + 1) })
            case .speed:
                settingRow(icon: "clock", title: "档位",
                           value: "\(vm.speedLevel)",
                           minusID: "speedMinus", plusID: "speedPlus",
                           minusDisabled: vm.speedLevel <= 1, plusDisabled: vm.speedLevel >= 30,
                           onMinus: { vm.adjustSpeedLevel(-1) },
                           onPlus: { vm.adjustSpeedLevel(1) })
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 4)
    }

    /// 断行开关行（待办 2）：按标点气口换行、每行约 7–11 字；只影响显示排版，不改稿件
    private var smartBreakRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.left")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 18)
            Text("断行")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
            Spacer(minLength: 8)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                vm.setAutoLineBreak(!vm.autoLineBreak)
            } label: {
                HStack(spacing: 6) {
                    Text(vm.autoLineBreak ? "开" : "关")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .monospacedDigit()
                        .frame(width: 16)
                    ZStack(alignment: vm.autoLineBreak ? .trailing : .leading) {
                        Capsule()
                            .fill(vm.autoLineBreak ? PrompterPalette.accentRed : Color.white.opacity(0.22))
                            .frame(width: 40, height: 24)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 18, height: 18)
                            .padding(.horizontal, 3)
                            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
                    .frame(width: 40, height: 24)
                }
                .padding(.leading, 8)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableControlStyle())
            .accessibilityIdentifier("smartBreakToggle")
            .accessibilityLabel("断行")
            .accessibilityValue(vm.autoLineBreak ? "开" : "关")
        }
        .frame(height: 38)
    }

    /// 美颜总开关行（默认开；关 = 不做任何处理，下方三行变暗不可调，保留数值）：暖粉胶囊，同「断行」开关样式
    private var beautyToggleRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(PrompterPalette.beautyPink.opacity(0.9))
                .frame(width: 18)
            Text("美颜")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
            Spacer(minLength: 8)
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                beautyEnabled.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text(beautyEnabled ? "开" : "关")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.9))
                        .monospacedDigit()
                        .frame(width: 16)
                    ZStack(alignment: beautyEnabled ? .trailing : .leading) {
                        Capsule()
                            .fill(beautyEnabled ? PrompterPalette.beautyPink : Color.white.opacity(0.22))
                            .frame(width: 40, height: 24)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 18, height: 18)
                            .padding(.horizontal, 3)
                            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
                    .frame(width: 40, height: 24)
                }
                .padding(.leading, 8)
                .padding(.vertical, 7)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableControlStyle())
            .accessibilityIdentifier("beautyToggle")
            .accessibilityLabel("美颜")
            .accessibilityValue(beautyEnabled ? "开" : "关")
        }
        .frame(height: 38)
    }

    /// 美颜三项滑杆行（磨皮 / 美白 / 清晰）：步进 5、范围 0…100；总开关关掉时整行变暗不可调（保留数值）
    private func beautySettingRow(icon: String, title: String, value: Binding<Int>,
                                  minusID: String, plusID: String, valueID: String) -> some View {
        let dimmed = !beautyEnabled
        let v = value.wrappedValue
        return settingRow(icon: icon, title: title, value: "\(v)",
                          minusID: minusID, plusID: plusID, valueID: valueID,
                          minusDisabled: v <= 0, plusDisabled: v >= 100,
                          dimmed: dimmed,
                          onMinus: { value.wrappedValue = max(0, value.wrappedValue - 5) },
                          onPlus: { value.wrappedValue = min(100, value.wrappedValue + 5) })
    }

    private func panelHeightTitle(_ level: Int) -> String {
        switch level {
        case 0: return "小"
        case 1: return "中"
        default: return "大"
        }
    }

    /// 一行设置：图标 + 名称 + Spacer +（− 数值 ＋）；dimmed = 不可调变暗（美颜总开关关掉时）；valueID 给数值文本挂无障碍 id
    private func settingRow(icon: String, title: String, value: String,
                            minusID: String, plusID: String,
                            valueID: String? = nil,
                            minusDisabled: Bool = false, plusDisabled: Bool = false,
                            dimmed: Bool = false,
                            onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(dimmed ? 0.35 : 0.7))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(dimmed ? 0.4 : 0.9))
            Spacer(minLength: 8)
            stepButton("minus", id: minusID, label: "\(title)减小", disabled: dimmed || minusDisabled, action: onMinus)
            if let valueID {
                valueLabel(value, dimmed: dimmed).accessibilityIdentifier(valueID)
            } else {
                valueLabel(value, dimmed: dimmed)
            }
            stepButton("plus", id: plusID, label: "\(title)增大", disabled: dimmed || plusDisabled, action: onPlus)
        }
        .frame(height: 38)
    }

    private func valueLabel(_ value: String, dimmed: Bool) -> some View {
        Text(value)
            .font(.system(size: 14, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(dimmed ? 0.4 : 0.95))
            .frame(width: 48)
    }

    private func stepButton(_ icon: String, id: String, label: String, disabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.white.opacity(disabled ? 0.28 : 0.92))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.14)))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(PressableControlStyle())
        .disabled(disabled)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }

    /// 对齐方式：左 / 中 / 右（选中 = 红底白图标）
    private var alignRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 18)
            Text("对齐")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                alignButton(.left, icon: "text.alignleft", id: "alignLeft", label: "左对齐")
                alignButton(.center, icon: "text.aligncenter", id: "alignCenter", label: "居中对齐")
                alignButton(.right, icon: "text.alignright", id: "alignRight", label: "右对齐")
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.14)))
        }
        .frame(height: 38)
    }

    private func alignButton(_ align: TextAlign, icon: String, id: String, label: String) -> some View {
        let selected = vm.textAlign == align
        return Button {
            vm.setTextAlign(align)
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(selected ? Color.white : Color.white.opacity(0.65))
                .frame(width: 34, height: 30)
                .background(Circle().fill(selected ? PrompterPalette.accentRed : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}
