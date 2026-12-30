import AppKit
import SwiftUI

@_silgen_name("review_body") private func reviewBody(_ path: UnsafePointer<CChar>)
  -> UnsafeMutablePointer<CChar>
struct Letter: Identifiable, Decodable, Sendable {
  let row: Int, account: String, sender: String, name: String, subject: String, received: Int
  var unread: Bool
  let flagged: Bool, summary: String, thread: String, path: String
  var sentTo: [String]? = nil
  var sentNames: [String]? = nil
  var sentAt: Int? = nil
  var localCopy: Bool? = nil
  var isSent: Bool { sentTo != nil }
  var sentLabel: String {
    guard let addresses = sentTo, let first = addresses.first else { return L("未显示收件人") }
    let name = sentNames?.first ?? ""
    let label = name.isEmpty ? first : name
    return addresses.count > 1 ? L("%@ 等 %@ 人", label, addresses.count) : label
  }
  var displayDate: Date { Date(timeIntervalSince1970: TimeInterval(sentAt ?? received)) }
  var listDate: String {
    if !isSent { return date.uiDate(.dateTime.month().day()) }
    if Calendar.current.isDateInToday(displayDate) {
      return displayDate.uiDate(date: .omitted, time: .shortened)
    }
    if Calendar.current.isDate(displayDate, equalTo: .now, toGranularity: .year) {
      return displayDate.uiDate(.dateTime.month().day())
    }
    return displayDate.uiDate(.dateTime.year(.twoDigits).month(.twoDigits).day(.twoDigits))
  }
  var messageToken: Int64? = nil
  var inReplyTo: String? = nil
  var replyAddress: String? = nil
  var junk: String? = nil
  var learning: String? = nil
  var mailKey: String { "\(received):\(sender.lowercased()):\(subject)" }
  var junkSource: String {
    switch junk {
    case "邮箱已标为垃圾邮件": return "邮箱已判"
    case "手动标记": return "手动标记"
    case nil: return ""
    default: return "本机识别"
    }
  }
  var id: Int { row }
  var date: Date { Date(timeIntervalSince1970: TimeInterval(received)) }
  var display: String { name.isEmpty ? (sender.isEmpty ? L("未知发件人") : sender) : name }
  var title: String { subject.isEmpty ? L("（无主题）") : subject }
  var contact: String { sender.isEmpty ? "unknown-\(row)" : sender }
  func content() throws -> MessageText {
    guard !path.isEmpty else { throw Problem(L("此邮件尚未下载到本机。请在 Mail 中同步后刷新。")) }
    let p = path.withCString { reviewBody($0) }
    defer { reviewFree(p) }
    let data = Data(bytes: p, count: strlen(p))
    if let error = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] {
      throw Problem(readerNote(error))
    }
    return try JSONDecoder().decode(MessageText.self, from: data)
  }
}
struct MessageText: Decodable, Sendable {
  let original, reply, recipients, text: String
  let attachments: Int, limited: Bool
  var ownText: String? = nil
  var cc: String = ""
  func event(_ l: Letter) -> Event {
    Event(
      id: original.isEmpty ? "row:\(l.row):\(l.received)" : original, original: original,
      sender: l.sender, subject: l.subject, received: l.received, key: l.thread, stage: "todo",
      due: "", evidence: "", excerpt: String(text.prefix(1300)), flagged: l.flagged)
  }
}
// Local and server Sent folders sometimes store the same send with different IDs.
private struct SentCopyKey: Hashable {
  let sender, subject: String
  let time: Int
  let recipients: [String]
  init(_ letter: Letter) {
    sender = letter.sender.lowercased()
    subject = letter.subject
    time = letter.sentAt ?? letter.received
    recipients = (letter.sentTo ?? []).sorted()
  }
}

struct Conversation: Identifiable, Sendable {
  var id: String
  var mail: [Letter]
  var newest: Letter { mail[0] }
  var unread: Int { mail.filter(\.unread).count }
  static func list(
    _ letters: [Letter], folder: String, box: String, q: String, pins: Set<String>,
    aliases: [String: String]
  ) -> [Self] {
    let terms = q.lowercased().split(separator: " ").map(String.init)
    let hits = letters.filter { l in
      if (folder == "sent") != l.isSent { return false }
      if (folder == "junk") != (l.junk != nil) { return false }
      if !box.isEmpty && l.account != box { return false }
      if folder == "unread" && !l.unread { return false }
      if folder == "flag" && !l.flagged { return false }
      if folder == "pins" && !pins.contains(l.contact) { return false }
      if terms.isEmpty { return true }
      var searchable = [l.subject, l.sender, l.name, l.summary, aliases[l.contact] ?? ""]
      if let addresses = l.sentTo {
        searchable += addresses
        searchable += l.sentNames ?? []
        searchable += addresses.compactMap { aliases[$0] }
      }
      let text = searchable.joined(
        separator: " "
      ).lowercased()
      return terms.allSatisfy { text.contains($0) }
    }
    if folder == "sent" {
      let copies = Dictionary(grouping: hits, by: SentCopyKey.init)
      let rows = copies.flatMap { key, records -> [Letter] in
        guard box.isEmpty, records.count == 2, !key.sender.isEmpty, !key.recipients.isEmpty,
          records.contains(where: { $0.localCopy == true }),
          let server = records.first(where: { $0.localCopy == false })
        else { return records }
        return [server]
      }
      return rows.sorted { a, b in
        if a.displayDate != b.displayDate { return a.displayDate > b.displayDate }
        return a.row > b.row
      }.map { Self(id: String($0.row), mail: [$0]) }
    }
    if folder == "all" || folder == "junk" {
      return hits.map { Self(id: String($0.id), mail: [$0]) }
    }
    return Dictionary(grouping: hits, by: \.contact).map { Self(id: $0.key, mail: $0.value) }.sorted
    {
      let a = pins.contains($0.id)
      let b = pins.contains($1.id)
      if a != b { return a }
      if $0.newest.received == $1.newest.received { return $0.newest.row > $1.newest.row }
      return $0.newest.received > $1.newest.received
    }
  }
}
struct Draft: Codable, Identifiable {
  var id = UUID()
  var recipient = "", subject = "", text = ""
  var replyContext: String?
  var date = Date()
  var headers: ReplyAddresses?
  var cc: String?
  var replyAll: Bool?
  var target: MailTarget?
  static func reply(_ letter: Letter, _ body: MessageText) -> Self {
    let subject = letter.subject
    let headers = ReplyAddresses(
      primary: ReplyAddresses.list(body.reply.isEmpty ? letter.sender : body.reply),
      to: ReplyAddresses.list(body.recipients), cc: ReplyAddresses.list(body.cc))
    return Self(
      recipient: ReplyAddresses.unique(headers.primary).joined(separator: ", "),
      subject: subject.lowercased().hasPrefix("re:") ? subject : "Re: " + subject,
      replyContext: String((body.ownText ?? body.text).prefix(4500)), headers: headers, cc: "",
      replyAll: false, target: MailTarget(row: letter.row, messageID: body.original))
  }
  func newMessageURL() throws -> URL {
    guard replyContext == nil && target == nil else { throw Problem(L("回复请从原信打开。")) }
    let people = try checkedRecipients()
    let to = people.to.joined(separator: ",")
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    let address = to.addingPercentEncoding(
      withAllowedCharacters: allowed.union(CharacterSet(charactersIn: "@,")))!
    let carbon =
      people.cc.isEmpty
      ? ""
      : "cc=" + people.cc.joined(separator: ",").addingPercentEncoding(
        withAllowedCharacters: allowed.union(CharacterSet(charactersIn: "@,")))! + "&"
    guard
      let url = URL(
        string:
          "mailto:\(address)?\(carbon)subject=\(subject.addingPercentEncoding(withAllowedCharacters:allowed)!)&body=\(text.addingPercentEncoding(withAllowedCharacters:allowed)!)"
      )
    else { throw Problem(L("无法构建邮件草稿。")) }
    return url
  }
}

struct MailChange {
  let letter: Letter
  let before: Bool?
  let movedToJunk: Bool
}
extension Model {
  func markRead(_ requested: [Letter]) {
    guard !markingRead else { return }
    let current = Set(letters.lazy.filter(\.unread).map(\.row))
    let targets = requested.filter { $0.unread && current.contains($0.row) }
    guard !targets.isEmpty else { return }
    markingRead = true
    Task {
      defer { markingRead = false }
      do {
        let confirmed = try await Task.detached(priority: .userInitiated) {
          try MailReply.markRead(targets)
        }.value
        var next = letters
        for i in next.indices where confirmed.contains(next[i].row) { next[i].unread = false }
        setLetters(next + junkLetters, sent: sent, patterns: patterns)
        if confirmed.count != targets.count {
          readError = L("有 %@ 封邮件未能确认已读，请在 Mail 中核对。", targets.count - confirmed.count)
        }
      } catch { readError = error.localizedDescription }
    }
  }
  func moveMail(_ letter: Letter, toJunk: Bool, undo: Bool = false) {
    guard !blocked && !sortingJunk else { return }
    let previous = history.config
    var config = previous
    var choices = config.junkChoices ?? [:]
    let change = MailChange(letter: letter, before: choices[letter.mailKey], movedToJunk: toJunk)
    choices[letter.mailKey] = undo ? mailChange?.before : toJunk
    config.junkChoices = choices
    sortingJunk = true
    Task {
      defer { sortingJunk = false }
      do {
        let batch = try await Task.detached(priority: .userInitiated) {
          [threads = history.tracked, config] in
          try Batch.read(threads, plan: config)
        }.value
        guard previous == history.config else { throw Problem(L("设置已更改，请重新选择邮件。")) }
        var next = history
        next.tracking = config
        next.update(batch)
        try commit(next)
        setLetters(batch.letters, sent: batch.sent, patterns: batch.patterns)
        completion = nil
        mailChange = undo ? nil : change
      } catch { self.error = error.localizedDescription }
    }
  }
  func update(_ edit: (inout History) -> Void) {
    guard !blocked else { return }
    var h = history
    edit(&h)
    do { try commit(h) } catch { self.error = error.localizedDescription }
  }
  func saveDraft(_ draft: Draft, baseline: String? = nil) throws {
    guard !blocked else { throw Problem(L("本机历史不可写，无法保存草稿。")) }
    var h = history
    var list = h.drafts ?? []
    let didEdit = list.first(where: { $0.id == draft.id })?.text != draft.text
    list.removeAll { $0.id == draft.id }
    var copy = draft
    copy.date = Date()
    list.insert(copy, at: 0)
    h.drafts = list
    try commit(h)
    if let baseline, didEdit {
      var style = WritingStyle.current
      if style.learning {
        style.learn(draft, from: baseline)
        UserDefaults.standard.set(try JSONEncoder().encode(style), forKey: WritingStyle.key)
      }
    }
  }
  func togglePin(_ address: String) {
    update { h in
      var pins = h.pinned ?? []
      if !pins.insert(address).inserted { pins.remove(address) }
      h.pinned = pins
    }
  }
  func track(_ letter: Letter, _ body: MessageText) {
    let event = body.event(letter)
    if let old = history.messages[event.id], let item = items.first(where: { $0.id == old.group }) {
      editing = item
    } else {
      editing = Item(events: [event], decision: history.decisions[event.group])
    }
  }
  func title(_ l: Letter) -> String {
    l.isSent ? l.sentLabel : history.aliases?[l.contact] ?? l.display
  }
  func boxName(_ id: String) -> String { history.aliases?[id] ?? L("账户 · %@", id.prefix(6)) }
}

struct Avatar: View {
  var name: String
  var body: some View {
    let colors: [Color] = [.teal, .indigo, .orange, .blue, .purple, .mint, .pink]
    let color = colors[Int(name.utf8.first ?? 0) % colors.count]
    Text(String(name.trimmingCharacters(in: .punctuationCharacters).prefix(1)).uppercased()).font(
      .system(size: 15, weight: .semibold, design: .rounded)
    ).foregroundStyle(color).frame(width: 35, height: 35).background(
      color.opacity(0.13), in: Circle())
  }
}
struct SenderRow: View {
  let group: Conversation
  let name: String
  let pin: Bool
  let junkFilter: String

  var body: some View {
    let top = group.newest
    let unread = group.unread
    HStack(spacing: 10) {
      Avatar(name: name)
        .overlay(alignment: .topTrailing) {
          if unread > 0 {
            Circle().fill(Color.accentColor).frame(width: 7, height: 7)
              .accessibilityLabel(L("%@ 封未读", unread))
          }
        }
      VStack(alignment: .leading, spacing: 4) {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
          if pin { Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange) }
          Text(verbatim: name).font(.headline).lineLimit(1).help(name)
          if group.mail.count > 1 {
            Text(L("%@ 封", group.mail.count)).font(.caption).foregroundStyle(.secondary).fixedSize()
          }
          Spacer(minLength: 0)
          Text(top.listDate).font(.caption)
            .foregroundStyle(.secondary).fixedSize()
        }
        HStack(alignment: .firstTextBaseline, spacing: 6) {
          if top.flagged { Image(systemName: "flag.fill").font(.caption2).foregroundStyle(.red) }
          Text(verbatim: top.title).lineLimit(1).font(.callout).help(top.title)
            .frame(maxWidth: .infinity, alignment: .leading)
          HStack(spacing: 4) {
            if top.localCopy == true {
              Text(L("本机副本"))
            } else if top.junk != nil {
              if top.learning != nil && junkFilter != "建议复查" {
                Text(L("建议复查"))
              } else if junkFilter == "全部" {
                Text(L(top.junkSource))
              }
            } else {
              if top.learning != nil {
                Image(systemName: "brain").help(L("分类记忆")).accessibilityLabel(L("分类记忆"))
              }
              if unread > 1 { Text(L("%@ 未读", unread)) }
            }
          }.font(.caption).foregroundStyle(.secondary).fixedSize()
        }
      }
    }.padding(.vertical, 6).contentShape(Rectangle())
  }
}

struct Reader: View {
  @ObservedObject var model: Model
  let group: Conversation
  @State private var position = 0
  @State private var loaded: MessageText?
  @State private var issue = ""
  @State private var rename = false
  @State private var alias = ""
  @State private var history = false
  var body: some View {
    let mail = group.mail
    let index = min(position, mail.count - 1)
    let l = mail[index]
    let pin = model.history.pinned?.contains(l.contact) == true
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 11) {
        Avatar(name: model.title(l))
        VStack(alignment: .leading, spacing: 3) {
          Text(model.title(l)).font(.headline).lineLimit(1)
          Text(l.isSent ? L("发件人  ") + l.sender : l.sender).foregroundStyle(.secondary).font(
            .caption
          )
          .textSelection(.enabled)
          .lineLimit(1)
        }
        Spacer()
        if l.isSent {
          Label(l.localCopy == true ? L("本机副本") : L("已发送"), systemImage: "paperplane.fill")
            .foregroundStyle(.secondary).fixedSize()
            .help(L("来自 Apple Mail 已发送邮箱，不能确认对方已收到。"))
        } else if l.junk == nil {
          if l.unread {
            Button(L("标为已读"), systemImage: "envelope.open") { model.markRead([l]) }
              .labelStyle(.iconOnly).help(L("在 Apple Mail 中标为已读")).disabled(model.markingRead)
          }
          Button(L("移到垃圾邮件"), systemImage: "exclamationmark.octagon") {
            model.moveMail(l, toJunk: true)
          }.labelStyle(.iconOnly).help(L("仅在 ThreadAhead 标记为垃圾邮件")).disabled(model.sortingJunk)
          Button(pin ? L("取消置顶") : L("置顶"), systemImage: pin ? "pin.fill" : "pin") {
            model.togglePin(l.contact)
          }.labelStyle(.iconOnly)
          Button(L("备注"), systemImage: "pencil") {
            alias = model.history.aliases?[l.contact] ?? ""
            rename = true
          }.labelStyle(.iconOnly)
        }
        if mail.count > 1 {
          Button(L("较新"), systemImage: "chevron.left") { position = index - 1 }.disabled(index == 0)
            .labelStyle(.iconOnly)
          Button("\(index+1) / \(mail.count)") { history = true }.monospacedDigit()
            .popover(isPresented: $history) {
              VStack(alignment: .leading) {
                Text(L("往来邮件")).font(.headline).padding([.horizontal, .top])
                List(mail) { m in
                  Button {
                    position = mail.firstIndex { $0.id == m.id } ?? 0
                    history = false
                  } label: {
                    VStack(alignment: .leading, spacing: 5) {
                      Text(m.title).lineLimit(2)
                      Text(m.date.uiDate()).font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                  }.buttonStyle(.plain).padding(.vertical, 5)
                }
              }.frame(width: 390, height: 390)
            }
          Button(L("较早"), systemImage: "chevron.right") { position = index + 1 }.disabled(
            index + 1 == mail.count
          ).labelStyle(.iconOnly)
        }
      }.padding(17)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 15) {
          if let why = l.learning {
            VStack(alignment: .leading, spacing: 5) {
              Label(l.junk == nil ? L("分类记忆 · 已保留在收件箱") : L("建议复查"), systemImage: "brain")
                .font(.callout.bold()).foregroundStyle(l.junk == nil ? Color.teal : Color.orange)
              Text(readerNote(why) + (l.junk == nil ? "" : L("请确认这封邮件是否也要恢复。"))).font(.callout)
                .fixedSize(
                  horizontal: false, vertical: true)
            }
          }
          if let reason = l.junk {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Label(L(l.junkSource), systemImage: "exclamationmark.octagon").font(.headline)
                  .foregroundStyle(.orange)
                Spacer()
                Button(L("不是垃圾邮件"), systemImage: "tray.and.arrow.up") {
                  model.moveMail(l, toJunk: false)
                }.disabled(model.sortingJunk)
              }
              if l.junkSource == "本机识别" { Text(verbatim: readerNote(reason)).font(.callout) }
              Text(
                model.history.config.pauseLearning == true
                  ? L("只在 ThreadAhead 恢复此邮件。分类学习已暂停。") : L("恢复后会在本机记住这次纠正，不会移动服务器邮件。")
              ).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }.padding(13).background(
              Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
          }
          Text(verbatim: l.title).font(.system(size: 22, weight: .semibold)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          Text(
            "\(model.boxName(l.account))  ·  \(l.displayDate.uiDate(date:.long,time:.shortened))"
          )
          .foregroundStyle(.secondary).font(.callout)
          if let b = loaded {
            if !b.recipients.isEmpty {
              Text(L("收件人  ") + b.recipients).font(.caption).foregroundStyle(.secondary)
                .textSelection(
                  .enabled)
            }
            if !b.cc.isEmpty {
              DisclosureGroup(L("抄送 · %@ 人", ReplyAddresses.list(b.cc).count)) {
                Text(verbatim: b.cc).textSelection(.enabled).frame(
                  maxWidth: .infinity, alignment: .leading)
              }.font(.caption).foregroundStyle(.secondary)
            }
            if l.junk == nil && !l.isSent {
              ViewThatFits(in: .horizontal) {
                controls(l, b)
                controls(l, b).labelStyle(.iconOnly)
              }
            } else {
              Button(L("在 Mail 中查看原信"), systemImage: "arrow.up.right") { b.event(l).openMail() }
                .disabled(b.original.isEmpty)
            }
            if b.attachments > 0 || b.limited {
              Label(
                b.limited ? L("本机内容不完整，请打开原信查看。") : L("含 %@ 个附件或内嵌文件，请在原信中查看。", b.attachments),
                systemImage: "paperclip"
              ).font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            Text(verbatim: b.text.isEmpty ? L("本机没有可显示的文本，请打开原信。") : b.text).font(.system(size: 14))
              .lineSpacing(6).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          } else if !issue.isEmpty {
            if let to = l.sentTo, !to.isEmpty {
              Text(L("收件及抄送  ") + to.joined(separator: ", ")).font(.caption).textSelection(.enabled)
            }
            Text(issue).foregroundStyle(.secondary)
            Text(verbatim: l.summary).textSelection(.enabled)
          } else {
            ProgressView()
          }
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
      }.id(l.id)
    }.task(id: l.id) {
      loaded = nil
      issue = ""
      do {
        let result = try await Task.detached { try l.content() }.value
        if !Task.isCancelled { loaded = result }
      } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }.alert(L("发件人备注"), isPresented: $rename) {
      TextField(L("清空可恢复原名"), text: $alias)
      Button(L("取消"), role: .cancel) {}
      Button(L("保存")) {
        model.update { h in
          var a = h.aliases ?? [:]
          a[l.contact] = alias.isEmpty ? nil : alias
          h.aliases = a
        }
      }
    }
  }
  func controls(_ l: Letter, _ b: MessageText) -> some View {
    HStack {
      Button(L("回复"), systemImage: "arrowshape.turn.up.left") { model.draft = Draft.reply(l, b) }
        .buttonStyle(.borderedProminent)
      Menu(L("跟踪"), systemImage: "checklist") {
        Button(L("跟踪此对话")) { model.track(l, b) }
        Button(L("为此发件人创建规则")) {
          model.ruleFrom = l.sender
          model.settings = .tracking
        }.disabled(l.sender.isEmpty)
      }.fixedSize()
      Button(L("AI 回复"), systemImage: "sparkles") {
        model.replySource = Correspondence(target: l, inbox: model.letters, sent: model.sent)
      }
      Button(L("原信"), systemImage: "arrow.up.right") { b.event(l).openMail() }.disabled(
        b.original.isEmpty)
    }
  }
}
