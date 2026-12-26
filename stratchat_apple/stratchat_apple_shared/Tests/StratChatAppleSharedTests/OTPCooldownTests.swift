import Foundation
import Testing
@testable import StratChatAppleShared

@Test func cooldownIsPerEmailAndUsesElapsedTime() {
    let now = Date()
    var state = OTPCooldown()
    state.start(" A@example.com ", seconds: 60, now: now)
    #expect(state.remaining("a@example.com", now: now) == 60)
    #expect(state.remaining("b@example.com", now: now) == 0)
    state.start("b@example.com", seconds: 7, now: now)
    #expect(state.remaining("B@example.com", now: now.addingTimeInterval(6.9)) == 1)
    state.refresh(now: now.addingTimeInterval(8))
    #expect(state.remaining("b@example.com", now: now.addingTimeInterval(8)) == 0)
    #expect(state.remaining("a@example.com", now: now.addingTimeInterval(8)) == 52)
    #expect(state.remaining("a@example.com", now: now.addingTimeInterval(60)) == 0)
    state.refresh(now: now.addingTimeInterval(90))
    #expect(!state.active)
}
