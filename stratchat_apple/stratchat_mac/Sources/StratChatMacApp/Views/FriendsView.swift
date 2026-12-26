import AppKit
import StratChatAppleShared
import SwiftUI

public struct FriendsView: View {
  @Bindable var store: StratChatStore
  @State private var model: ContactsViewModel
  @Environment(Router.self) private var router
  @State private var blocking: UserProfile?
  public init(store: StratChatStore) {
    self.store = store
    _model = State(initialValue: ContactsViewModel(store))
  }

  public var body: some View {
    List {
      Section(tr("ui.addFriend")) {
        HStack {
          TextField(tr("ui.enterYourFriendsFullEmailAddress2"), text: Binding(get: { store.friendQuery }, set: { store.friendQuery = $0; model.clear() }))
            .autocorrectionDisabled()

            .onSubmit(search)
          Button(tr("ui.search"), action: search).buttonStyle(.bordered)
            .disabled(!store.friendQuery.contains("@"))
          Button {
            router.present(.scan)
          } label: {
            Image(systemName: "qrcode.viewfinder")
          }
          .buttonStyle(.borderless).accessibilityLabel(tr("ui.scanQrCode"))
        }
        ForEach(model.results, id: \.user_id) { user in
          HStack {
            Text(user.label)
            Spacer()
            Button(tr("ui.sendRequest")) {
              model.invite(user)
            }.buttonStyle(.bordered)
          }
        }
      }
      if !model.friends.incoming.isEmpty {
        Section(tr("ui.friendRequests")) {
          ForEach(model.friends.incoming) { item in
            HStack {
              VStack(alignment: .leading) {
                Text(item.user.label)
                if let email = item.user.email { Text(email).font(.caption).foregroundStyle(.secondary) }
                if let note = item.note { Text(note).font(.caption) }
              }
              Spacer()
              Button(tr("ui.decline"), role: .destructive) {
                model.reject(item.id)
              }
              .buttonStyle(.borderless)
              Button(tr("ui.accept")) { model.accept(item.id) }.buttonStyle(
                .borderedProminent)
            }
          }
        }
      }
      Section(tr("ui.friendsArg", String(describing: model.friends.friends.count))) {
        ForEach(model.friends.friends) { item in
          Button {
            model.message(item.user)
          } label: {
            HStack {
              Avatar(name: item.user.label, size: 38, url: store.avatarURL(item.user.avatar_url))
              VStack(alignment: .leading) {
                Text(item.user.label).font(.headline)
                Text(item.user.email ?? "").font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "message").foregroundStyle(.blue)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain).contextMenu {
            Button(tr("ui.block"), role: .destructive) { blocking = item.user }
          }
        }
      }
      if !model.friends.outgoing.isEmpty {
        Section(tr("ui.sentRequests")) {
          ForEach(model.friends.outgoing) { item in
            HStack {
              Text(item.user.label)
              Spacer()
              Button(tr("ui.withdraw")) {
                model.remove(item.user.user_id)
              }
            }
          }
        }
      }
      if let blocked = model.friends.blocked, !blocked.isEmpty {
        Section(tr("ui.blockedUsers")) {
          ForEach(blocked) { item in
            HStack {
              Text(item.user.label)
              Spacer()
              Button(tr("ui.unblock")) {
                model.remove(item.user.user_id)
              }
            }
          }
        }
      }
    }.navigationTitle(tr("ui.contacts")).refreshable { store.refreshAll() }
      .toolbar { Button(tr("ui.newGroup"), systemImage: "person.2.badge.plus") { router.present(.group(conversationID: nil)) } }
      .onAppear { if store.friendQuery.count >= 2 { search() } }
      .onChange(of: router.sheet) { old, route in
        if old == .scan && route == nil && store.friendQuery.contains("@") { search() }
      }
      .confirmationDialog(
        tr("ui.blockThisFriend"),
        isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } }),
        presenting: blocking
      ) { user in
        Button(tr("ui.blockArg", user.label), role: .destructive) {
          model.block(user.user_id)
        }
      }
  }
  private func search() { model.search(store.friendQuery) }
}
