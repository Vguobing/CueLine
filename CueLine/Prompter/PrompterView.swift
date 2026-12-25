import SwiftUI
import AVFoundation

/// 提词播放页：相机预览（可录制/拍照）+ QCam 式提词浮窗 + 语音跟读开关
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
                    model.fontSize = CGFloat(storedFontSize)
                    model.mirrorH = mirrorH
                    model.mirrorV = mirrorV
                    vm = model
                }
            }
        }
        // 稿件被编辑保存后自动刷新内容（修复「保存没打通」）
        .onChange(of: item.updatedAt) { _, _ in vm?.reloadScript() }
        .onDisappear { vm?.stopVoice() }
    }

    private func prompter(_ vm: PrompterViewModel) -> some View {
        VStack(spacing: 0) {
            statusBar(vm)
            teleprompterArea(vm)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: 状态条

    private func statusBar(_ vm: PrompterViewModel) -> some View {
        HStack(spacing: 10) {
            if vm.isEngineActive {
                stateBadge(vm)
                // 音量指示：图标随声音跳动（QCam 行为）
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
            Spacer()
            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .lineLimit(2)
            } else if !CameraManager.shared.statusText.isEmpty {
                Text(CameraManager.shared.statusText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if !VoiceModelPreheater.shared.statusText.isEmpty {
                Text(VoiceModelPreheater.shared.statusText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if vm.permissionDenied {
                Button("去设置") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .font(.caption.bold())
            }
            Button {
                vm.showDiagnostics.toggle()
            } label: {
                Image(systemName: vm.showDiagnostics ? "stethoscope.fill" : "stethoscope")
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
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

                // QCam 式浮窗组：录制簇 + 提词框 + 工具胶囊
                TeleprompterPanel(vm: vm)
                    .frame(width: vm.panelSize.width)
                    .position(x: vm.panelCenter.x, y: vm.panelCenter.y)

                // 短提示（开关语音跟读时的状态确认）
                if !vm.toast.isEmpty {
                    Text(vm.toast)
                        .font(.footnote.bold())
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .foregroundStyle(.white)
                        .position(x: vm.panelCenter.x,
                                  y: min(geo.size.height - 60, vm.panelCenter.y + vm.panelSize.height / 2 + 76))
                }
            }
            .onAppear {
                vm.updateLayout(size: geo.size)
                VoiceModelPreheater.shared.preheatIfNeeded()
                #if DEBUG
                VoiceTestHarness.autoStartIfNeeded(vm)
                #endif
            }
            .onChange(of: geo.size) { _, newSize in vm.updateLayout(size: newSize) }
        }
        .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
    }
}

// MARK: - 提词浮窗组（录制簇 + 提词框 + 工具胶囊）

struct TeleprompterPanel: View {
    let vm: PrompterViewModel
    private var camera = CameraManager.shared

    var body: some View {
        VStack(spacing: 10) {
            recordCluster
            panel
            controlPill
        }
    }

    // MARK: 录制簇（浮窗上方；与提词控制完全独立）

    @ViewBuilder
    private var recordCluster: some View {
        if camera.isRecording {
            HStack(spacing: 26) {
                // 左：暂停 / 继续
                clusterButton(
                    icon: camera.isPaused ? "play.fill" : "pause.fill",
                    background: Color.white.opacity(0.28)
                ) { camera.togglePause() }
                // 中：停止并保存（红方块）
                Button {
                    camera.stopRecording()
                } label: {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(red: 0.92, green: 0.36, blue: 0.32))
                        .frame(width: 26, height: 26)
                        .padding(11)
                        .background(Circle().fill(Color.white.opacity(0.28)))
                }
                // 右：拍照
                clusterButton(icon: "camera", background: Color.white.opacity(0.28)) {
                    camera.capturePhoto()
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 7)
            .background(Capsule().fill(.black.opacity(0.55)))
            .transition(.opacity.combined(with: .scale(scale: 0.8)))
        } else {
            // 单个红色录制键（点一下开始，出现三键）
            Button {
                camera.startRecording()
            } label: {
                Circle()
                    .fill(Color(red: 0.92, green: 0.36, blue: 0.32))
                    .frame(width: 30, height: 30)
                    .padding(9)
                    .background(Circle().fill(.black.opacity(0.55)))
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            }
        }
    }

    private func clusterButton(icon: String, background: Color,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(background))
        }
    }

    // MARK: 提词框

    private var panel: some View {
        VStack(spacing: 0) {
            // 把手：整个顶部条都是拖拽热区（拖这里挪动浮窗）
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
            TimelineView(.animation) { context in
                // 关键接线：每帧驱动滚动控制器（否则引擎在跑、画面不动）
                let _ = vm.tick(now: context.date)
                TeleprompterCanvas(vm: vm)
                    .clipped() // 文字绝不溢出浮窗
                    .mask(
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: 0.10),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1)
                        ], startPoint: .top, endPoint: .bottom)
                    )
            }
            .frame(height: vm.panelSize.height - 29)
        }
        .frame(height: vm.panelSize.height)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.black.opacity(0.55))
        )
        .overlay(alignment: .trailing) {
            // 语音跟读开关挂框右缘（QCam 同款：开=红声波，关=白声波，图标不换）
            Button {
                if vm.isRunning {
                    vm.stopVoice()
                    vm.showToast("语音跟踪已关闭")
                } else {
                    vm.startVoice()
                    vm.showToast("语音跟踪已开启")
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
                .frame(width: 46, height: 46)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            }
            .offset(x: 6, y: vm.panelSize.height / 2 - 58)
        }
    }

    // MARK: 工具胶囊（框下方）

    private var controlPill: some View {
        HStack(spacing: 6) {
            panelButton("arrow.up.to.line") { vm.jumpLine(-1) }
            panelButton("arrow.down.to.line") { vm.jumpLine(1) }
            panelButton(vm.isRunning ? "pause.fill" : "play.fill",
                        tint: Color(red: 0.92, green: 0.36, blue: 0.32),
                        action: {
                            if vm.isRunning {
                                vm.stopVoice()
                                vm.showToast("语音跟踪已关闭")
                            } else {
                                vm.startVoice()
                                vm.showToast("语音跟踪已开启")
                            }
                        })
            panelButton("arrow.counterclockwise") { vm.reset() }
            panelButton("textformat.size.smaller") { vm.setFontSize(vm.fontSize - 2) }
            panelButton("textformat.size.larger") { vm.setFontSize(vm.fontSize + 2) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(.white.opacity(0.92)))
    }

    private func panelButton(_ icon: String, tint: Color = .black.opacity(0.75),
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 34)
        }
    }
}
