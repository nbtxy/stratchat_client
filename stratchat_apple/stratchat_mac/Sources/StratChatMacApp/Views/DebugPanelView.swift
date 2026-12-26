import StratChatAppleShared

#if DEBUG
  import SwiftUI

  public struct DebugPanelView: View {
    @Bindable private var store: StratChatStore
    private let productionURL: String
    private let localURL: String
    private let localLabel: String
    private let close: () -> Void

    @State private var showingCustomAlert = false
    @State private var customInput = ""
    @State private var invalidMessage: String?

    public init(
      store: StratChatStore,
      productionURL: String,
      localURL: String,
      localLabel: String = tr("ui.localServer"),
      close: @escaping () -> Void
    ) {
      self.close = close
      self.store = store
      self.productionURL = productionURL
      self.localURL = localURL
      self.localLabel = localLabel
    }

    public var body: some View {
      NavigationStack {
        contentList
          .navigationTitle(tr("ui.debugPanel"))

          .sheetClose(action: close)
          .alert(tr("ui.customServerUrl"), isPresented: $showingCustomAlert) {
            TextField("http://192.168.x.x:5173", text: $customInput)

              .autocorrectionDisabled()
            Button(tr("ui.cancel"), role: .cancel) {}
            Button(tr("ui.apply")) {
              apply(customInput)
            }
          } message: {
            Text(tr("ui.switchingServersSignsYouOutSign"))
          }
          .alert(
            tr("ui.invalidServerUrl"),
            isPresented: Binding(
              get: { invalidMessage != nil },
              set: { if !$0 { invalidMessage = nil } }
            )
          ) {
            Button(tr("ui.ok2"), role: .cancel) {}
          } message: {
            Text(invalidMessage ?? "")
          }
      }

      .frame(minWidth: 440, minHeight: 380)

    }

    @ViewBuilder
    private var contentList: some View {
      Form {
        Section(tr("ui.currentServer")) {
          VStack(alignment: .leading, spacing: 4) {
            Text(store.apiBaseURL)
              .font(.system(size: 13, design: .monospaced))
              .textSelection(.enabled)
            Text(store.isDefaultServerURL ? tr("ui.default") : tr("ui.custom"))
              .font(.caption)
              .foregroundStyle(.secondary)
          }
          .padding(.vertical, 2)
        }

        Section(tr("ui.switchServer")) {
          serverOptionRow(title: tr("ui.productionServer"), url: productionURL)
          serverOptionRow(title: localLabel, url: localURL)

          Button {
            customInput = store.apiBaseURL
            showingCustomAlert = true
          } label: {
            HStack {
              Label(tr("ui.customUrl"), systemImage: "link")
              Spacer()
              Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
          }

          .buttonStyle(.plain)

        }

        Section(tr("ui.tools")) {
          Button {
            store.resetServerURL()
          } label: {
            HStack {
              Label(tr("ui.restoreDefaultServer"), systemImage: "arrow.counterclockwise")
              Spacer()
            }
            .contentShape(Rectangle())
          }

          .buttonStyle(.plain)

        }
      }

      .formStyle(.grouped)

    }

    private func serverOptionRow(title: String, url: String) -> some View {
      Button {
        apply(url)
      } label: {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .foregroundStyle(.primary)
            Text(url)
              .font(.caption.monospaced())
              .foregroundStyle(.secondary)
          }
          Spacer()
          if store.apiBaseURL == url {
            Image(systemName: "checkmark")
              .foregroundStyle(.tint)
          }
        }
        .contentShape(Rectangle())
      }

      .buttonStyle(.plain)

    }

    private func apply(_ raw: String) {
      let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      guard
        let url = URL(string: trimmed),
        let scheme = url.scheme?.lowercased(),
        ["http", "https"].contains(scheme),
        let host = url.host, !host.isEmpty
      else {
        invalidMessage = trimmed
        return
      }
      store.switchServerURL(trimmed)
    }
  }
#endif
