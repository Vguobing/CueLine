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

        // 胶囊：字号加 ×2（验证文字变大不溢出）
        let fontPlus = app.buttons["fontPlus"].firstMatch
        fontPlus.tap(); fontPlus.tap()
        sleep(2)
        attach("J3_字号加大后")

        // 胶囊：字号减 ×2
        let fontMinus = app.buttons["fontMinus"].firstMatch
        fontMinus.tap(); fontMinus.tap()
        sleep(1)
        attach("J3_字号减回")

        // 胶囊：重置
        let reset = app.buttons["resetButton"].firstMatch
        reset.tap()
        sleep(1)
        attach("J3_重置后")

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
    func testJ5_RecordFlow() {
        let prompterTab = app.tabBars.buttons["提词"].firstMatch
        _ = prompterTab.waitForExistence(timeout: 8)
        prompterTab.tap()
        waitForReady()
        let rec = app.buttons["recordButton"].firstMatch
        XCTAssertTrue(rec.exists, "录制按钮不存在")
        rec.tap()
        sleep(12)
        attach("J5_录制中12秒")
        // 停止：录制键变停止态，再点同键停止
        rec.tap()
        sleep(2)
        attach("J5_录制停止后")
    }
}
