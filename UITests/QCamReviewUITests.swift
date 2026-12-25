import XCTest

/// QCam 对标研究：真实操作 QCam 的提示词框/脚本/设置，全程截图记录。
/// 只操作 QCam，不碰 CueLine 的任何产品代码。
final class QCamReviewUITests: XCTestCase {

    private var springboard: XCUIApplication!
    private var qcam: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        qcam = XCUIApplication()
    }

    private func shot(_ name: String) {
        let att = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    private func openQCam() {
        springboard.activate()
        sleep(1)
        let icon = springboard.icons["QCam"].firstMatch
        XCTAssertTrue(icon.waitForExistence(timeout: 8), "桌面未找到 QCam 图标")
        icon.tap()
        sleep(3)
        shot("QCam_打开初始页")
    }

    /// 1-4：按用户指令打开 QCam、体验提示词框/脚本/设置、滚动内容、全程记录
    func testReview_QCamFull() {
        openQCam()

        // 提词框：滚动内容（上滑看后面的字；iOS 上 coordinate 无 swipe 快捷方法，用 press+drag）
        let start = qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
        let up = start.withOffset(CGVector(dx: 0, dy: -150))
        start.press(forDuration: 0.1, thenDragTo: up)
        sleep(1)
        shot("QCam_提示词_上滑后")
        let down = start.withOffset(CGVector(dx: 0, dy: 120))
        start.press(forDuration: 0.1, thenDragTo: down)
        sleep(1)
        shot("QCam_提示词_下滑后")

        // 工具条按钮：大小（字号面板）
        let sizeBtn = qcam.staticTexts["大小"].firstMatch
        if sizeBtn.exists { sizeBtn.tap(); sleep(2); shot("QCam_大小面板") }
        // 关闭面板（再点一次或点空白处）
        qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        sleep(1)

        // 编辑按钮（✎）
        let editBtn = qcam.buttons.matching(NSPredicate(format: "label CONTAINS '编辑'")).firstMatch
        if editBtn.exists { editBtn.tap(); sleep(2); shot("QCam_编辑面板") }
        qcam.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        sleep(1)

        // 回到提词页初始态
        let back = qcam.buttons["arrow.up.to.line"].firstMatch
        _ = back.exists // 占位：QCam 工具条按钮无障碍标签未知，逐个试探成本高，截图为准
        shot("QCam_回提词页")

        // 脚本 tab
        let scriptTab = qcam.tabBars.buttons["脚本"].firstMatch
        if scriptTab.exists {
            scriptTab.tap()
            sleep(2)
            shot("QCam_脚本页")
        }

        // 设置 tab
        let settingsTab = qcam.tabBars.buttons["设置"].firstMatch
        if settingsTab.exists {
            settingsTab.tap()
            sleep(2)
            shot("QCam_设置页")
        }
    }
}
