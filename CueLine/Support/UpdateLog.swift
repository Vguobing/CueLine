import Foundation

/// 版本更新记录（App 内「设置 → 版本与更新」展示；与仓库 CHANGELOG.md 同步维护）
struct UpdateEntry: Identifiable {
    let id = UUID()
    let version: String
    let date: String
    let items: [String]
}

enum UpdateLog {
    /// 每次发版：新增一条在最上面，版本号 +0.0.001
    static let entries: [UpdateEntry] = [
        UpdateEntry(version: "V0.0.019", date: "2026-12-25", items: [
            "修复头号问题：相机常驻占用麦克风导致语音跟读收不到声音（跟读不动的元凶）——麦克风现在只在录制期间挂载",
            "状态栏改版：左侧录制计时（常驻），右侧音量条（常驻），高度固定不跳",
            "录制暂停/继续在 iOS 18+ 可用",
        ]),
        UpdateEntry(version: "V0.0.018", date: "2026-12-25", items: [
            "录制键改为 iOS 原生相机样式（大红包+深圈），挪到屏幕底部，点击展开暂停/停止/拍照",
            "录制的视频带上声音（修复静音问题）",
            "移除浮窗上方红点与工具胶囊里的重复播放键，语音跟读开关只保留浮窗内右下角声波按钮（开=红/关=白）",
            "诊断面板改为悬浮层，顶部状态条固定不再跳动",
            "提词文字防溢出加固：长文只在浮窗内上下滚动",
            "音量条与声波图标随声音跳动",
        ]),
    ]
}
