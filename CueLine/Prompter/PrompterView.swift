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

/// QCam 同款工具条按键（34×34；激活 = 红底白图标；dimmed = 变灰不可点）
struct PrompterToolButton: View {
    var icon: String? = nil
    var text: String? = nil
    let id: String
    let label: String
    var isActive: Bool = false
    var dimmed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .semibold))
                } else if let text {
                    Text(text)
                        .font(.system(size: 13, weight: .bold))
                }
            }
            .frame(width: 34, height: 34)
            .foregroundStyle(dimmed ? Color.black.opacity(0.25) : (isActive ? Color.white : Color.black.opacity(0.8)))
            .background(Circle().fill(isActive ? PrompterPalette.accentRed : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(dimmed)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}

/// 红色圆形声波按钮（QCam 位置：方框内右侧中下边缘）：
/// 红 = 语音跟踪开；米白/灰 = 关。点按切换并弹白色胶囊 Toast。
struct VoiceToggleButton: View {
    let vm: PrompterViewModel

    var body: some View {
        let on = vm.isRunning || vm.isVoicePreparing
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
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(on ? Color.white : Color(white: 0.36))
                .frame(width: 40, height: 40)
                .background(Circle().fill(on ? PrompterPalette.accentRed : PrompterPalette.ivory))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("voiceToggle")
        .accessibilityLabel(on ? "关闭语音跟踪" : "开启语音跟踪")
    }
}

// MARK: - 提词播放页（Phase 2：QCam 对齐界面）

/// 提词页：全屏相机预览 + 顶部自绘状态行（隐藏系统状态栏）+ QCam 式提词浮窗 +
/// 红色语音跟踪圆钮 + 底部白色胶囊 8 键工具条（3 个展开面板）+ 全屏提词台模式 + 底部录制栏
struct PrompterView: View {
    let item: ScriptItem
    @AppStorage("followPreset") private var followPreset = "均衡"
    // 默认值与 SettingsView / PrompterViewModel 统一（QCam：字号 33、行高 1.15、速度档位 13）
    @AppStorage("fontSize") private var storedFontSize = 33.0
    @AppStorage("lineHeightRatio") private var storedLineHeightRatio = 1.15
    @AppStorage("textMargin") private var storedTextMargin = 0.10
    @AppStorage("textAlign") private var storedTextAlign = "left"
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
        var autoSpeed: Double
        var featherFraction: Double
        var readLineFraction: Double
        var panelOpacity: Double
        var panelHeightLevel: Int
        var followPreset: String
        var mirrorH: Bool
        var mirrorV: Bool
    }

    private var settingsSnapshot: SettingsSnapshot {
        SettingsSnapshot(
            fontSize: storedFontSize,
            lineHeightRatio: storedLineHeightRatio,
            textMargin: storedTextMargin,
            textAlign: storedTextAlign,
            autoSpeed: storedAutoSpeed,
            featherFraction: storedFeatherFraction,
            readLineFraction: storedReadLineFraction,
            panelOpacity: storedPanelOpacity,
            panelHeightLevel: storedPanelHeightLevel,
            followPreset: followPreset,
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
        if new.autoSpeed != old.autoSpeed { vm.setAutoSpeed(CGFloat(new.autoSpeed)) }
        if new.featherFraction != old.featherFraction { vm.setFeatherFraction(CGFloat(new.featherFraction)) }
        if new.readLineFraction != old.readLineFraction { vm.setReadLineFraction(CGFloat(new.readLineFraction)) }
        if new.panelOpacity != old.panelOpacity { vm.setPanelOpacity(CGFloat(new.panelOpacity)) }
        if new.panelHeightLevel != old.panelHeightLevel { vm.setPanelHeightLevel(new.panelHeightLevel) }
        if new.followPreset != old.followPreset { vm.changePreset(new.followPreset) }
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
        let model = PrompterViewModel(script: item, preset: followPreset)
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
            // 录制控件悬浮在画面底部，不占 TabView 也不挤压提词区
            recordBar(vm)
                .padding(.bottom, 18)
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
                TeleprompterPanel(vm: vm, onEdit: { editingItem = item }, onEnterStage: {
                    skipAutoVoiceOnReturn = true
                    vm.setStageMode(true)
                    isStageMode = true
                })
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

    // MARK: 底部录制栏（原生相机样式：大红包+深圈，与提词控制完全独立；不动）

    private func recordBar(_ vm: PrompterViewModel) -> some View {
        HStack(spacing: 44) {
            if camera.isRecording {
                // 左：暂停 / 继续
                Button {
                    camera.togglePause()
                } label: {
                    Image(systemName: camera.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.white.opacity(0.22)))
                }
                // 中：录制中 → 红方块（点=停止保存）；空闲 → 红圆（点=开始）
                Button {
                    camera.stopRecording()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(Color(white: 0.22), lineWidth: 5)
                            .frame(width: 76, height: 76)
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(red: 1.0, green: 0.28, blue: 0.23))
                            .frame(width: 34, height: 34)
                    }
                }
                // 右：拍照
                Button {
                    camera.capturePhoto()
                } label: {
                    Image(systemName: "camera")
                        .font(.system(size: 19))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.white.opacity(0.22)))
                }
            } else {
                // 空闲：单个原生样式大红包
                Button {
                    camera.startRecording()
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(Color(white: 0.22), lineWidth: 5)
                            .frame(width: 76, height: 76)
                        Circle()
                            .fill(Color(red: 1.0, green: 0.28, blue: 0.23))
                            .frame(width: 62, height: 62)
                    }
                }
                .accessibilityIdentifier("recordButton")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .background(Capsule().fill(Color.black.opacity(0.55)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }
}

// MARK: - 提词浮窗（拖动把手 + 文本区 + 红色语音圆钮 + 8 键工具条 + 3 个展开面板）

/// 工具条下方可展开的 3 个设置面板（QCam 同款）
private enum PrompterPanelKind {
    case display        // 显示设置：字号 / 行高 / 边距 / 对齐
    case speed          // 滚动速度：− 13 ＋
    case teleprompter   // 提词器面板：不透明度 / 提词器高度
}

struct TeleprompterPanel: View {
    let vm: PrompterViewModel
    let onEdit: () -> Void
    let onEnterStage: () -> Void

    @State private var activePanel: PrompterPanelKind?
    /// 浮窗位置记忆（用户拖把手下移量 0...180pt，重启后保留）
    @AppStorage("panelTopOffset") private var storedPanelTopOffset = 0.0

    var body: some View {
        VStack(spacing: 10) {
            panel
            controlArea
        }
        .onAppear { syncExpandedReserve() }
        .onChange(of: activePanel) { _, _ in syncExpandedReserve() }
    }

    /// 展开面板会多出设置行：通知 VM 给底部留空间，避免压到录制栏
    private func syncExpandedReserve() {
        switch activePanel {
        case .display: vm.setExpandedPanelReserve(178)      // 4 行 + 行距
        case .teleprompter: vm.setExpandedPanelReserve(90)  // 2 行 + 行距
        case .speed: vm.setExpandedPanelReserve(46)         // 1 行 + 行距
        case nil: vm.setExpandedPanelReserve(0)
        }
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

    // MARK: 工具条 + 展开面板（同一块浅色玻璃底，QCam 同款）

    private var controlArea: some View {
        VStack(spacing: 8) {
            if let activePanel {
                panelRows(activePanel)
            }
            controlPill
        }
        .padding(.horizontal, activePanel == nil ? 8 : 10)
        .padding(.vertical, activePanel == nil ? 6 : 8)
        .frame(width: activePanel == nil ? nil : min(max(vm.panelSize.width - 24, 300), 390))
        .background {
            if activePanel == nil {
                Capsule().fill(Color.white.opacity(0.92))
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 26, style: .continuous).fill(Color.white.opacity(0.62))
                }
            }
        }
    }

    /// 8 键（QCam 同款顺序）：开头 / 结尾 / 播放(暂停) / 滚动速度 / 编辑脚本 / 显示设置 / 提词器面板 / 提词台模式
    private var controlPill: some View {
        HStack(spacing: 4) {
            PrompterToolButton(icon: "arrow.up.to.line", id: "jumpUp", label: "跳到开头") {
                vm.jumpToTop()
            }
            PrompterToolButton(icon: "arrow.down.to.line", id: "jumpDown", label: "跳到结尾") {
                vm.jumpToEnd()
            }
            playButton
            PrompterToolButton(icon: "gauge.with.needle", id: "speedButton", label: "滚动速度",
                               isActive: activePanel == .speed, dimmed: !vm.canScroll) {
                guard vm.canScroll else { return } // 只在有稿可滚时可用
                togglePanel(.speed)
            }
            PrompterToolButton(icon: "square.and.pencil", id: "editButton", label: "编辑脚本") {
                activePanel = nil
                onEdit()
            }
            // 显示设置：QCam 图标是文字「大小」
            PrompterToolButton(text: "大小", id: "displaySettings", label: "显示设置",
                               isActive: activePanel == .display) {
                togglePanel(.display)
            }
            PrompterToolButton(icon: "rectangle.portrait.topthird.inset.filled", id: "teleprompterPanel",
                               label: "提词器面板", isActive: activePanel == .teleprompter) {
                togglePanel(.teleprompter)
            }
            PrompterToolButton(icon: "arrow.up.left.and.arrow.down.right", id: "stageMode", label: "提词台模式") {
                activePanel = nil
                onEnterStage()
            }
        }
    }

    private var playButton: some View {
        let playing = vm.isAutoScrolling
        // QCam 行为：面板展开时（未播放）播放键变灰不可点；无稿可滚时也不可用
        let dimmed = (activePanel != nil && !playing) || (!playing && !vm.canScroll)
        return PrompterToolButton(icon: playing ? "pause.fill" : "play.fill", id: "playToggle",
                                  label: playing ? "暂停" : "播放", isActive: playing, dimmed: dimmed) {
            vm.toggleAutoScroll()
        }
    }

    private func togglePanel(_ panel: PrompterPanelKind) {
        activePanel = (activePanel == panel) ? nil : panel
    }

    // MARK: 展开面板的三组设置行

    @ViewBuilder
    private func panelRows(_ panel: PrompterPanelKind) -> some View {
        VStack(spacing: 6) {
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
                settingRow(icon: "clock", title: "滚动速度",
                           value: "\(vm.speedLevel)",
                           minusID: "speedMinus", plusID: "speedPlus",
                           minusDisabled: vm.speedLevel <= 1, plusDisabled: vm.speedLevel >= 30,
                           onMinus: { vm.adjustSpeedLevel(-1) },
                           onPlus: { vm.adjustSpeedLevel(1) })
            }
        }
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
                .foregroundStyle(Color.black.opacity(0.65))
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.85))
            Spacer(minLength: 8)
            stepButton("minus", id: minusID, label: "\(title)减小", disabled: minusDisabled, action: onMinus)
            Text(value)
                .font(.system(size: 14, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.black.opacity(0.88))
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
                .foregroundStyle(Color.black.opacity(disabled ? 0.25 : 0.82))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.88)))
                .overlay(Circle().strokeBorder(Color.black.opacity(0.06), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }

    /// 对齐方式：左 / 中 / 右（选中 = 红底白图标）
    private var alignRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.65))
                .frame(width: 18)
            Text("对齐")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.black.opacity(0.85))
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                alignButton(.left, icon: "text.alignleft", id: "alignLeft", label: "左对齐")
                alignButton(.center, icon: "text.aligncenter", id: "alignCenter", label: "居中对齐")
                alignButton(.right, icon: "text.alignright", id: "alignRight", label: "右对齐")
            }
            .padding(3)
            .background(Capsule().fill(Color.white.opacity(0.88)))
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
                .foregroundStyle(selected ? Color.white : Color.black.opacity(0.65))
                .frame(width: 34, height: 30)
                .background(Circle().fill(selected ? PrompterPalette.accentRed : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
        .accessibilityLabel(label)
    }
}
