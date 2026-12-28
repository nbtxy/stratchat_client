import Kingfisher
import StratChatAppleShared
import SwiftUI

extension Int64 {
  var instant: Date { Date(timeIntervalSince1970: Double(self) / 1000) }
  var chatTime: String {
    if Calendar.current.isDateInToday(instant) {
      return instant.formatted(.dateTime.hour().minute().locale(AppLanguage.locale))
    }
    if Calendar.current.isDateInYesterday(instant) { return tr("ui.yesterday") }
    return instant.formatted(.dateTime.locale(AppLanguage.locale).month(.twoDigits).day(.twoDigits))
  }
}

struct Avatar: View {
  var name: String
  var kind = "user"
  var size: CGFloat = 44
  var url: URL?
  var cornerRadius: CGFloat?
  var previewable = true
  @State private var previewing = false

  private var canPreview: Bool { previewable && kind != "group" && url != nil }

  var body: some View {
    let color: Color = kind == "group" ? .indigo : .blue
    ZStack {
      RoundedRectangle(cornerRadius: cornerRadius ?? size / 2).fill(
        LinearGradient(
          colors: [color.opacity(0.09), color.opacity(0.23)], startPoint: .topLeading,
          endPoint: .bottomTrailing))
      if kind == "group" {
        Image(systemName: "person.2.fill")
      } else {
        Text(String(name.replacingOccurrences(of: "@", with: "").prefix(1)).uppercased())
      }
    }
    .frame(width: size, height: size)
    .overlay {
      if let url, kind != "group" {
        if let cached = ImageCache.default.retrieveImageInMemoryCache(forKey: url.absoluteString) {
          Image(nsImage: cached).resizable().scaledToFill()
        } else {
          KFImage(url)
            .loadDiskFileSynchronously()
            .resizable()
            .scaledToFill()
        }
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius ?? size / 2))
    .font(.system(size: size * 0.43, weight: .semibold))
    .foregroundStyle(color)
    .contentShape(RoundedRectangle(cornerRadius: cornerRadius ?? size / 2))
    .onTapGesture {
      if canPreview { previewing = true }
    }
    .sheet(isPresented: $previewing) {
      if let url {
        AvatarPreviewSheet(url: url, name: name) { previewing = false }
      }
    }
    .accessibilityHidden(!canPreview)
  }
}

private struct AvatarPreviewSheet: View {
  let url: URL
  let name: String
  let close: () -> Void

  var body: some View {
    VStack(spacing: 16) {
      if !name.isEmpty {
        Text(name).font(.headline)
      }
      Group {
        if let cached = ImageCache.default.retrieveImageInMemoryCache(forKey: url.absoluteString) {
          Image(nsImage: cached).resizable().scaledToFit()
        } else {
          KFImage(url)
            .loadDiskFileSynchronously()
            .resizable()
            .scaledToFit()
        }
      }
      .frame(width: 280, height: 280)
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      Button(tr("ui.close"), action: close)
        .keyboardShortcut(.cancelAction)
    }
    .padding(24)
  }
}

struct Surface<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    content.padding(15).frame(maxWidth: .infinity, alignment: .leading)
      .background(.background, in: RoundedRectangle(cornerRadius: 17))
      .overlay(RoundedRectangle(cornerRadius: 17).stroke(.secondary.opacity(0.14)))
  }
}

extension View {
  func dialogSize() -> some View {

    self.frame(minWidth: 450, idealWidth: 510, minHeight: 490, idealHeight: 600)

  }

  func feedback(_ store: StratChatStore) -> some View {
    alert(
      store.lastError == nil ? "StratChat" : tr("ui.actionFailed"),
      isPresented: Binding(
        get: { store.lastError != nil || store.notice != nil },
        set: { if !$0 { store.clearError() } })
    ) {
      Button(tr("ui.ok")) { store.clearError() }
    } message: {
      Text(store.lastError ?? store.notice ?? "")
    }
  }
}

extension View {
  // The presenting view owns the sheet state. A toolbar may get a navigation
  // dismissal action instead, especially inside a nested NavigationStack.
  @ViewBuilder
  func sheetClose(_ label: String = tr("ui.done"), action: @escaping () -> Void) -> some View {

    self.frame(maxWidth: .infinity, maxHeight: .infinity)
      .safeAreaInset(edge: .bottom, spacing: 0) {
        VStack(spacing: 0) {
          Divider()
          HStack {
            Spacer()
            Button(label, action: action)
              .buttonStyle(.borderedProminent)
              .keyboardShortcut(.cancelAction)
              .accessibilityIdentifier("sheet.close")
          }.padding(14)
        }.background(.bar)
      }

  }
}

public struct WorkspaceView: View {
  @Bindable var store: StratChatStore
  let debug: (() -> Void)?
  public init(store: StratChatStore, debug: (() -> Void)? = nil) {
    self.store = store
    self.debug = debug
  }

  @State private var router = Router()
  private var factory: RouteFactory { RouteFactory(store: store, router: router) }
  private var model: WorkspaceViewModel { WorkspaceViewModel(store) }

  public var body: some View {
    layout
      .environment(router)
      .sheet(item: $router.sheet) { factory.sheet($0) }
      .alert(
        tr("ui.removeChat2"),
        isPresented: Binding(
          get: { store.removalCandidate != nil },
          set: { if !$0 { store.removalCandidate = nil } }),
        presenting: store.removalCandidate
      ) { chat in
        Button(tr("ui.removeChat"), role: .destructive) { store.removeFromInbox(chat) }
        Button(tr("ui.cancel"), role: .cancel) {}
      } message: { chat in
        let name = chat.displayTitle(currentUserId: store.snapshot.user?.user_id)
        Text(tr("ui.removeArgFromYourChatList", name))
      }
      .onChange(of: model.visibleChat, initial: true) { _, id in
        store.openConversation(id ?? "")
      }
      .feedback(store)
  }

  @ViewBuilder private var layout: some View {

    NavigationSplitView {
      VStack(alignment: .leading) {
        HStack {
          Avatar(
            name: store.snapshot.user?.label ?? "", size: 30,
            url: store.avatarURL(store.snapshot.user?.avatar_url))
          Text(store.snapshot.user?.label ?? "").lineLimit(1).bold()
        }.padding(.horizontal, 14)
        List(selection: Binding(get: { store.navigation.tab }, set: { store.navigate(.tab($0)) })) {
          Label(tr("ui.chats"), systemImage: "message.fill").badge(model.unread).tag(WorkspaceTab.chats)
          Label(tr("ui.contacts"), systemImage: "person.2").badge(model.pending).tag(
            WorkspaceTab.contacts)
        }.listStyle(.sidebar)
        Button {
          store.navigate(.tab(.account))
        } label: {
          Label(tr("ui.settings"), systemImage: "gearshape").foregroundStyle(
            store.navigation.tab == .account ? Color.accentColor : Color.primary)
        }.buttonStyle(.plain).padding(18)
      }
      .navigationSplitViewColumnWidth(min: 150, ideal: 175, max: 220)
    } detail: {
      switch store.navigation.tab {
      case .chats:
        HSplitView {
          NavigationStack { InboxView(store: store) }.frame(
            minWidth: 245, idealWidth: 300, maxWidth: 320, maxHeight: .infinity)
          NavigationStack {
            if let id = store.navigation.visibleChatID {
              factory.detail(id)
            } else {
              // Keep the split view full-size before a conversation is selected.
              ContentUnavailableView(tr("ui.selectAChat"), systemImage: "bubble.left.and.bubble.right")
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
          }.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
        }
        // Keep the inner split out of the translucent sidebar's safe area.
        // Otherwise its minimum width counts the sidebar twice.
        .padding(.leading, 1)
      case .contacts:
        NavigationStack {
          if let id = store.navigation.visibleChatID {
            factory.detail(id).toolbar {
              ToolbarItem(placement: .navigation) {
                Button {
                  store.navigate(.closeChat)
                } label: {
                  Label(tr("ui.back"), systemImage: "chevron.left")
                }
              }
            }
          } else {
            FriendsView(store: store)
          }
        }
      case .account:
        NavigationStack {
          if let id = store.navigation.visibleChatID {
            factory.detail(id).toolbar {
              ToolbarItem(placement: .navigation) {
                Button {
                  store.navigate(.closeChat)
                } label: {
                  Label(tr("ui.back"), systemImage: "chevron.left")
                }
              }
            }
          } else {
            AccountView(store: store, debug: debug)
          }
        }
      }
    }

  }

}

struct InboxView: View {
  @Bindable var store: StratChatStore
  @State private var search = ""
  @Environment(Router.self) private var router

  var body: some View {
    VStack(spacing: 4) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(tr("ui.searchContactsOrGroups"), text: $search).textFieldStyle(.plain)
        if !search.isEmpty {
          Button {
            search = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
          }.buttonStyle(.plain)
        }
      }.padding(10).background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 13))
        .padding(
          .horizontal, 14
        )

        .padding(.top, 10)

      ScrollView {
        LazyVStack(spacing: 0) { rows }.padding(6)
      }.refreshable { store.refreshAll() }

    }
    .navigationTitle(tr("ui.chats"))
    .toolbar {
      Menu {
        Button(tr("ui.newGroup"), systemImage: "person.2.badge.plus") { router.present(.group(conversationID: nil)) }
        Button(tr("ui.addFriend"), systemImage: "person.badge.plus") { store.navigate(.tab(.contacts)) }
        Button(tr("ui.refresh"), systemImage: "arrow.clockwise") { store.refreshAll() }
      } label: {
        Label(tr("ui.new"), systemImage: "plus.circle")
      }
    }

  }

  @ViewBuilder private var rows: some View {
    let model = InboxViewModel(store, query: search, includeHidden: true)
    if !search.isEmpty {
      ForEach(model.matches, id: \.user_id) { friend in
        Button {
          store.openDM(peerUserId: friend.user_id)
        } label: {
          Label(friend.label, systemImage: "person").frame(
            maxWidth: .infinity, alignment: .leading
          ).padding()
        }
      }
    }
    ForEach(model.chats) { chat in
      Button {
        store.navigate(.chat(chat.id))
      } label: {
        row(chat).padding(.horizontal, 10).padding(.vertical, 13).contentShape(Rectangle())

          .background(
            store.navigation.visibleChatID == chat.id
              ? Color.accentColor.opacity(0.11) : Color.clear,
            in: RoundedRectangle(cornerRadius: 12))

      }.buttonStyle(.plain)
        .contextMenu {
          if chat.is_hidden == true {
            Button(tr("ui.restoreChat"), systemImage: "arrow.uturn.backward") { store.navigate(.chat(chat.id)) }
          } else {
            removeButton(chat)
          }
        }

    }
    if model.chats.isEmpty && search.isEmpty {
      ContentUnavailableView(
        tr("ui.noMessagesYet"), systemImage: "bubble.left.and.bubble.right",
        description: Text(tr("ui.startAChatFromContacts")))
    }
  }

  private func removeButton(_ chat: ConversationItem) -> some View {
    Button(tr("ui.removeChat"), systemImage: "trash", role: .destructive) { store.removalCandidate = chat }
  }

  private func row(_ chat: ConversationItem) -> some View {
    let title = chat.displayTitle(currentUserId: store.snapshot.user?.user_id)
    let sender = chat.members?.first(where: { $0.principal_id == chat.last_sender_id })?
      .display_name
    let prefix = chat.type == "group" ? sender.map { $0 + "： " } ?? "" : ""
    return HStack(spacing: 12) {
      Avatar(
        name: title, kind: chat.type == "group" ? "group" : "user",
        url: store.avatarURL(
          chat.members?.first { $0.principal_id != store.snapshot.user?.user_id }?.avatar_url))
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 5) {
          Text(title).font(.headline).lineLimit(1)
          if chat.is_hidden == true { Text(tr("ui.removed")).font(.caption2).foregroundStyle(.secondary) }
          Spacer(minLength: 2)
          Text(chat.updated_at.chatTime).font(.caption).foregroundStyle(.secondary)
        }
        HStack {
          Text(prefix + (chat.last_preview ?? tr("ui.noMessagesYet"))).lineLimit(1).font(.subheadline)
            .foregroundStyle(
              .secondary)
          Spacer(minLength: 2)
          if let unread = chat.unread_count, unread > 0 {
            Text(unread > 99 ? "99+" : String(unread)).font(.caption2.bold()).foregroundStyle(
              .white
            )
            .padding(.horizontal, 6).padding(.vertical, 2).background(.blue, in: Capsule())
          }
        }
      }
    }
  }
}

struct GroupEditor: View {
  @Bindable var store: StratChatStore
  var chat: ConversationItem? = nil
  let close: () -> Void
  @State private var title = ""
  @State private var submitting = false
  @State private var inviteURL: URL?
  @State private var loadingInvite = false
  @State private var showQR = false
  @State private var confirmingLeave = false
  @State private var leaving = false
  @State private var ids: Set<String> = []
  private var currentChat: ConversationItem? {
    guard let id = chat?.id else { return nil }
    return store.snapshot.conversations.first { $0.id == id } ?? chat
  }
  private var model: GroupViewModel { GroupViewModel(store, chat: currentChat) }
  private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

  var body: some View {
    NavigationStack {
      if let currentChat {
        groupInfoBody(currentChat)
      } else {
        createGroupBody
      }
    }.dialogSize()
  }

  private func groupInfoBody(_ currentChat: ConversationItem) -> some View {
    Form {
      Section {
        LazyVGrid(columns: gridColumns, spacing: 14) {
          ForEach(currentChat.members ?? [], id: \.principal_id) { item in
            VStack(spacing: 5) {
              Avatar(
                name: item.display_name ?? "", kind: item.principal_type, size: 42,
                url: store.avatarURL(item.avatar_url), cornerRadius: 8)
              Text(item.display_name ?? tr("ui.member"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
          }
          NavigationLink {
            GroupInvitePickerView(store: store, chat: currentChat)
          } label: {
            VStack(spacing: 5) {
              RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .background(RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.06)))
                .frame(width: 42, height: 42)
                .overlay(Image(systemName: "plus").foregroundStyle(.secondary))
              Text(tr("ui.invite"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
          }.buttonStyle(.plain)
          if model.isOwner && !model.removableMembers.isEmpty {
            NavigationLink {
              GroupRemoveMemberPickerView(store: store, chat: currentChat)
            } label: {
              VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 8)
                  .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                  .background(RoundedRectangle(cornerRadius: 8).fill(.secondary.opacity(0.06)))
                  .frame(width: 42, height: 42)
                  .overlay(Image(systemName: "minus").foregroundStyle(.secondary))
                Text(tr("group.remove"))
                  .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
              }
            }.buttonStyle(.plain)
          }
        }.padding(.vertical, 6)
      }
      Section {
        if model.isOwner {
          NavigationLink {
            GroupRenameView(store: store, chat: currentChat)
          } label: {
            HStack {
              Text(tr("ui.groupName"))
              Spacer()
              Text(currentChat.title ?? tr("ui.chat"))
                .foregroundStyle(.secondary).lineLimit(1)
            }
          }
        } else {
          LabeledContent(tr("ui.groupName"), value: currentChat.title ?? tr("ui.chat"))
        }
        Button {
          if inviteURL != nil {
            showQR = true
          } else {
            loadingInvite = true
            model.inviteURL { url in
              loadingInvite = false
              if let url {
                inviteURL = url
                showQR = true
              }
            }
          }
        } label: {
          HStack {
            Text(tr("group.qrCode")).foregroundStyle(.primary)
            Spacer()
            if loadingInvite {
              ProgressView().controlSize(.small)
            } else {
              Image(systemName: "qrcode").foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(loadingInvite)
      }
      Section {
        Button(tr("ui.removeChat"), role: .destructive) {
          close()
          store.removalCandidate = currentChat
        }.frame(maxWidth: .infinity, alignment: .center)
        Button(leaving ? tr("group.leaving") : tr("group.leave"), role: .destructive) {
          confirmingLeave = true
        }
        .disabled(leaving)
        .frame(maxWidth: .infinity, alignment: .center)
      }
    }
    .formStyle(.grouped)
    .navigationTitle(tr("group.infoTitle", String(currentChat.members?.count ?? 0)))
    .navigationDestination(isPresented: $showQR) {
      if let inviteURL {
        CodeView(url: inviteURL, name: currentChat.title ?? tr("group.qrCode"))
      }
    }
    .alert(tr("group.leave"), isPresented: $confirmingLeave) {
      Button(tr("ui.cancel"), role: .cancel) {}
      Button(tr("group.leave"), role: .destructive) {
        leaving = true
        model.leave { ok in
          leaving = false
          if ok { close() }
        }
      }
    } message: {
      Text(
        model.isOwner && (currentChat.members?.count ?? 0) > 1
          ? tr("group.leaveOwnerConfirm")
          : tr("group.leaveConfirm"))
    }
    .sheetClose(tr("ui.done"), action: close)
  }

  private var createGroupBody: some View {
    Form {
      TextField(tr("ui.groupName"), text: $title)
      Section(tr("ui.inviteFriends")) {
        ForEach(model.available, id: \.user_id) { user in
          let id = user.user_id
          Button {
            if !ids.insert(id).inserted { ids.remove(id) }
          } label: {
            HStack {
              Text(user.label)
              Spacer()
              Image(systemName: ids.contains(id) ? "checkmark.circle.fill" : "circle")
            }
          }.buttonStyle(.plain)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(tr("ui.newGroup"))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      HStack {
        Spacer()
        Button(tr("ui.cancel"), action: close)
          .keyboardShortcut(.cancelAction)
          .accessibilityIdentifier("sheet.close")
        Button(tr("ui.create")) {
          submitting = true
          model.submit(title: title, ids: ids) { ok in
            submitting = false
            if ok { close() }
          }
        }
        .buttonStyle(.borderedProminent)
        .disabled(submitting || title.trimmed.isEmpty)
      }.padding(14).background(.bar)
    }
  }
}

private struct GroupRenameView: View {
  @Bindable var store: StratChatStore
  let chat: ConversationItem
  @State private var title: String
  @State private var saving = false
  @Environment(\.dismiss) private var dismiss

  init(store: StratChatStore, chat: ConversationItem) {
    self.store = store
    self.chat = chat
    _title = State(initialValue: chat.title ?? "")
  }

  var body: some View {
    Form {
      TextField(tr("ui.groupName"), text: $title).disabled(saving)
      if saving {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text(tr("common.saving")).foregroundStyle(.secondary)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(tr("group.renameTitle"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(saving ? tr("common.saving") : tr("ui.save")) {
          saving = true
          GroupViewModel(store, chat: chat).rename(title) { ok in
            saving = false
            if ok { dismiss() }
          }
        }
        .disabled(saving || title.trimmed.isEmpty || title.trimmed == (chat.title ?? ""))
      }
    }
  }
}

private struct GroupInvitePickerView: View {
  @Bindable var store: StratChatStore
  let chat: ConversationItem
  @State private var ids: Set<String> = []
  @State private var submitting = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let available = GroupViewModel(store, chat: chat).available
    Form {
      if available.isEmpty {
        Text(tr("group.noAvailableFriends")).foregroundStyle(.secondary)
      } else {
        ForEach(available, id: \.user_id) { user in
          let id = user.user_id
          Button {
            if !ids.insert(id).inserted { ids.remove(id) }
          } label: {
            HStack {
              Avatar(name: user.label, size: 30, url: store.avatarURL(user.avatar_url))
              Text(user.label)
              Spacer()
              Image(systemName: ids.contains(id) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ids.contains(id) ? Color.accentColor : Color.secondary)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(tr("ui.inviteFriends"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(tr("ui.done")) {
          submitting = true
          GroupViewModel(store, chat: chat).submit(title: "", ids: ids) { ok in
            submitting = false
            if ok { dismiss() }
          }
        }.disabled(submitting || ids.isEmpty)
      }
    }
  }
}

private struct GroupRemoveMemberPickerView: View {
  @Bindable var store: StratChatStore
  let chat: ConversationItem
  @State private var ids: Set<String> = []
  @State private var submitting = false
  @State private var confirming = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    let members = GroupViewModel(store, chat: chat).removableMembers
    Form {
      if members.isEmpty {
        Text(tr("group.noRemovableMembers")).foregroundStyle(.secondary)
      } else {
        ForEach(members, id: \.principal_id) { member in
          let id = member.principal_id
          Button {
            if !ids.insert(id).inserted { ids.remove(id) }
          } label: {
            HStack {
              Avatar(
                name: member.display_name ?? "", kind: member.principal_type, size: 30,
                url: store.avatarURL(member.avatar_url))
              Text(member.display_name ?? tr("ui.member"))
              Spacer()
              Image(systemName: ids.contains(id) ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ids.contains(id) ? Color.red : Color.secondary)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }
    }
    .formStyle(.grouped)
    .navigationTitle(tr("group.removeMembers"))
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button(submitting ? tr("common.saving") : tr("group.remove")) {
          confirming = true
        }
        .foregroundStyle(.red)
        .disabled(submitting || ids.isEmpty)
      }
    }
    .alert(
      tr("group.removeConfirm", String(ids.count)),
      isPresented: $confirming
    ) {
      Button(tr("group.remove"), role: .destructive) {
        submitting = true
        GroupViewModel(store, chat: chat).removeMembers(ids) { ok in
          submitting = false
          if ok { dismiss() }
        }
      }
      Button(tr("ui.cancel"), role: .cancel) {}
    }
  }
}

struct AccountView: View {
  @Bindable var store: StratChatStore
  let debug: (() -> Void)?
  @Environment(Router.self) private var router
  @State private var model: AccountViewModel
  init(store: StratChatStore, debug: (() -> Void)?) {
    self.store = store
    self.debug = debug
    _model = State(initialValue: AccountViewModel(store))
  }
  var body: some View {
    Form {
      if let user = store.snapshot.user {
        Section {
          HStack {
            Avatar(name: user.label, size: 58, url: store.avatarURL(user.avatar_url))
            VStack(alignment: .leading, spacing: 5) {
              Text(user.label).font(.headline)
              Text(user.email ?? "").font(.caption)
            }
            Spacer()
            Button(tr("ui.editProfile")) { router.present(.profile) }
          }
          if let url = store.friendInviteURL {
            NavigationLink(tr("ui.myQrCodeIncludesEmail")) { CodeView(url: url, name: user.label) }
            ShareLink(item: url) { Label(tr("ui.shareInviteIncludesEmail"), systemImage: "person.badge.plus") }
          }
        }
      }
      Section {
        Picker(tr("ui.language"), selection: $store.language) {
          ForEach(AppLanguage.allCases, id: \.self) { language in
            Text(language.title).tag(language)
          }
        }
        if model.feedbackGroupEnabled {
          Button {
            model.joinFeedbackGroup()
          } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(tr("settings.feedback")).foregroundStyle(.primary)
                Text(tr("settings.feedbackSubtitle")).font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              if model.joiningFeedbackGroup {
                ProgressView().controlSize(.small)
              } else {
                Text(tr("settings.feedbackAction")).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
              }
            }.contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .disabled(model.joiningFeedbackGroup)
        }
      }
      Section(tr("ui.signedInDevices")) {
        ForEach(model.sessions) { session in
          HStack {
            VStack(alignment: .leading) {
              Text(session.device_name ?? session.platform ?? tr("ui.device"))
              Text(session.last_seen.instant.formatted(.dateTime.locale(AppLanguage.locale))).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if session.is_current {
              Text(tr("ui.thisDevice")).foregroundStyle(.secondary)
            } else {
              Button(tr("ui.signOut"), role: .destructive) {
                model.revoke(session)
              }.buttonStyle(.borderless)
            }
          }
        }
      }
      if let debug { Button(tr("ui.debugPanel"), action: debug) }
      Button(tr("ui.signOut2"), role: .destructive) { store.logout() }
    }
    .formStyle(.grouped).navigationTitle(tr("ui.me2")).onAppear { model.reload() }
  }
}

struct ProfileEditor: View {
  @Bindable var store: StratChatStore
  @State var name: String
  @State private var avatar = ProfileAvatar.unchanged
  @State private var source: CGImage?
  @State private var picking = false
  @State private var busy = false
  @State private var error = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 18) {
      Text(tr("ui.editProfile")).font(.title2.bold())
      HStack(spacing: 14) {
        switch avatar {
        case .replace(let data):
          if let image = NSImage(data: data) {
            Image(nsImage: image).resizable().frame(width: 72, height: 72).clipShape(Circle())
          }
        case .unchanged:
          Avatar(name: name, size: 72, url: store.avatarURL(store.snapshot.user?.avatar_url))
        case .remove:
          Avatar(name: name, size: 72)
        }
        Button(tr("ui.changePhoto")) { picking = true }
        Button(tr("ui.removePhoto")) { avatar = .remove }
      }
      TextField(tr("ui.nickname"), text: $name).textFieldStyle(.roundedBorder)
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      HStack {
        Button(tr("ui.cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(tr("ui.save")) {
          busy = true
          ProfileViewModel(store).save(name, avatar: avatar) { ok in
            busy = false
            if ok { dismiss() } else { error = tr("ui.couldNotSaveTryAgain") }
          }
        }.keyboardShortcut(.defaultAction).disabled(
          !ProfileViewModel.valid(name))
      }
    }
    .padding(26).frame(width: 380).disabled(busy)
    .sheet(isPresented: Binding(get: { source != nil }, set: { if !$0 { source = nil } })) {
      if let source {
        AvatarCropView(image: source) { jpeg in
          if let jpeg { avatar = .replace(jpeg) }
          self.source = nil
        }
      }
    }
    .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
      guard case .success(let url) = result else { return }
      busy = true
      Task {
        defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
          let image = await ProfileAvatar.decode(data)
        else {
          error = tr("ui.cannotReadThisImageChooseAnother")
          return
        }
        error = ""
        source = image
      }
    }
  }
}

private struct AvatarCropView: View {
  let image: CGImage
  let finish: (Data?) -> Void
  @State private var zoom: CGFloat = 1
  @State private var offset = CGSize.zero
  @GestureState private var drag = CGSize.zero
  private let side: CGFloat = 320

  private var scale: CGFloat { side * zoom / CGFloat(min(image.width, image.height)) }

  private func bounded(_ position: CGSize) -> CGSize {
    let x = max(0, (CGFloat(image.width) * scale - side) / 2)
    let y = max(0, (CGFloat(image.height) * scale - side) / 2)
    return CGSize(width: min(x, max(-x, position.width)), height: min(y, max(-y, position.height)))
  }

  var body: some View {
    VStack(spacing: 16) {
      Text(tr("ui.moveAndScalePhoto")).font(.headline)
      let position = bounded(
        CGSize(width: offset.width + drag.width, height: offset.height + drag.height))
      ZStack {
        Image(decorative: image, scale: 1)
          .resizable().frame(
            width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale
          )
          .background(.white).offset(position)
        Rectangle().stroke(.black.opacity(0.65), lineWidth: 80).frame(
          width: side + 80, height: side + 80)
        Path { path in
          for n in 1...2 {
            let d = side * CGFloat(n) / 3
            path.move(to: CGPoint(x: d, y: 0))
            path.addLine(to: CGPoint(x: d, y: side))
            path.move(to: CGPoint(x: 0, y: d))
            path.addLine(to: CGPoint(x: side, y: d))
          }
        }.stroke(.white.opacity(0.45)).frame(width: side, height: side).border(.white)
      }
      .frame(width: side + 64, height: side + 64).background(.black).clipped()
      .contentShape(Rectangle())
      .gesture(
        DragGesture().updating($drag) { value, state, _ in state = value.translation }
          .onEnded { value in
            offset = bounded(
              CGSize(
                width: offset.width + value.translation.width,
                height: offset.height + value.translation.height))
          })
      HStack {
        Image(systemName: "minus.magnifyingglass")
        Slider(value: $zoom, in: 1...6).accessibilityLabel(tr("ui.zoom"))
          .onChange(of: zoom) { old, new in
            offset = bounded(
              CGSize(width: offset.width * new / old, height: offset.height * new / old))
          }
        Image(systemName: "plus.magnifyingglass")
      }
      HStack {
        Button(tr("ui.cancel")) { finish(nil) }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(tr("ui.reset")) {
          zoom = 1
          offset = .zero
        }
        Button(tr("ui.done")) {
          let rect = CGRect(
            x: CGFloat(image.width) / 2 - (side / 2 + position.width) / scale,
            y: CGFloat(image.height) / 2 - (side / 2 + position.height) / scale,
            width: side / scale, height: side / scale)
          if let jpeg = ProfileAvatar.jpeg(image, selection: rect) { finish(jpeg) }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(20).frame(width: 424)
  }
}
