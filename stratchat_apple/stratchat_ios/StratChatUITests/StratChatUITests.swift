import AVFoundation
import XCTest

// Run on a clean simulator with an isolated local Worker on port 8795 (DEV_EXPOSE_OTP=1).
final class StratChatUITests: XCTestCase {
    @MainActor private func enter(_ app: XCUIApplication, _ name: String, _ value: String) {
        let field = app.textFields[name]
        XCTAssertTrue(field.waitForExistence(timeout: 8), name)
        field.tap()
        field.typeText(value)
    }

    @MainActor private func launchNewAccount() -> (XCUIApplication, String) {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-stratchat_api_base_url", "http://127.0.0.1:8795", "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if system.alerts.firstMatch.waitForExistence(timeout: 3) {
            system.alerts.firstMatch.buttons.firstMatch.tap()
        }
        let localPart = "ui" + UUID().uuidString.prefix(8).lowercased()
        enter(app, "邮箱地址", localPart + "@example.com")
        app.buttons["获取验证码"].tap()
        let hint = app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH %@", "本地验证码")).firstMatch
        XCTAssertTrue(hint.waitForExistence(timeout: 8))
        enter(app, "6 位验证码", String(hint.label.suffix(6)))
        app.buttons["登录"].tap()
        enter(app, "昵称","UIKit")
        XCTAssertFalse(app.textFields["用户名"].exists)
        XCTAssertTrue(app.staticTexts[localPart + "@example.com"].exists)
        app.buttons["保存并进入"].tap()
        return (app, localPart)
    }

    @MainActor private func checkRequestsSpacing(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["好友申请"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
        // Reused cells can be invalidated between live queries. Measure both frames in one snapshot.
        guard let tree = try? app.snapshot() else { return XCTFail("Missing workspace snapshot") }
        var requestFrame: CGRect?
        var searchFrame: CGRect?
        func measure(_ node: XCUIElementSnapshot, cell: CGRect? = nil) {
            if node.elementType == .searchField && node.label == "搜索联系人" { searchFrame = node.frame }
            if node.elementType == .staticText && node.label == "好友申请" { requestFrame = cell }
            for child in node.children {
                measure(child, cell: node.elementType == .cell ? node.frame : cell)
            }
        }
        measure(tree)
        guard let requestFrame, let searchFrame, !requestFrame.isEmpty, !searchFrame.isEmpty
        else { return XCTFail("Missing requests row or contact search field") }
        let gap = requestFrame.minY - searchFrame.maxY
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThanOrEqual(gap, 18)
    }

    @MainActor func testWorkspaceNavigation() {
        let (app, _) = launchNewAccount()
        let tabs = app.tabBars.firstMatch
        func checkInbox() {
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            XCTAssertLessThan(search.frame.maxY, tabs.frame.minY)
            XCTAssertTrue(tabs.buttons["我的"].isHittable)
            XCTAssertTrue(app.buttons["新建会话"].exists)
        }
        func checkDetailAndReturn(to tab: String) {
            XCTAssertTrue(tabs.waitForNonExistence(timeout: 5))
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(tabs.buttons[tab].waitForExistence(timeout: 5))
            XCTAssertTrue(tabs.buttons[tab].isSelected)
        }

        XCTAssertTrue(tabs.buttons["联系人"].waitForExistence(timeout: 10))
        checkInbox()
        let inboxSearch = app.searchFields.firstMatch.frame
        tabs.buttons["联系人"].tap()
        let contactsSearch = app.searchFields.firstMatch
        XCTAssertTrue(contactsSearch.waitForExistence(timeout: 5))
        XCTAssertEqual(contactsSearch.frame.minY, inboxSearch.minY, accuracy: 1)
        XCTAssertEqual(contactsSearch.frame.width, inboxSearch.width, accuracy: 1)
        checkRequestsSpacing(app)
        XCTAssertFalse(app.buttons["发起群聊"].exists)
        app.navigationBars.buttons["添加好友"].tap()
        XCTAssertTrue(app.buttons["扫描二维码"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        checkDetailAndReturn(to: "联系人")

        tabs.buttons["消息"].tap()
        app.buttons["新建会话"].tap()
        app.buttons["发起群聊"].tap()
        enter(app, "群聊名称", "Navigation")
        app.buttons["创建"].tap()
        let composer = app.textViews["输入消息"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10))
        composer.tap()
        composer.typeText("Delivery check")
        app.buttons["发送"].tap()
        let messages = app.staticTexts.matching(identifier: "Delivery check")
        XCTAssertTrue(messages.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["发送中…"].waitForNonExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["发送失败，点击重试"].exists)
        XCTAssertEqual(messages.count, 1)
        checkDetailAndReturn(to: "消息")
        XCTAssertTrue(app.staticTexts["Navigation"].firstMatch.waitForExistence(timeout: 5))
        let filter = app.searchFields.firstMatch
        let inboxTop = app.cells.containing(.staticText, identifier: "Navigation").firstMatch.frame.minY
        let inboxGap = inboxTop - app.navigationBars.firstMatch.frame.maxY
        filter.tap()
        filter.typeText("Navi")
        app.staticTexts["Navigation"].firstMatch.tap()
        XCTAssertTrue(app.textViews["输入消息"].waitForExistence(timeout: 10))
        checkDetailAndReturn(to: "消息")
        tabs.buttons["我的"].tap()
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        let profileTop = app.cells.containing(.staticText, identifier: "UIKit").firstMatch.frame.minY
        let profileGap = profileTop - app.navigationBars.firstMatch.frame.maxY
        XCTAssertEqual(profileGap, inboxGap, accuracy: 1)
        app.staticTexts["我的二维码（含邮箱）"].tap()
        checkDetailAndReturn(to: "我的")
        app.staticTexts["UIKit"].tap()
        checkDetailAndReturn(to: "我的")
        tabs.buttons["消息"].tap()
        checkInbox()
        tabs.buttons["我的"].tap()
        app.staticTexts["退出登录"].tap()
        app.alerts.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["邮箱地址"].waitForExistence(timeout: 8))
    }

    @MainActor func testColdChatShowsStoredMessages() {
        let (app, _) = launchNewAccount()
        XCTAssertTrue(app.buttons["新建会话"].waitForExistence(timeout: 10))
        app.buttons["新建会话"].tap()
        app.buttons["发起群聊"].tap()
        enter(app, "群聊名称", "Cold cache")
        app.buttons["创建"].tap()
        let input = app.textViews["输入消息"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("Stored before restart")
        app.buttons["发送"].tap()
        XCTAssertTrue(app.staticTexts["Stored before restart"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        let group = app.staticTexts["Cold cache"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 6))
        group.tap()
        XCTAssertTrue(input.waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["Stored before restart"].waitForExistence(timeout: 3))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["我的"].tap()
        app.staticTexts["退出登录"].tap()
        app.alerts.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["邮箱地址"].waitForExistence(timeout: 20))
    }

    @MainActor func testLoginGroupMessageAndLogout() throws {
        let (app, localPart) = launchNewAccount()
        continueAfterFailure = false
        XCTAssertTrue(app.buttons["新建会话"].waitForExistence(timeout: 10))
        app.buttons["新建会话"].tap()
        app.buttons["发起群聊"].tap()
        enter(app, "群聊名称","Test group")
        app.buttons["创建"].tap()
        let input = app.textViews["输入消息"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("Message from UIKit")
        app.buttons["发送"].tap()
        let message = app.staticTexts["Message from UIKit"]
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.doubleTap()
        let close = app.buttons["关闭预览"]
        XCTAssertTrue(close.waitForExistence(timeout: 4))
        close.tap()
        XCTAssertTrue(message.waitForExistence(timeout: 4))
        let reply = app.descendants(matching: .any).matching(identifier: "引用回复").firstMatch
        let ownAvatar = app.images["我的头像"].firstMatch
        XCTAssertTrue(ownAvatar.waitForExistence(timeout: 4))
        XCTAssertGreaterThan(ownAvatar.frame.minX, message.frame.maxX)
        ownAvatar.press(forDuration: 0.8)
        XCTAssertFalse(reply.exists)
        let blank = app.cells.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.4))
        blank.press(forDuration: 0.8)
        XCTAssertFalse(reply.exists)

        input.tap()
        input.typeText("draft")
        let keyboardWasVisible = app.keyboards.firstMatch.exists
        message.press(forDuration: 0.8)
        XCTAssertTrue(reply.waitForExistence(timeout: 3))
        XCTAssertEqual(app.keyboards.firstMatch.exists, keyboardWasVisible)
        XCTAssertGreaterThanOrEqual(reply.frame.minY - message.frame.maxY, 26)
        let topMenu = XCTAttachment(screenshot: app.screenshot())
        topMenu.name = "Menu below first message"
        topMenu.lifetime = .keepAlways
        add(topMenu)
        app.descendants(matching: .any).matching(identifier: "复制").firstMatch.tap()
        input.typeText(" continued")
        XCTAssertEqual(input.value as? String, "draft continued")
        app.buttons["发送"].tap()
        input.typeText("OK")
        app.buttons["发送"].tap()
        let last = app.staticTexts["OK"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        last.press(forDuration: 0.8)
        XCTAssertTrue(reply.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(last.frame.minY - reply.frame.maxY, 26)
        let bottomMenu = XCTAttachment(screenshot: app.screenshot())
        bottomMenu.name = "Menu above short message"
        bottomMenu.lifetime = .keepAlways
        add(bottomMenu)
        reply.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "引用  OK")).firstMatch.waitForExistence(timeout: 3))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons["我的"].waitForExistence(timeout: 5))
        app.tabBars.buttons["我的"].tap()
        XCTAssertTrue(app.staticTexts["UIKit"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts[localPart + "@example.com"].exists)
        app.staticTexts["UIKit"].tap()
        app.buttons["更换头像"].tap()
        let photo = app.images.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", "照片,", "Photo,")).firstMatch
        func selectPhoto() {
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            // The system picker can expose grid images without a hittable accessibility point.
            let frame = photo.frame
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        }
        selectPhoto()
        let crop = app.scrollViews["头像裁剪框"]
        XCTAssertTrue(crop.waitForExistence(timeout: 8))
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["更换头像"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["移除头像"].exists)
        app.buttons["更换头像"].tap()
        selectPhoto()
        XCTAssertTrue(crop.waitForExistence(timeout: 8))
        crop.doubleTap()
        app.buttons["还原"].tap()
        crop.pinch(withScale: 2, velocity: 2)
        crop.swipeLeft()
        let preview = XCTAttachment(screenshot: app.screenshot())
        preview.name = "Manual avatar crop"
        preview.lifetime = .keepAlways
        add(preview)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["移除头像"].waitForExistence(timeout: 8))
        let result = XCTAttachment(screenshot: app.screenshot())
        result.name = "Cropped avatar"
        result.lifetime = .keepAlways
        add(result)
        enter(app, "昵称", "Edit")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["UIKitEdit"].waitForExistence(timeout: 6))
        app.tabBars.buttons["消息"].tap()
        app.staticTexts["Test group"].firstMatch.tap()
        XCTAssertTrue(ownAvatar.waitForExistence(timeout: 5))
        XCTAssertEqual(app.images.matching(identifier: "我的头像").count, 3)
        let updated = XCTAttachment(screenshot: app.screenshot())
        updated.name = "Updated chat avatars"
        updated.lifetime = .keepAlways
        add(updated)
        ownAvatar.tap()
        let previewImage = app.images["图片预览"]
        XCTAssertTrue(previewImage.waitForExistence(timeout: 4))
        previewImage.doubleTap()
        XCTAssertTrue(close.exists)
        close.tap()
        XCTAssertTrue(ownAvatar.waitForExistence(timeout: 4))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["我的"].tap()
        app.staticTexts["UIKitEdit"].tap()
        XCTAssertTrue(app.buttons["移除头像"].waitForExistence(timeout: 5))
        app.buttons["移除头像"].tap()
        app.buttons["保存"].tap()
        XCTAssertTrue(app.staticTexts["UIKitEdit"].waitForExistence(timeout: 5))
        app.staticTexts["退出登录"].tap()
        app.alerts.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["邮箱地址"].waitForExistence(timeout: 8))
    }
}

extension StratChatUITests {
    private static func makeTestMovie() async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? URLError(.cannotCreateFile) }
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 160, 120, kCVPixelFormatType_32BGRA, nil, &buffer)
        let frame = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(frame, [])
        memset(CVPixelBufferGetBaseAddress(frame), 185, CVPixelBufferGetDataSize(frame))
        CVPixelBufferUnlockBaseAddress(frame, [])
        XCTAssertTrue(adaptor.append(frame, withPresentationTime: .zero))
        writer.endSession(atSourceTime: CMTime(seconds: 2, preferredTimescale: 600))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? URLError(.cannotCreateFile) }
        return try Data(contentsOf: url)
    }

    @MainActor func testChatAvatarSides() async throws {
        continueAfterFailure = false
        let base = "http://127.0.0.1:8795"
        let email = "pair" + UUID().uuidString.prefix(8).lowercased() + "@example.com"
        let app = XCUIApplication()
        app.launchArguments = ["-stratchat_api_base_url", base, "-AppleLanguages", "(zh-Hans)"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if system.alerts.firstMatch.waitForExistence(timeout: 3) {
            system.alerts.firstMatch.buttons.firstMatch.tap()
        }
        func type(_ id: String, _ text: String) {
            let field = app.textFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 8))
            field.tap()
            field.typeText(text)
        }
        type("邮箱地址", email)
        app.buttons["获取验证码"].tap()
        let code = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "本地验证码")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        type("6 位验证码", String(code.label.suffix(6)))
        app.buttons["登录"].tap()
        type("昵称", "Alex")
        app.buttons["保存并进入"].tap()
        XCTAssertTrue(app.tabBars.buttons["消息"].waitForExistence(timeout: 10))

        // A second local account sends a real group message through the Worker.
        let peer = TestPeer()
        try await peer.signIn("peer" + email, name: "小林")
        let results = try await peer.call("friends/search?q=" + email, method:"GET")
        let uid = try XCTUnwrap((results["users"] as? [[String:Any]])?.first?["user_id"] as? String)
        let group = try await peer.call("conversations/groups", ["title":"周末安排","member_user_ids":[uid]])
        let cid = try XCTUnwrap(group["conversation_id"] as? String)
        _ = try await peer.call("conversations/" + cid + "/messages", ["client_msg_id":UUID().uuidString, "content":"周末一起去爬山吗？"])
        let title = app.staticTexts["周末安排"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.tap()
        let incoming = app.staticTexts["周末一起去爬山吗？"]
        XCTAssertTrue(incoming.waitForExistence(timeout: 10))
        XCTAssertLessThan(app.images["小林的头像"].frame.maxX, incoming.frame.minX)
        XCTAssertLessThan(app.staticTexts["小林"].frame.maxY, incoming.frame.minY)
        let input = app.textViews["输入消息"]
        input.tap()
        input.typeText("OK")
        app.buttons["发送"].tap()
        let outgoing = app.staticTexts["OK"]
        XCTAssertTrue(outgoing.waitForExistence(timeout: 6))
        XCTAssertGreaterThan(app.images["我的头像"].frame.minX, outgoing.frame.maxX)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Incoming and outgoing avatars"
        shot.lifetime = .keepAlways
        add(shot)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 60)).pngData { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        }
        let preview = try XCTUnwrap(UIImage(data: image)?.jpegData(compressionQuality: 0.6))
        try await peer.sendAttachment(image, name: "test.png", in: cid, thumbnail: preview)
        let picture = app.descendants(matching: .any)["message.image.thumbnail"]
        XCTAssertTrue(picture.waitForExistence(timeout: 8))
        picture.press(forDuration: 0.8)
        XCTAssertTrue(app.buttons["预览"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["复制"].exists)
        app.buttons["预览"].tap()
        let photo = app.images["图片预览"]
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        photo.tap()
        XCTAssertTrue(photo.waitForNonExistence(timeout: 3))
        // Eight seconds of silent 8 kHz mono PCM.
        var wave = Data("RIFF".utf8)
        wave.append(contentsOf: [36, 250, 0, 0])
        wave.append(Data("WAVEfmt ".utf8))
        wave.append(contentsOf: [16,0,0,0, 1,0, 1,0, 64,31,0,0, 64,31,0,0, 1,0, 8,0])
        wave.append(Data("data".utf8))
        wave.append(contentsOf: [0,250,0,0])
        wave.append(Data(repeating: 128, count: 64000))
        try await peer.sendAttachment(wave, name: "test.wav", in: cid, duration: 8)
        let sound = app.buttons["播放语音"].firstMatch
        XCTAssertTrue(sound.waitForExistence(timeout: 8))
        let duration = NSPredicate(format: "value == %@", "8″")
        XCTAssertTrue(app.buttons.matching(duration).firstMatch.waitForExistence(timeout: 8))
        sound.tap()
        let stop = app.buttons["停止播放"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 3))
        // Starting again must survive the previous session's async deactivation.
        sound.tap()
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertTrue(stop.waitForNonExistence(timeout: 12))
        XCTAssertTrue(sound.exists)
        let movie = try await Task.detached(priority: .utility) { try await Self.makeTestMovie() }.value
        try await peer.sendAttachment(movie, name: "test.mov", in: cid, thumbnail: preview, duration: 2)
        let cover = app.descendants(matching: .any)["message.video.cover"]
        XCTAssertTrue(cover.waitForExistence(timeout: 12))
        XCTAssertEqual(cover.label, "播放视频")
        XCTAssertEqual(cover.value as? String, "0:02")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "test.")).firstMatch.exists)
        let media = XCTAttachment(screenshot: app.screenshot())
        media.name = "Media previews"
        media.lifetime = .keepAlways
        add(media)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.tabBars.buttons["我的"].tap()
        app.staticTexts["退出登录"].tap()
        app.alerts.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["邮箱地址"].waitForExistence(timeout: 8))
    }
}

extension StratChatUITests {
    @MainActor func testLanguagePreference() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-stratchat_api_base_url", "http://127.0.0.1:8795",
                               "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if system.alerts.firstMatch.waitForExistence(timeout: 3) {
            system.alerts.firstMatch.buttons.firstMatch.tap()
        }
        func enter(_ id: String, _ text: String) {
            let field = app.textFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 10), id)
            field.tap()
            field.typeText(text)
        }
        func choose(_ option: String, expected: String) {
            let row = app.cells["settings.language"]
            XCTAssertTrue(row.waitForExistence(timeout: 8))
            row.tap()
            let button = app.buttons[option]
            XCTAssertTrue(button.waitForExistence(timeout: 3), option)
            button.tap()
            XCTAssertTrue(app.tabBars.buttons[expected].waitForExistence(timeout: 5), expected)
        }
        enter("Email address", "invalid@")
        app.buttons["Get Code"].tap()
        XCTAssertTrue(app.staticTexts["Enter a valid email address."].waitForExistence(timeout: 5))
        let field = app.textFields["Email address"]
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        enter("Email address", "lang" + UUID().uuidString.prefix(8).lowercased() + "@example.com")
        app.buttons["Get Code"].tap()
        let code = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Test code:")).firstMatch
        XCTAssertTrue(code.waitForExistence(timeout: 8))
        enter("6-digit code", String(code.label.suffix(6)))
        app.buttons["Sign In"].tap()
        enter("Nickname", "Taylor")
        app.buttons["Save and Continue"].tap()
        XCTAssertTrue(app.tabBars.buttons["Me"].waitForExistence(timeout: 8))
        app.tabBars.buttons["Me"].tap()
        choose("繁體中文", expected: "聯絡人")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["聯絡人"].waitForExistence(timeout: 12))
        app.tabBars.buttons["我的"].tap()
        choose("简体中文", expected: "联系人")
        choose("English", expected: "Contacts")
        choose("简体中文", expected: "联系人")
        choose("跟随系统", expected: "Chats")
        app.staticTexts["Sign Out"].tap()
        app.alerts.buttons["Sign Out"].tap()
        XCTAssertTrue(app.textFields["Email address"].waitForExistence(timeout: 8))
        app.terminate()
        app.launchArguments = ["-stratchat_api_base_url", "http://127.0.0.1:8795",
                               "-AppleLanguages", "(zh-Hant-TW)", "-AppleLocale", "zh_TW"]
        app.launch()
        XCTAssertTrue(app.buttons["登入"].waitForExistence(timeout: 8))
    }
}

extension StratChatUITests {
    @MainActor private final class TestPeer {
        private let base = "http://127.0.0.1:8795"
        private var token = ""
        @MainActor func call(_ path: String, _ body: [String: Any]? = nil, method: String = "POST") async throws -> [String: Any] {
            var request = URLRequest(url: URL(string: base + "/api/v1/" + path)!)
            request.httpMethod = method
            if !token.isEmpty { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            if let body {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            XCTAssertTrue((200...299).contains((response as! HTTPURLResponse).statusCode), path)
            return try JSONSerialization.jsonObject(with: data) as! [String: Any]
        }
        func sendAttachment(_ data: Data, name: String, in cid: String,
                            thumbnail: Data? = nil, duration: Int? = nil) async throws {
            func put(_ bytes: Data, _ signed: [String: Any]) async throws {
                let url = try XCTUnwrap(URL(string: signed["url"] as? String ?? ""))
                var request = URLRequest(url: url)
                request.httpMethod = "PUT"
                let (_, response) = try await URLSession.shared.upload(for: request, from: bytes)
                XCTAssertTrue((200...299).contains((response as! HTTPURLResponse).statusCode))
            }
            var body: [String: Any] = ["conversation_id": cid, "name": name, "size": data.count]
            body["thumbnail_size"] = thumbnail?.count
            let info = try await call("media/upload", body)
            try await put(data, info)
            var file: [String: Any] = [
                "key": try XCTUnwrap(info["key"] as? String), "name": name, "size": data.count
            ]
            file["duration"] = duration
            if let thumbnail {
                let signed = try XCTUnwrap(info["thumbnail"] as? [String: Any])
                try await put(thumbnail, signed)
                file["thumbnail"] = ["key": try XCTUnwrap(signed["key"] as? String), "size": thumbnail.count] as [String: Any]
            }
            let meta = try JSONSerialization.data(withJSONObject: file)
            _ = try await call("conversations/" + cid + "/messages", [
                "client_msg_id": UUID().uuidString, "content": name, "type": "media",
                "metadata_json": String(decoding: meta, as: UTF8.self)
            ])
        }
        func signIn(_ peer: String, name: String) async throws {
            let otp = try await call("auth/email/send", ["email":peer])
            let login = try await call("auth/email/verify", ["email":peer, "code":try XCTUnwrap(otp["dev_code"]), "platform":"web"])
            token = try XCTUnwrap(login["access_token"] as? String)
            _ = try await call("auth/profile", ["display_name":name], method:"PATCH")
        }
    }

    @MainActor func testContactDirectory() async throws {
        let (app, localPart) = launchNewAccount()
        let tab = app.tabBars.buttons["联系人"]
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        let peer = TestPeer()
        try await peer.signIn("contact" + localPart + "@example.com", name: "小林")
        _ = try await peer.call("friends/requests", ["email": localPart + "@example.com"])
        tab.tap()
        XCTAssertTrue(app.navigationBars.buttons["添加好友"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars.buttons["扫描二维码"].isHittable)
        XCTAssertFalse(app.buttons["发起群聊"].exists)
        XCTAssertFalse(app.cells.staticTexts["添加好友"].exists)
        XCTAssertFalse(app.cells.staticTexts["群聊"].exists)
        XCTAssertFalse(app.staticTexts["黑名单"].exists)
        checkRequestsSpacing(app)
        #if targetEnvironment(simulator)
        app.navigationBars.buttons["扫描二维码"].tap()
        XCTAssertTrue(app.staticTexts["相机不可用，请输入好友邮箱"].waitForExistence(timeout: 3))
        #endif
        app.staticTexts["好友申请"].tap()
        XCTAssertTrue(app.staticTexts["小林"].waitForExistence(timeout: 10))
        app.staticTexts["小林"].tap()
        app.alerts.buttons["同意"].tap()
        XCTAssertTrue(app.staticTexts["暂无好友申请"].waitForExistence(timeout: 8))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["小林"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["1 位联系人"].exists)
        checkRequestsSpacing(app)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Contact directory"
        shot.lifetime = .keepAlways
        add(shot)
        app.cells.containing(.staticText, identifier: "小林").firstMatch.swipeLeft()
        XCTAssertFalse(app.buttons["拉黑"].exists)
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("unknown@example.com\n")
        XCTAssertTrue(app.staticTexts["没有匹配的联系人"].waitForExistence(timeout: 5))
        XCTAssertTrue(tab.isSelected)
        XCTAssertEqual(app.cells.count, 0)
        search.tap()
        search.buttons.firstMatch.tap()
        search.typeText("xl")
        XCTAssertTrue(app.staticTexts["小林"].exists)
        XCTAssertFalse(app.staticTexts["好友申请"].exists)
        app.staticTexts["小林"].tap()
        XCTAssertTrue(app.textViews["输入消息"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["我的"].tap()
        app.staticTexts["退出登录"].tap()
        app.alerts.buttons["退出登录"].tap()
        XCTAssertTrue(app.textFields["邮箱地址"].waitForExistence(timeout: 8))
    }
}
