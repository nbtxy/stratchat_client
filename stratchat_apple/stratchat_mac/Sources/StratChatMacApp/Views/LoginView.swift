import StratChatAppleShared
import SwiftUI

public struct LoginView: View {
  @Bindable var store: StratChatStore
  @State private var email = ""
  @State private var code = ""
  @State private var otpSent = false

  public init(store: StratChatStore) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 20) {
      Image(systemName: "bubble.left.and.text.bubble.right.fill")
        .font(.system(size: 48))
        .foregroundStyle(.tint)

      Text("StratChat")
        .font(.largeTitle.bold())
      Text(tr("ui.chatWithFriendsOrStartA"))
        .font(.subheadline)
        .foregroundStyle(.secondary)

      VStack(spacing: 12) {
        TextField(tr("ui.enterEmailAddress"), text: $email)
          .textFieldStyle(.roundedBorder)

          .autocorrectionDisabled()
          .disabled(store.isBusy || store.sendingOTP)
          .onChange(of: email) { _, _ in
            otpSent = false
            code = ""
            store.clearError()
          }

        let remaining = store.otpCooldown.remaining(email)
        let showCode = otpSent || remaining > 0
        if showCode {
          TextField(tr("ui.6DigitEmailCode"), text: $code)
            .textFieldStyle(.roundedBorder)

          if let hint = store.devOtpHint {
            Text(tr("ui.testCodeArg", hint))
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
          }

          Button(tr("ui.signIn")) {
            LoginViewModel(store).verify(email: email, code: code)
          }
          .buttonStyle(.borderedProminent)
          .disabled(code.count != 6 || store.isBusy || store.sendingOTP)
        }
        Button(store.otpCooldown.title(email, sending: store.sendingOTP, resend: otpSent)) {
          LoginViewModel(store).sendCode(email) { otpSent = true }
        }
        .buttonStyle(.bordered)
        .disabled(email.trimmed.isEmpty || store.isBusy || store.sendingOTP || remaining > 0)
        .onChange(of: showCode, initial: true) { _, visible in
          if visible { otpSent = true }
        }
      }
      .frame(maxWidth: 340)

      if let err = store.lastError {
        Text(err)
          .font(.footnote)
          .foregroundStyle(.red)
          .multilineTextAlignment(.center)
      }
    }
    .padding(32)
  }
}

public struct ProfileSetupView: View {
  @Bindable var store: StratChatStore
  @State private var displayName = ""

  public init(store: StratChatStore) {
    self.store = store
  }

  public var body: some View {
    VStack(spacing: 16) {
      Text(tr("ui.chooseANickname"))
        .font(.title2.bold())
      Text(store.snapshot.user?.email ?? "")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)

      TextField(tr("ui.nickname2"), text: $displayName)
        .textFieldStyle(.roundedBorder)

      Button(tr("ui.continue")) {
        ProfileViewModel(store).save(displayName)
      }
      .buttonStyle(.borderedProminent)
      .disabled(displayName.trimmed.isEmpty)

      if let err = store.lastError {
        Text(err).font(.footnote).foregroundStyle(.red)
      }
    }
    .frame(maxWidth: 360)
    .padding(32)
  }
}
