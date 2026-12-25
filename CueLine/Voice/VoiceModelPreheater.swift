import Foundation
import Speech
import CueCore

/// 语音模型预热：App 打开就自动准备端侧识别模型，用户无感（「不要让每个人用之前还要下载东西」）。
/// 苹果引擎的模型是系统资产，App 无法内置；能做的最好形态就是首启自动后台下载。
@MainActor
@Observable
final class VoiceModelPreheater {
    static let shared = VoiceModelPreheater()

    /// 预热状态文案（提词页状态栏在语音未启动时显示它）
    var statusText: String = ""
    var isReady = false

    private var started = false

    func preheatIfNeeded() {
        guard !started else { return }
        started = true
        Task {
            await preheat()
        }
    }

    private func preheat() async {
        guard #available(iOS 26.0, *) else {
            isReady = true // 旧系统走 SF，无需准备
            return
        }
        guard SpeechTranscriber.isAvailable,
              let supported = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-CN")) else {
            isReady = true // 新引擎不可用，运行时自动走 SF 回退
            return
        }
        let module = SpeechTranscriber(locale: supported, transcriptionOptions: [],
                                       reportingOptions: [], attributeOptions: [])
        let status = await AssetInventory.status(forModules: [module])
        if status == .installed {
            isReady = true
            return
        }
        statusText = "正在准备语音引擎（Wi-Fi 下自动完成，约几分钟）…"
        print("[CueLine] 模型预热开始，status=\(status)")
        guard let request = try? await AssetInventory.assetInstallationRequest(supporting: [module]) else {
            statusText = ""
            isReady = true
            return
        }
        let monitor = Task {
            while !Task.isCancelled {
                let total = Double(max(request.progress.totalUnitCount, 1))
                let frac = Double(request.progress.fractionCompleted) / total
                await MainActor.run { self.statusText = String(format: "语音引擎准备中 %.0f%%…", frac * 100) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        defer { monitor.cancel() }
        do {
            try await request.downloadAndInstall()
            let recheck = await AssetInventory.status(forModules: [module])
            isReady = (recheck == .installed)
            statusText = isReady ? "" : "语音引擎暂未就绪，将在下次打开时继续"
            print("[CueLine] 模型预热完成 installed=\(isReady)")
        } catch {
            statusText = "语音引擎准备失败，将在下次打开时自动重试"
            print("[CueLine] 模型预热失败: \(error.localizedDescription)")
        }
    }
}
