import XCTest

/// 真机用户旅程审查：模拟人手逐步操作各控件，每步截图存档。
/// 运行于真机（xcodebuild test -destination physical）。
/// 产出：XCUITest 截图附件（xcresult 内提取）+ 控制台状态日志。
final class DeviceReviewUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true // 审查模式：失败继续，把问题记录全
        app = XCUIApplication()
        // 真实用户路径：无任何测试参数（真实麦克风、真实相机）
        app.launch()
    }

    private func attach(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    private func waitForReady() {
        let toggle = app.buttons["voiceToggle"].firstMatch
        _ = toggle.waitForExistence(timeout: 15)
    }

    private func enterPrompterFromLibrary() {
        let cell = app.cells.firstMatch
        _ = cell.waitForExistence(timeout: 8)
        cell.tap()
        waitForReady()
    }

    /// 审查 1：三个标签页逐一切换截图（稿件库/提词/设置）
    func testJ1_Tabs() {
        attach("J1_启动默认页")
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        XCTAssertTrue(prompterTab.waitForExistence(timeout: 10), "标签栏不存在")
        prompterTab.tap()
        sleep(2)
        attach("J1_提词页")
        let settingsTab = app.tabBars.buttons["设置"].firstMatch
        settingsTab.tap()
        sleep(2)
        attach("J1_设置页")
        let libTab = app.tabBars.buttons["稿件库"].firstMatch
        libTab.tap()
        sleep(2)
        attach("J1_稿件库页")
    }

    /// 审查 2：稿件库 → 点第一行进入提词 → 返回
    func testJ2_LibraryToPrompter() {
        let cell = app.cells.firstMatch
        _ = cell.waitForExistence(timeout: 10)
        attach("J2_稿件库列表")
        cell.tap()
        waitForReady()
        sleep(2)
        attach("J2_进入提词页")
        app.navigationBars.buttons.firstMatch.tap() // 返回
        sleep(1)
        attach("J2_返回稿件库")
    }

    /// 审查 3：提词页全部控件操作（声波开关/胶囊五键/面板拖动）
    func testJ3_PrompterControls() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        sleep(1)
        attach("J3_提词页初始")

        // 跟读开关：开
        let toggle = app.buttons["voiceToggle"].firstMatch
        toggle.tap()
        sleep(2)
        attach("J3_跟读开启")

        // 胶囊：下一句 ×2
        let down = app.buttons["jumpDown"].firstMatch
        down.tap(); sleep(1)
        down.tap(); sleep(1)
        attach("J3_下一句两次")

        // Phase 2：字号 −/＋ 在「显示设置」面板内——先点 8 键工具条的「大小」展开
        let ds = app.buttons["displaySettings"].firstMatch
        ds.tap()
        sleep(1)
        attach("J3_显示设置面板")

        // 字号加 ×2（验证文字变大不溢出）
        let fontPlus = app.buttons["fontPlus"].firstMatch
        fontPlus.tap(); fontPlus.tap()
        sleep(2)
        attach("J3_字号加大后")

        // 字号减 ×2
        let fontMinus = app.buttons["fontMinus"].firstMatch
        fontMinus.tap(); fontMinus.tap()
        sleep(1)
        attach("J3_字号减回")

        ds.tap() // 收起显示设置面板
        sleep(1)

        // 「重置」键已移除，由「跳到开头」承担
        let reset = app.buttons["jumpUp"].firstMatch
        reset.tap()
        sleep(1)
        attach("J3_回到开头后")

        // 跟读开关：关
        toggle.tap()
        sleep(1)
        attach("J3_跟读关闭")
    }

    /// 审查 4：面板把手拖动（四方向截图）
    func testJ4_PanelDrag() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        sleep(1)
        // 把手在面板顶部中央：按屏幕坐标拖（面板顶部约在 1/4 高度处）
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
        // 上拖
        let up = start.withOffset(CGVector(dx: 0, dy: -120))
        start.press(forDuration: 0.15, thenDragTo: up)
        sleep(1)
        attach("J4_面板上拖后")
        // 下拖
        let down = start.withOffset(CGVector(dx: 0, dy: 200))
        start.press(forDuration: 0.15, thenDragTo: down)
        sleep(1)
        attach("J4_面板下拖后")
        // 左拖
        let left = start.withOffset(CGVector(dx: -120, dy: 0))
        start.press(forDuration: 0.15, thenDragTo: left)
        sleep(1)
        attach("J4_面板左拖后")
        // 右拖
        let right = start.withOffset(CGVector(dx: 150, dy: 0))
        start.press(forDuration: 0.15, thenDragTo: right)
        sleep(1)
        attach("J4_面板右拖后")
    }

    /// 审查 5：录制流程（录 12 秒 → 停止 → 相册提示）
    /// 审查 0：按钮普查——三个页面全部可交互元素盘点
    func testR0_ButtonCensus() {
        attach("R0_启动页")
        print("[REVIEW] === 稿件库页按钮普查 ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 稿件库按钮[\(i)]: id=\(b.identifier) label=\(b.label) frame=\(b.frame)")
        }
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        sleep(3)
        attach("R0_提词页")
        print("[REVIEW] === 提词页按钮普查 ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 提词按钮[\(i)]: id=\(b.identifier) label=\(b.label) frame=\(b.frame)")
        }
        let settingsTab = app.tabBars.buttons["设置"].firstMatch
        settingsTab.tap()
        sleep(2)
        attach("R0_设置页")
        print("[REVIEW] === 设置页控件普查 ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 设置按钮[\(i)]: id=\(b.identifier) label=\(b.label)")
        }
        for (i, sw) in app.switches.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 设置开关[\(i)]: label=\(sw.label) value=\(sw.value ?? "nil")")
        }
        let libTab = app.tabBars.buttons["稿件库"].firstMatch
        libTab.tap()
        sleep(1)
    }

    /// 读画布 accessibilityLabel 完整内容（探针）
    private func readLabel() -> String {
        let canvas = app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch
        return canvas.exists ? canvas.label : "(无画布)"
    }

    /// 审查 6：按钮效果——点末尾/开头/重置，读 offset 验证真的动没动
    func testJ6_ButtonEffects() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        sleep(2)

        print("[J6] 初始: \(readLabel())")

        app.buttons["jumpDown"].firstMatch.tap()
        sleep(2)
        print("[J6] 点末尾后: \(readLabel())")

        app.buttons["jumpUp"].firstMatch.tap()
        sleep(2)
        print("[J6] 点开头后: \(readLabel())")

        // Phase 2：8 键工具条不再有独立「重置」键，由「跳到开头」（jumpUp）承担
        app.buttons["jumpUp"].firstMatch.tap()
        sleep(2)
        print("[J6] 再点开头(原重置)后: \(readLabel())")
    }

    /// 审查 5：录制流程（0.031 录制键无标识，用底部中心坐标点击；录 12 秒 → 停止 → 验证保存提示）
    func testJ5_RecordFlow() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        let recCoord = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.92))
        recCoord.tap()
        sleep(12)
        attach("J5_录制中12秒")
        recCoord.tap() // 再点 = 停止保存
        sleep(2)
        attach("J5_录制停止后")
        let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '存入相册'")).firstMatch
        print("[REVIEW] 相册保存提示=\(saved.exists ? saved.label : "未出现")")
    }

    /// 审查 7（Phase 2）：播放键、滚动速度/提词器面板、提词台模式——真机验证新界面核心控件
    func testJ7_Phase2PanelsAndStage() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        sleep(1)

        // 1) 播放键：匀速自动滚动 → offset 增大；再点暂停 → 停住
        let play = app.buttons["playToggle"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5), "播放键不存在")
        play.tap()
        sleep(2)
        print("[J7] 播放 2s 后: \(readLabel())")
        attach("J7_播放中")
        play.tap()
        sleep(1)
        let afterPause = readLabel()
        sleep(1)
        print("[J7] 暂停后: \(afterPause) → 1s后: \(readLabel())")

        // 2) 滚动速度面板（− 13 ＋）
        app.buttons["speedButton"].firstMatch.tap()
        sleep(1)
        attach("J7_滚动速度面板")
        let speedPlus = app.buttons["speedPlus"].firstMatch
        if speedPlus.waitForExistence(timeout: 3) {
            speedPlus.tap()
            sleep(1)
            attach("J7_速度加一档")
            app.buttons["speedMinus"].firstMatch.tap() // 调回原档位
            sleep(1)
        } else {
            print("[J7] speedPlus 不存在")
        }
        app.buttons["speedButton"].firstMatch.tap() // 收起面板
        sleep(1)

        // 3) 提词器面板（不透明度 / 高度）
        app.buttons["teleprompterPanel"].firstMatch.tap()
        sleep(1)
        attach("J7_提词器面板")
        app.buttons["teleprompterPanel"].firstMatch.tap()
        sleep(1)

        // 4) 提词台模式：进入 → 截图 → 收起
        app.buttons["stageMode"].firstMatch.tap()
        sleep(2)
        attach("J7_提词台模式")
        let close = app.buttons["stageClose"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "提词台收起键不存在")
        close.tap()
        sleep(2)
        attach("J7_退出提词台")
        XCTAssertTrue(app.buttons["playToggle"].firstMatch.waitForExistence(timeout: 5), "退出提词台应回到主界面")
    }

    /// 审查 8（Phase 4）：设置接线——设置页改动即时生效（柔缓度/锚点/镜像）+ 隐私文案 + 恢复默认
    func testJ8_SettingsWiring() {
        let settingsTab = app.tabBars.buttons["设置"].firstMatch
        XCTAssertTrue(settingsTab.waitForExistence(timeout: 10), "设置标签不存在")
        settingsTab.tap()
        sleep(1)
        attach("J8_设置页新滑杆")

        let sliders = app.sliders
        print("[J8] 设置页滑杆数量=\(sliders.count)")
        XCTAssertGreaterThanOrEqual(sliders.count, 4, "设置页应有 字号/柔缓度/锚点位置/速度 4 个滑杆")
        let feather = sliders.element(boundBy: 1) // 滚动柔缓度
        let anchor = sliders.element(boundBy: 2)  // 锚点位置
        XCTAssertTrue(feather.exists && anchor.exists, "柔缓度/锚点位置滑杆不存在")

        feather.adjust(toNormalizedSliderPosition: 0.80) // 越大越柔缓
        sleep(1)
        attach("J8_柔缓度调柔")
        anchor.adjust(toNormalizedSliderPosition: 0.80)  // 锚点下移
        sleep(1)
        attach("J8_锚点位置调低")

        // 镜像开关（设置页下方，先滚一屏）
        app.swipeUp()
        sleep(1)
        let mirror = app.switches["水平镜像"].firstMatch
        if mirror.waitForExistence(timeout: 3) {
            // SwiftUI 表单 Toggle：点行中(文字)不拨动开关，要点右侧开关钮
            mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() // 开
            sleep(1)
            app.tabBars.buttons["提词"].firstMatch.tap()
            sleep(2)
            attach("J8_提词页水平镜像")
            app.tabBars.buttons["设置"].firstMatch.tap()
            sleep(1)
            app.swipeUp()
            sleep(1)
            mirror.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() // 关回
            sleep(1)
        } else {
            print("[J8] 水平镜像开关未找到")
        }

        // 恢复默认：XCUITest 滑杆拖动落点有偏差（实测拖 0.60 落在 41%），改用 DEBUG 启动参数确定性还原
        app.terminate()
        app.launchArguments = ["-resetSettings"]
        app.launch()
        app.launchArguments = []
        let settingsTab2 = app.tabBars.buttons["设置"].firstMatch
        XCTAssertTrue(settingsTab2.waitForExistence(timeout: 10), "重置后设置标签不存在")
        settingsTab2.tap()
        sleep(1)
        sleep(1)
        attach("J8_设置恢复默认")
        print("[J8] 恢复默认后 锚点56%? \(app.staticTexts["56%"].exists) 柔缓13%? \(app.staticTexts["13%"].exists)")

        app.tabBars.buttons["提词"].firstMatch.tap()
        sleep(2)
        attach("J8_回提词页")
        XCTAssertTrue(app.buttons["voiceToggle"].firstMatch.waitForExistence(timeout: 8), "回提词页应正常显示")
    }
}
