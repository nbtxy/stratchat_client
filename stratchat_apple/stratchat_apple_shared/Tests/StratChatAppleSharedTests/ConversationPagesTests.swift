import Foundation
import Testing
@testable import StratChatAppleShared

private func message(_ id: String, _ seq: Int64) -> ChatMessageItem {
    ChatMessageItem(seq: seq, message_id: "m\(seq)", client_msg_id: "c\(seq)",
                    conversation_id: id, sender_id: "me", sender_type: "user",
                    type: "text", content: "message", metadata_json: nil,
                    created_at: seq, delivery_state: "sent")
}

@MainActor private func waitFor(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while ContinuousClock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}

@MainActor @Test func localPageLoadsOffMainThenReopensImmediately() async throws {
    let pages = ConversationPages()
    let first = message("a", 1)
    pages.select("a", latest: 1) {
        #expect(!Thread.isMainThread)
        return [first]
    }
    try await waitFor { pages.preview == [first] }
    pages.select("", latest: nil) { Issue.record("closing must not read"); return [] }
    #expect(pages.preview == nil)
    pages.select("a", latest: 1) { Issue.record("unexpected second disk read"); return [] }
    #expect(pages.preview == [first])
    let second = message("a", 2)
    pages.select("a", latest: 2) { [first, second] }
    #expect(pages.preview == [first])
    try await waitFor { pages.preview == [first, second] }
    pages.receive([first, second], in: "a")
    #expect(pages.preview == nil)
}

@MainActor @Test func memoryPagesBoundTailAndEvictLeastRecentlyUsed() {
    let pages = ConversationPages(capacity: 2)
    pages.receive((1...80).map { message("a", Int64($0)) }, in: "a")
    pages.receive([message("b", 1)], in: "b")
    pages.select("a", latest: 80) { [] }
    #expect(pages.preview?.count == 50)
    #expect(pages.preview?.first?.seq == 31)
    pages.receive([message("c", 1)], in: "c")
    pages.select("b", latest: 1) { [] }
    #expect(pages.preview == nil)
    pages.select("a", latest: 80) { [] }
    #expect(pages.preview?.last?.seq == 80)
    pages.clear()
    pages.select("a", latest: 80) { [] }
    #expect(pages.preview == nil)
    let small = ConversationPages(byteLimit: 300)
    small.receive([message("a", 1), message("a", 2)], in: "a")
    small.select("a", latest: 2) { [] }
    #expect(small.preview == nil)
}

@MainActor @Test func lateReadsCannotReplaceNewerSnapshotsOrAnotherChat() async throws {
    for action in ["switch", "snapshot", "logout"] {
        let pages = ConversationPages()
        let start = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        pages.select("a", latest: 1) {
            start.signal()
            _ = release.wait(timeout: .now() + 3)
            done.signal()
            return [message("a", 1)]
        }
        try await waitFor { start.wait(timeout: .now()) == .success }
        switch action {
        case "switch":
            pages.receive([message("b", 1)], in: "b")
            pages.select("b", latest: 1) { [] }
        case "snapshot":
            pages.receive([message("a", 2)], in: "a")
        default:
            pages.clear()
        }
        release.signal()
        try await waitFor { done.wait(timeout: .now()) == .success }
        await Task.yield()
        if action == "switch" {
            #expect(pages.preview == [message("b", 1)])
        } else {
            #expect(pages.preview == nil)
            pages.select("a", latest: 2) { [] }
            if action == "snapshot" { #expect(pages.preview == [message("a", 2)]) }
            else { #expect(pages.preview == nil) }
        }
    }
}
