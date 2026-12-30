import MarkdownUI
import StratChatAppleShared
import SwiftUI
import UniformTypeIdentifiers

public struct ChatDetailView: View {
  @Bindable var store: StratChatStore
  let conversation: ConversationItem
  @Environment(Router.self) private var router
  private var model: ChatViewModel { ChatViewModel(store, id: conversation.id) }
  @State private var file = false
  @State private var reply: ChatMessageItem?
  @FocusState private var typing: Bool

  public init(store: StratChatStore, conversation: ConversationItem) {
    self.store = store
    self.conversation = conversation
  }

  private var name: String {
    conversation.displayTitle(currentUserId: store.snapshot.user?.user_id)
  }
  private var members: [ConversationMemberItem] { conversation.members ?? [] }
  private var messages: [ChatMessageItem] {
    model.messages ?? []
  }
  private var draft: Binding<String> {
    Binding(
      get: { model.draft }, set: { model.draft = $0 })
  }

  public var body: some View {
    VStack(spacing: 0) {

      header

      Divider()
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 16) {
            if let first = messages.first, first.seq > 1 {
              Button(tr("ui.loadEarlierMessages")) { model.loadOlder() }
                .frame(maxWidth: .infinity)
            }
            ForEach(messages) { msg in
              row(msg).id(msg.id).contextMenu {
                Button(tr("ui.reply3"), systemImage: "arrowshape.turn.up.left") {
                  reply = msg
                  typing = true
                }
                Button(tr("ui.copy"), systemImage: "doc.on.doc") { copyText(msg.content) }
              }
            }
          }.padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .onChange(of: messages.last?.id, initial: true) {
          if let id = messages.last?.id { proxy.scrollTo(id, anchor: .bottom) }
        }
      }
      Divider()
      composer
    }
    .navigationTitle("")

    .fileImporter(isPresented: $file, allowedContentTypes: [.data]) { result in
      if let url = try? result.get() { store.sendFile(url, in: conversation.id) }
    }

  }

  private var header: some View {
    HStack {
      titleView
      Spacer()
      options
    }.padding(.horizontal, 16).padding(.vertical, 9)
  }
  @ViewBuilder private var titleView: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(name).font(.headline).lineLimit(1)
      if conversation.type == "group" {
        Text(tr("ui.membersArg", String(describing: members.count))).font(.caption).foregroundStyle(
          .secondary)
      }
    }
  }
  private var options: some View {
    Menu {
      if conversation.type == "group" { Button(tr("ui.membersInvites")) { router.present(.group(conversationID: conversation.id)) } }
      Button(tr("ui.syncAgain")) { store.openConversation(conversation.id) }
      Divider()
      Button(tr("ui.removeChat"), systemImage: "trash", role: .destructive) {
        store.removalCandidate = conversation
      }
    } label: {
      Image(systemName: "ellipsis").frame(width: 28, height: 28)
    }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("ui.chatOptions"))
  }

  private var activeMention: ActiveMention? {
    guard conversation.type == "group" else { return nil }
    return MentionHelper.activeQuery(in: draft.wrappedValue)
  }
  private var mentionCandidates: [MentionTarget] {
    guard let activeMention else { return [] }
    return MentionHelper.candidates(
      query: activeMention.query,
      members: members,
      currentUserId: store.snapshot.user?.user_id
    )
  }

  private var composer: some View {
    VStack(spacing: 6) {
      if let activeMention, !mentionCandidates.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(mentionCandidates) { target in
              Button {
                let result = MentionHelper.insert(target, into: draft.wrappedValue, replacing: activeMention)
                draft.wrappedValue = result.text
                typing = true
              } label: {
                HStack(spacing: 6) {
                  if target.isAll {
                    Text("@")
                      .font(.caption.bold())
                      .foregroundStyle(.white)
                      .frame(width: 22, height: 22)
                      .background(Color.blue, in: Circle())
                  } else {
                    Avatar(
                      name: target.displayName,
                      kind: target.principalType ?? "user",
                      size: 22,
                      url: store.avatarURL(target.avatarURL)
                    )
                  }
                  Text(target.displayName).font(.subheadline)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(.secondary.opacity(0.1), in: Capsule())
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 2)
        }
      }
      if let reply {
        HStack {
          Text(tr("ui.reply2") + reply.content).lineLimit(1).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button {
            self.reply = nil
          } label: {
            Image(systemName: "xmark.circle.fill")
          }
        }
      }
      HStack(spacing: 10) {
        Menu {
          Button(tr("ui.sendAPhotoOrFile"), systemImage: "paperclip") { file = true }
          if conversation.type == "group" {
            Button(tr("ui.inviteMembers")) { router.present(.group(conversationID: conversation.id)) }
          }
        } label: {
          Image(systemName: "plus").font(.title3).frame(width: 24, height: 30)
        }
        .menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("ui.more"))
        TextField(
          conversation.type == "group" ? tr("ui.messageTheGroup") : tr("ui.messageArg", name), text: draft, axis: .vertical
        )
        .lineLimit(1...5).textFieldStyle(.plain).focused($typing)
        .padding(.horizontal, 13).padding(.vertical, 9)
        .background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
        .onSubmit(send)
        if draft.wrappedValue.isEmpty {
          VoiceButton(store: store, cid: conversation.id)
        } else {
          Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
            .buttonStyle(.plain).foregroundStyle(.blue).accessibilityLabel(tr("ui.send"))
            .disabled(draft.wrappedValue.trimmed.isEmpty)

            .keyboardShortcut(.return, modifiers: [])

        }
      }
    }.padding(12)
  }

  private func send() {
    let content = draft.wrappedValue.trimmed
    guard !content.isEmpty else { return }
    model.send(content, replyingTo: reply)
    reply = nil
  }

  private func row(_ msg: ChatMessageItem) -> some View {
    let mine = store.snapshot.user?.user_id == msg.sender_id
    let member = members.first { $0.principal_id == msg.sender_id }
    let label = member?.display_name ?? tr("ui.member")
    let meta = MessageMetadata.decode(msg.metadata_json)
    let quote = meta?.quote
    let isPrivateMention = conversation.type == "group" && (meta?.isPrivateMention == true)
    return HStack(alignment: .top, spacing: 9) {
      if mine {
        Spacer(minLength: 38)
      } else {
        Avatar(name: label, kind: msg.sender_type, size: 40, url: store.avatarURL(member?.avatar_url), cornerRadius: 7)
      }
      VStack(alignment: mine ? .trailing : .leading, spacing: 5) {
        if !mine && conversation.type == "group" {
          HStack {
            Text(label).font(.subheadline.bold())
            Text(msg.created_at.chatTime).font(.caption2).foregroundStyle(.secondary)
          }
        }
        if let quote { Text("▏" + quote).font(.caption).lineLimit(2).foregroundStyle(.secondary) }
        if msg.type == "media", let raw = msg.metadata_json,
          let attachment = try? JSONDecoder().decode(Attachment.self, from: Data(raw.utf8))
        {
          FileButton(
            store: store, key: attachment.key, name: attachment.name, size: attachment.size, thumbnail: attachment.previewFile)
        } else {
          Group {
            if msg.type == "markdown" {
              Markdown(msg.content)
            } else if conversation.type == "group" {
              Text(highlightedMentions(msg.content, mine: mine))
            } else {
              Text(msg.content)
            }
          }
          .textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 10)
          .foregroundStyle(mine ? Color.white : Color.primary)
          .background(
            mine ? Color(red: 0.14, green: 0.38, blue: 0.96) : Color.secondary.opacity(0.09),
            in: RoundedRectangle(cornerRadius: 15))
        }
        if isPrivateMention {
          Label(tr("group.mentionPrivate"), systemImage: "lock.fill")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        if mine && msg.delivery_state == "failed" {
          HStack(spacing: 10) {
            Button(tr("ui.failedToSendTapToRetry")) {
              model.retry(msg)
            }.font(.caption).foregroundStyle(.red)
            Button(tr("message.delete"), role: .destructive) {
              model.deleteFailed(msg)
            }.font(.caption).foregroundStyle(.secondary)
          }
        } else if mine || conversation.type != "group" {
          Text(msg.delivery_state == "pending" ? tr("ui.sending") : msg.created_at.chatTime)
            .font(.caption2).foregroundStyle(.secondary)
        }
      }
      if mine {
        Avatar(name: store.snapshot.user?.display_name ?? tr("ui.me"), size: 40,
               url: store.avatarURL(store.snapshot.user?.avatar_url), cornerRadius: 7)
      } else {
        Spacer(minLength: 18)
      }
    }
  }

  private func highlightedMentions(_ content: String, mine: Bool) -> AttributedString {
    var attr = AttributedString(content)
    let ranges = MentionHelper.mentionRanges(in: content, members: members)
    for range in ranges {
      if let attrRange = Range(range, in: attr) {
        attr[attrRange].foregroundColor = mine ? Color(red: 0.86, green: 0.92, blue: 1.0) : Color.blue
        attr[attrRange].inlinePresentationIntent = .stronglyEmphasized
      }
    }
    return attr
  }
}
