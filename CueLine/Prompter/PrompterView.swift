import SwiftUI

/// 提词播放页（P0 核心）：READ/FEATHER 双线 + 稿件滚动 + 控制条
struct PrompterView: View {
    let item: ScriptItem
    @AppStorage("followPreset") private var followPreset = "均衡"
    @AppStorage("fontSize") private var storedFontSize = 26.0
    @AppStorage("readLineFraction") private var storedReadLine = 0.40
    @AppStorage("featherFraction") private var storedFeather = 0.13
    @AppStorage("autoSpeed") private var storedAutoSpeed = 60.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    @State private var vm: PrompterViewModel?

    var body: some View {
        Group {
            if let vm {
                prompter(vm)
            } else {
                Color.clear.onAppear {
                    let model = PrompterViewModel(script: item, preset: followPreset)
                    model.fontSize = CGFloat(storedFontSize)
                    model.readLineFraction = CGFloat(storedReadLine)
                    model.featherFraction = CGFloat(storedFeather)
                    model.autoSpeed = CGFloat(storedAutoSpeed)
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
            controlBar(vm)
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: 状态条

    private func statusBar(_ vm: PrompterViewModel) -> some View {
        HStack(spacing: 12) {
            stateBadge(vm)
            // 麦克风音量条（对标 QCam 顶栏：一眼看到声音有没有进来）
            if vm.isEngineActive {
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
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func stateBadge(_ vm: PrompterViewModel) -> some View {
        let (text, color): (String, Color) = switch vm.state {
        case .following: ("跟随中", .green)
        case .waiting: ("等待中", .yellow)
        case .lost: ("找回位置中…", .orange)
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
            TimelineView(.animation) { timeline in
                ZStack(alignment: .top) {
                    // 前置摄像头预览垫底（只预览不录制；权限被拒时自动降级为黑底提示）
                    CameraPreviewView()
                        .ignoresSafeArea()
                    // 暗色薄纱保证文字可读
                    Color.black.opacity(0.38)
                        .ignoresSafeArea()
                    TeleprompterCanvas(vm: vm)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    vm.dragStartedIfNeeded()
                                    vm.dragChanged(value.translation)
                                }
                                .onEnded { _ in vm.dragFinishedIfNeeded() }
                        )
                    // READ 线（唯一视觉锚点；FEATHER 区只参与滚动手感，不画出来）
                    Rectangle()
                        .fill(Color.yellow.opacity(0.85))
                        .frame(height: 1.5)
                        .shadow(color: .yellow, radius: 2)
                        .padding(.horizontal, 12)
                        .position(y: geo.size.height * vm.readLineFraction)
                }
            }
            .onAppear {
                vm.updateLayout(size: geo.size)
                VoiceModelPreheater.shared.preheatIfNeeded()
            }
            .onChange(of: geo.size) { _, newSize in vm.updateLayout(size: newSize) }
        }
        .scaleEffect(x: vm.mirrorH ? -1 : 1, y: vm.mirrorV ? -1 : 1)
    }

    // MARK: 控制条

    private func controlBar(_ vm: PrompterViewModel) -> some View {
        VStack(spacing: 10) {
            if vm.showDiagnostics { DiagnosticsPanel(vm: vm) }
            HStack(alignment: .center, spacing: 24) {
                Button { vm.jumpLine(-1) } label: {
                    Image(systemName: "arrow.up.to.line")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                Spacer()
                Button {
                    if vm.isRunning { vm.stopVoice() } else { vm.startVoice() }
                } label: {
                    Image(systemName: vm.isRunning ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(vm.isRunning ? Color.red : Color.yellow)
                }
                Spacer()
                Button { vm.reset() } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
        .padding(.vertical, 8)
        .background(.black.opacity(0.55))
    }
}

extension PrompterViewModel {
    func dragStartedIfNeeded() {
        // DragGesture.onChanged 首次触发时记录基准
        if !isDragging {
            isDragging = true
            dragStarted()
        }
    }
    func dragFinishedIfNeeded() {
        if isDragging {
            isDragging = false
            dragEnded()
        }
    }
}

// MARK: - 诊断面板（F-11）

struct DiagnosticsPanel: View {
    let vm: PrompterViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let d = vm.diagnostics {
                let cursorLine = vm.lineOfCursor
                Text("游标 \(d.cursor)/\(d.scriptTokenCount) · 第 \(cursorLine + 1) 行 · \(d.state.rawValue)")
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
        .padding(8)
        .background(.black.opacity(0.6))
    }
}
