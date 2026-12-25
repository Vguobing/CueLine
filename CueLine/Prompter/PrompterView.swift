import SwiftUI

/// 提词播放页：相机预览 + QCam 式提词浮窗（对标分析见工作手册附录）
struct PrompterView: View {
    let item: ScriptItem
    @AppStorage("followPreset") private var followPreset = "均衡"
    @AppStorage("fontSize") private var storedFontSize = 30.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    @State private var vm: PrompterViewModel?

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
                Image(systemName: "mic.fill")
                    .font(.caption2)
                    .foregroundStyle(vm.micLevel > 0.02 ? .green : .secondary)
                Capsule()
                    .fill(Color.white.opacity(0.25))
                    .frame(width: 64, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.green)
                            .frame(width: max(2, 64 * CGFloat(vm.micLevel)), height: 4)
                    }
            }
            Spacer()
            if !vm.statusMessage.isEmpty {
                Text(vm.statusMessage)
                    .font(.caption2)
                    .foregroundStyle(.yellow)
                    .lineLimit(2)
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

                // QCam 式浮窗组：提词框 + 下方工具胶囊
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
                                  y: min(geo.size.height - 60, vm.panelCenter.y + vm.panelSize.height / 2 + 64))
                }
            }
            .onAppear {
                vm.updateLayout(size: geo.size)
                VoiceModelPreheater.shared.preheatIfNeeded()
                #if DEBUG
                // 自动验证：进页即开跟读（一次性去重，配合音频回灌无人值守）
                VoiceTestHarness.autoStartIfNeeded(vm)
                #endif
            }
            .onChange(of: geo.size) { _, newSize in vm.updateLayout(size: newSize) }
        }
        .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
    }
}

// MARK: - 提词浮窗组（提词框 + 工具胶囊，QCam 同款布局）

struct TeleprompterPanel: View {
    let vm: PrompterViewModel

    var body: some View {
        VStack(spacing: 12) {
            panel
            controlPill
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
            // 语音跟读开关挂框右缘（QCam 同款：关=灰底斜麦，开=红底声波，切换有提示）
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
                              : Color.black.opacity(0.55))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5))
                    Image(systemName: vm.isRunning ? "waveform" : "mic.slash")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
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
