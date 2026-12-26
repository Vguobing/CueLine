import SwiftUI
import UIKit

/// 全屏提词台（原「文稿模式」，V0.0.048 起按钮文案叫「全屏」）：黑底、超大字号显示当前稿，复用同一套滚动引擎（跟读 / 自动滚动继续生效）。
/// 顶部：中间橙点、右上角收起圆钮；底部：亮度滑杆 + 小工具条（开头/结尾/播放）+ 红色语音跟踪圆钮。
/// 进入全屏时通过 RootChromeState 通知 RootView 隐藏底部固定栏（相机由 PrompterView 停掉，退出时恢复）。
struct StageModeView: View {
    let vm: PrompterViewModel
    let onExit: () -> Void

    @Environment(RootChromeState.self) private var chrome: RootChromeState?
    @State private var brightness: Double = 0.5
    @State private var savedBrightness: CGFloat?
    @State private var didSetupBrightness = false

    var body: some View {
        GeometryReader { geo in
            let safeTop = geo.safeAreaInsets.top > 1 ? geo.safeAreaInsets.top : ScreenInsets.top
            let safeBottom = geo.safeAreaInsets.bottom > 1 ? geo.safeAreaInsets.bottom : ScreenInsets.bottom
            let canvasHeight = max(1, geo.size.height - vm.stageTopInset - vm.stageBottomInset)

            ZStack(alignment: .topLeading) {
                Color.black

                // 画布：上下留白（上避开橙点/收起键，下避开亮度滑杆/工具条），与 VM.canvasHeight 同一口径
                PrompterCanvasRepresentable(vm: vm)
                    .frame(width: geo.size.width, height: canvasHeight)
                    .offset(y: vm.stageTopInset)

                // 顶部中间橙点（全屏提词提示）
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7, height: 7)
                    .position(x: geo.size.width / 2, y: safeTop + 8)

                // 右上角：收起圆钮（深色玻璃，与主界面同族）
                Button(action: onExit) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.95))
                        .frame(width: 42, height: 42)
                        .background {
                            ZStack {
                                Circle().fill(.ultraThinMaterial)
                                Circle().fill(Color.black.opacity(0.45))
                            }
                        }
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(PressableControlStyle())
                .accessibilityIdentifier("stageClose")
                .accessibilityLabel("退出全屏")
                .position(x: geo.size.width - 16 - 21, y: safeTop + 4 + 21)

                // 底部：亮度滑杆 + 小工具条 + 语音跟踪圆钮
                VStack(spacing: 12) {
                    Spacer(minLength: 0)
                    brightnessBar
                    HStack(spacing: 12) {
                        HStack(spacing: 2) {
                            ControlKey(icon: "arrow.up.to.line", id: "jumpUp", label: "跳到开头") {
                                vm.jumpToTop()
                            }
                            ControlKey(icon: "arrow.down.to.line", id: "jumpDown", label: "跳到结尾") {
                                vm.jumpToEnd()
                            }
                            stagePlayButton
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background {
                            ZStack {
                                Capsule().fill(.ultraThinMaterial)
                                Capsule().fill(Color.black.opacity(0.55))
                            }
                        }
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                        Spacer(minLength: 0)
                        VoiceToggleButton(vm: vm)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, max(safeBottom, 16) + 8)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .top) {
                if !vm.toast.isEmpty {
                    PrompterToastView(text: vm.toast)
                        .padding(.top, safeTop + 14)
                }
            }
            .onAppear {
                // 全屏提词台显示中：隐藏底部固定栏
                withAnimation(.easeInOut(duration: 0.2)) { chrome?.isStageMode = true }
                // 提词台排版（大字号、全屏高度）+ 帧驱动（切标签页回来时重启）+ 保存当前屏幕亮度
                vm.updateLayout(size: geo.size, safeTop: safeTop)
                vm.startTicking()
                setupBrightnessIfNeeded()
            }
            .onChange(of: geo.size) { _, newSize in
                vm.updateLayout(size: newSize, safeTop: safeTop)
            }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .tabBar)
        .onDisappear {
            // 退出全屏提词台：恢复底部固定栏 + 把系统亮度还给用户（避免屏幕一直偏暗/偏亮）
            withAnimation(.easeInOut(duration: 0.2)) { chrome?.isStageMode = false }
            restoreBrightness()
        }
    }

    // MARK: 小工具条播放键（匀速自动滚动；与主界面「⋯ 更多 → 自动滚动」同款逻辑）

    private var stagePlayButton: some View {
        let playing = vm.isAutoScrolling
        let dimmed = !playing && !vm.canScroll
        return ControlKey(icon: playing ? "pause.fill" : "play.fill", id: "playToggle",
                          label: playing ? "暂停" : "播放", dimmed: dimmed, highlighted: playing) {
            vm.toggleAutoScroll()
        }
    }

    // MARK: 亮度滑杆（直接调系统屏幕亮度；退出时恢复）

    private var brightnessBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.8))
            Slider(value: Binding(get: { brightness }, set: { newValue in
                brightness = newValue
                StageScreen.screen?.brightness = CGFloat(newValue)
            }), in: 0.05...1.0)
                .tint(Color.white.opacity(0.9))
                .accessibilityIdentifier("brightnessSlider")
            Image(systemName: "sun.max")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.8))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background {
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.black.opacity(0.55))
            }
        }
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .frame(maxWidth: 360)
    }

    private func setupBrightnessIfNeeded() {
        guard let screen = StageScreen.screen else { return }
        if !didSetupBrightness {
            didSetupBrightness = true
            savedBrightness = screen.brightness
            brightness = Double(max(0.05, screen.brightness))
        } else {
            // 切标签页回来：把滑杆记住的亮度重新应用（离开时已恢复过原亮度）
            screen.brightness = CGFloat(brightness)
        }
    }

    private func restoreBrightness() {
        if let screen = StageScreen.screen, let saved = savedBrightness {
            screen.brightness = saved
        }
    }
}

/// 当前屏幕（用于提词台模式的亮度滑杆）
@MainActor
enum StageScreen {
    static var screen: UIScreen? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen
    }
}
