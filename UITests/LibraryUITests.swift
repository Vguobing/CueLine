import XCTest

/// 文稿页（原稿件库）UI 测试（V0.0.048 第三轮界面改版）：
/// - 整行点按 = 打开编辑页（ScriptEditorView）；行尾「▶ 提词」小胶囊 = 直接进拍摄页；重复点不坏
/// - 左滑出「编辑」「删除」；编辑 → ScriptEditorView → 取消返回
/// - 搜索无结果有空态，清空搜索词后列表恢复
/// - 新建 → 取消不留空壳草稿
/// - 编辑页「▶ 开始提词」：先保存（含新建草稿）→ 关闭编辑页 → 回列表后切到拍摄页（杀 App 重开仍在）
/// - 全链路：新建 → 保存 → 编辑改写标题保存 → 列表刷新 →（杀掉重开仍在=已落盘）→ ▶提词 → 删除当前稿 → 拍摄页回落选择列表
///
/// 启动参数 `-uiTestMode`（DEBUG 专用）：跳过语音权限 / 音频后端（模拟器与真机都不弹权限框、不占麦克风）。
/// V0.0.049 起 App 默认启动在「拍摄」Tab（用户 D1 反馈），本套用例启动后先点底栏「文稿」再断言列表。
final class LibraryUITests: XCTestCase {

    private var app: XCUIApplication!
    /// 本测试创建稿件的标题前缀（清理只认它，不动用户 / 示例稿件）
    private static let testPrefix = "LibUI"

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTestMode"]
        app.launch()
        // 上次失败可能残留测试稿：先清一遍，保证可重复跑
        waitForLibrary()
        removeLeftoverTestScripts()
    }

    override func tearDown() {
        if let app, app.state == .runningForeground {
            removeLeftoverTestScripts()
        }
        app = nil
        super.tearDown()
    }

    // MARK: - 元素助手

    private func scriptRows() -> XCUIElementQuery {
        app.buttons.matching(identifier: "scriptRow")
    }

    private func promptButtons() -> XCUIElementQuery {
        app.buttons.matching(identifier: "scriptRowPrompt")
    }

    private func row(beginningWith prefix: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "scriptRow", prefix)
        ).firstMatch
    }

    /// 找到某一行对应的行尾「▶ 提词」按钮（同一垂直位置、最近的那个）
    private func promptButton(for row: XCUIElement) -> XCUIElement {
        var best: XCUIElement?
        var bestDist: CGFloat = .greatestFiniteMagnitude
        let rowMidY = row.frame.midY
        for b in promptButtons().allElementsBoundByIndex where b.exists {
            let d = abs(b.frame.midY - rowMidY)
            if d < bestDist { bestDist = d; best = b }
        }
        return best ?? promptButtons().firstMatch
    }

    /// V0.0.049：默认启动页是「拍摄」Tab —— 若文稿列表没直接出现，先点底栏「文稿」再等列表
    private func waitForLibrary() {
        if !scriptRows().firstMatch.waitForExistence(timeout: 3) {
            let scriptsTab = app.buttons["tabScripts"].firstMatch
            if scriptsTab.waitForExistence(timeout: 20) {
                scriptsTab.tap()
            }
        }
        let ok = scriptRows().firstMatch.waitForExistence(timeout: 25)
        XCTAssertTrue(ok, "文稿列表未出现（点底栏「文稿」后应切到文稿 Tab）")
    }

    private func attach(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/libtest_\(name).png"))
    }

    private func waitUntilDisappears(_ element: XCUIElement, timeout: TimeInterval, _ message: String) {
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: element, handler: nil)
        waitForExpectations(timeout: timeout) { error in
            XCTAssertNil(error, message)
        }
    }

    private func waitForRowCount(_ expected: Int, timeout: TimeInterval = 6, message: String) {
        var count = -1
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            count = scriptRows().count
            if count == expected { break }
            usleep(200_000)
        }
        XCTAssertEqual(count, expected, message)
    }

    /// 删掉本测试留下的文稿（只删标题以 LibUI 开头的行）；每次最多 6 条防死循环
    private func removeLeftoverTestScripts() {
        // 若还停在拍摄页（底栏「文稿」可点），先切回文稿列表
        let scriptsTab = app.buttons["tabScripts"].firstMatch
        if scriptsTab.exists && app.buttons.matching(identifier: "scriptRow").firstMatch.exists == false {
            scriptsTab.tap()
            sleep(1)
        }
        for _ in 0..<6 {
            // 若编辑器 / 弹层还开着，先取消
            let cancel = app.buttons["取消"].firstMatch
            if cancel.exists && cancel.isHittable {
                cancel.tap()
                sleep(1)
            }
            let leftover = row(beginningWith: Self.testPrefix)
            guard leftover.exists else { break }
            leftover.swipeLeft()
            let del = app.buttons["删除"].firstMatch
            guard del.waitForExistence(timeout: 3) else { break }
            del.tap()
            sleep(1)
        }
    }

    private func openNewScriptEditor() {
        let add = app.buttons["libraryAddMenu"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5), "右上角 + 菜单不存在")
        add.tap()
        let newBlank = app.buttons["新建空白文稿"].firstMatch
        XCTAssertTrue(newBlank.waitForExistence(timeout: 5), "菜单里没有「新建空白文稿」")
        newBlank.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "新建后编辑页未出现（找不到「保存」）")
        XCTAssertTrue(app.buttons["取消"].firstMatch.exists, "编辑页缺「取消」")
        XCTAssertTrue(app.buttons["editorStartPrompt"].firstMatch.exists, "编辑页缺「开始提词」主按钮")
        XCTAssertTrue(app.navigationBars["编辑稿件"].exists || app.staticTexts["编辑稿件"].exists, "编辑页标题不是「编辑稿件」")
    }

    // MARK: - a) 整行点按 = 编辑页；行尾「▶ 提词」= 直接进拍摄页 → 底栏「文稿」切回 → 重复点不坏

    func testRowTapOpensEditorAndPromptButtonOpensPrompter() throws {
        let first = scriptRows().firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "文稿列表为空")
        print("[LIBTEST] 点击第一行主体: \(String(first.label.prefix(24))) frame=\(first.frame)")

        // 1) 整行点按 = 打开编辑页（不再直接跳拍摄）
        first.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "点行主体后没有打开编辑页")
        XCTAssertTrue(app.buttons["editorStartPrompt"].firstMatch.exists, "编辑页缺「开始提词」主按钮")
        XCTAssertTrue(app.buttons["取消"].firstMatch.exists, "编辑页缺「取消」")
        attach("a_点行打开编辑页")
        app.buttons["取消"].firstMatch.tap()
        waitUntilDisappears(save, timeout: 8, "点「取消」后编辑页没有收起")
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 5), "取消编辑后没有回到文稿列表")

        // 2) 行尾「▶ 提词」= 直接进拍摄页
        let prompt = promptButton(for: scriptRows().firstMatch)
        XCTAssertTrue(prompt.waitForExistence(timeout: 5), "行尾没有「提词」按钮")
        XCTAssertEqual(prompt.identifier, "scriptRowPrompt")
        prompt.tap()
        let more = app.buttons["moreButton"].firstMatch
        let canvas = app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch
        let entered = more.waitForExistence(timeout: 10)
        XCTAssertTrue(entered || canvas.exists, "点「提词」后没有进入拍摄页（moreButton / cueCanvas 都没出现）")
        attach("a_提词进入拍摄页")

        // 3) 底栏「文稿」切回列表
        let scriptsTab = app.buttons["tabScripts"].firstMatch
        XCTAssertTrue(scriptsTab.waitForExistence(timeout: 5), "底部固定栏「文稿」不存在")
        scriptsTab.tap()
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 8), "切回文稿后列表未出现")
        // 再点同一行尾「提词」：重复点不应出问题（仍能进拍摄页）
        promptButton(for: scriptRows().firstMatch).tap()
        XCTAssertTrue(more.waitForExistence(timeout: 10), "再次点「提词」未进入拍摄页")
    }

    // MARK: - b) 左滑 → 编辑 / 删除出现 → 编辑 → 编辑页出现 → 取消

    func testSwipeRowShowsEditDeleteAndEditorCancel() throws {
        let first = scriptRows().firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "文稿列表为空")
        first.swipeLeft()
        let edit = app.buttons["编辑"].firstMatch
        let del = app.buttons["删除"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "左滑后没有「编辑」")
        XCTAssertTrue(del.exists, "左滑后没有「删除」")
        attach("b_左滑动作")

        edit.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "点「编辑」后编辑页未出现")
        XCTAssertTrue(app.buttons["取消"].firstMatch.exists, "编辑页缺「取消」")
        XCTAssertTrue(app.buttons["editorStartPrompt"].firstMatch.exists, "编辑页缺「开始提词」主按钮")
        XCTAssertTrue(app.navigationBars["编辑稿件"].exists || app.staticTexts["编辑稿件"].exists, "编辑页标题不是「编辑稿件」")
        attach("b_编辑页")

        app.buttons["取消"].firstMatch.tap()
        waitUntilDisappears(save, timeout: 8, "点「取消」后编辑页没有收起")
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 5), "取消编辑后没有回到文稿列表")
    }

    // MARK: - c) 搜索无结果空态 → 清空恢复

    func testSearchNoResultShowsEmptyState() throws {
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 10), "文稿列表为空")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "搜索框应常驻显示（不再需要下拉才出现）")
        XCTAssertEqual(field.placeholderValue, "搜索文稿", "搜索占位应为「搜索文稿」")
        field.tap()
        field.typeText("zzzzqqqq")
        let empty = app.staticTexts["没有匹配的文稿"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5), "搜索无结果时没有空态文案「没有匹配的文稿」")
        XCTAssertEqual(scriptRows().count, 0, "无结果时不应还有文稿行")
        attach("c_搜索无结果")

        // 清空搜索词 → 列表恢复
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 5), "清空搜索词后列表没有恢复")
    }

    // MARK: - d) 新建 → 编辑页 → 取消 → 不留空壳

    func testNewScriptCancelDiscardsDraft() throws {
        let before = scriptRows().count
        openNewScriptEditor()
        attach("d_新建编辑页")
        app.buttons["取消"].firstMatch.tap()
        waitUntilDisappears(app.buttons["保存"].firstMatch, timeout: 8, "点「取消」后新建编辑页没有收起")
        waitForRowCount(before, message: "取消新建后列表行数应不变（旧版会多出一条「未命名稿件」空壳）")
    }

    // MARK: - e) 全链路：新建 → 保存 → 编辑保存 → 列表刷新 → 杀掉重开仍在 → ▶提词 → 删除当前稿 → 回落选择列表

    func testCreateSaveEditDeleteLifecycle() throws {
        let before = scriptRows().count
        let stamp = Int(Date().timeIntervalSince1970) % 1_000_000
        let title = "\(Self.testPrefix)-\(stamp)"
        let editedTitle = title + "A"

        // 1) 新建并填写标题 / 正文
        openNewScriptEditor()
        let titleField = app.textFields.firstMatch
        XCTAssertTrue(titleField.waitForExistence(timeout: 5), "编辑页没有标题输入框")
        titleField.tap()
        titleField.typeText(title)
        let bodyView = app.textViews.firstMatch
        XCTAssertTrue(bodyView.waitForExistence(timeout: 5), "编辑页没有正文输入框")
        bodyView.tap()
        bodyView.typeText("hello library test")
        attach("e_新建已填写")

        // 2) 保存 → 编辑页收起，列表出现新稿
        app.buttons["保存"].firstMatch.tap()
        waitUntilDisappears(app.buttons["保存"].firstMatch, timeout: 8, "点「保存」后编辑页没有收起")
        let created = row(beginningWith: title)
        XCTAssertTrue(created.waitForExistence(timeout: 8), "保存后列表没有出现新文稿「\(title)」")
        waitForRowCount(before + 1, message: "保存后列表应多一行")

        // 3) 点新稿行尾「▶ 提词」→ 进入拍摄页 → 底栏「文稿」切回
        promptButton(for: created).tap()
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 10), "点新稿「提词」未进入拍摄页")
        app.buttons["tabScripts"].firstMatch.tap()
        XCTAssertTrue(row(beginningWith: title).waitForExistence(timeout: 8), "切回文稿后新稿不在列表")

        // 4) 左滑 → 编辑 → 标题末尾追加 A → 保存 → 列表刷新为新标题
        row(beginningWith: title).swipeLeft()
        let edit = app.buttons["编辑"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "左滑后没有「编辑」")
        edit.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "编辑已有文稿时编辑页未出现")
        let editField = app.textFields.firstMatch
        XCTAssertTrue(editField.waitForExistence(timeout: 5), "编辑页没有标题输入框")
        // 点输入框最右侧 → 光标落到文字末尾 → 追加 A
        editField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        editField.typeText("A")
        save.tap()
        waitUntilDisappears(save, timeout: 8, "编辑保存后编辑页没有收起")
        let edited = row(beginningWith: editedTitle)
        XCTAssertTrue(edited.waitForExistence(timeout: 8), "编辑保存后列表没有刷新为新标题「\(editedTitle)」")
        waitForRowCount(before + 1, message: "编辑保存后列表行数不应变化")
        attach("e_编辑保存后列表")

        // 4b) 杀掉 App 重开：编辑保存必须已落盘（显式 context.save 的回归）
        // V0.0.049：重开默认落在「拍摄」Tab → waitForLibrary 会先点底栏「文稿」
        app.terminate()
        app.launch()
        waitForLibrary()
        let editedAfterRelaunch = row(beginningWith: editedTitle)
        XCTAssertTrue(editedAfterRelaunch.waitForExistence(timeout: 8), "杀掉重开后编辑结果丢失（保存未落盘）")

        // 5) 点编辑后那行的「▶ 提词」→ 进拍摄页（.id(id-updatedAt) 重建，不崩）→ 回文稿
        promptButton(for: editedAfterRelaunch).tap()
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 10), "编辑后点「提词」未进入拍摄页")
        app.buttons["tabScripts"].firstMatch.tap()

        // 6) 左滑删除这篇「当前正在提词的稿」
        let toDelete = row(beginningWith: editedTitle)
        XCTAssertTrue(toDelete.waitForExistence(timeout: 8), "删除前找不到测试稿")
        toDelete.swipeLeft()
        let del = app.buttons["删除"].firstMatch
        XCTAssertTrue(del.waitForExistence(timeout: 5), "左滑后没有「删除」")
        del.tap()
        let goneExp = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"), object: toDelete
        )
        XCTAssertEqual(XCTWaiter().wait(for: [goneExp], timeout: 8), .completed, "点「删除」后测试稿仍在列表")
        waitForRowCount(before, message: "删除后列表应回到初始行数")

        // 7) 切到「拍摄」：当前稿已被删 → 不崩，回落「选择一篇文稿开始提词」列表
        app.buttons["tabShoot"].firstMatch.tap()
        let picker = app.staticTexts["选择一篇文稿开始提词"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), "删除当前提词稿后拍摄页应回落选择列表")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch.exists, "删除当前稿后不应还停在提词画布")
        XCTAssertEqual(app.state, .runningForeground, "删除当前提词稿后 App 应仍在正常运行")
        attach("e_删除当前稿后拍摄回落选择列表")
    }

    // MARK: - f) 编辑页「▶ 开始提词」：保存（含新建草稿）→ 关闭编辑页 → 切到拍摄页；杀 App 重开仍在

    func testEditorStartPromptSavesAndOpensPrompter() throws {
        let before = scriptRows().count
        let stamp = Int(Date().timeIntervalSince1970) % 1_000_000
        let title = "\(Self.testPrefix)-S\(stamp)"

        openNewScriptEditor()
        let titleField = app.textFields.firstMatch
        XCTAssertTrue(titleField.waitForExistence(timeout: 5), "编辑页没有标题输入框")
        titleField.tap()
        titleField.typeText(title)
        let bodyView = app.textViews.firstMatch
        XCTAssertTrue(bodyView.waitForExistence(timeout: 5), "编辑页没有正文输入框")
        bodyView.tap()
        bodyView.typeText("start prompt from editor")
        attach("f_填写新稿")

        // 键盘弹起时「开始提词」按钮应在键盘上方，可直接点到
        let start = app.buttons["editorStartPrompt"].firstMatch
        XCTAssertTrue(start.exists, "编辑页没有「开始提词」按钮")
        XCTAssertTrue(start.isHittable, "键盘弹起时「开始提词」按钮应可点（应在键盘上方）")
        attach("f_键盘弹起时的开始提词")
        start.tap()

        // 先保存 → 关闭编辑页 → 回文稿列表后自动切到拍摄页
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 12), "点「开始提词」后没有进入拍摄页")
        attach("f_开始提词进入拍摄页")

        // 切回文稿列表：新稿在列表里（「开始提词」应先把新建草稿保存）
        app.buttons["tabScripts"].firstMatch.tap()
        let created = row(beginningWith: title)
        XCTAssertTrue(created.waitForExistence(timeout: 8), "「开始提词」保存的新稿不在文稿列表")
        waitForRowCount(before + 1, message: "「开始提词」应先把新建草稿保存（列表应多一行）")

        // 杀 App 重开：新稿已落盘（V0.0.049：重开默认落在「拍摄」Tab → waitForLibrary 先点底栏「文稿」）
        app.terminate()
        app.launch()
        waitForLibrary()
        let persisted = row(beginningWith: title)
        XCTAssertTrue(persisted.waitForExistence(timeout: 8), "「开始提词」保存的新稿杀掉重开后丢失（未落盘）")

        // 清理：左滑删除本测试稿
        persisted.swipeLeft()
        let del = app.buttons["删除"].firstMatch
        XCTAssertTrue(del.waitForExistence(timeout: 5), "左滑后没有「删除」")
        del.tap()
        waitForRowCount(before, message: "清理后列表应回到初始行数")
    }
}
