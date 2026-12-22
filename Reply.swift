import AppKit
import SwiftUI

// A reply's address list comes only from its target message, never from AI text or history.
struct ReplyAddresses: Codable, Equatable, Sendable {
  var primary: [String]
  var to: [String]
  var cc: [String]
  static func list(_ s: String) -> [String] {
    s.components(separatedBy: CharacterSet(charactersIn: ",，;；"))
      .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
  }
  static func unique(_ addresses: [String], excluding: Set<String> = []) -> [String] {
    var seen = Set(excluding.map { $0.lowercased() })
    return addresses.filter { seen.insert($0.lowercased()).inserted }
  }
  func recipients(all: Bool, own: Set<String>) -> (to: [String], cc: [String]) {
    let recipients = Self.unique(primary + (all ? to : []), excluding: own)
    let copies = all ? Self.unique(cc, excluding: own.union(recipients)) : []
    return (recipients, copies)
  }
  @MainActor static func accounts() throws -> Set<String> {
    let source = """
      tell application "Mail" to set accountAddresses to email addresses of every account
      set resultList to {}
      repeat with groupAddresses in accountAddresses
        repeat with addr in groupAddresses
          set end of resultList to (addr as text)
        end repeat
      end repeat
      return resultList
      """
    var failure: NSDictionary?
    guard let result = NSAppleScript(source: source)?.executeAndReturnError(&failure),
      failure == nil, result.numberOfItems > 0
    else {
      throw Problem(L("无法读取本人邮箱。请在系统设置的「隐私与安全性 → 自动化」允许 ThreadAhead 访问 Mail，或手动填写收件人和抄送。"))
    }
    let addresses = Set(
      (1...result.numberOfItems).compactMap {
        result.atIndex($0)?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
      }.filter { $0.contains("@") })
    guard !addresses.isEmpty else { throw Problem(L("Mail 未返回账户地址，未添加其他收件人。")) }
    return addresses
  }
}

extension Draft {
  var toList: [String] { ReplyAddresses.list(recipient) }
  var ccList: [String] { ReplyAddresses.list(cc ?? "") }
  mutating func selectRecipients(all: Bool, own: Set<String>) {
    guard let headers else { return }
    let people = headers.recipients(all: all, own: own)
    recipient = people.to.joined(separator: ", ")
    cc = people.cc.joined(separator: ", ")
    replyAll = all
  }
  func checkedRecipients() throws -> (to: [String], cc: [String]) {
    let to = ReplyAddresses.unique(toList)
    let copies = ReplyAddresses.unique(ccList, excluding: Set(to))
    if headers != nil && to.isEmpty { throw Problem(L("请选择至少一位收件人。")) }
    guard !subject.contains(where: \.isNewline), !recipient.contains(where: \.isNewline),
      !(cc ?? "").contains(where: \.isNewline),
      (to + copies).allSatisfy({ address in
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty }
          && !address.contains(where: { $0.isWhitespace || "?#&<>:".contains($0) || $0.isNewline })
      })
    else { throw Problem(L("请使用纯邮箱地址，多人之间用逗号分隔。主题与地址不能包含换行。")) }
    return (to, copies)
  }
}

struct ReplyAudience: View {
  @Binding var draft: Draft
  var showAddresses = false
  @State private var notice = ""
  private struct Selection: Identifiable {
    let id = UUID()
    let to: [String]
    let cc: [String]
  }
  @State private var editing: Selection?
  @State private var candidates: [String] = []
  @State private var copies: [String] = []
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 10) {
        Picker(L("回复范围"), selection: Binding(get: { draft.replyAll == true }, set: select)) {
          Text(L("回复")).tag(false)
          Text(L("回复全部")).tag(true)
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
        if showAddresses {
          let names =
            draft.recipient
            + (draft.ccList.isEmpty ? "" : L("   抄送 ") + draft.ccList.joined(separator: ", "))
          Text(verbatim: names).lineLimit(1).truncationMode(.middle).help(names).font(.callout)
            .foregroundStyle(.secondary)
        } else {
          Text(L("收件人 %@ · 抄送 %@", draft.toList.count, draft.ccList.count)).foregroundStyle(
            .secondary
          )
          .font(.callout)
        }
        Spacer()
        Button(L("选择收件人"), systemImage: "person.2") { openPicker() }
          .popover(item: $editing) { selection in
            VStack(alignment: .leading, spacing: 12) {
              HStack {
                Text(L("选择收件人")).font(.headline)
                Spacer()
                Button(L("完成")) { editing = nil }
              }
              ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                  group(L("收件人"), selection.to, false)
                  group(L("抄送"), selection.cc, true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 3)
              }.frame(
                height: min(330, CGFloat(62 + 27 * (selection.to.count + selection.cc.count))))
              Text(L("仅在本机修改。切换回复范围会按原信重选。")).font(.caption).foregroundStyle(.secondary)
            }.padding(16).frame(width: 430)
          }
      }
      if !notice.isEmpty {
        Text(notice).foregroundStyle(.orange).font(.callout).fixedSize(
          horizontal: false, vertical: true)
      }
    }
  }
  func select(_ all: Bool) {
    do {
      let own: Set<String> = all ? try ReplyAddresses.accounts() : []
      var choice = draft
      choice.selectRecipients(all: all, own: own)
      candidates = choice.toList
      copies = choice.ccList
      draft = choice
      notice = ""
    } catch { notice = error.localizedDescription }
  }
  func openPicker() {
    let to = ReplyAddresses.unique(candidates + draft.toList)
    let cc = ReplyAddresses.unique(copies + draft.ccList, excluding: Set(to))
    editing = Selection(to: to, cc: cc)
    candidates = to
    copies = cc
  }
  @ViewBuilder func group(_ name: String, _ list: [String], _ isCopy: Bool) -> some View {
    if !list.isEmpty {
      Text(name).foregroundStyle(.secondary).font(.caption.bold())
      ForEach(list, id: \.self) { address in
        Toggle(
          isOn: Binding(
            get: { (isCopy ? draft.ccList : draft.toList).contains(address) },
            set: { include in
              var current = isCopy ? draft.ccList : draft.toList
              if include { current.append(address) } else { current.removeAll { $0 == address } }
              let text = ReplyAddresses.unique(current).joined(separator: ", ")
              if isCopy { draft.cc = text } else { draft.recipient = text }
            })
        ) { Text(verbatim: address).lineLimit(2) }.toggleStyle(.checkbox)
      }
    }
  }
}

struct MailMaterial {
  static func block(date: Date, role: String, subject: String, body: String, limit: Int) -> String {
    let formatted = date.uiDate(
      .dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(
        .twoDigits))
    let title = subject.split(whereSeparator: \.isNewline).joined(separator: " ")
    let first = body.range(
      of:
        #"(?i)\s(?:>\s|-----original message|-----forwarded message|From: .{1,150}? Sent: |发件人：.{1,150}?发送时间：|On .{1,170}? wrote:)"#,
      options: .regularExpression)
    let current = String(body[..<(first?.lowerBound ?? body.endIndex)]).trimmingCharacters(
      in: .whitespacesAndNewlines)
    let excerpt = String(current.prefix(limit))
    return L(
      "【%@】 %@\n主题  %@\n正文\n%@", role, formatted, title, excerpt.isEmpty ? L("（暂无可读正文）") : excerpt)
      + (current.count > limit ? L("…（截取）") : "")
  }
  static func timeline(_ blocks: [String]) -> String {
    L("邮件时间线 · 共 %@ 封 · 从早到晚\n", blocks.count)
      + blocks.enumerated().map { n, b in L("\n第 %@ 封  ", n + 1) + b }.joined(separator: "\n")
  }
}

struct ChatTurn: Identifiable {
  let id = UUID()
  let mode: String
  let request: String
  var response: String
  var originalText: String?
  var note: String = ""
  var isDraft: Bool { mode == "写回复" }
}
