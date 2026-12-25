import XCTest

/// QCam 对标研究：真机 XCUITest 模拟人手操作 QCam，全程截图 + 控件盘点。
/// 只操作 QCam（studio.qcam），不碰 CueLine 的任何产品代码。
final class QCamReviewUITests: XCTestCase {

    private let qcamBundleID = "studio.qcam"
    private var qcam: XCUIApplication!
    private var springboard: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        // 关键修正：原来 `XCUIApplication()` 指向的是被测目标 App（CueLine），
        // 读不到 QCam 的控件；改用 bundle id 明确指向 QCam。
        qcam = XCUIApplication(bundleIdentifier: qcamBundleID)
        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    private func shot(_ name: String) {
        let att = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    private func dumpControls(_ tag: String) {
        let buttons = qcam.buttons.allElementsBoundByIndex
        print("[QCAM] \(tag) buttons=\(buttons.count)")
        for b in buttons.prefix(60) {
            print("[QCAM]   B id=\(b.identifier) label=\(b.label) frame=\(b.frame)")
        }
        let texts = qcam.staticTexts.allElementsBoundByIndex
        print("[QCAM] \(tag) staticTexts=\(texts.count)")
        for t in texts.prefix(30) {
            print("[QCAM]   T label=\(t.label.prefix(40)) frame=\(t.frame)")
        }
        let tabs = qcam.tabBars.buttons.allElementsBoundByIndex
        print("[QCAM] \(tag) tabBar buttons=\(tabs.map { $0.label })")
        print("[QCAM] \(tag) otherElements=\(qcam.otherElements.count)")
    }

    /// 从干净状态启动 QCam（每次测试开头用）
    private func launchQCam() {
        if qcam.state != .notRunning { qcam.terminate() }
        qcam.activate()
        sleep(3)
    }

    /// 尝试关闭当前弹出面板：常见关闭/返回按钮
    private func closePanelIfPossible() {
        for name in ["关闭", "返回", "完成", "取消", "收起", "好的"] {
            let b = qcam.buttons[name].firstMatch
            if b.exists && b.isHittable {
                print("[QCAM] 关闭面板：点「\(name)」")
                b.tap()
                return
            }
        }
    }

    /// 阶段 1：回桌面 → 点 QCam 图标打开 → 截首屏 → 盘点控件
    func testQCamFeel_P1_Probe() {
        springboard.activate()
        sleep(1)
        shot("00_桌面")
        let icon = springboard.icons["QCam"].firstMatch
        let found = icon.waitForExistence(timeout: 5)
        print("[QCAM] 桌面找到 QCam 图标=\(found) frame=\(found ? "\(icon.frame)" : "-")")
        if found {
            icon.tap()
        } else {
            qcam.activate()
        }
        sleep(4)
        shot("01_打开QCam初始页")
        dumpControls("初始页")
    }

    /// 阶段 2：方框周围的按钮——显示设置 / 编辑脚本 / 滚动速度 / 提词器面板
    func testQCamFeel_P2_BoxButtons() {
        launchQCam()
        shot("10_提词页初始")

        // ① 显示设置（textformat.size，图标「大小」）
        let display = qcam.buttons["显示设置"].firstMatch
        print("[QCAM] 显示设置 exists=\(display.exists) frame=\(display.frame)")
        if display.exists {
            display.tap(); sleep(2)
            shot("11_显示设置面板")
            dumpControls("显示设置面板")
            // 先试再点一次触发器关闭，不行再找关闭键
            if display.exists && display.isHittable { display.tap(); sleep(1) } else { closePanelIfPossible(); sleep(1) }
            shot("12_显示设置关闭后")
        }

        // ② 编辑脚本
        let edit = qcam.buttons["编辑脚本"].firstMatch
        print("[QCAM] 编辑脚本 exists=\(edit.exists) frame=\(edit.frame)")
        if edit.exists {
            edit.tap(); sleep(2)
            shot("13_编辑脚本页")
            dumpControls("编辑脚本页")
            closePanelIfPossible(); sleep(1)
            if qcam.buttons["编辑脚本"].exists && !qcam.buttons["关闭"].exists && !qcam.buttons["返回"].exists { shot("14_编辑脚本关闭尝试后") }
            shot("14_编辑脚本返回后")
        }

        // ③ 滚动速度
        let speed = qcam.buttons["滚动速度"].firstMatch
        print("[QCAM] 滚动速度 exists=\(speed.exists) frame=\(speed.frame)")
        if speed.exists {
            speed.tap(); sleep(2)
            shot("15_滚动速度面板")
            dumpControls("滚动速度面板")
            if speed.exists && speed.isHittable { speed.tap(); sleep(1) } else { closePanelIfPossible(); sleep(1) }
            shot("16_滚动速度关闭后")
        }

        // ④ 提词器面板
        let panel = qcam.buttons["提词器面板"].firstMatch
        print("[QCAM] 提词器面板 exists=\(panel.exists) frame=\(panel.frame)")
        if panel.exists {
            panel.tap(); sleep(2)
            shot("17_提词器面板")
            dumpControls("提词器面板")
            if panel.exists && panel.isHittable { panel.tap(); sleep(1) } else { closePanelIfPossible(); sleep(1) }
            shot("18_提词器面板关闭后")
        }
    }

    /// 阶段 3：滚动速度 / 提词器面板 / 提词台模式（每个从干净状态进入）
    func testQCamFeel_P3_MoreButtons() {
        launchQCam()

        // ① 滚动速度
        let speed = qcam.buttons["滚动速度"].firstMatch
        print("[QCAM] 滚动速度 exists=\(speed.exists) frame=\(speed.frame)")
        if speed.exists {
            speed.tap(); sleep(2)
            shot("20_滚动速度面板")
            dumpControls("滚动速度面板")
            if speed.exists && speed.isHittable { speed.tap(); sleep(1) }
            shot("21_滚动速度关闭后")
        }

        // ② 提词器面板
        let panel = qcam.buttons["提词器面板"].firstMatch
        print("[QCAM] 提词器面板 exists=\(panel.exists) frame=\(panel.frame)")
        if panel.exists {
            panel.tap(); sleep(2)
            shot("22_提词器面板")
            dumpControls("提词器面板")
            if panel.exists && panel.isHittable { panel.tap(); sleep(1) }
            shot("23_提词器面板关闭后")
        }

        // ③ 提词台模式（全屏）
        let stage = qcam.buttons["提词台模式"].firstMatch
        print("[QCAM] 提词台模式 exists=\(stage.exists) frame=\(stage.frame)")
        if stage.exists {
            stage.tap(); sleep(2)
            shot("24_提词台模式")
            dumpControls("提词台模式")
        }
    }

    /// 阶段 4：把浮窗把手往屏幕最顶上拖（看顶部设计能到多高）
    func testQCamFeel_P4_TopDrag() {
        launchQCam()
        shot("30_初始_看顶部状态")

        let handle = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.079))
        let top = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.004))
        handle.press(forDuration: 0.2, thenDragTo: top)
        sleep(1)
        shot("31_把手拖到最顶")
        dumpControls("拖到最顶后")

        // 再往下拖（看能不能拉回中间/底部）
        let h2 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04))
        let down = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
        h2.press(forDuration: 0.2, thenDragTo: down)
        sleep(1)
        shot("32_把手往下拖")
    }

    /// 阶段 5：底部导航（跳过「媒体」，看相机/脚本/设置）
    func testQCamFeel_P5_Tabs() {
        launchQCam()
        shot("40_相机Tab")

        let scriptTab = qcam.buttons["脚本"].firstMatch
        if scriptTab.exists {
            scriptTab.tap(); sleep(2)
            shot("41_脚本Tab")
            dumpControls("脚本Tab")
        }
        let settingsTab = qcam.buttons["设置"].firstMatch
        if settingsTab.exists {
            settingsTab.tap(); sleep(2)
            shot("42_设置Tab")
            dumpControls("设置Tab")
        }
        let cameraTab = qcam.buttons["相机"].firstMatch
        if cameraTab.exists {
            cameraTab.tap(); sleep(1)
            shot("43_回到相机Tab")
        }
    }

    /// 阶段 6：在方框内上下滑动文字（看滚动是否顺滑、文字是否停在框中间）
    func testQCamFeel_P6_ScrollInsideBox() {
        launchQCam()
        shot("50_滚动前")

        // 上滑（看后面的字）：框内 dy 0.30 → 0.20
        let up1 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
        let up2 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        up1.press(forDuration: 0.05, thenDragTo: up2, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("51_上滑一次后")
        up1.press(forDuration: 0.05, thenDragTo: up2, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("52_上滑两次后")

        // 小步慢拖：模拟手指慢慢往下滑
        let s1 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let s2 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        s1.press(forDuration: 0.05, thenDragTo: s2, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("53_慢拖半格后")

        // 下滑（回到前面的字）
        let down1 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.20))
        let down2 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        down1.press(forDuration: 0.05, thenDragTo: down2, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("54_下滑一次后")
    }

    /// 阶段 7：把手拖动（先往下拖，看会不会动；再往上拖到屏幕最顶）
    func testQCamFeel_P7_HandleDrag() {
        launchQCam()
        shot("60_拖动前")

        // 把手在方框顶部中央：约 (0.5, 0.079)
        let h = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.079))
        let down = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        h.press(forDuration: 0.3, thenDragTo: down, withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        shot("61_把手往下拖后")
        dumpControls("把手往下拖后")

        // 若真的动了：再从新位置（约 0.45）往上拖到屏幕最顶
        let h2 = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        let top = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.002))
        h2.press(forDuration: 0.3, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1)
        shot("62_再往上拖到顶")
        dumpControls("再往上拖到顶")
    }

    /// 阶段 8：播放 + 滚动速度（播放中看速度按钮）
    func testQCamFeel_P8_PlayAndSpeed() {
        launchQCam()
        let play = qcam.buttons["播放"].firstMatch
        print("[QCAM] 播放 exists=\(play.exists)")
        if play.exists {
            play.tap()
            sleep(2)
            shot("70_点播放2秒后")
            dumpControls("播放中")
        }
        let speed = qcam.buttons["滚动速度"].firstMatch
        if speed.exists {
            speed.tap(); sleep(2)
            shot("71_播放中打开滚动速度")
            dumpControls("播放中滚动速度")
        }
        // 停止：播放中点按后按钮可能变成「暂停」
        if qcam.buttons["暂停"].exists {
            qcam.buttons["暂停"].firstMatch.tap(); sleep(1)
        } else if qcam.buttons["播放"].exists {
            qcam.buttons["播放"].firstMatch.tap(); sleep(1)
        }
        shot("72_停止后")
    }

    /// 阶段 9：设置页往下滚，看完整设置项
    func testQCamFeel_P9_SettingsScroll() {
        launchQCam()
        let settingsTab = qcam.buttons["设置"].firstMatch
        settingsTab.tap(); sleep(2)
        let s = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let e = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        s.press(forDuration: 0.05, thenDragTo: e, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("90_设置下滑一屏")
        dumpControls("设置下滑一屏")
        s.press(forDuration: 0.05, thenDragTo: e, withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(1); shot("91_设置下滑两屏")
        dumpControls("设置下滑两屏")
    }

    /// 阶段 10：点红色「语音跟踪」按钮（可能会弹系统权限框）
    func testQCamFeel_P10_VoiceTrack() {
        launchQCam()
        let voice = qcam.buttons["语音跟踪"].firstMatch
        print("[QCAM] 语音跟踪 exists=\(voice.exists) frame=\(voice.frame)")
        if voice.exists {
            voice.tap()
            sleep(3)
            shot("80_点语音跟踪后")
            dumpControls("点语音跟踪后")
        }
    }

    /// 阶段 11：语音跟踪开关状态探针（启动后立即截 → 点一下 → 等 4 秒 → 再点一下）
    func testQCamFeel_P11_VoiceToggleProbe() {
        launchQCam()
        shot("81_启动后_波形状态")
        let voice = qcam.buttons["语音跟踪"].firstMatch
        print("[QCAM] P11 语音跟踪 exists=\(voice.exists) frame=\(voice.frame)")
        if voice.exists {
            voice.tap()
            sleep(1)
            shot("82_点一下后1秒")
            sleep(3)
            shot("83_点一下后4秒")
            dumpControls("点一下后4秒")
        }
        if voice.exists { voice.tap(); sleep(2); shot("84_再点一下后") }
    }

    /// 阶段 12：把 QCam 恢复到我们开始操作前的样子（浮窗拖回顶部 + 语音跟踪开回红色）
    func testQCamFeel_P12_Restore() {
        launchQCam()
        shot("95_恢复前")
        // 浮窗此刻在偏下位置：把手约在 (0.5, 0.275)，拖回最顶
        let h = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.275))
        let top = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.02))
        h.press(forDuration: 0.3, thenDragTo: top, withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(1); shot("96_拖回顶部后")
        dumpControls("拖回顶部后")
        // 语音跟踪目前是关（白）→ 点一下开回红
        let voice = qcam.buttons["语音跟踪"].firstMatch
        print("[QCAM] 恢复前语音跟踪 frame=\(voice.frame)")
        if voice.exists { voice.tap(); sleep(2); shot("97_点语音后") }
    }
}
