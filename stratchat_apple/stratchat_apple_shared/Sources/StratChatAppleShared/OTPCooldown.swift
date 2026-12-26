import Foundation

public struct OTPCooldown {
    private var deadlines: [String: Date] = [:]
    private var lastSent: String?
    var active: Bool { !deadlines.isEmpty }

    private func key(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    mutating func start(_ email: String, seconds: Int, now: Date = Date()) {
        lastSent = key(email)
        deadlines[key(email)] = now.addingTimeInterval(TimeInterval(seconds))
    }

    mutating func refresh(now: Date = Date()) {
        deadlines = deadlines.filter { $0.value > now }
    }

    public func remaining(_ email: String, now: Date = Date()) -> Int {
        guard let end = deadlines[key(email)] else { return 0 }
        return max(0, Int(ceil(end.timeIntervalSince(now))))
    }

    public func title(_ email: String, sending: Bool, resend: Bool = false) -> String {
        if sending { return tr("ui.sending") }
        let seconds = remaining(email)
        if seconds > 0 { return tr("ui.resendArgS", String(seconds)) }
        return tr(resend || lastSent == key(email) ? "重新获取" : "获取验证码")
    }
}
