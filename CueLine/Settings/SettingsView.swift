import SwiftUI

/// 设置页：显示排版、固定速度、镜像、版本与更新（PRD 3.1）
/// （注：「参数预设 稳妥/均衡/紧贴」随旧 FollowEngine.consume 一起退役——Phase 4 删死代码后已无消费方，故移除该设置项。
///  用户要求清理的「关于与隐私 / 开源致谢」已从界面移除；开源归属文字保留在仓库 THIRD-PARTY-NOTICES.md。）
struct SettingsView: View {
    /// 当前版本号（从构建配置注入的 Info.plist 读取）
    private var MARKETING_VERSION: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }
    // 默认值与提词页 / PrompterViewModel 统一（QCam：字号 33；锚点 0.56；滚动速度档位 13 → 78 pt/s）
    @AppStorage("fontSize") private var fontSize = 33.0
    @AppStorage("autoLineBreak") private var autoLineBreak = true
    @AppStorage("readLineFraction") private var readLineFraction = 0.56
    @AppStorage("featherFraction") private var featherFraction = 0.13
    @AppStorage("autoSpeed") private var autoSpeed = 78.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false
    @AppStorage("recordCountdown") private var recordCountdown = 3   // 拍摄倒计时：关闭(0) / 3 / 5 / 7 秒

    var body: some View {
        NavigationStack {
            Form {
                Section("显示与排版") {
                    HStack {
                        Text("字号")
                        Slider(value: $fontSize, in: 18...44, step: 1)
                        Text("\(Int(fontSize))").monospacedDigit().frame(width: 32)
                    }
                    HStack {
                        Text("锚点位置")
                        Slider(value: $readLineFraction, in: 0.35...0.70, step: 0.01)
                        Text("\(Int((readLineFraction * 100).rounded()))%").monospacedDigit().frame(width: 44)
                    }
                    Text("跟读时当前朗读行固定在框内的高度比例（QCam 实测约 56%）。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text("滚动柔缓度")
                        Slider(value: $featherFraction, in: 0.06...0.5)
                        Text("\(Int(featherFraction * 100))%").monospacedDigit().frame(width: 44)
                    }
                    Text("柔缓度越大滚动越顺滑（跟得松），越小越紧贴。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("智能自动断行", isOn: $autoLineBreak)
                    Text("在逗号、句号等气口处自动换行（每行约 7–11 字）；只影响显示排版，不改稿件原文。提词页「⋯ → 排版」里也能开关。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("固定速度模式") {
                    HStack {
                        Text("滚动速度")
                        // 与提词页滚动速度面板同口径：每档 6 pt/s（档位 13 ≈ 78 pt/s，默认）
                        Slider(value: $autoSpeed, in: 6...180, step: 6)
                        Text("\(Int(autoSpeed))").monospacedDigit().frame(width: 40)
                    }
                    Text("当前档位 \(Int((autoSpeed / 6).rounded()))（提词页「⋯ → 速度」面板可调）。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("镜像翻转（提词器玻璃反射用）") {
                    Toggle("水平镜像", isOn: $mirrorH)
                    Toggle("垂直镜像", isOn: $mirrorV)
                }

                Section("录制") {
                    Picker("倒计时", selection: $recordCountdown) {
                        Text("关闭").tag(0)
                        Text("3 秒").tag(3)
                        Text("5 秒").tag(5)
                        Text("7 秒").tag(7)
                    }
                    .pickerStyle(.segmented)
                    Text("按下录制键后先显示倒计时再开始录制（倒计时结束才真正开录，前几秒不进视频）；倒计时中再点一下录制键可取消。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("版本与更新") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("当前版本 V\(MARKETING_VERSION)")
                            .font(.title3.bold())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    DisclosureGroup("历史更新记录") {
                        ForEach(UpdateLog.entries) { entry in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(entry.version).bold()
                                    Spacer()
                                    Text(entry.date).font(.caption).foregroundStyle(.secondary)
                                }
                                ForEach(entry.items, id: \.self) { item in
                                    HStack(alignment: .top, spacing: 6) {
                                        Text("•")
                                        Text(item).font(.caption)
                                    }
                                    .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

            }
            // 给底部固定栏让出空间（RootView 自绘底栏盖在内容下方 56pt）
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: RootChrome.bottomBarHeight)
            }
            .navigationTitle("设置")
        }
    }
}
