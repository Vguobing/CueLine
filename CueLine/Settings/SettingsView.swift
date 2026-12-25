import SwiftUI

/// 设置页：跟读引擎参数（四级预设）、显示排版、关于与隐私（PRD 3.1）
struct SettingsView: View {
    /// 当前版本号（从构建配置注入的 Info.plist 读取）
    private var MARKETING_VERSION: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }
    @AppStorage("followPreset") private var followPreset = "均衡"
    // 默认值与提词页 / PrompterViewModel 统一（QCam：字号 33；锚点 0.56；滚动速度档位 13 → 78 pt/s）
    @AppStorage("fontSize") private var fontSize = 33.0
    @AppStorage("readLineFraction") private var readLineFraction = 0.56
    @AppStorage("featherFraction") private var featherFraction = 0.13
    @AppStorage("autoSpeed") private var autoSpeed = 78.0
    @AppStorage("mirrorH") private var mirrorH = false
    @AppStorage("mirrorV") private var mirrorV = false

    var body: some View {
        NavigationStack {
            Form {
                Section("跟读引擎") {
                    Picker("参数预设", selection: $followPreset) {
                        Text("稳妥").tag("稳妥")
                        Text("均衡").tag("均衡")
                        Text("紧贴").tag("紧贴")
                    }
                    .pickerStyle(.segmented)
                    Text("稳妥：宁可等待不抢跑，适合噪声环境；紧贴：跟得最紧，安静房间适用；均衡：默认。")
                        .font(.caption).foregroundStyle(.secondary)
                }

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
                }

                Section("固定速度模式") {
                    HStack {
                        Text("滚动速度")
                        // 与提词页滚动速度面板同口径：每档 6 pt/s（档位 13 ≈ 78 pt/s，默认）
                        Slider(value: $autoSpeed, in: 6...180, step: 6)
                        Text("\(Int(autoSpeed))").monospacedDigit().frame(width: 40)
                    }
                    Text("当前档位 \(Int((autoSpeed / 6).rounded()))（提词页播放键旁的「滚动速度」面板可调）。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("镜像翻转（提词器玻璃反射用）") {
                    Toggle("水平镜像", isOn: $mirrorH)
                    Toggle("垂直镜像", isOn: $mirrorV)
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

                Section("关于与隐私") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("脚本对齐与滚动完全在设备本地完成，无账号、无遥测、不上传稿件或录音；语音识别仅使用设备端模型，录音不会发送到服务器。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text("开源致谢：open-prompter、Cue、promptpad（MIT）。")
                            .font(.caption2).foregroundStyle(.tertiary)
                    }
                }
            }
            .navigationTitle("设置")
        }
    }
}
