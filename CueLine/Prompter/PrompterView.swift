import SwiftUI
import AVFoundation
import UIKit

// MARK: - 共享配色 / 屏幕安全区 / 小控件（PrompterView 与 StageModeView 共用）

enum PrompterPalette {
    /// QCam 式红（语音跟踪开 / 工具条激活键 / 对齐选中）
    static let accentRed = Color(red: 0.89, green: 0.31, blue: 0.25)
    /// 语音跟踪关闭时的米白底
    static let ivory = Color(red: 0.94, green: 0.92, blue: 0.88)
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

/// 录制主键（76pt）：白色外环 + 红色渐变芯；录制中红芯形变为圆角方块（停止并保存）、外环变红、
/// 轻微呼吸；按下有触感反馈。位置在胶囊正中，单手拇指可达。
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
            ZStack {
                Circle()
                    .strokeBorder(isRecording ? PrompterPalette.accentRed.opacity(0.85) : Color.white.opacity(0.95),
                                  lineWidth: 3.5)
                    .frame(width: 76, height: 76)
                RoundedRectangle(cornerRadius: isRecording ? 8 : 31, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.36, blue: 0.30),
                                                  Color(red: 0.90, green: 0.19, blue: 0.16)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: isRecording ? 30 : 62, height: isRecording ? 30 : 62)
                    .scaleEffect(isRecording && !isPaused ? (breathing ? 1.0 : 0.90) : 1.0)
                    .shadow(color: Color.black.opacity(0.25), radius: 3, y: 1)
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isRecording)
            .frame(width: 76, height: 76)
            .contentShape(Circle())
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
                    .fill(Color.white.opacity(active ? 1.0 : 0.55))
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
                .background(Circle().fill(on ? PrompterPalette.accentRed : PrompterPalette.ivory))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("voiceToggle")
        .accessibilityLabel(on ? "关闭语音跟踪" : "开启语音跟踪")
    }
}

/// 「⋯ 更多」菜单的一行（44pt 高）：左图标 + 标题 + 可选右箭头
struct MenuRow: View {
    let icon: String
    let title: String
    let id: String
    var trailingChevron: Bool = false
    var highlighted: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(highlighted ? PrompterPalette.accentRed : Color.white.opacity(0.9))
                    .frame(width: 24)
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(highlighted ? PrompterPalette.accentRed : Color.white.opacity(0.95))
                Spacer(minLength: 8)
                if trailingChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.4))
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityLabel(title)
    }
}

/// 子面板顶部「‹ 返回」行（回到「更多」主菜单）
struct MenuBackRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                Spacer(minLength: 8)
            }
            .foregroundStyle(Color.white.opacity(0.82))
            .padding(.horizontal, 8)
            .frame(height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("menuBack")
        .accessibilityLabel("返回更多菜单")
    }
}

// MARK: - 提词播放页（Phase 2：QCam 对齐界面）

/// 提词页：全屏相机预览 + 顶部自绘状态行（隐藏系统状态栏）+ QCam 式提词浮窗 +
/// 红色声波圆钮 + 底部深色玻璃主控胶囊（回到开头 / 录制 / ⋯ 更多菜单）+ 全屏提词台模式
struct PrompterView: View {
    let item: ScriptItem
    // 默认值与 SettingsView / PrompterViewModel 统一（QCam：字号 33、行高 1.15、速度档位 13）
    @AppStorage("fontSize") private var storedFontSize = 33.0
    @AppStorage("lineHeightRatio") private var storedLineHeightRatio = 1.15
    @AppStorage("textMargin") private var storedTextMargin = 0.10
    @AppStorage("textAlign") private var storedTextAlign = "left"
    @AppStorage("autoLineBreak") private var storedAutoLineBreak = true
    @AppStorage("autoSpeed") private var storedAutoSpeed = 78.0
    @AppStorage("featherFraction") private var storedFeatherFraction = 0.13
    @AppStorage("readLineFraction") private var storedReadLineFraction = 0.56
    @AppStorage("panelOpacity") private var storedPanelOpacity = 0.80
    @AppStorage("panelHeightLevel") private var storedPanelHeightLevel = 2
    @AppStorage("panelTopOffset") private var storedPanelTopOffset = 0.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    @State private var vm: PrompterViewModel?
    @State private var camera = CameraManager.shared
    @State private var editingItem: ScriptItem?     // 编辑键打开的稿件编辑器
    @State private var isStageMode = false          // 提词台模式
    @State private var skipAutoVoiceOnReturn = false // 从提词台返回时不再自动开跟读（尊重用户在台内关掉的选择）

    var body: some View {
        // 主体拆成 baseContent + 用一份设置快照 onChange（而不是十多个 onChange 链）：
        // 表达式太长 Swift 类型检查会超时（编译报错），拆开各自独立推断
        baseContent
            // 稿件被编辑保存后自动刷新内容
            .onChange(of: item.updatedAt) { _, _ in vm?.reloadScript() }
            // 设置页 / 面板共用的 @AppStorage 键：外部改动（如设置页滑杆、预设、镜像）同步到当前 VM
            .onChange(of: settingsSnapshot) { old, new in applySettingsChange(from: old, to: new) }
            .sheet(item: $editingItem) { script in ScriptEditorView(item: script) }
            .onDisappear {
                vm?.stopTicking()
                vm?.stopVoice()
            }
        // 系统状态栏在 RootView 统一隐藏（tab == 1，提词页）；此处自绘顶部状态行（QCam 同款）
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
        // 导致「普通提词页 ↔ 提词台模式」切换时误触发 onDisappear 把语音/帧驱动停掉。
        ZStack {
            if let vm {
                if isStageMode {
                    StageModeView(vm: vm, onExit: {
                        vm.setStageMode(false)
                        isStageMode = false
                    })
                } else {
                    prompter(vm)
                }
            } else {
                Color.black.onAppear { makeViewModel() }
            }
        }
    }

    private func makeViewModel() {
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
            // 全屏相机预览 + 顶部状态行 + 提词浮窗（坐标 = 整屏坐标）
            teleprompterArea(vm)
            // 底部主控胶囊（回到开头 / 录制 / ⋯ 更多）+ 上弹菜单：悬浮在画面底部，单手拇指可达
            BottomControlBar(vm: vm, camera: camera, onEdit: { editingItem = item }, onEnterStage: {
                skipAutoVoiceOnReturn = true
                vm.setStageMode(true)
                isStageMode = true
            })
            .padding(.bottom, 12)
        }
        .overlay(alignment: .top) { toastOverlay(vm) }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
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

    private func teleprompterArea(_ vm: PrompterViewModel) -> some View {
        GeometryReader { geo in
            // 全屏 GeometryReader 忽略安全区后 safeAreaInsets 可能为 0，用窗口安全区兜底
            let safeTop = geo.safeAreaInsets.top > 1 ? geo.safeAreaInsets.top : ScreenInsets.top
            ZStack(alignment: .topLeading) {
                CameraPreviewView()
                    .ignoresSafeArea()
                Color.black.opacity(0.22)
                    .ignoresSafeArea()

                // 提词浮窗：顶部对齐 + offset 平移（offset 不触发父布局重排，拖动无残影/抖动）
                TeleprompterPanel(vm: vm)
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

/// 工具条下方可展开的 3 个设置面板（收进「⋯ 更多」菜单）
private enum PrompterPanelKind {
    case display        // 显示设置：字号 / 行高 / 边距 / 对齐
    case speed          // 滚动速度：− 13 ＋
    case teleprompter   // 提词器外观：不透明度 / 提词器高度
}

struct TeleprompterPanel: View {
    let vm: PrompterViewModel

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

            // 语音跟踪钮：方框内右侧中下边缘（QCam 位置）；红=开、米白=关
            VoiceToggleButton(vm: vm)
                .padding(.trailing, 8)
                .padding(.bottom, 4)
        }
    }
}

// MARK: - 底部主控胶囊 + 「⋯ 更多」菜单（V0.0.045 设计改版）

/// 「⋯ 更多」卡片当前显示的内容
enum BottomMenuKind: Equatable {
    case closed
    case root        // 主菜单：显示设置 / 滚动速度 / 提词器外观 / 自动滚动 / 跳到结尾 / 编辑稿件 / 提词台模式
    case display     // 显示设置 4 行（字号 / 行高 / 边距 / 对齐）
    case speed       // 滚动速度 1 行
    case appearance  // 提词器外观 2 行（不透明度 / 高度）
}

/// 底部主控胶囊 + 「⋯ 更多」菜单（乔布斯视角改版，2026-12-26 用户批准）：
/// - 空闲态：[回到开头 48] [录制 76（白环红芯）] [⋯ 更多 48]
/// - 录制态：[暂停/继续 48] [停止 76（红芯形变方块）] [拍照 48]——原位形变，不跳位
/// - ⋯ 菜单向上弹出：把「准备类」功能（显示设置 / 滚动速度 / 提词器外观 / 自动滚动 / 跳到结尾 /
///   编辑稿件 / 提词台模式）收进菜单；主控条只留最高频的动作。材质与提词浮窗同族（深色 ultraThinMaterial）。
struct BottomControlBar: View {
    let vm: PrompterViewModel
    let camera: CameraManager
    let onEdit: () -> Void
    let onEnterStage: () -> Void

    @State private var menu: BottomMenuKind = .closed

    var body: some View {
        VStack(spacing: 8) {
            if menu != .closed { menuCard }
            capsule
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: menu)
        .onChange(of: menu) { _, _ in syncExpandedReserve() }
        .onChange(of: camera.isRecording) { _, rec in
            if rec { menu = .closed } // 开录即收起菜单，不挡录制造型
        }
        .onDisappear { vm.setExpandedPanelReserve(0) }
    }

    // MARK: 主控胶囊

    private var capsule: some View {
        HStack(spacing: 22) {
            if camera.isRecording {
                // 录制态：原位形变——左＝暂停/继续，中＝停止并保存，右＝拍照
                ControlKey(icon: camera.isPaused ? "play.fill" : "pause.fill",
                           id: "recordPause",
                           label: camera.isPaused ? "继续录制" : "暂停录制") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    camera.togglePause()
                }
                RecordButton(isRecording: true, isPaused: camera.isPaused,
                             onStart: {}, onStop: { camera.stopRecording() })
                ControlKey(icon: "camera.fill", id: "recordPhoto", label: "拍照") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    camera.capturePhoto()
                }
            } else {
                // 空闲态：回到开头 / 录制 / ⋯ 更多
                ControlKey(icon: "arrow.counterclockwise", id: "jumpUp", label: "回到开头") {
                    vm.jumpToTop()
                }
                RecordButton(isRecording: false, isPaused: false,
                             onStart: { camera.startRecording() }, onStop: {})
                ControlKey(icon: "ellipsis", id: "moreButton", label: "更多",
                           highlighted: menu != .closed) {
                    toggleMenu()
                }
            }
        }
        .padding(.horizontal, 24)
        .frame(height: 92)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.black.opacity(0.55))
            }
        }
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        // 注意：不要给胶囊容器加 accessibilityIdentifier——SwiftUI 会把容器标识覆盖到所有子按钮上
        // （实测子按钮 id 全变成 controlCapsule，moreButton / jumpUp / recordButton 全查不到）
    }

    private func toggleMenu() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        menu = (menu == .closed) ? .root : .closed
    }

    /// 菜单展开会多出高度：通知 VM 给底部留空间，避免压到提词浮窗
    private func syncExpandedReserve() {
        switch menu {
        case .closed: vm.setExpandedPanelReserve(0)
        case .root: vm.setExpandedPanelReserve(300)       // 7 行主菜单（菜单卡 ~320pt，浮窗拖到底也不重叠）
        case .display: vm.setExpandedPanelReserve(250)    // 返回行 + 5 行（含智能断行开关）
        case .speed: vm.setExpandedPanelReserve(70)       // 返回行 + 1 行
        case .appearance: vm.setExpandedPanelReserve(100) // 返回行 + 2 行
        }
    }

    // MARK: 「⋯ 更多」卡片

    private var menuCard: some View {
        VStack(spacing: 0) {
            switch menu {
            case .closed:
                EmptyView()
            case .root:
                MenuRow(icon: "textformat.size", title: "显示设置", id: "menuDisplay", trailingChevron: true) {
                    menu = .display
                }
                MenuRow(icon: "gauge.with.needle", title: "滚动速度", id: "menuSpeed", trailingChevron: true) {
                    menu = .speed
                }
                MenuRow(icon: "rectangle.portrait.topthird.inset.filled", title: "提词器外观", id: "menuAppearance",
                        trailingChevron: true) {
                    menu = .appearance
                }
                MenuRow(icon: vm.isAutoScrolling ? "pause.fill" : "play.fill",
                        title: vm.isAutoScrolling ? "停止自动滚动" : "自动滚动（匀速）",
                        id: "menuAutoScroll", highlighted: vm.isAutoScrolling) {
                    menu = .closed
                    vm.toggleAutoScroll()
                    vm.showToast(vm.isAutoScrolling ? "开始匀速自动滚动" : "已停止自动滚动")
                }
                MenuRow(icon: "arrow.down.to.line", title: "跳到结尾", id: "menuJumpEnd") {
                    menu = .closed
                    vm.jumpToEnd()
                }
                MenuRow(icon: "square.and.pencil", title: "编辑稿件", id: "menuEdit") {
                    menu = .closed
                    onEdit()
                }
                MenuRow(icon: "arrow.up.left.and.arrow.down.right", title: "提词台模式", id: "menuStage") {
                    menu = .closed
                    onEnterStage()
                }
            case .display:
                MenuBackRow(title: "显示设置") { menu = .root }
                panelRows(.display)
            case .speed:
                MenuBackRow(title: "滚动速度") { menu = .root }
                panelRows(.speed)
            case .appearance:
                MenuBackRow(title: "提词器外观") { menu = .root }
                panelRows(.teleprompter)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(width: min(max(vm.panelSize.width - 56, 300), 340))
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.black.opacity(0.60))
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
    }

    // MARK: 展开的三组设置行（深色玻璃配色；id 与旧面板一致）

    @ViewBuilder
    private func panelRows(_ panel: PrompterPanelKind) -> some View {
        VStack(spacing: 4) {
            switch panel {
            case .display:
                settingRow(icon: "textformat.size", title: "字体大小",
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
            case .teleprompter:
                settingRow(icon: "circle.lefthalf.filled", title: "不透明度",
                           value: "\(Int((vm.panelOpacity * 100).rounded()))%",
                           minusID: "opacityMinus", plusID: "opacityPlus",
                           onMinus: { vm.setPanelOpacity(vm.panelOpacity - 0.05) },
                           onPlus: { vm.setPanelOpacity(vm.panelOpacity + 0.05) })
                settingRow(icon: "arrow.up.and.down", title: "提词器高度",
                           value: panelHeightTitle(vm.panelHeightLevel),
                           minusID: "panelHeightMinus", plusID: "panelHeightPlus",
                           minusDisabled: vm.panelHeightLevel <= 0, plusDisabled: vm.panelHeightLevel >= 2,
                           onMinus: { vm.setPanelHeightLevel(vm.panelHeightLevel - 1) },
                           onPlus: { vm.setPanelHeightLevel(vm.panelHeightLevel + 1) })
            case .speed:
                // 返回行已写「滚动速度」，此行只写「档位」避免重复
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

    /// 智能自动断行开关行（待办 2）：按标点气口换行、每行约 7–11 字；只影响显示排版，不改稿件
    private var smartBreakRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.turn.down.left")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 18)
            Text("智能断行")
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
            .accessibilityLabel("智能断行")
            .accessibilityValue(vm.autoLineBreak ? "开" : "关")
        }
        .frame(height: 38)
    }

    private func panelHeightTitle(_ level: Int) -> String {
        switch level {
        case 0: return "小"
        case 1: return "中"
        default: return "大"
        }
    }

    /// 一行设置：图标 + 名称 + Spacer +（− 数值 ＋）
    private func settingRow(icon: String, title: String, value: String,
                            minusID: String, plusID: String,
                            minusDisabled: Bool = false, plusDisabled: Bool = false,
                            onMinus: @escaping () -> Void, onPlus: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.7))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.9))
            Spacer(minLength: 8)
            stepButton("minus", id: minusID, label: "\(title)减小", disabled: minusDisabled, action: onMinus)
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.white.opacity(0.95))
                .frame(width: 48)
            stepButton("plus", id: plusID, label: "\(title)增大", disabled: plusDisabled, action: onPlus)
        }
        .frame(height: 38)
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
