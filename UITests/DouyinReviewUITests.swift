import XCTest

/// 抖音「美颜」功能真机采集：只做「看」+ 截图 + 控件盘点，供 CueLine 以后做美颜参考。
/// 不碰 CueLine 产品代码；只操作抖音（bundle id com.ss.iphone.ugc.Aweme）。
/// 红线：不发布/不点赞/不评论/不关注/不私信/不点拍摄大按钮/不点付费项。
final class DouyinReviewUITests: XCTestCase {

    private let douyinBundleID = "com.ss.iphone.ugc.Aweme"
    private var douyin: XCUIApplication!
    private var springboard: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        douyin = XCUIApplication(bundleIdentifier: douyinBundleID)
        springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    // MARK: - 工具

    private func shot(_ name: String) {
        let att = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    private func dumpControls(_ tag: String) {
        let buttons = douyin.buttons.allElementsBoundByIndex
        print("[DY] \(tag) buttons=\(buttons.count)")
        for b in buttons.prefix(80) {
            print("[DY]   B id=\(b.identifier) label=\(b.label.prefix(60)) value=\(String(describing: b.value ?? "").prefix(40)) frame=\(b.frame)")
        }
        let texts = douyin.staticTexts.allElementsBoundByIndex
        print("[DY] \(tag) staticTexts=\(texts.count)")
        for t in texts.prefix(60) {
            print("[DY]   T label=\(t.label.prefix(60)) frame=\(t.frame)")
        }
        let sliders = douyin.sliders.allElementsBoundByIndex
        print("[DY] \(tag) sliders=\(sliders.count)")
        for s in sliders {
            print("[DY]   S label=\(s.label.prefix(40)) value=\(String(describing: s.value ?? "").prefix(40)) frame=\(s.frame)")
        }
        print("[DY] \(tag) otherElements=\(douyin.otherElements.count) images=\(douyin.images.count) switches=\(douyin.switches.count) collectionViews=\(douyin.collectionViews.count) scrollViews=\(douyin.scrollViews.count) textFields=\(douyin.textFields.count) alerts=\(douyin.alerts.count)")
    }

    /// 打印完整可访问性树（截断，避免日志爆炸）
    private func dumpTree(_ tag: String, limit: Int = 30000) {
        let d = douyin.debugDescription
        print("[DY] \(tag) tree(len=\(d.count)):\n" + String(d.prefix(limit)))
    }

    // MARK: - P0 探测：activate（不 kill）看当前是不是已经在美颜面板

    func testBeauty_P0_Probe() {
        douyin.activate()
        sleep(3)
        shot("00_activate后")
        dumpControls("activate后")
        dumpTree("activate后")
    }

    // MARK: - P1 点右侧工具栏「美颜」进入美颜面板

    func testBeauty_P1_OpenPanel() {
        douyin.activate()
        sleep(2)
        shot("00_拍摄页_进入前")

        let beautyBtn = douyin.buttons["美颜"].firstMatch
        print("[DY] 美颜按钮 exists=\(beautyBtn.exists) frame=\(beautyBtn.exists ? "\(beautyBtn.frame)" : "-")")
        if beautyBtn.exists {
            beautyBtn.tap()
            sleep(2)
        }
        shot("01_美颜面板_默认")
        dumpControls("美颜面板")
        dumpTree("美颜面板")
    }

    // MARK: - 通用：确保在拍摄页（美颜面板未开时点「美颜」打开）

    private func ensureBeautyPanel() {
        douyin.activate()
        sleep(1)
        let beautyBtn = douyin.buttons["美颜"].firstMatch
        if beautyBtn.exists && beautyBtn.isHittable {
            beautyBtn.tap()
            sleep(2)
        }
    }

    private func dumpCells(_ tag: String) {
        let cv = douyin.collectionViews.firstMatch
        let cells = cv.cells.allElementsBoundByIndex
        print("[DY] \(tag) cells=\(cells.count) cvFrame=\(cv.exists ? "\(cv.frame)" : "-")")
        for c in cells {
            print("[DY]   C label=\(c.label.prefix(50)) frame=\(c.frame) selected=\(c.isSelected)")
        }
    }

    private func swipeCellsLeft(_ times: Int = 1) {
        let cv = douyin.collectionViews.firstMatch
        guard cv.exists else { return }
        let y = 0.5
        for _ in 0..<times {
            let s = cv.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: y))
            let e = cv.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y))
            s.press(forDuration: 0.05, thenDragTo: e, withVelocity: .default, thenHoldForDuration: 0.1)
            usleep(700_000)
        }
    }

    private func swipeCellsRight(_ times: Int = 1) {
        let cv = douyin.collectionViews.firstMatch
        guard cv.exists else { return }
        let y = 0.5
        for _ in 0..<times {
            let s = cv.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y))
            let e = cv.coordinate(withNormalizedOffset: CGVector(dx: 0.80, dy: y))
            s.press(forDuration: 0.05, thenDragTo: e, withVelocity: .default, thenHoldForDuration: 0.1)
            usleep(700_000)
        }
    }

    private func cell(_ name: String) -> XCUIElement {
        let p = NSPredicate(format: "label BEGINSWITH %@", name)
        return douyin.collectionViews.firstMatch.cells.matching(p).firstMatch
    }

    private func tapCell(_ name: String) {
        let c = cell(name)
        print("[DY] tapCell \(name) exists=\(c.exists) frame=\(c.exists ? "\(c.frame)" : "-")")
        if c.exists {
            c.tap()
            sleep(1)
        }
    }

    /// 每格细节：有没有小圆点（4x4 subview）、有没有 right_arrow 图、图片 identifier
    private func dumpCellsDetailed(_ tag: String) {
        let cells = douyin.collectionViews.firstMatch.cells.allElementsBoundByIndex
        print("[DY] \(tag) detailed cells=\(cells.count)")
        for c in cells {
            let others = c.otherElements.allElementsBoundByIndex
            let imgs = c.images.allElementsBoundByIndex
            let dots = others.filter { $0.frame.width <= 8 && $0.frame.height <= 8 && $0.frame.width > 0 }.count
            let arrow = imgs.contains { $0.identifier.contains("arrow") }
            let imgsIDs = imgs.map { $0.identifier }.filter { !$0.isEmpty }
            print("[DY]   CELL label=\(c.label) frame=\(c.frame) dots=\(dots) arrow=\(arrow) imgIds=\(imgsIDs) others=\(others.count)")
        }
    }

    // MARK: - P3 点「磨皮」看二级力度面板长什么样

    func testBeauty_P3_TapMoPi() {
        ensureBeautyPanel()
        tapCell("磨皮")
        sleep(1)
        shot("05_磨皮_点开后")
        dumpControls("磨皮点开后")
        dumpTree("磨皮点开后")
    }

    // MARK: - P5 瘦脸子面板探测（P4 停下时应该还开在瘦脸子面板上）

    func testBeauty_P5_ProbeSubPanel() {
        douyin.activate()
        sleep(2)
        shot("20_activate后当前画面")
        dumpControls("当前画面")
        dumpCellsDetailed("当前画面")
        dumpTree("当前画面", limit: 16000)
    }

    private func backToTopList() {
        for _ in 0..<3 {
            let back = douyin.buttons["返回"].firstMatch
            if back.exists && back.isHittable {
                back.tap()
                usleep(800_000)
            } else {
                break
            }
        }
    }

    // MARK: - P5b 口红子面板探测

    func testBeauty_P5b_LipsProbe() {
        douyin.activate()
        sleep(1)
        backToTopList()
        for _ in 0..<8 { swipeCellsRight(1) }
        ensureCellVisible("口红")
        tapCell("口红")
        sleep(1)
        shot("21_口红_子面板")
        dumpControls("口红子面板")
        dumpCellsDetailed("口红子面板")
        dumpTree("口红子面板", limit: 14000)
    }

    // MARK: - P4 逐项点开 29 个一级条目，记录每项默认值/是否有子面板

    private let allItems = ["无", "磨皮", "瘦脸", "小头", "大眼", "眼妆", "瞳孔大小", "眼睑下至", "清晰", "美白", "微笑", "小脸", "窄脸", "瘦颧骨", "下颌", "瘦鼻", "鼻翼", "鼻梁", "嘴形", "嘴巴位置", "嘴巴宽度", "丰上唇", "额头", "口红", "腮红", "立体", "白牙", "黑眼圈", "法令纹"]

    private func ensureCellVisible(_ name: String) {
        guard let target = allItems.firstIndex(of: name) else { return }
        for _ in 0..<20 {
            let c = cell(name)
            if c.exists && c.isHittable && c.frame.minX >= 0 && c.frame.maxX <= 430 { return }
            // 看当前屏可见 cell 的索引范围，决定往左还是往右滑
            var mn = Int.max
            var mx = -1
            for cc in douyin.collectionViews.firstMatch.cells.allElementsBoundByIndex {
                let lbl = cc.label.components(separatedBy: ",").first ?? cc.label
                if let idx = allItems.firstIndex(of: lbl) {
                    if cc.frame.maxX > 0 && cc.frame.minX < 430 {
                        mn = min(mn, idx)
                        mx = max(mx, idx)
                    }
                }
            }
            if mx < 0 {
                swipeCellsLeft(1)
            } else if target > mx {
                swipeCellsLeft(1)
            } else if target < mn {
                swipeCellsRight(1)
            } else if c.exists && c.frame.midX < 215 {
                swipeCellsRight(1)
            } else {
                swipeCellsLeft(1)
            }
        }
    }

    private func dragSlider(toNormalizedX target: CGFloat) -> String {
        let s = douyin.sliders.firstMatch
        guard s.exists else { return "none" }
        let from = s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = s.coordinate(withNormalizedOffset: CGVector(dx: target, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
        usleep(600_000)
        return readSlider()
    }

    // MARK: - P6b 用坐标拖拽到真正的最左/最右 + 重置按钮语义

    func testBeauty_P6b_DragExtremesAndReset() {
        ensureBeautyPanel()
        backToTopList()
        ensureCellVisible("磨皮")
        tapCell("磨皮")
        usleep(800_000)
        print("[DY] P6b 磨皮 before=[\(readSlider())]")
        let mn = dragSlider(toNormalizedX: -0.15)
        print("[DY] P6b 磨皮 dragMin=[\(mn)]")
        shot("60_磨皮_拖到最左")
        let mx = dragSlider(toNormalizedX: 1.15)
        print("[DY] P6b 磨皮 dragMax=[\(mx)]")
        shot("61_磨皮_拖到最右")

        // 嘴巴宽度（默认 -5，看负值范围）
        ensureCellVisible("嘴巴宽度")
        tapCell("嘴巴宽度")
        usleep(800_000)
        print("[DY] P6b 嘴巴宽度 before=[\(readSlider())]")
        let mn2 = dragSlider(toNormalizedX: -0.15)
        print("[DY] P6b 嘴巴宽度 dragMin=[\(mn2)]")
        shot("62_嘴巴宽度_拖到最左")
        let mx2 = dragSlider(toNormalizedX: 1.15)
        print("[DY] P6b 嘴巴宽度 dragMax=[\(mx2)]")

        // 大眼（默认 0）
        ensureCellVisible("大眼")
        tapCell("大眼")
        usleep(800_000)
        print("[DY] P6b 大眼 before=[\(readSlider())]")
        let mx3 = dragSlider(toNormalizedX: 1.15)
        print("[DY] P6b 大眼 dragMax=[\(mx3)]")
        shot("63_大眼_拖到最右")

        // 重置按钮语义：此时 磨皮=100(或max) 嘴巴宽度=100 大眼=max，点重置看值
        let reset = douyin.buttons["重置"].firstMatch
        print("[DY] P6b 重置 exists=\(reset.exists)")
        if reset.exists {
            reset.tap()
            usleep(900_000)
            print("[DY] P6b AFTER_RESET 当前slider=[\(readSlider())]")
            shot("64_按重置后")
            // 再逐个看几项的值
            for name in ["磨皮", "嘴巴宽度", "大眼", "美白", "清晰", "白牙"] {
                ensureCellVisible(name)
                tapCell(name)
                usleep(700_000)
                print("[DY] P6b AFTER_RESET \(name) = [\(readSlider())]")
            }
        }
    }

    private func cellInfo(_ name: String) -> String {
        let c = cell(name)
        guard c.exists else { return "exists=false" }
        let others = c.otherElements.allElementsBoundByIndex
        let imgs = c.images.allElementsBoundByIndex
        let dots = others.filter { $0.frame.width <= 8 && $0.frame.height <= 8 && $0.frame.width > 0 }.count
        let arrow = imgs.contains { $0.identifier.contains("arrow") }
        return "frame=\(c.frame) dots=\(dots) arrow=\(arrow) sel=\(c.isSelected)"
    }

    func testBeauty_P4_SurveyAllItems() {
        ensureBeautyPanel()
        backToTopList()
        for _ in 0..<8 { swipeCellsRight(1) }
        sleep(1)
        dumpCellsDetailed("survey_最左屏")
        dumpTree("survey_最左屏", limit: 14000)

        for (i, name) in allItems.enumerated() {
            backToTopList()
            ensureCellVisible(name)
            let c = cell(name)
            print("[DY] P4 \(i) \(name) \(cellInfo(name)) hittable=\(c.exists && c.isHittable)")
            if c.exists && c.isHittable {
                c.tap()
                usleep(900_000)
                let back = douyin.buttons["返回"].firstMatch
                let s = douyin.sliders.firstMatch
                if back.exists {
                    print("[DY] SUB \(i) \(name) SUBPANEL cells=\(douyin.collectionViews.firstMatch.cells.count)")
                    dumpCellsDetailed("SUB_\(name)")
                    dumpTree("SUB_\(name)", limit: 12000)
                    shot(String(format: "1%02d_%@_子面板", i, name))
                    back.tap()
                    usleep(900_000)
                    let s2 = douyin.sliders.firstMatch
                    print("[DY] SUB \(i) \(name) 返回后 slider=\(s2.exists ? "\(s2.label)=\(String(describing: s2.value ?? ""))" : "none")")
                } else if s.exists {
                    print("[DY] P4 \(i) \(name) SLIDER label=\(s.label) value=\(String(describing: s.value ?? "")) frame=\(s.frame)")
                } else {
                    print("[DY] P4 \(i) \(name) NOSLIDER")
                    dumpControls("P4_\(name)")
                    dumpTree("P4_\(name)", limit: 14000)
                }
                shot(String(format: "1%02d_%@_点开后", i, name))
            }
        }
        // 收尾：记录当前各屏的 cell 细节（看箭头/圆点）
        for _ in 0..<8 { swipeCellsRight(1) }
        sleep(1)
        dumpCellsDetailed("survey_结束时最左屏")
        shot("199_调查结束_最左")
    }

    private let subItems: Set<String> = ["瘦脸", "口红", "腮红", "立体"]

    // MARK: - P9 探针：重置后点按失效的现场诊断

    func testBeauty_P9_TapProbeAfterReset() {
        douyin.activate()
        sleep(2)
        shot("90_probe_初始")
        dumpCellsDetailed("probe初始")
        print("[DY] probe slider=[\(readSlider())]")

        // 1. 直接点 黑眼圈（应该可见在 249 附近）
        let c = cell("黑眼圈")
        print("[DY] probe 黑眼圈 exists=\(c.exists) hittable=\(c.exists && c.isHittable) frame=\(c.exists ? "\(c.frame)" : "-")")
        if c.exists && c.isHittable {
            c.tap()
            usleep(900_000)
            print("[DY] probe tap黑眼圈后 slider=[\(readSlider())]")
            dumpCellsDetailed("probe tap黑眼圈后")
        }

        // 2. 滑一下再点
        swipeCellsLeft(1)
        usleep(500_000)
        dumpCellsDetailed("probe 左滑后")
        let c2 = cell("黑眼圈")
        print("[DY] probe 左滑后 黑眼圈 exists=\(c2.exists) hittable=\(c2.exists && c2.isHittable) frame=\(c2.exists ? "\(c2.frame)" : "-")")
        if c2.exists && c2.isHittable {
            c2.tap()
            usleep(900_000)
            print("[DY] probe 左滑后tap黑眼圈 slider=[\(readSlider())]")
        }
        shot("91_probe_滑后点")
    }

    /// 点按走位：把目标格滚到可点范围（不依赖滑动——重置后右滑会被吸住）
    private func gotoCell(_ name: String) {
        guard let target = allItems.firstIndex(of: name) else { return }
        for _ in 0..<25 {
            let c = cell(name)
            if c.exists && c.isHittable && c.frame.minX >= 0 && c.frame.maxX <= 430 { return }
            var candidates: [(idx: Int, c: XCUIElement)] = []
            for cc in douyin.collectionViews.firstMatch.cells.allElementsBoundByIndex {
                let lbl = cc.label.components(separatedBy: ",").first ?? ""
                guard let idx = allItems.firstIndex(of: lbl) else { continue }
                if subItems.contains(lbl) { continue }
                if cc.label.contains("已选中") { continue }
                let f = cc.frame
                if f.minX >= 0 && f.maxX <= 430 && cc.isHittable { candidates.append((idx, cc)) }
            }
            candidates.sort { abs($0.idx - target) < abs($1.idx - target) }
            if let pick = candidates.first {
                print("[DY] walk tap \(allItems[pick.idx]) → \(name)")
                pick.c.tap()
                usleep(800_000)
            } else if c.exists && c.frame.maxX > 0 && c.frame.minX < 430 {
                // 目标半露：点它露出来的部分
                let x = max(4, min(426, c.frame.midX))
                let pt = douyin.coordinate(withNormalizedOffset: CGVector(dx: x / 430.0, dy: c.frame.midY / 932.0))
                print("[DY] walk coord tap \(name) at \(x)")
                pt.tap()
                usleep(800_000)
            } else {
                swipeCellsLeft(1)
            }
        }
    }

    private func forceMin() -> String {
        let s = douyin.sliders.firstMatch
        guard s.exists else { return "none" }
        s.adjust(toNormalizedSliderPosition: 0.0)
        usleep(350_000)
        let from = s.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        let to = s.coordinate(withNormalizedOffset: CGVector(dx: -0.18, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.15)
        usleep(500_000)
        return readSlider()
    }

    private func forceMax() -> String {
        let s = douyin.sliders.firstMatch
        guard s.exists else { return "none" }
        s.adjust(toNormalizedSliderPosition: 1.0)
        usleep(350_000)
        let from = s.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5))
        let to = s.coordinate(withNormalizedOffset: CGVector(dx: 1.18, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0.15)
        usleep(500_000)
        return readSlider()
    }

    // MARK: - P7 重置后全表（重置预设 = 抖音默认美颜值）

    func testBeauty_P7_ResetPreset() {
        ensureBeautyPanel()
        let reset = douyin.buttons["重置"].firstMatch
        if reset.exists { reset.tap(); usleep(900_000) }
        print("[DY] P7 重置已点")
        for (i, name) in allItems.enumerated() where i > 0 {
            gotoCell(name)
            let c = cell(name)
            if c.exists && c.isHittable {
                c.tap()
                usleep(800_000)
                let back = douyin.buttons["返回"].firstMatch
                if back.exists {
                    dumpCellsDetailed("P7_\(name)")
                    print("[DY] P7 \(i) \(name) SUB slider=[\(readSlider())]")
                    back.tap()
                    usleep(800_000)
                } else {
                    print("[DY] P7 \(i) \(name) val=[\(readSlider())]")
                }
            } else {
                print("[DY] P7 \(i) \(name) NOT_HITTABLE")
            }
        }
    }

    // MARK: - P8 核心项 0 / 默认 / 最大 对比截图

    private func compareItem(_ name: String, tag: String) {
        let reset = douyin.buttons["重置"].firstMatch
        if reset.exists { reset.tap(); usleep(800_000) }
        gotoCell(name)
        let c = cell(name)
        print("[DY] P8 \(name) cell exists=\(c.exists) hittable=\(c.exists && c.isHittable) frame=\(c.exists ? "\(c.frame)" : "-")")
        guard c.exists && c.isHittable else { return }
        c.tap()
        usleep(800_000)
        print("[DY] P8 \(name) 默认=[\(readSlider())]")
        shot("\(tag)_\(name)_默认")
        let mn = forceMin()
        print("[DY] P8 \(name) 最小=[\(mn)]")
        shot("\(tag)_\(name)_最小")
        let mx = forceMax()
        print("[DY] P8 \(name) 最大=[\(mx)]")
        shot("\(tag)_\(name)_最大")
        if reset.exists { reset.tap(); usleep(800_000) }
        print("[DY] P8 \(name) 重置后=[\(readSlider())]")
    }

    func testBeauty_P8_CompareCore() {
        ensureBeautyPanel()
        let reset = douyin.buttons["重置"].firstMatch
        if reset.exists { reset.tap(); usleep(900_000) }
        shot("70_重置后_默认状态")

        compareItem("磨皮", tag: "71")
        compareItem("美白", tag: "72")
        compareItem("大眼", tag: "73")
        compareItem("清晰", tag: "74")
        compareItem("白牙", tag: "75")
        compareItem("微笑", tag: "76")
        if reset.exists { reset.tap(); usleep(800_000) }
        shot("79_对比结束_重置后")
    }

    // MARK: - P6 滑杆范围 + 重置按钮行为

    private func readSlider() -> String {
        let s = douyin.sliders.firstMatch
        if s.exists { return "\(s.label)=\(s.value ?? "nil")" }
        return "none"
    }

    private func setSlider(_ pos: CGFloat) -> String {
        let s = douyin.sliders.firstMatch
        guard s.exists else { return "none" }
        s.adjust(toNormalizedSliderPosition: pos)
        usleep(700_000)
        return "\(s.label)=\(s.value ?? "nil")"
    }

    func testBeauty_P6_SliderRanges() {
        ensureBeautyPanel()
        backToTopList()
        for _ in 0..<8 { swipeCellsRight(1) }
        sleep(1)
        let items = ["磨皮", "美白", "清晰", "大眼", "嘴巴宽度", "白牙"]
        for name in items {
            ensureCellVisible(name)
            tapCell(name)
            usleep(800_000)
            let before = readSlider()
            let minV = setSlider(0.0)
            shot("50_\(name)_最左")
            let maxV = setSlider(1.0)
            shot("51_\(name)_最右")
            let midV = setSlider(0.5)
            print("[DY] RANGE \(name) before=[\(before)] min=[\(minV)] max=[\(maxV)] mid=[\(midV)] afterMid=\(cellInfo(name))")
        }
        // 重置按钮行为
        let reset = douyin.buttons["重置"].firstMatch
        print("[DY] 重置 exists=\(reset.exists) frame=\(reset.exists ? "\(reset.frame)" : "-")")
        if reset.exists {
            reset.tap()
            usleep(900_000)
            print("[DY] AFTER_RESET slider=\(readSlider())")
            shot("52_按重置后")
            dumpControls("按重置后")
        }
    }

    // MARK: - P2 横向滑动美颜一级列表，盘点全部条目

    func testBeauty_P2_ListItems() {
        ensureBeautyPanel()
        shot("02_列表_初始屏")
        dumpCells("列表_初始屏")
        for i in 1...5 {
            swipeCellsLeft(1)
            sleep(1)
            shot("03_列表_左滑第\(i)次")
            dumpCells("列表_左滑第\(i)次")
        }
        // 再一路滑回最左
        for i in 1...6 {
            swipeCellsRight(1)
            usleep(600_000)
        }
        sleep(1)
        shot("04_列表_滑回最左")
        dumpCells("列表_滑回最左")
    }

    // MARK: - P99 收尾：关闭美颜面板并尝试回抖音首页（不动其它状态）

    func testBeauty_P99_LeaveToHome() {
        douyin.activate()
        sleep(1)
        shot("99_收尾_当前")
        let closePanel = douyin.buttons["关闭面板"].firstMatch
        print("[DY] P99 关闭面板 exists=\(closePanel.exists) hittable=\(closePanel.exists && closePanel.isHittable)")
        if closePanel.exists && closePanel.isHittable { closePanel.tap(); sleep(1) }
        shot("99_收尾_关面板后")
        let close = douyin.buttons["关闭"].firstMatch
        print("[DY] P99 关闭(返回) exists=\(close.exists) frame=\(close.exists ? "\(close.frame)" : "-")")
        if close.exists && close.isHittable { close.tap(); sleep(2) }
        shot("99_收尾_点关闭后")
        dumpControls("收尾")
        print("[DY] P99 slider=\(readSlider())")
    }
}
