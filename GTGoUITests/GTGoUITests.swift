import XCTest

final class GTGoUITests: XCTestCase {
    private let deviceUDID = "663F2F18-FCC4-4AD8-89E9-A87AB01571C9"
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(screen: String) {
        app.launchEnvironment["GT_DEMO_SCREEN"] = screen
        app.launch()
    }

    private func elements(_ prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    private func attach(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func shareCount() -> Int? {
        let bar = app.buttons["shareBar"]
        guard bar.waitForExistence(timeout: 10) else { return nil }
        let label = bar.label
        guard let range = label.range(of: "分享 ") else { return nil }
        let rest = label[range.upperBound...]
        let digits = rest.prefix { $0.isNumber }
        return Int(digits)
    }

    func testGalleryDragSelectsRange() throws {
        launch(screen: "gallery")
        let tiles = elements("tile-")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        sleep(2)
        let first = tiles.element(boundBy: 0)
        let third = tiles.element(boundBy: 2)
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        first.press(forDuration: 0.2, thenDragTo: third, withVelocity: 200, thenHoldForDuration: 0.2)
        XCTAssertEqual(shareCount(), 3, "horizontal drag selects the row range")
        let seventh = tiles.element(boundBy: 6)
        first.press(forDuration: 0.2, thenDragTo: seventh, withVelocity: 200, thenHoldForDuration: 0.2)
        XCTAssertEqual(shareCount(), 3, "vertical drag scrolls, does not select")
    }

    func testListScrollsThenDragSelects() throws {
        launch(screen: "attachments")
        let rows = elements("row-")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        sleep(1)
        let r0 = rows.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let r4 = rows.element(boundBy: 4).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        r0.press(forDuration: 0.2, thenDragTo: r4, withVelocity: 200, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertEqual(shareCount(), 5)
        let beforeEdge = rows.firstMatch.identifier
        let mid = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.6))
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.99))
        mid.press(forDuration: 0.1, thenDragTo: edge, withVelocity: 150, thenHoldForDuration: 0.1)
        sleep(1)
        XCTAssertNotEqual(rows.firstMatch.identifier, beforeEdge, "edge hold should auto-scroll")
    }

    func testSearchSelection() throws {
        launch(screen: "search")
        app.buttons["所有文件"].tap()
        let rows = elements("srow-")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        app.buttons["选择"].tap()
        rows.element(boundBy: 0).tap()
        sleep(1)
        XCTAssertEqual(shareCount(), 1)
        let r1 = rows.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        let r2 = rows.element(boundBy: 2).coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5))
        r1.press(forDuration: 0.2, thenDragTo: r2, withVelocity: 200, thenHoldForDuration: 0.2)
        sleep(1)
        XCTAssertEqual(shareCount(), 3)
    }

    func testSideloadLoginSheetStaysOpenOnFirstTap() throws {
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_OPEN_SIDELOAD_SETTINGS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载设置"].waitForExistence(timeout: 20))
        let login = app.buttons["登录 Apple ID"]
        XCTAssertTrue(login.waitForExistence(timeout: 5))
        login.tap()
        sleep(2)
        XCTAssertTrue(app.navigationBars["登录 Apple ID"].exists, "登录 Apple ID 抽屉首次点击即应保持打开")
        attach("loginSheet")
    }

    func testShareSheetStaysOpenOnFirstTap() throws {
        app.launch()
        let process = app.buttons["流程附件"]
        XCTAssertTrue(process.waitForExistence(timeout: 15))
        process.tap()
        let activity = app.descendants(matching: .any).matching(identifier: "ActivityListView").firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 10), "首次点击分享应弹出系统分享面板")
        sleep(2)
        XCTAssertTrue(activity.exists, "分享面板首次打开后应保持显示")
        attach("shareSheet")
    }

    func testLoginRequestReachesGSAAccountCheck() throws {
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_OPEN_SIDELOAD_SETTINGS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载设置"].waitForExistence(timeout: 20))
        app.buttons["登录 Apple ID"].tap()
        XCTAssertTrue(app.navigationBars["登录 Apple ID"].waitForExistence(timeout: 5))
        let idField = app.textFields["Apple ID"]
        XCTAssertTrue(idField.waitForExistence(timeout: 5))
        idField.tap()
        idField.typeText("gtgo.fake.account@example.com")
        let passwordField = app.secureTextFields["密码"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText("wrong-password-123")
        app.buttons["登录"].tap()
        let error = app.staticTexts.matching(NSPredicate(
            format: "label CONTAINS '20970' OR label CONTAINS '登录失败' OR label CONTAINS 'Apple ID 或密码' OR label CONTAINS '无法连接' OR label CONTAINS 'Anisette'"
        )).firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 120), "假账号应在 GSA 校验后返回中文错误提示")
    }

    func testTwoFactorDeliveryMethodPicker() throws {
        app.launchEnvironment["GT_DEMO_SCREEN"] = "sideload"
        app.launchEnvironment["GT_SHOW_SIDELOAD_2FA_METHOD"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["双重认证"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["发送到受信任设备"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["短信 +86 138••••0000"].exists)
        XCTAssertTrue(app.buttons["语音电话 +86 138••••0000"].exists)
        XCTAssertFalse(app.buttons["短信 +86 139••••1111"].exists, "仅语音号码不应显示短信选项")
        XCTAssertTrue(app.buttons["语音电话 +86 139••••1111"].exists)
        attach("twoFactorMethods")
    }

    func testShortcutMenuOffersAppList() throws {
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_SHORTCUT_MENU"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["应用快捷菜单"].waitForExistence(timeout: 20))
        for _ in 0..<4 where !app.staticTexts["应用列表"].exists {
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["应用列表"].waitForExistence(timeout: 5), "应用快捷菜单应提供「应用列表」")
        attach("shortcutAppList")
    }

    func testOpenSubAppsListFromAnyTab() throws {
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://subapps"
        app.launch()
        XCTAssertTrue(app.navigationBars["子应用"].waitForExistence(timeout: 25), "应用列表快捷入口应强制打开子应用列表")
        attach("appListSheet")
    }

    func testAppListShortcutOpensSideloadAndShowsInstalledApps() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://applist"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载"].waitForExistence(timeout: 35), "应用列表快捷入口应强制进入侧载页")
        XCTAssertTrue(app.staticTexts["示例应用"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["已安装示例"].waitForExistence(timeout: 8), "已安装的当前账号侧载应用应出现在独立应用列表")
        let expiry = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '剩余 5 天'")).firstMatch
        XCTAssertTrue(expiry.waitForExistence(timeout: 5), "已安装应用应显示有效期倒计时")
        attach("appListOpensSideload")
    }

    func testAccountAppsShowsExpiryCountdown() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://applist"
        app.launchEnvironment["GT_SHOW_ACCOUNT_APPS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["账户应用"].waitForExistence(timeout: 35))
        let countdown = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '剩余 7 天' OR label CONTAINS '剩余 4 天'")).firstMatch
        XCTAssertTrue(countdown.waitForExistence(timeout: 8), "账户应用应显示描述文件有效期倒计时")
        attach("accountAppExpiry")
    }

    func testSubAppsDirectActionsAndDefaultWindowMode() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_SUBAPPS_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://applist"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载"].waitForExistence(timeout: 35))
        XCTAssertTrue(app.staticTexts["点按：窗口模式启动"].firstMatch.waitForExistence(timeout: 8), "子应用默认应以窗口模式启动")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS '管理子应用'")).firstMatch.exists,
                       "管理子应用入口应移除，操作直接放在子应用行")
        attach("subAppsDirectDefaultWindow")
    }

    func testSubAppCompatibilitySheet() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_SUBAPPS_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://applist"
        app.launchEnvironment["GT_SHOW_SUBAPP_COMPAT"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载"].waitForExistence(timeout: 35))
        XCTAssertTrue(app.navigationBars["兼容性防护"].waitForExistence(timeout: 20), "应弹出子应用兼容性防护设置")
        let spoof = app.switches["伪装 SDK 版本"]
        let hide = app.switches["隐藏注入痕迹"]
        let hostBundle = app.switches["使用宿主 Bundle ID"]
        let noInject = app.switches["不注入 TweakLoader"]
        XCTAssertTrue(spoof.waitForExistence(timeout: 5))
        XCTAssertTrue(hide.exists)
        XCTAssertTrue(hostBundle.exists)
        XCTAssertTrue(noInject.exists)
        XCTAssertEqual(spoof.value as? String, "1", "SDK 伪装应默认开启")
        XCTAssertEqual(hide.value as? String, "1", "隐藏注入痕迹应默认开启")
        XCTAssertEqual(hostBundle.value as? String, "0", "宿主 Bundle ID 默认关闭")
        XCTAssertEqual(noInject.value as? String, "0", "不注入 TweakLoader 默认关闭")
        attach("subAppCompatibilitySheet")
    }

    func testSubAppShortcutOpensSafariProfileInstaller() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_SUBAPPS_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_DEBUG_OPEN_URL"] = "gtgo://applist"
        app.launchEnvironment["GT_SHOW_SUBAPP_SHORTCUT"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载"].waitForExistence(timeout: 35))
        let alert = app.alerts["添加到主屏幕"]
        XCTAssertTrue(alert.waitForExistence(timeout: 20))
        attach("subAppShortcutModeChooser")
        alert.buttons["窗口模式"].tap()
        let allow = app.buttons["允许"]
        XCTAssertTrue(allow.waitForExistence(timeout: 45), "应弹出系统配置描述文件下载允许提示")
        attach("subAppShortcutSafariProfilePrompt")
        allow.tap()
        let downloaded = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS '已下载' OR label CONTAINS '描述文件' OR label CONTAINS '设置' OR label CONTAINS '关闭'")
        ).firstMatch
        XCTAssertTrue(downloaded.waitForExistence(timeout: 15), "允许后应完成描述文件下载并提示前往设置安装")
        attach("subAppShortcutSafariProfileDownloaded")
    }

    func testSideloadSettingsNewOptionsAndAccountOrder() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "settings"
        app.launchEnvironment["GT_OPEN_SIDELOAD_SETTINGS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["侧载设置"].waitForExistence(timeout: 25))
        let importCert = app.descendants(matching: .any).matching(NSPredicate(format: "label == '导入证书 P12'")).firstMatch
        let logout = app.descendants(matching: .any).matching(NSPredicate(format: "label == '退出当前账号'")).firstMatch
        XCTAssertTrue(importCert.waitForExistence(timeout: 5))
        XCTAssertTrue(logout.waitForExistence(timeout: 5))
        XCTAssertLessThan(importCert.frame.minY, logout.frame.minY, "导入证书应位于退出账号之前")
        attach("sideloadSettingsAccountOrder")
        for _ in 0..<3 where !app.staticTexts["安装时确认包名"].exists {
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["默认启动方式"].waitForExistence(timeout: 5), "应提供子应用默认启动方式设置")
        XCTAssertTrue(app.switches["安装时确认包名"].waitForExistence(timeout: 5) || app.staticTexts["安装时确认包名"].exists,
                      "应提供安装时确认包名开关")
        attach("sideloadSettingsNewOptions")
    }

    func testInstalledAppsSelectionControls() throws {
        app.launchEnvironment["GT_SIDELOAD_DEMO"] = "1"
        app.launchEnvironment["GT_DEMO_SCREEN"] = "sideload"
        app.launchEnvironment["GT_SHOW_INSTALLED_APPS"] = "1"
        app.launch()
        XCTAssertTrue(app.navigationBars["本机应用"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["示例应用"].waitForExistence(timeout: 5))
        attach("appsOwnership")
        app.swipeUp()
        sleep(1)
        attach("appsOwnershipBottom")
        app.swipeDown()
        sleep(1)
        let select = app.buttons["选择"]
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        // 应用界面：长按选择按钮弹出 全选/反选/全不选
        select.press(forDuration: 1.2)
        let selectAll = app.descendants(matching: .any).matching(NSPredicate(format: "label == '全选'")).firstMatch
        XCTAssertTrue(selectAll.waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '反选'")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '全不选'")).firstMatch.exists)
        attach("selectionMenu")
        selectAll.tap()
        XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 3), "选择后左上角应变为取消")
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 3))

        // 缓存清理：不再有 全选/全不选 按钮框，改为左上角选择按钮
        let cacheSegment = app.buttons["缓存清理"]
        XCTAssertTrue(cacheSegment.waitForExistence(timeout: 5))
        cacheSegment.tap()
        let cacheSelect = app.buttons["选择"]
        XCTAssertTrue(cacheSelect.waitForExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label == '全不选'")).firstMatch.exists,
                       "未长按时不应出现全选/全不选按钮")
        attach("cacheSelection")
        cacheSelect.press(forDuration: 1.2)
        XCTAssertTrue(selectAll.waitForExistence(timeout: 3))
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label == '反选'")).firstMatch.exists)
        selectAll.tap()
        XCTAssertTrue(app.buttons["取消"].waitForExistence(timeout: 3))
        attach("cacheSelectionAll")
    }

    func testPreviewDragDismissAndInfo() throws {
        launch(screen: "gallery")
        let tiles = elements("tile-")
        XCTAssertTrue(tiles.firstMatch.waitForExistence(timeout: 10))
        tiles.firstMatch.tap()
        let img = app.images["previewImage"]
        XCTAssertTrue(img.waitForExistence(timeout: 5))
        sleep(1)
        img.swipeDown()
        XCTAssertTrue(app.buttons["选择"].waitForExistence(timeout: 5), "drag down dismisses preview")
        tiles.firstMatch.tap()
        XCTAssertTrue(app.images["previewImage"].waitForExistence(timeout: 5))
        sleep(1)
        app.images["previewImage"].swipeUp()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), "drag up shows info sheet")
    }
}
