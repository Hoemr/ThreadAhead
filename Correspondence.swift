import SwiftUI

struct MailDate: View {
  let date: Date
  let direction: String?
  var body: some View {
    HStack(spacing: 5) {
      Text(date.uiDate(date: .abbreviated, time: .shortened)).monospacedDigit().foregroundStyle(
        .secondary)
      if let direction {
        Text(direction).foregroundStyle(direction == L("发") ? Color.indigo : Color.teal).fontWeight(
          .medium)
      }
    }.font(.caption).fixedSize()
  }
}

// An address-level view, separate from the task and its automatic AI context.
struct Correspondence: Identifiable, Sendable {
  let target: Letter
  let earlier: [Letter]
  let related: Set<String>
  var summary: String?
  var id: Int { target.row }
  var history: [Letter] { earlier.filter { !related.contains($0.mailKey) } }
  var selectedByDefault: Set<Int> {
    Set(earlier.filter { !$0.path.isEmpty }.prefix(5).map(\.row))
  }
  init?(item: Item, inbox: [Letter], sent: [Letter]) {
    let keys = Set(item.events.map(\.mailKey))
    guard
      let latest = inbox.filter({
        $0.junk == nil && !$0.sender.isEmpty && keys.contains($0.mailKey)
      }).max(by: { $0.received < $1.received })
    else { return nil }
    self.init(target: latest, inbox: inbox, sent: sent, related: keys)
  }
  init(target latest: Letter, inbox: [Letter], sent: [Letter], related: Set<String> = []) {
    let address = latest.sender.lowercased()
    target = latest
    self.related = related
    let received = inbox.filter { $0.junk == nil && $0.sender.lowercased() == address }
    let outgoing = sent.filter { $0.junk == nil && $0.sentTo?.contains(address) == true }
    var tokens = Set<Int64>()
    var copies = Set<String>()
    var rows = [Letter]()
    for mail in (received + outgoing).sorted(by: { a, b in
      if a.received != b.received { return a.received > b.received }
      if a.path.isEmpty != b.path.isEmpty { return !a.path.isEmpty }
      return a.row > b.row
    }) {
      guard mail.received <= latest.received else { continue }
      if let token = mail.messageToken, token != 0, !tokens.insert(token).inserted { continue }
      if !copies.insert(mail.mailKey).inserted { continue }
      if mail.row == latest.row || mail.mailKey == latest.mailKey { continue }
      if let token = latest.messageToken, token != 0, token == mail.messageToken { continue }
      rows.append(mail)
    }
    earlier = rows
  }

  func prompt(selected: Set<Int>, read: (Letter) throws -> MessageText = { try $0.content() })
    throws -> Prompt
  {
    let chosen = earlier.filter { selected.contains($0.row) }
    let latest = try read(target)
    var draft = Draft.reply(target, latest)
    let original = latest.ownText ?? ""
    guard !original.isEmpty else { throw Problem(L("所选来信没有可用正文，请打开原信核对。")) }
    draft.replyContext = String(original.prefix(4500))
    var blocks = [String]()
    let limit = min(2400, 18000 / max(chosen.count, 1))
    guard limit >= 300 else { throw Problem(L("请选择不超过 60 封历史邮件。")) }
    for letter in chosen.reversed() {
      let message = try read(letter)
      let body = message.ownText ?? ""
      guard !body.isEmpty else { throw Problem(L("「%@」没有可用的独立正文，请取消勾选。", letter.title)) }
      let author = letter.sentTo == nil ? L("对方来信") : L("我发出的邮件")
      blocks.append(Self.block(letter, author: author, text: body, limit: limit))
    }
    blocks.append(Self.block(target, author: L("本次回复对象 · 对方来信"), text: original, limit: 4500))
    return Prompt(
      title: draft.subject, context: MailMaterial.timeline(blocks),
      reply: draft, historyCount: blocks.count, replyDate: target.date)
  }
  static func block(_ l: Letter, author: String, text: String, limit: Int) -> String {
    MailMaterial.block(date: l.date, role: author, subject: l.title, body: text, limit: limit)
  }
}

struct CorrespondenceView: View {
  @ObservedObject var model: Model
  let item: Item
  @State private var conversation: Correspondence?
  @State private var expanded = true
  @State private var showAll = false

  var body: some View {
    let directions = Dictionary(
      uniqueKeysWithValues: item.events.map { e in
        (
          e.id,
          model.mailLookup[e.mailKey] != nil
            ? L("收") : model.sent.contains { $0.mailKey == e.mailKey } ? L("发") : ""
        )
      }
    ).filter { !$0.value.isEmpty }
    VStack(alignment: .leading, spacing: 12) {
      if let c = conversation {
        HStack(spacing: 10) {
          Text(verbatim: c.target.display).font(.headline).lineLimit(1).truncationMode(.middle)
          Spacer(minLength: 4)
          Button(L("AI 回复"), systemImage: "sparkles") {
            var source = c
            source.summary = model.history.ai[item.event.id]
            model.replySource = source
          }
          .help(L("选择往来邮件，预览后起草回复"))
        }
      }
      RelatedMessages(item: item, directions: directions)
      if let c = conversation, !c.history.isEmpty {
        Divider()
        let history = c.history
        DisclosureGroup(isExpanded: $expanded) {
          LazyVStack(spacing: 0) {
            ForEach(history.prefix(showAll ? history.count : 8)) { l in
              if l.row != history.first?.row { Divider() }
              HistoryLine(letter: l)
            }
            if history.count > 8 {
              Button(showAll ? L("收起较早邮件") : L("显示其余 %@ 封", history.count - 8)) { showAll.toggle() }
                .buttonStyle(.link).padding(.top, 8)
            }
          }.padding(.top, 4)
        } label: {
          Text(L("历史往来 · %@ 封", history.count)).font(.callout.weight(.semibold)).foregroundStyle(
            .secondary)
        }
      }
    }.task(id: model.revision) {
      let inbox = model.letters
      let sent = model.sent
      let c = await Task.detached(priority: .userInitiated) {
        Correspondence(item: item, inbox: inbox, sent: sent)
      }.value
      if !Task.isCancelled { conversation = c }
    }
  }
}

private struct HistoryLine: View {
  let letter: Letter
  @State private var expanded = false
  @State private var loaded: MessageText?
  @State private var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        MailDate(date: letter.date, direction: letter.sentTo == nil ? L("收") : L("发"))
        Text(verbatim: letter.title).font(.body.weight(.medium)).lineLimit(expanded ? nil : 1)
          .frame(maxWidth: .infinity, alignment: .leading).help(letter.title)
        Button(expanded ? L("收起") : L("摘录")) { expanded.toggle() }.buttonStyle(.link).fixedSize()
      }
      if expanded {
        if let loaded {
          HStack {
            Text(verbatim: letter.sentTo == nil ? letter.sender : L("我发给 ") + loaded.recipients)
              .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(L("原信"), systemImage: "arrow.up.right") { loaded.event(letter).openMail() }
              .buttonStyle(.link).disabled(loaded.original.isEmpty)
          }
          Text(
            verbatim: loaded.ownText?.isEmpty == false
              ? String((loaded.ownText ?? "").prefix(2000)) : L("没有可用的独立正文")
          ).font(.callout).lineSpacing(3).textSelection(.enabled)
        } else if !error.isEmpty {
          Text(error).foregroundStyle(.secondary)
        } else {
          ProgressView().controlSize(.small)
        }
      }
    }.padding(.vertical, 8).font(.caption).task(id: expanded) {
      guard expanded, loaded == nil else { return }
      do { loaded = try await Task.detached { try letter.content() }.value } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

struct ReplyPicker: View {
  let model: Model
  @State private var conversation: Correspondence
  let original: Correspondence
  let targets: [Letter]
  @State private var picking = false
  @State private var search = ""
  @Environment(\.dismiss) var dismiss
  @State private var chosen: Set<Int>
  @State private var prepared: Prompt?
  @State private var busy = false
  @State private var error = ""
  init(model: Model, conversation: Correspondence) {
    self.model = model
    original = conversation
    let source = conversation.target
    targets = model.letters.filter {
      $0.sender.lowercased() == source.sender.lowercased()
        || conversation.related.contains($0.mailKey)
    }
    _conversation = State(initialValue: conversation)
    _chosen = State(initialValue: conversation.selectedByDefault)
  }
  var body: some View {
    if let prepared {
      AskView(model: model, prompt: prepared, reselect: { self.prepared = nil })
    } else {
      VStack(alignment: .leading, spacing: 12) {
        Label(L("选择回复的邮件"), systemImage: "envelope.open").font(.title2.bold())
        Text(L("回复 %@ · %@", conversation.target.display, conversation.target.sender)).lineLimit(1)
          .textSelection(.enabled)
        HStack {
          MailDate(date: conversation.target.date, direction: L("收"))
          Text(verbatim: conversation.target.title).lineLimit(1).fontWeight(.medium)
          Spacer()
          if conversation.target.path.isEmpty { Text(L("未下载")).font(.caption) }
          Button(L("更换来信")) {
            search = ""
            picking = true
          }.fixedSize().popover(isPresented: $picking) {
            VStack(spacing: 10) {
              TextField(L("搜索标题或发件人"), text: $search).textFieldStyle(.roundedBorder)
              List(
                targets.filter {
                  search.isEmpty
                    || ($0.title + $0.display + $0.sender).localizedCaseInsensitiveContains(search)
                }
              ) { mail in
                Button {
                  let c =
                    mail.row == original.target.row
                    ? original
                    : Correspondence(
                      target: mail, inbox: model.letters, sent: model.sent,
                      related: original.related)
                  conversation = c
                  chosen = c.selectedByDefault
                  error = ""
                  picking = false
                } label: {
                  HStack {
                    MailDate(date: mail.date, direction: nil)
                    Text(verbatim: mail.display).frame(maxWidth: 95, alignment: .leading)
                    Text(verbatim: mail.title).help(mail.title)
                    Spacer()
                    if mail.row == conversation.target.row { Image(systemName: "checkmark") }
                    if mail.path.isEmpty { Text(L("未下载")) }
                  }.lineLimit(1).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(mail.path.isEmpty).padding(.vertical, 4)
              }
            }.padding(12).frame(width: 555, height: 320)
          }
        }.padding(11).background(Color.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
        HStack {
          Text(L("参考往来 · 已选 %@ 封", chosen.count)).font(.headline)
          Spacer()
          Button(L("最近 5 封")) { chosen = conversation.selectedByDefault }
          Button(L("同一对话")) {
            chosen = Set(
              conversation.earlier.filter {
                !$0.path.isEmpty && $0.thread == conversation.target.thread
              }.prefix(60).map(\.row))
          }
          if conversation.earlier.count <= 60 {
            Button(L("全选")) {
              chosen = Set(conversation.earlier.filter { !$0.path.isEmpty }.map(\.row))
            }
          }
          Button(L("清空")) { chosen = [] }
        }
        List(conversation.earlier) { l in
          HStack(spacing: 8) {
            Toggle(
              L("选择"),
              isOn: Binding(
                get: { chosen.contains(l.row) },
                set: { flag in
                  if flag { chosen.insert(l.row) } else { chosen.remove(l.row) }
                })
            ).labelsHidden().toggleStyle(.checkbox).disabled(l.path.isEmpty)
            MailDate(date: l.date, direction: l.sentTo == nil ? L("收") : L("发"))
            Text(verbatim: l.title).lineLimit(1).help(l.title)
            Spacer()
            if l.path.isEmpty { Text(L("未下载")).font(.caption) }
          }.padding(.vertical, 4)
        }.listStyle(.inset)
        Text(L("仅以本机已同步的同地址收发记录作为候选。下一步可删改摘录，确认后才会发送给模型。")).font(.callout).foregroundStyle(
          .secondary)
        if !error.isEmpty { Text(error).foregroundStyle(.red).lineLimit(2) }
        HStack {
          Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
          Spacer()
          if busy { ProgressView().controlSize(.small) }
          Button(L("下一步 · %@ 封", chosen.count + 1)) {
            let selection = chosen
            let conversation = self.conversation
            busy = true
            error = ""
            Task {
              defer { busy = false }
              do {
                prepared = try await Task.detached(priority: .userInitiated) {
                  var p = try conversation.prompt(selected: selection)
                  if let summary = conversation.summary {
                    p.context = L("【已有事项摘要 · 供参考，最新来信优先】\n") + summary + "\n\n" + p.context
                  }
                  return p
                }.value
              } catch { self.error = error.localizedDescription }
            }
          }.keyboardShortcut(.defaultAction).disabled(conversation.target.path.isEmpty)
        }
      }.padding(18).frame(width: Interface.shared.english ? 715 : 620, height: 530).disabled(busy)
    }
  }
}
