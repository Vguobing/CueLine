import SwiftUI
import AVFoundation

/// 提词播放页：相机预览（底部原生录制键，可录制/拍照）+ QCam 式提词浮窗 + 跟读开关
struct PrompterView: View {
    let item: ScriptItem
    @AppStorage("followPreset") private var followPreset = "均衡"
    @AppStorage("fontSize") private var storedFontSize = 30.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    @State private var vm: PrompterViewModel?
    @State private var camera = CameraManager.shared

    var body: some View {
        Group {
            if let vm {
                prompter(vm)
            } else {
                Color.black.onAppear {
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
                    model.mirrorH = mirrorH
                    model.mirrorV = mirrorV
                    vm = model
                }
            }
        }
        // 稿件被编辑保存后自动刷新内容
        .onChange(of: item.updatedAt) { _, _ in vm?.reloadScript() }
        .onDisappear { vm?.stopVoice() }
    }

    private func prompter(_ vm: PrompterViewModel) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                statusBar(vm)
                // 状态提示 Toast（固定行：出现/消失不影响布局；UI 测试模式存活 10s 便于断言）
                ZStack {
                    if !vm.toast.isEmpty {
                        Text(vm.toast)
                            .font(.footnote.bold())
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(Color.black.opacity(0.78)))
                            .foregroundStyle(.white)
                            .accessibilityIdentifier("toast")
                    }
                }
                .frame(height: 36)
                teleprompterArea(vm)
            }
            // 录制控件悬浮在画面底部，不占 TabView 也不挤压提词区
            recordBar(vm)
                .padding(.bottom, 18)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: 状态条（高度固定，内容单行不跳动）

    private func statusBar(_ vm: PrompterViewModel) -> some View {
        HStack(spacing: 10) {
            // 左：录制计时（常驻显示，录制时走秒）
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(recordingElapsed(context.date))
                    .font(.system(.callout, design: .monospaced).weight(.semibold))
                    .foregroundStyle(camera.isRecording ? Color.red : .secondary)
            }
            Spacer()
            statusMessage(vm)
            // 右：音量条（常驻显示，说话跳动、没声音停住）
            Image(systemName: "mic.fill")
                .font(.caption2)
                .foregroundStyle(vm.micLevel > 0.02 ? .green : .secondary)
                .scaleEffect(1 + CGFloat(vm.micLevel) * 0.4)
            Capsule()
                .fill(Color.white.opacity(0.25))
                .frame(width: 72, height: 6)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Color.green)
                        .frame(width: max(3, 72 * CGFloat(vm.micLevel)), height: 6)
                }
                .animation(.linear(duration: 0.08), value: vm.micLevel)
        }
        .frame(height: 40) // 固定高度：任何内容出现都不跳
        .padding(.horizontal, 14)
    }

    private func recordingElapsed(_ now: Date) -> String {
        guard let start = camera.recordingStartDate else { return "00:00" }
        let sec = Int(now.timeIntervalSince(start))
        return String(format: "%02d:%02d", sec / 60, sec % 60)
    }

    /// 状态消息：相机 > 引擎 > 模型预热，单行省略
    @ViewBuilder
    private func statusMessage(_ vm: PrompterViewModel) -> some View {
        Group {
            if vm.isVoicePreparing {
                Text("正在准备语音识别…")
            } else if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
            } else if !CameraManager.shared.statusText.isEmpty {
                Text(CameraManager.shared.statusText)
            } else if !VoiceModelPreheater.shared.statusText.isEmpty {
                Text(VoiceModelPreheater.shared.statusText)
            }
        }
        .font(.caption2)
        .foregroundStyle(vm.statusMessage.contains("失败") || vm.statusMessage.contains("被拒") ? .yellow : .secondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }

    @ViewBuilder
    private func stateBadge(_ vm: PrompterViewModel) -> some View {
        let (text, color): (String, Color) = switch vm.state {
        case .following: ("跟随中", .green)
        case .waiting: ("等待续读", .yellow)
        case .lost: ("找回位置中", .orange)
        case .finished: ("已读完", .blue)
        }
        Text(text)
            .font(.caption).bold()
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(color.opacity(0.25))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    // MARK: 提词区

    private func teleprompterArea(_ vm: PrompterViewModel) -> some View {
        GeometryReader { geo in
            ZStack {
                CameraPreviewView()
                    .ignoresSafeArea()
                Color.black.opacity(0.22)
                    .ignoresSafeArea()

                // 提词浮窗（原生 padding 布局定位：无障碍框=视觉框=点击框，三者合一）
                TeleprompterPanel(vm: vm)
                    .padding(.top, vm.panelTopPadding)

                // 诊断面板：悬浮层，盖在画面上，不挤动布局（改-3）
                if vm.showDiagnostics {
                    DiagnosticsPanel(vm: vm)
                        .frame(width: geo.size.width - 40)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.85)))
                }

                // 状态提示 Toast
                #if DEBUG
                Text("CUR \(vm.engine.cursor)/\(vm.scriptIndex.tokens.count) OFF \(Int(vm.scroller.offset)) RUN \(vm.isRunning) MODE \(vm.mode.rawValue) STATE \(vm.state.rawValue)")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.yellow)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    #endif
            }
            .onAppear {
                vm.updateLayout(size: geo.size)
                // 跟读固定常驻：进入提词页即自动开启，无需手动点
                vm.startVoice()
                VoiceModelPreheater.shared.preheatIfNeeded()
                #if DEBUG
                VoiceTestHarness.autoStartIfNeeded(vm)
                VoiceTestHarness.autoRecordIfNeeded(camera)
                #endif
            }
            .onChange(of: geo.size) { _, newSize in vm.updateLayout(size: newSize) }
        }
        .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
    }

    // MARK: 底部录制栏（原生相机样式：大红包+深圈，与提词控制完全独立）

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

// MARK: - 提词浮窗（拖动把手 + 文本区 + 跟读开关 + 工具胶囊）

struct TeleprompterPanel: View {
    let vm: PrompterViewModel

    var body: some View {
        VStack(spacing: 10) {
            panel
            controlPill
        }
    }

    // MARK: 提词框

    private var panel: some View {
        VStack(spacing: 0) {
            // ⑤ 拖动把手：整个顶部条都是拖拽热区
            Capsule()
                .fill(Color.white.opacity(0.4))
                .frame(width: 40, height: 5)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in vm.movePanel(by: value.translation) }
                        .onEnded { _ in vm.panelDragBase = nil }
                )
            // 固定周期时间线：确定性每 16ms 走一帧驱动滚动引擎
            // （.animation 调度在画面静止时会暂停，导致滚动引擎停转——「文字从不动」的元凶之一）
            TimelineView(.periodic(from: .now, by: 0.016)) { context in
                // 关键接线：每帧驱动滚动控制器
                let _ = vm.tick(now: context.date)
                TeleprompterCanvas(vm: vm)
                    // 底部预留跟读开关空间（42+10），避免最后一行文字被按钮压住
                    .frame(height: vm.panelSize.height - 29 - 52)
                    .clipped() // 改-5：文字绝不溢出浮窗
                    .mask(
                        LinearGradient(stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.94),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    )
            }
            // 手势挂在稳定的 TimelineView 节点上：
            // TimelineView 每帧重建内容，挂在内容里的拖动手势跟踪到一半就被销毁（滑动失灵真凶）
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        vm.dragStartedIfNeeded()
                        vm.dragChanged(value.translation)
                    }
                    .onEnded { _ in vm.dragFinishedIfNeeded() }
            )
            .overlay(alignment: .bottomTrailing) {
                // ⑧ 跟读开关：框内右下角原生行布局（无障碍框=视觉框，XCUITest 可靠点按）
                Button {
                    if vm.isRunning || vm.isVoicePreparing {
                        vm.stopVoice()
                        vm.showToast("语音跟踪已关闭")
                    } else {
                        vm.startVoice()
                        vm.showToast("正在启动语音跟读…")
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(vm.isRunning
                                  ? Color(red: 0.92, green: 0.36, blue: 0.32)
                                  : Color.white.opacity(0.85))
                        Image(systemName: "waveform")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(vm.isRunning ? .white : Color(red: 0.92, green: 0.36, blue: 0.32))
                            .scaleEffect(1 + CGFloat(vm.micLevel) * 0.3)
                    }
                    .frame(width: 42, height: 42)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                }
                .accessibilityIdentifier("voiceToggle")
                .padding(.trailing, 10)
                .padding(.bottom, 10)
            }
        }
        .frame(width: vm.panelSize.width, height: vm.panelSize.height)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.black.opacity(0.55))
        )
        .clipped() // 整个面板整体裁剪（双保险）
    }

    // MARK: 工具胶囊（改-2：移除播放/暂停键，跟读开关唯一化）

    private var controlPill: some View {
        HStack(spacing: 8) {
            panelButton("arrow.up.to.line", "jumpUp") { vm.jumpToTop() }
            panelButton("arrow.down.to.line", "jumpDown") { vm.jumpToEnd() }
            panelButton("arrow.counterclockwise", "resetButton") { vm.reset() }
            panelButton("textformat.size.smaller", "fontMinus") { vm.setFontSize(vm.fontSize - 2) }
            panelButton("textformat.size.larger", "fontPlus") { vm.setFontSize(vm.fontSize + 2) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Capsule().fill(.white.opacity(0.92)))
        .contentShape(Capsule())
    }

    private func panelButton(_ icon: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.black.opacity(0.75))
                .frame(width: 40, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - 诊断面板（F-11：悬浮层，不挤动布局）

struct DiagnosticsPanel: View {
    let vm: PrompterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let d = vm.diagnostics {
                Text("游标 \(d.cursor)/\(d.scriptTokenCount) · 第 \(vm.lineOfCursor + 1) 行 · \(d.state.rawValue)")
                    .font(.system(.caption2, design: .monospaced))
                Text("匹配质量 \(String(format: "%.2f", d.lastAvgScore)) · 占比 \(String(format: "%.0f%%", d.lastMatchedRatio * 100)) · 滞后 \(String(format: "%.0f", d.lagMs))ms · \(d.silent ? "静音" : "有声")")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("识别增量：\(d.lastDeltaRaw.isEmpty ? "—" : d.lastDeltaRaw)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.cyan)
                    .lineLimit(2)
                if !d.events.isEmpty {
                    Text(d.events.suffix(3).map { "\($0.kind.rawValue)\($0.from)→\($0.to)" }.joined(separator: " · "))
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
