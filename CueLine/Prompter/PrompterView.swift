import SwiftUI

/// 提词播放页：相机预览 + QCam 式可拖动提词浮窗 + 语音跟读开关
struct PrompterView: View {
    let item: ScriptItem
    @AppStorage("followPreset") private var followPreset = "均衡"
    @AppStorage("fontSize") private var storedFontSize = 26.0
    @AppStorage("featherFraction") private var storedFeather = 0.13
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
                    model.featherFraction = CGFloat(storedFeather)
                    model.mirrorH = mirrorH
                    model.mirrorV = mirrorV
                    vm = model
                }
            }
        }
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
            // 状态徽章只在跟读开启时出现；文案说人话
            if vm.isEngineActive {
                stateBadge(vm)
                Image(systemName: "mic.fill")
                    .font(.caption2)
                    .foregroundStyle(vm.micLevel > 0.02 ? .green : .secondary)
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 70, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.green)
                            .frame(width: max(2, 70 * CGFloat(vm.micLevel)), height: 4)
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

    // MARK: 提词区：相机全屏 + 浮窗

    private func teleprompterArea(_ vm: PrompterViewModel) -> some View {
        GeometryReader { geo in
            ZStack {
                // 前置摄像头预览垫底（只预览不录制；权限被拒时自动降级为黑底提示）
                CameraPreviewView()
                    .ignoresSafeArea()
                Color.black.opacity(0.25)
                    .ignoresSafeArea()

                // QCam 式提词浮窗：可拖动到人眼舒适位置
                TeleprompterPanel(vm: vm)
                    .frame(width: vm.panelSize.width, height: vm.panelSize.height)
                    .position(x: vm.panelCenter.x, y: vm.panelCenter.y)
            }
            .onAppear {
                vm.updateLayout(size: geo.size)
                VoiceModelPreheater.shared.preheatIfNeeded()
            }
            .onChange(of: geo.size) { _, newSize in vm.updateLayout(size: newSize) }
        }
        .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
    }
}

// MARK: - 提词浮窗（拖顶部把手移动位置；框内拖动=手动纠偏）

struct TeleprompterPanel: View {
    let vm: PrompterViewModel

    var body: some View {
        VStack(spacing: 0) {
            // 把手：拖这里挪动整个框
            Capsule()
                .fill(Color.white.opacity(0.35))
                .frame(width: 44, height: 5)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            vm.movePanel(by: value.translation)
                        }
                        .onEnded { _ in vm.panelDragBase = nil }
                )
            // 文字区
            TimelineView(.animation) { _ in
                TeleprompterCanvas(vm: vm)
            }
            .clipped()
            .gesture(
                DragGesture()
                    .onChanged { value in
                        vm.dragStartedIfNeeded()
                        vm.dragChanged(value.translation)
                    }
                    .onEnded { _ in vm.dragFinishedIfNeeded() }
            )

            // 框内右下角：语音跟读开关（QCam 同款位置）
            HStack {
                Spacer()
                Button {
                    if vm.isRunning { vm.stopVoice() } else { vm.startVoice() }
                } label: {
                    Image(systemName: vm.isRunning ? "waveform" : "mic")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(vm.isRunning ? Color.red : Color.white.opacity(0.25)))
                }
                .padding(.trailing, 12)
                .padding(.bottom, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(Color.black.opacity(0.58))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}
