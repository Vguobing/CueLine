import XCTest

/// 稿件库 UI 测试（V0.0.047 稿件库重做）：
/// - 点行 = 进入提词页（行内不再嵌小按钮），能切回稿件库；重复点同一行不坏
/// - 左滑出「编辑」「删除」；编辑 → ScriptEditorView → 取消返回
/// - 搜索无结果有空态，清空搜索词后列表恢复
/// - 新建 → 取消不留空壳草稿
/// - 全链路：新建 → 保存 → 编辑改写标题保存 → 列表刷新 →（杀掉重开仍在=已落盘）→ 进提词 → 删除当前稿 → 提词页回落选择列表
///
/// 启动参数 `-uiTestMode`（DEBUG 专用）：跳过语音权限 / 音频后端（模拟器与真机都不弹权限框、不占麦克风），
/// 不带 `-voiceTestAuto`（它会把启动页切到提词 Tab 并自动选验证稿），启动后稳定落在「稿件库」Tab。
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

    private func row(beginningWith prefix: String) -> XCUIElement {
        app.buttons.matching(
            NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "scriptRow", prefix)
        ).firstMatch
    }

    private func waitForLibrary() {
        let ok = scriptRows().firstMatch.waitForExistence(timeout: 25)
        XCTAssertTrue(ok, "稿件库列表未出现（启动后应落在稿件库 Tab）")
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

    /// 删掉本测试留下的稿件（只删标题以 LibUI 开头的行）；每次最多 6 条防死循环
    private func removeLeftoverTestScripts() {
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
        let newBlank = app.buttons["新建空白稿件"].firstMatch
        XCTAssertTrue(newBlank.waitForExistence(timeout: 5), "菜单里没有「新建空白稿件」")
        newBlank.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "新建后编辑页未出现（找不到「保存」）")
        XCTAssertTrue(app.buttons["取消"].firstMatch.exists, "编辑页缺「取消」")
        XCTAssertTrue(app.navigationBars["编辑稿件"].exists || app.staticTexts["编辑稿件"].exists, "编辑页标题不是「编辑稿件」")
    }

    // MARK: - a) 点行进入提词页 → 切回稿件库 → 重复点同一行

    func testTapRowOpensPrompterAndSwitchesBack() throws {
        let first = scriptRows().firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "稿件库列表为空")
        print("[LIBTEST] 点击第一行: \(String(first.label.prefix(24))) frame=\(first.frame)")
        first.tap()
        let more = app.buttons["moreButton"].firstMatch
        let canvas = app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch
        let entered = more.waitForExistence(timeout: 10)
        XCTAssertTrue(entered || canvas.exists, "点第一行后没有进入提词页（moreButton / cueCanvas 都没出现）")
        attach("a_提词页")
        let libTab = app.tabBars.buttons["稿件库"].firstMatch
        XCTAssertTrue(libTab.waitForExistence(timeout: 5), "底部标签栏不存在")
        libTab.tap()
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 8), "切回稿件库后列表未出现")
        // 再点同一行：重复点击不应出问题（仍能进提词页）
        scriptRows().firstMatch.tap()
        XCTAssertTrue(more.waitForExistence(timeout: 10), "再次点同一行未进入提词页")
    }

    // MARK: - b) 左滑 → 编辑 / 删除出现 → 编辑 → 编辑页出现 → 取消

    func testSwipeRowShowsEditDeleteAndEditorCancel() throws {
        let first = scriptRows().firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "稿件库列表为空")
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
        XCTAssertTrue(app.navigationBars["编辑稿件"].exists || app.staticTexts["编辑稿件"].exists, "编辑页标题不是「编辑稿件」")
        attach("b_编辑页")

        app.buttons["取消"].firstMatch.tap()
        waitUntilDisappears(save, timeout: 8, "点「取消」后编辑页没有收起")
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 5), "取消编辑后没有回到稿件库列表")
    }

    // MARK: - c) 搜索无结果空态 → 清空恢复

    func testSearchNoResultShowsEmptyState() throws {
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 10), "稿件库列表为空")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "搜索框应常驻显示（不再需要下拉才出现）")
        field.tap()
        field.typeText("zzzzqqqq")
        let empty = app.staticTexts["没有匹配的稿件"].firstMatch
        XCTAssertTrue(empty.waitForExistence(timeout: 5), "搜索无结果时没有空态文案「没有匹配的稿件」")
        XCTAssertEqual(scriptRows().count, 0, "无结果时不应还有稿件行")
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

    // MARK: - e) 全链路：新建 → 保存 → 编辑保存 → 列表刷新 → 杀掉重开仍在 → 提词 → 删除当前稿 → 回落选择列表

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
        XCTAssertTrue(created.waitForExistence(timeout: 8), "保存后列表没有出现新稿件「\(title)」")
        waitForRowCount(before + 1, message: "保存后列表应多一行")

        // 3) 点新稿 → 进入提词页 → 切回稿件库
        created.tap()
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 10), "点新稿未进入提词页")
        app.tabBars.buttons["稿件库"].firstMatch.tap()
        XCTAssertTrue(row(beginningWith: title).waitForExistence(timeout: 8), "切回稿件库后新稿不在列表")

        // 4) 左滑 → 编辑 → 标题末尾追加 A → 保存 → 列表刷新为新标题
        row(beginningWith: title).swipeLeft()
        let edit = app.buttons["编辑"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 5), "左滑后没有「编辑」")
        edit.tap()
        let save = app.buttons["保存"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 8), "编辑已有稿件时编辑页未出现")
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
        app.terminate()
        app.launch()
        XCTAssertTrue(scriptRows().firstMatch.waitForExistence(timeout: 25), "重开后稿件库列表未出现")
        let editedAfterRelaunch = row(beginningWith: editedTitle)
        XCTAssertTrue(editedAfterRelaunch.waitForExistence(timeout: 8), "杀掉重开后编辑结果丢失（保存未落盘）")

        // 5) 点编辑后的稿 → 进提词页（.id(id-updatedAt) 重建，不崩）→ 回稿件库
        editedAfterRelaunch.tap()
        XCTAssertTrue(app.buttons["moreButton"].firstMatch.waitForExistence(timeout: 10), "编辑后点行未进入提词页")
        app.tabBars.buttons["稿件库"].firstMatch.tap()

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

        // 7) 切到提词 Tab：当前稿已被删 → 不崩，回落「选择一篇稿件开始提词」列表
        app.tabBars.buttons["提词"].firstMatch.tap()
        let picker = app.staticTexts["选择一篇稿件开始提词"].firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 8), "删除当前提词稿后提词页应回落选择列表")
        XCTAssertFalse(app.descendants(matching: .any).matching(identifier: "cueCanvas").firstMatch.exists, "删除当前稿后不应还停在提词画布")
        XCTAssertEqual(app.state, .runningForeground, "删除当前提词稿后 App 应仍在正常运行")
        attach("e_删除当前稿后提词回落选择列表")
    }
}
