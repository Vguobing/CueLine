import XCTest

/// 真机用户旅程审查：模拟人手逐步操作各控件，每步截图存档。
/// 运行于真机（xcodebuild test -destination physical）。
/// 产出：XCUITest 截图附件（xcresult 内提取）+ 控制台状态日志。
/// V0.0.048：底部固定栏（拍摄 / 文稿 / 设置，id tabShoot / tabScripts / tabSettings）+ 拍摄页五键工具栏
/// （复位 / 美颜 / 录制 / 排版 / 更多；更多横排六格含全屏）+ 美颜面板 + 文稿页新交互。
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

    /// 底栏「拍摄」→ 拍摄页（没有选中的文稿时，点选择列表第一篇进入）
    private func openPrompter() {
        let shootTab = app.buttons["tabShoot"].firstMatch
        XCTAssertTrue(shootTab.waitForExistence(timeout: 10), "底部固定栏「拍摄」不存在")
        shootTab.tap()
        let toggle = app.buttons["voiceToggle"].firstMatch
        if !toggle.waitForExistence(timeout: 6) {
            // 拍摄页显示「选择一篇文稿开始提词」列表 → 点第一篇
            let cell = app.cells.firstMatch
            if cell.waitForExistence(timeout: 5) { cell.tap() }
        }
        waitForReady()
    }

    /// 底栏「文稿」
    private func openScripts() {
        let t = app.buttons["tabScripts"].firstMatch
        XCTAssertTrue(t.waitForExistence(timeout: 10), "底部固定栏「文稿」不存在")
        t.tap()
    }

    /// 底栏「设置」
    private func openSettings() {
        let t = app.buttons["tabSettings"].firstMatch
        XCTAssertTrue(t.waitForExistence(timeout: 10), "底部固定栏「设置」不存在")
        t.tap()
    }

    /// 文稿列表某一行对应的行尾「▶ 提词」按钮（按垂直位置就近匹配）
    private func promptButton(for row: XCUIElement) -> XCUIElement {
        let query = app.buttons.matching(identifier: "scriptRowPrompt")
        var best: XCUIElement?
        var bestDist: CGFloat = .greatestFiniteMagnitude
        let midY = row.frame.midY
        for b in query.allElementsBoundByIndex where b.exists {
            let d = abs(b.frame.midY - midY)
            if d < bestDist { bestDist = d; best = b }
        }
        return best ?? query.firstMatch
    }

    /// 审查 1：底部固定栏三项逐一切换截图（拍摄 / 文稿 / 设置）——自绘底栏、无系统浮动胶囊
    /// V0.0.049：打开 App 默认直接停在「拍摄」Tab（用户 D1 反馈：不要先落在文稿页）
    func testJ1_Tabs() {
        let shootTab = app.buttons["tabShoot"].firstMatch
        let scriptsTab = app.buttons["tabScripts"].firstMatch
        let settingsTab = app.buttons["tabSettings"].firstMatch
        XCTAssertTrue(shootTab.waitForExistence(timeout: 10), "底部固定栏缺「拍摄」")
        XCTAssertTrue(scriptsTab.exists, "底部固定栏缺「文稿」")
        XCTAssertTrue(settingsTab.exists, "底部固定栏缺「设置」")
        XCTAssertTrue(shootTab.isSelected, "打开 App 默认应停在「拍摄」Tab（不是文稿）")
        XCTAssertFalse(scriptsTab.isSelected, "打开 App 默认不应停在「文稿」Tab")
        attach("J1_启动默认页_拍摄")
        print("[REVIEW] 启动默认页：tabShoot.isSelected=\(shootTab.isSelected) tabScripts.isSelected=\(scriptsTab.isSelected)")
        print("[REVIEW] 系统 tabBars 按钮数=\(app.tabBars.buttons.count)（自绘底栏后应为 0）")
        openPrompter()
        sleep(2)
        attach("J1_拍摄页")
        settingsTab.tap()
        sleep(2)
        attach("J1_设置页")
        scriptsTab.tap()
        sleep(2)
        attach("J1_文稿页")
        XCTAssertTrue(app.buttons.matching(identifier: "scriptRow").firstMatch.waitForExistence(timeout: 8), "点底栏「文稿」后应见文稿列表")
    }

    /// 审查 2（V0.0.048 修正历史陈旧用例）：文稿页整行点按 = 编辑页；取消；行尾「▶ 提词」= 拍摄页；底栏「文稿」回列表
    func testJ2_LibraryToPrompter() {
        // V0.0.049：默认启动在「拍摄」Tab → 先点底栏「文稿」进列表
        openScripts()
        let row = app.buttons.matching(identifier: "scriptRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "文稿列表未出现")
        if !row.exists { return }
        attach("J2_文稿列表")
        // 整行点按 → 编辑页
        row.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "点行主体后没有打开编辑页")
        sleep(1)
        attach("J2_点行进入编辑页")
        app.buttons["取消"].firstMatch.tap()
        let gone = NSPredicate(format: "exists == false")
        let exp = XCTNSPredicateExpectation(predicate: gone, object: save)
        _ = XCTWaiter().wait(for: [exp], timeout: 8)
        // 行尾「▶ 提词」→ 拍摄页
        let prompt = promptButton(for: app.buttons.matching(identifier: "scriptRow").firstMatch)
        XCTAssertTrue(prompt.waitForExistence(timeout: 5), "行尾没有「提词」按钮")
        prompt.tap()
        waitForReady()
        sleep(2)
        attach("J2_点提词进入拍摄页")
        openScripts()
        sleep(1)
        attach("J2_底栏文稿返回列表")
    }

    /// 审查 3：拍摄页五键工具栏（复位 / 美颜 / 录制 / 排版 / 更多）+ 更多横排六格 + 排版面板 + 美颜面板 + 声波开关
    func testJ3_PrompterControls() {
        openPrompter()
        sleep(1)
        attach("J3_拍摄页初始")

        // 五键常态：复位 / 美颜 / 录制（居中）/ 排版 / 更多
        for key in ["jumpUp", "menuBeauty", "recordButton", "menuLayout", "moreButton"] {
            XCTAssertTrue(app.buttons[key].waitForExistence(timeout: 5), "五键工具栏缺「\(key)」")
        }
        XCTAssertFalse(app.buttons["stageButton"].exists, "旧「文稿」主行键应已移除（改名全屏进更多）")
        print("[REVIEW] 底栏 tabShoot=\(app.buttons["tabShoot"].firstMatch.frame) jumpUp=\(app.buttons["jumpUp"].firstMatch.frame) moreButton=\(app.buttons["moreButton"].firstMatch.frame)")

        // 跟读开关：进入拍摄页自动开启（红，按钮 label「关闭语音跟踪」）→ 点一下关（米白灰）→ 再点开（红）
        let toggle = app.buttons["voiceToggle"].firstMatch
        let onPred = NSPredicate(format: "label == %@", "关闭语音跟踪")
        if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: onPred, object: toggle)], timeout: 8) != .completed {
            // 没自动开起来就手动点一下
            toggle.tap()
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: onPred, object: toggle)], timeout: 8)
        }
        toggle.tap()
        sleep(2)
        attach("J3_跟读关闭")
        XCTAssertEqual(toggle.label, "开启语音跟踪", "点一下应关闭跟读（关闭态米白灰）")
        toggle.tap()
        sleep(2)
        attach("J3_跟读开启")
        XCTAssertEqual(toggle.label, "关闭语音跟踪", "再点一下应重新开启跟读（开启态红）")

        // V0.0.048：点「更多」→ 同栏横排六格（全屏 / 速度 / 外观 / 匀速 / 结尾 / 收起）
        let more = app.buttons["moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "「更多」键不存在")
        more.tap()
        sleep(1)
        attach("J3_更多横排六格")
        for key in ["menuFullscreen", "menuSpeed", "menuAppearance", "menuAutoScroll", "menuJumpEnd", "menuCollapse"] {
            XCTAssertTrue(app.buttons[key].firstMatch.waitForExistence(timeout: 3), "更多横排缺「\(key)」")
        }
        let jumpEnd = app.buttons["menuJumpEnd"].firstMatch
        jumpEnd.tap()
        sleep(1)
        attach("J3_跳到结尾")

        // 主行第 4 键「排版」直达排版面板（不再先进更多）
        let layout = app.buttons["menuLayout"].firstMatch
        XCTAssertTrue(layout.waitForExistence(timeout: 3), "工具栏没有排版")
        layout.tap()
        sleep(1)
        attach("J3_排版面板")

        // 字号加 ×2（验证文字变大不溢出）
        let fontPlus = app.buttons["fontPlus"].firstMatch
        XCTAssertTrue(fontPlus.waitForExistence(timeout: 3), "排版面板没有字号加")
        fontPlus.tap(); fontPlus.tap()
        sleep(2)
        attach("J3_字号加大后")

        // 字号减 ×2
        let fontMinus = app.buttons["fontMinus"].firstMatch
        fontMinus.tap(); fontMinus.tap()
        sleep(1)
        attach("J3_字号减回")

        layout.tap() // 再点「排版」收起面板，回到五键常态
        sleep(1)
        attach("J3_收起排版面板")

        // 主行第 2 键「美颜」直达美颜面板
        let beauty = app.buttons["menuBeauty"].firstMatch
        XCTAssertTrue(beauty.waitForExistence(timeout: 3), "工具栏没有美颜")
        beauty.tap()
        sleep(1)
        attach("J3_美颜面板")
        XCTAssertTrue(app.buttons["beautyToggle"].firstMatch.waitForExistence(timeout: 3), "美颜面板没有总开关")
        beauty.tap() // 再点「美颜」收起
        sleep(1)

        // 「复位」（原回到开头）在工具栏最左
        let reset = app.buttons["jumpUp"].firstMatch
        reset.tap()
        sleep(1)
        attach("J3_回到开头后")

        // 收尾：跟读开关关掉（关闭态米白灰）
        if toggle.label == "关闭语音跟踪" { toggle.tap() }
        sleep(1)
        attach("J3_跟读关闭_收尾")
    }

    /// 审查 4：面板把手拖动（四方向截图；从 panelHandle 真实把手出发）
    func testJ4_PanelDrag() {
        openPrompter()
        sleep(1)
        let handle = app.descendants(matching: .any).matching(identifier: "panelHandle").firstMatch
        XCTAssertTrue(handle.waitForExistence(timeout: 5), "浮窗把手 panelHandle 不存在")
        let start = handle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        // 上拖
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)))
        sleep(1)
        attach("J4_面板上拖后")
        // 下拖
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 120)))
        sleep(1)
        attach("J4_面板下拖后")
        // 左拖（左右固定居中，不应移动）
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: -120, dy: 0)))
        sleep(1)
        attach("J4_面板左拖后")
        // 右拖
        start.press(forDuration: 0.15, thenDragTo: start.withOffset(CGVector(dx: 150, dy: 0)))
        sleep(1)
        attach("J4_面板右拖后")
    }

    /// 审查 0：按钮普查——三个页面全部可交互元素盘点（含底栏 / 工具栏 frame 核对）
    /// V0.0.049：启动默认页 = 拍摄，故先普查拍摄页，再设置页、文稿页
    func testR0_ButtonCensus() {
        let shootTab = app.buttons["tabShoot"].firstMatch
        XCTAssertTrue(shootTab.waitForExistence(timeout: 10), "底部固定栏「拍摄」不存在")
        XCTAssertTrue(shootTab.isSelected, "启动默认应停在「拍摄」Tab（不是文稿）")
        sleep(2)
        attach("R0_启动默认页_拍摄")
        print("[REVIEW] === 拍摄页按钮普查（启动默认页） ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 拍摄按钮[\(i)]: id=\(b.identifier) label=\(b.label) frame=\(b.frame)")
        }
        openPrompter()
        sleep(1)
        attach("R0_拍摄页")
        print("[REVIEW] === 底栏 / 工具栏 frame ===")
        for id in ["tabShoot", "tabScripts", "tabSettings", "jumpUp", "menuBeauty", "recordButton", "menuLayout", "moreButton", "editScriptButton", "voiceToggle"] {
            let e = app.buttons[id].firstMatch
            print("[REVIEW] \(id): exists=\(e.exists) frame=\(e.frame)")
        }
        openSettings()
        sleep(2)
        attach("R0_设置页")
        print("[REVIEW] === 设置页控件普查 ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 设置按钮[\(i)]: id=\(b.identifier) label=\(b.label)")
        }
        for (i, sw) in app.switches.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 设置开关[\(i)]: label=\(sw.label) value=\(sw.value ?? "nil")")
        }
        openScripts()
        _ = app.buttons.matching(identifier: "scriptRow").firstMatch.waitForExistence(timeout: 8)
        sleep(1)
        attach("R0_文稿页")
        print("[REVIEW] === 文稿页按钮普查 ===")
        for (i, b) in app.buttons.allElementsBoundByIndex.enumerated() {
            print("[REVIEW] 文稿按钮[\(i)]: id=\(b.identifier) label=\(b.label) frame=\(b.frame)")
        }
    }

    /// 读画布 accessibilityLabel 完整内容（探针）
    private func readLabel() -> String {
        let canvas = app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch
        return canvas.exists ? canvas.label : "(无画布)"
    }

    /// 审查 6：按钮效果——点末尾/开头/重置，读 offset 验证真的动没动
    func testJ6_ButtonEffects() {
        openPrompter()
        sleep(2)

        print("[J6] 初始: \(readLabel())")

        // 「结尾」在「更多」横排六格里
        app.buttons["moreButton"].firstMatch.tap()
        sleep(1)
        app.buttons["menuJumpEnd"].firstMatch.tap()
        sleep(2)
        print("[J6] 点末尾后: \(readLabel())")

        app.buttons["jumpUp"].firstMatch.tap()
        sleep(2)
        print("[J6] 点开头后: \(readLabel())")

        // 「重置」语义仍由工具栏最左的「复位」（jumpUp）承担
        app.buttons["jumpUp"].firstMatch.tap()
        sleep(2)
        print("[J6] 再点开头(原重置)后: \(readLabel())")
    }

    /// 审查 5：录制流程（录制键有稳定标识 recordButton；倒计时 → 录 10 秒 → 停止 → 相册保存提示）
    func testJ5_RecordFlow() {
        openPrompter()
        let rec = app.buttons["recordButton"].firstMatch
        XCTAssertTrue(rec.waitForExistence(timeout: 5), "录制键不存在")
        rec.tap()
        // 默认倒计时 3 秒——先出现倒计时浮层，倒计时结束自动开录
        let cd = app.descendants(matching: .any).matching(identifier: "countdownOverlay").firstMatch
        XCTAssertTrue(cd.waitForExistence(timeout: 2), "点录制后应出现倒计时浮层")
        attach("J5_倒计时中")
        XCTAssertTrue(app.buttons["recordPause"].firstMatch.waitForExistence(timeout: 8), "倒计时结束应自动开始录制")
        sleep(10)
        attach("J5_录制中12秒")
        XCTAssertTrue(app.buttons["recordPause"].firstMatch.exists, "录制中应出现暂停键")
        rec.tap() // 同一位置再点 = 停止保存（录制中仍是 recordButton）
        sleep(2)
        attach("J5_录制停止后")
        let saved = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '存入相册'")).firstMatch
        print("[REVIEW] 相册保存提示=\(saved.exists ? saved.label : "未出现")")
    }

    /// 审查 7：匀速自动滚动 / 速度面板 / 外观面板 / 全屏提词台（原「文稿」）进出——真机验证工具行控件
    func testJ7_Phase2PanelsAndStage() {
        openPrompter()
        sleep(1)

        // 1) 匀速自动滚动（更多 → 匀速）：滚动 → offset 增大；再点停止 → 停住
        let more = app.buttons["moreButton"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "「更多」键不存在")
        more.tap()
        sleep(1)
        attach("J7_更多横排六格")
        app.buttons["menuAutoScroll"].firstMatch.tap() // 匀速
        sleep(2)
        print("[J7] 自动滚动 2s 后: \(readLabel())")
        attach("J7_自动滚动中")
        more.tap()
        sleep(1)
        app.buttons["menuAutoScroll"].firstMatch.tap() // 停止自动滚动
        sleep(1)
        let afterPause = readLabel()
        sleep(1)
        print("[J7] 停止自动滚动后: \(afterPause) → 1s后: \(readLabel())")

        // 2) 速度面板（档位）：更多 → 速度
        more.tap(); sleep(1)
        app.buttons["menuSpeed"].firstMatch.tap()
        sleep(1)
        attach("J7_速度面板")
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
        app.buttons["menuCollapse"].firstMatch.tap() // 收起横排，回到五键常态
        sleep(1)

        // 3) 外观面板（浓度 / 高度）：更多 → 外观
        more.tap(); sleep(1)
        app.buttons["menuAppearance"].firstMatch.tap()
        sleep(1)
        attach("J7_外观面板")
        app.buttons["menuCollapse"].firstMatch.tap()
        sleep(1)

        // 4) 全屏提词台（原「文稿」→ 全屏，进「更多」横排第 1 格）：进入 → 底栏隐藏 → 截图 → 收起 → 底栏/工具栏恢复
        more.tap(); sleep(1)
        let fullscreen = app.buttons["menuFullscreen"].firstMatch
        XCTAssertTrue(fullscreen.waitForExistence(timeout: 3), "更多横排第 1 格不是全屏")
        fullscreen.tap()
        sleep(2)
        attach("J7_全屏提词台")
        let close = app.buttons["stageClose"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "全屏收起键不存在")
        XCTAssertFalse(app.buttons["tabShoot"].exists, "全屏提词台应隐藏底部固定栏")
        close.tap()
        sleep(2)
        attach("J7_退出全屏")
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 5), "退出全屏应回到五键工具栏")
        XCTAssertTrue(app.buttons["tabShoot"].firstMatch.waitForExistence(timeout: 5), "退出全屏应恢复底部固定栏")
    }

    /// 审查 8（Phase 4）：设置接线——设置页改动即时生效（柔缓度/锚点/镜像）+ 恢复默认
    func testJ8_SettingsWiring() {
        openSettings()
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
            openPrompter()
            sleep(2)
            attach("J8_拍摄页水平镜像")
            openSettings()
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
        openSettings()
        sleep(2)
        attach("J8_设置恢复默认")
        print("[J8] 恢复默认后 锚点56%? \(app.staticTexts["56%"].exists) 柔缓13%? \(app.staticTexts["13%"].exists)")

        openPrompter()
        sleep(2)
        attach("J8_回拍摄页")
        XCTAssertTrue(app.buttons["voiceToggle"].firstMatch.waitForExistence(timeout: 8), "回拍摄页应正常显示")
    }

    /// 审查 9（V0.0.047）：拍摄倒计时——设置页切 5 秒 → 点录制出现倒计时浮层 → 3 秒后仍未开录 → 再点录制键取消 → 不会偷偷开录 → 改回 3 秒
    func testJ9_RecordCountdown() {
        openSettings()
        sleep(1)
        app.swipeUp() // 「录制」分区在镜像翻转之后（折叠列表懒加载，先滚到可见）
        sleep(1)
        let seg5 = app.buttons["5 秒"].firstMatch
        XCTAssertTrue(seg5.waitForExistence(timeout: 5), "设置页没有「5 秒」倒计时选项")
        seg5.tap()
        sleep(1)
        attach("J9_设置页倒计时5秒")

        openPrompter()
        sleep(1)
        let rec = app.buttons["recordButton"].firstMatch
        XCTAssertTrue(rec.waitForExistence(timeout: 5), "录制键不存在")
        rec.tap()
        let cd = app.descendants(matching: .any).matching(identifier: "countdownOverlay").firstMatch
        XCTAssertTrue(cd.waitForExistence(timeout: 2), "点录制后应出现倒计时浮层")
        print("[J9] 倒计时浮层=\(cd.label)")
        attach("J9_倒计时中")
        sleep(3)
        XCTAssertFalse(app.buttons["recordPause"].firstMatch.exists, "5 秒倒计时未结束不应开录")
        rec.tap() // 倒计时中再点录制键 = 取消
        sleep(1)
        XCTAssertFalse(cd.exists, "取消后倒计时浮层应消失")
        attach("J9_已取消倒计时")
        sleep(3) // 等过原本 5 秒点，确认取消后不会偷偷开录
        XCTAssertFalse(app.buttons["recordPause"].firstMatch.exists, "取消后不应开始录制")

        // 改回 3 秒，避免把设备设置留在 5 秒
        openSettings()
        sleep(1)
        app.swipeUp()
        sleep(1)
        let seg3 = app.buttons["3 秒"].firstMatch
        XCTAssertTrue(seg3.waitForExistence(timeout: 5), "设置页没有「3 秒」倒计时选项")
        seg3.tap()
        sleep(1)
        attach("J9_改回3秒")
    }

    /// 审查 10（V0.0.048）：美颜面板——4 行（美颜 / 磨皮 / 美白 / 清晰）、−＋ 步进 5、总开关关掉变暗不可调（保留数值）
    func testJ10_BeautyPanel() {
        openPrompter()
        sleep(1)
        let beauty = app.buttons["menuBeauty"].firstMatch
        XCTAssertTrue(beauty.waitForExistence(timeout: 5), "工具栏没有「美颜」键")
        beauty.tap()
        sleep(1)
        attach("J10_美颜面板")
        let smooth = app.staticTexts.matching(identifier: "beautySmoothValue").firstMatch
        let bright = app.staticTexts.matching(identifier: "beautyBrightValue").firstMatch
        let clear = app.staticTexts.matching(identifier: "beautyClearValue").firstMatch
        XCTAssertTrue(smooth.waitForExistence(timeout: 3), "美颜面板没有出现（磨皮数值找不到）")
        XCTAssertTrue(bright.exists && clear.exists, "美颜面板缺美白/清晰行")
        let toggle = app.buttons["beautyToggle"].firstMatch
        XCTAssertTrue(toggle.exists, "美颜总开关不存在")
        let smooth0 = smooth.label
        let bright0 = bright.label
        let clear0 = clear.label
        print("[J10] 当前值 磨皮=\(smooth0) 美白=\(bright0) 清晰=\(clear0) 开关=\(toggle.value ?? "nil")")

        // 磨皮 + 一次 → 数值 +5；再 − 一次 → 还原
        app.buttons["beautySmoothPlus"].firstMatch.tap()
        sleep(1)
        attach("J10_磨皮加5")
        let smooth1 = smooth.label
        XCTAssertNotEqual(smooth1, smooth0, "点磨皮 + 后数值应变化")
        print("[J10] 磨皮+ 后=\(smooth1)")
        app.buttons["beautySmoothMinus"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(smooth.label, smooth0, "磨皮 − 应还原")

        // 美白 − 一次 → 数值变化；再 + 一次 → 还原
        app.buttons["beautyBrightMinus"].firstMatch.tap()
        sleep(1)
        XCTAssertNotEqual(bright.label, bright0, "点美白 − 后数值应变化")
        app.buttons["beautyBrightPlus"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(bright.label, bright0, "美白 + 应还原")

        // 总开关关掉：三行变暗不可调（保留数值）
        let toggleBefore = toggle.value as? String
        toggle.tap()
        sleep(1)
        attach("J10_美颜关闭变暗")
        XCTAssertFalse(app.buttons["beautySmoothPlus"].firstMatch.isEnabled, "美颜关闭后磨皮 + 应不可调")
        XCTAssertFalse(app.buttons["beautyClearMinus"].firstMatch.isEnabled, "美颜关闭后清晰 − 应不可调")
        XCTAssertEqual(smooth.label, smooth0, "关掉总开关应保留数值")
        print("[J10] 关掉后 开关=\(toggle.value ?? "nil") 磨皮=\(smooth.label)")
        toggle.tap()
        sleep(1)
        XCTAssertTrue(app.buttons["beautySmoothPlus"].firstMatch.isEnabled, "美颜开回后应可调")
        XCTAssertEqual(toggle.value as? String, toggleBefore, "总开关应还原")
        attach("J10_美颜开回")

        // 再点「美颜」收起面板，回到五键常态
        beauty.tap()
        sleep(1)
        attach("J10_收起美颜面板")
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 3), "收起美颜面板后应回到五键常态")
    }

    /// 审查 11（V0.0.048）：切到「文稿」再回「拍摄」——文稿页无拍摄工具栏、切回拍摄画布/工具栏恢复（相机重启）
    func testJ11_TabRoundtrip() {
        openPrompter()
        sleep(2)
        attach("J11_拍摄页")
        let scriptsTab = app.buttons["tabScripts"].firstMatch
        XCTAssertTrue(scriptsTab.waitForExistence(timeout: 5), "底栏「文稿」不存在")
        scriptsTab.tap()
        sleep(2)
        attach("J11_切到文稿")
        XCTAssertTrue(app.buttons.matching(identifier: "scriptRow").firstMatch.waitForExistence(timeout: 8), "文稿列表未出现")
        XCTAssertFalse(app.buttons["menuBeauty"].exists, "文稿页不应出现拍摄页工具栏")
        XCTAssertTrue(app.buttons["tabShoot"].firstMatch.exists, "文稿页底栏缺「拍摄」")
        app.buttons["tabShoot"].firstMatch.tap()
        waitForReady()
        sleep(2)
        attach("J11_切回拍摄")
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch.exists, "切回拍摄页画布未恢复")
        XCTAssertTrue(app.buttons["menuBeauty"].exists, "切回拍摄页五键工具栏未恢复")
    }
}
