import SwiftUI
import UniformTypeIdentifiers

struct Rule: Codable, Identifiable, Equatable {
  var id = UUID().uuidString
  var name = ""
  var enabled = true
  var senders = ""
  var include = ""
  var exclude = ""
  var waiting = ""
  var finish = ""
  var scope = "subject"
  var grouping = "thread"
  var stage = "todo"
  var days = 0
  var all = false
  var autoAI = false
  static func terms(_ source: String) -> [String] {
    source.components(separatedBy: CharacterSet(charactersIn: ",，;；\n")).map {
      $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }.filter { !$0.isEmpty }
  }
  var issue: String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return L("请给这项追踪取一个名字。") }
    if Self.terms(include).isEmpty && Self.terms(senders).isEmpty {
      return L("至少设置一个关键词或发件人，避免意外匹配全部邮件。")
    }
    if Self.terms(senders).contains(where: { s in
      !s.contains("@") || s.hasSuffix("@") || s.contains(" ")
    }) {
      return L("发件人请使用邮箱地址或 @example.com 形式的域名。")
    }
    return nil
  }
  var compiled: [String: Any] {
    [
      "id": id, "senders": Self.terms(senders), "include": Self.terms(include),
      "exclude": Self.terms(exclude), "waiting": Self.terms(waiting), "finish": Self.terms(finish),
      "scope": scope, "grouping": grouping, "stage": stage, "days": days, "all": all,
    ]
  }
  static var examples: [Rule] {
    [
      Rule(
        name: L("客户工单"), include: "工单, ticket, support request", exclude: "满意度, survey",
        waiting: "处理中, in progress, pending", finish: "已解决, 已关闭, resolved, closed",
        grouping: "number", days: 2),
      Rule(
        name: L("合同与审批"), include: "合同, 待签署, 审批, signature requested, approval request",
        waiting: "待审批, 已提交, under review", finish: "已通过, 已批准, 已签署, signed by all, approved",
        grouping: "number", days: 3),
      Rule(
        name: L("求职与面试"),
        include:
          "面试, 笔试邀请, 已收到申请, 已收到你的申请, 投递成功, 录用通知, interview, application received, thank you for applying, offer letter, job offer",
        exclude: "职位推荐, 职位订阅, job alert, recommended jobs, interview tips",
        waiting:
          "已收到申请, 已收到你的申请, 投递成功, 面试反馈待定, 面试已完成, application received, thank you for applying, application under review",
        finish: "不再推进, 未通过筛选, 职位已关闭, not moving forward, position filled, position has been filled",
        days: 3),
      Rule(
        name: L("订单物流"), include: "订单, 运单, shipment, order #", exclude: "优惠, 推荐",
        waiting: "发货, shipped, dispatched", finish: "已签收, 已取消, delivered, cancelled",
        grouping: "number", stage: "waiting", days: 7),
      Rule(
        name: L("财务与报销"), include: "报销, 发票, invoice, reimbursement", waiting: "审核中, submitted",
        finish: "已打款, 已报销, payment received, reimbursed", grouping: "number", days: 5),
      Rule(
        name: L("课程作业"), include: "作业, assignment, coursework, 课程项目",
        finish: "已提交, submitted, graded",
        days: 3),
    ]
  }
}
struct TrackingConfig: Codable, Equatable {
  var general = true
  var reviews = false
  var papers = false
  var rules: [Rule] = []
  var autoGeneral = false
  var autoResearch = false
  var junkChoices: [String: Bool]?
  var pauseLearning: Bool?
  var excludedSamples: Set<String>?
  func payload(threads: [String]) throws -> String {
    let obj: [String: Any] = [
      "general": general, "reviews": reviews, "papers": papers, "threads": threads,
      "rules": rules.filter(\.enabled).map(\.compiled),
      "junk": junkChoices ?? [:],
      "pause_learning": pauseLearning == true, "excluded_samples": Array(excludedSamples ?? []),
    ]
    return String(decoding: try JSONSerialization.data(withJSONObject: obj), as: UTF8.self)
  }
  func enabled(_ e: Event) -> Bool {
    switch e.source {
    case "review": return reviews
    case "paper": return papers
    case "general": return general
    default: return rules.contains { $0.id == e.source && $0.enabled }
    }
  }
  func automatic(_ e: Event) -> Bool {
    switch e.source {
    case "review", "paper": return autoResearch
    case "general": return autoGeneral
    default: return rules.contains { $0.id == e.source && $0.enabled && $0.autoAI }
    }
  }
  func label(_ source: String) -> String {
    switch source {
    case "review": return L("审稿")
    case "paper": return L("投稿与返修")
    case "general": return L("通用追踪")
    default: return rules.first { $0.id == source }?.name ?? L("自定义")
    }
  }
}
extension Event {
  var source: String {
    if key.hasPrefix("rule:") { return String(key.dropFirst(5).prefix(while: { $0 != ":" })) }
    if key.hasPrefix("paper:") { return "paper" }
    if key.hasPrefix("thread:") { return "general" }
    return "review"
  }
}
extension History {
  var config: TrackingConfig {
    if let tracking { return tracking }
    return TrackingConfig(
      reviews: messages.values.contains { $0.source == "review" },
      papers: messages.values.contains { $0.source == "paper" })
  }

}
extension Model {
  func apply(
    _ plan: TrackingConfig, memory: String, labels: [String: String], accounts: [String],
    groups: [SmartGroup]
  )
    async throws
  {
    guard !blocked else { throw Problem(L("历史文件不可读，未修改设置。")) }
    let rescan = history.config != plan
    var batch: Batch?
    if rescan {
      batch = try await Task.detached(priority: .userInitiated) { [threads = history.tracked] in
        try Batch.read(threads, plan: plan)
      }.value
    }
    var next = history
    next.memory = memory
    if groups != history.eventGroups { next.smartGroups = groups }
    var all = history.aliases ?? [:]
    for a in accounts { all[a] = labels[a] }
    next.aliases = all
    guard let batch else {
      if next.smartGroups != history.smartGroups || memory != (history.memory ?? "")
        || all != (history.aliases ?? [:])
      {
        try commit(next)
      }
      return
    }
    let changed = Set(
      history.config.rules.filter { existing in
        guard let updated = plan.rules.first(where: { $0.id == existing.id }) else { return true }
        return updated.enabled && updated != existing
      }.map(\.id))
    if !changed.isEmpty {
      let found = Set(batch.events.map(\.id))
      for event in next.messages.values
      where changed.contains(event.source) && !found.contains(event.id)
        && next.decisions[event.group] == nil
      {
        next.messages[event.id] = nil
        next.ai[event.id] = nil
      }
    }
    next.tracking = plan
    next.update(batch)
    try commit(next)
    setLetters(batch.letters, sent: batch.sent, patterns: batch.patterns)
  }
}
var aiNotice: String {
  L("开启后，新识别的活跃事项会将最近最多 3 封邮件的日期、标题和每封最多 1,300 字的摘录发送到设置的模型服务。自定义规则单独授权。默认关闭。")
}

struct RuleEditor: View {
  @State var rule: Rule
  let classification: TrackingConfig
  let groups: [SmartGroup]
  @State var createGroup: Bool
  let onSave: (Rule, Bool) -> Void
  @Environment(\.dismiss) var dismiss
  @State private var result: [Event] = []
  @State private var tested = false
  @State private var busy = false
  @State private var error = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(L("定义追踪规则")).font(.title2.bold())
      Text(L("多项用逗号分开，不区分大小写。发件人和关键词同时填写时，两者都要符合。")).foregroundStyle(.secondary).font(.callout)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 11) {
            field(L("名称"), L("例如：供应商交付"), $rule.name)
            field(L("发件人"), L("完整邮箱地址或 @example.org，空白表示不限"), $rule.senders)
            field(L("触发词"), L("例如：交付，发货，shipment"), $rule.include)
            GridRow {
              Picker(L("匹配"), selection: $rule.scope) {
                Text(L("仅标题")).tag("subject")
                Text(L("标题及正文")).tag("body")
              }.labelsHidden().frame(width: Interface.shared.english ? 156 : 116)
              Toggle(L("需要包含所有触发词"), isOn: $rule.all)
            }
            field(L("排除词"), L("例如：广告，促销，newsletter"), $rule.exclude)
            field(L("转为等回复"), L("例如：已受理，审核中"), $rule.waiting)
            field(L("自动结束"), L("例如：已交付，已完成，closed"), $rule.finish)
          }.textFieldStyle(.roundedBorder)
          Divider()
          HStack {
            Picker(L("关联依据"), selection: $rule.grouping) {
              Text(L("邮件对话")).tag("thread")
              Text(L("标题编号")).tag("number")
              Text(L("同一发件人")).tag("sender")
              Text(L("每封独立")).tag("single")
            }
            Picker(L("初始状态"), selection: $rule.stage) {
              Text(L("我的待办")).tag("todo")
              Text(L("等回复")).tag("waiting")
              Text(L("需你决定")).tag("check")
            }
          }
          Text(L("同一组的后续邮件可直接触发状态变化。结束词优先。按编号关联支持如 #12345、ABC-123 和工单号，缺少编号时按对话。")).font(.caption)
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          Stepper(
            rule.days == 0 ? L("无明确日期时不额外设限") : L("无明确日期时，收信后 %@ 天跟进", rule.days),
            value: $rule.days,
            in: 0...365)
          if !groups.contains(where: { $0.source == rule.id }) {
            Toggle(L("同时创建同名智能事件组"), isOn: $createGroup)
          }
          Toggle(L("自动交给 AI 分析此规则的新事项"), isOn: $rule.autoAI)
          if rule.autoAI {
            Text(aiNotice).font(.caption).foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
          }
          Divider()
          HStack {
            Button(L("本机预览"), systemImage: "magnifyingglass") { preview() }.disabled(
              rule.issue != nil || busy)
            if busy { ProgressView().controlSize(.small) }
            if tested {
              Text(L("%@ 封邮件 · %@ 件事", result.count, Set(result.map(\.group)).count)).font(.callout)
            }
          }
          ForEach(Array(result.suffix(8).reversed()), id: \.id) { e in
            HStack {
              Text(Stage(rawValue: e.stage)?.label ?? "").font(.caption).foregroundStyle(.teal)
              Text(e.subject).lineLimit(1)
              Spacer()
              Text(e.due).font(.caption).foregroundStyle(.secondary)
            }
          }
        }.padding(6)
      }
      HStack {
        let cleanName = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = classification.rules.contains {
          $0.id != rule.id && $0.name.caseInsensitiveCompare(cleanName) == .orderedSame
        }
        let conflict =
          createGroup
          && groups.contains {
            $0.name.caseInsensitiveCompare(
              rule.name.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
          }
        Text(
          rule.issue ?? (duplicate ? L("已有同名规则，请改名。") : conflict ? L("已有同名事件组，请改名或取消同时创建。") : error)
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Spacer()
        Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L("完成")) {
          rule.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
          onSave(rule, createGroup)
          dismiss()
        }.disabled(duplicate || conflict || rule.issue != nil || busy).keyboardShortcut(
          .defaultAction)
      }
    }.padding(22).frame(width: Interface.shared.english ? 765 : 655, height: 630).onChange(of: rule)
    {
      tested = false
      result = []
      error = ""
    }
  }
  func field(_ label: String, _ hint: String, _ value: Binding<String>) -> some View {
    GridRow {
      Text(label)
      TextField(hint, text: value)
    }
  }
  func preview() {
    var test = rule
    test.enabled = true
    let plan = TrackingConfig(
      general: false, rules: [test], junkChoices: classification.junkChoices,
      pauseLearning: classification.pauseLearning, excludedSamples: classification.excludedSamples)
    busy = true
    error = ""
    Task { [snapshot = rule] in
      defer { busy = false }
      do {
        let b = try await Task.detached(priority: .userInitiated) { try Batch.read([], plan: plan) }
          .value
        if snapshot == rule {
          result = b.events
          tested = true
        }
      } catch { self.error = error.localizedDescription }
    }
  }
}

extension Event {
  var availableStages: [Stage] {
    var choices: [Stage] = [.todo, .waiting, .check, .closed]
    if source == "review" { choices.insert(contentsOf: [.invite, .review], at: 0) }
    if source == "paper" { choices.insert(contentsOf: [.revise, .accepted], at: 0) }
    return choices
  }
}
extension History {
  var displayItems: [Item] {
    let plan = config
    let result = items.filter {
      $0.stage != .notice && ($0.decision != nil || (plan.enabled($0.event) && !$0.referenceOnly))
    }
    let matched = Set(
      result.filter { $0.event.key.hasPrefix("rule:") }.flatMap { $0.events.map(\.original) }.filter
      { !$0.isEmpty })
    return result.filter {
      $0.event.source != "general" || $0.decision != nil || !matched.contains($0.event.original)
    }
  }
}

extension Event {
  func expectsReply(summary: String?) -> Bool {
    guard stage == "todo", !original.isEmpty, source != "review", source != "paper",
      allocation == nil, !isReferenceOnly
    else { return false }
    let action = String(summary?.split(whereSeparator: \.isNewline).first ?? "")
    let request = subject + "\n" + excerpt.prefix(1000)
    // Replying to a notification does not complete work in an external system.
    if (action + "\n" + request).range(
      of:
        #"(?i)\b(?:no (?:response|reply) (?:is )?required|do not reply|(?:please |must |need to |could you |can you |would you )(?:review and )?(?:sign|upload|pay|submit|approve))\b|无需回复|不必回复|请勿回复|签署|签字|上传|缴费|付款|提交审稿|审批"#,
      options: .regularExpression) != nil
    {
      return false
    }
    if replyHint != nil { return true }
    if action.range(
      of: #"(?i)^[\s*•-]*(?:回复|回信|答复|回应|reply\b|respond\b)"#, options: .regularExpression) != nil
    {
      return true
    }
    return request.range(
      of:
        #"(?i)\b(?:please (?:reply|respond|confirm|let (?:me|us) know)|(?:could|can|would) you (?:please )?(?:reply|respond|confirm|let (?:me|us) know)|response required|rsvp)\b|(?:请|麻烦|希望)(?:您|你|尽快|及时|直接|邮件|回信|于.{1,20}前){0,3}(?:回复|答复|确认|告知)|请回信"#,
      options: .regularExpression) != nil
  }
}

extension History {
  mutating func matchSentReplies(_ batch: Batch) {
    guard !batch.sent.isEmpty else { return }
    let sent = Dictionary(batch.sent.map { ($0.mailKey, $0) }, uniquingKeysWith: { a, _ in a })
    var replies = [String: [Letter]]()
    for letter in batch.sent {
      if let parent = letter.inReplyTo { replies[parent, default: []].append(letter) }
    }
    var replyAddresses = [String: String]()
    for letter in batch.letters where letter.junk == nil && letter.replyAddress != nil {
      replyAddresses[letter.mailKey] = letter.replyAddress
    }
    var pending = [String: Event]()
    for event in messages.values.sorted(by: { $0.received < $1.received }) {
      // A Sent copy is evidence, not a new "waiting" state that can displace a newer request.
      if let outgoing = sent[event.mailKey] {
        if let request = pending[event.group], event.received > request.received,
          decisions[event.group]?.anchor != event.id,
          outgoing.inReplyTo == request.original
            || (event.stage == "waiting" && request.expectsReply(summary: ai[request.id])
              && messages[request.id]?.replyStatus != .answered)
        {
          messages[event.id]?.replyStatus = .sent
        }
        continue
      }
      if event.replyStatus == .sent { continue }
      pending[event.group] = event.stage == "todo" && event.source == "general" ? event : nil
      guard event.replyStatus != .answered, let candidates = replies[event.original],
        event.expectsReply(summary: ai[event.id])
      else { continue }
      let address = replyAddresses[event.mailKey] ?? event.sender
      let recipients = Set(
        address.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      guard !recipients.isEmpty,
        let reply = candidates.first(where: { letter in
          letter.isSent && letter.junk == nil && (letter.sentAt ?? letter.received) > event.received
            && !recipients.isDisjoint(with: letter.sentTo ?? [])
        })
      else { continue }
      messages[event.id]?.replyStatus = .answered
      if var decision = decisions[event.group], decision.anchor == event.id,
        decision.stage == .todo,
        let last, (reply.sentAt ?? reply.received) > Int(last.timeIntervalSince1970)
      {
        decision.stage = .closed
        decision.due = ""
        decisions[event.group] = decision
      }
    }
  }
}

extension Rule {
  static func fromInstruction(_ input: String) async throws -> Rule {
    let request =
      Interface.shared.english
      ? """
      Convert the description into a local mail tracking rule. Return one JSON object only. Provide these fields: name (short string), senders (explicit addresses or @domains), include (triggers), exclude (ignore), waiting (waiting for a reply), finish (done). The last five are comma-separated strings, empty if unspecified. scope is subject or body, grouping is thread, number, sender or single. stage is todo, waiting or check. days is an integer from 0 to 365, 0 unless requested. all is a boolean requiring all triggers. Use email wording, no regex, no invented addresses.
      """
      : """
      把用户的需求转换成一条本地邮件追踪规则。只输出单个 JSON 对象，所有字段均必填，不要 Markdown。name 是短名称；senders 是用户明确提供的邮箱地址或 @域名；include 是触发词；exclude 是排除词；waiting 是转为等回复的词；finish 是结束词。这五项均用字符串，多个值用英文逗号隔开，没有则为空字符串。scope 仅 subject 或 body，分别代表标题或标题加正文。grouping 仅 thread、number、sender、single，分别为同一对话、标题编号、同一发件人、单封。stage 仅 todo、waiting、check。days 是用户指定的默认跟进天数，未提供填 0，整数 0 到 365。all 是布尔值，表示是否要求全部触发词同时出现。不能捏造用户未指定的地址。需要匹配邮件真实用语，不要输出正则表达式。
      """
    return try parseSuggestion(try await Assistant.complete(instruction: request, context: input))
  }
  func templateJSON() throws -> Data {
    let fields: [String: Any] = [
      "name": name, "senders": "", "include": include, "exclude": exclude, "waiting": waiting,
      "finish": finish, "scope": scope, "grouping": grouping, "stage": stage, "days": days,
      "all": all,
    ]
    return try JSONSerialization.data(
      withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
  }
  static func imported(_ data: Data) throws -> Rule {
    guard data.count <= 65536, let raw = String(data: data, encoding: .utf8) else {
      throw Problem(L("请选择不超过 64 KB 的 UTF-8 规则文件。"))
    }
    let rule = try parseSuggestion(raw)
    if let issue = rule.issue { throw Problem(issue) }
    return rule
  }
  static func parseSuggestion(_ raw: String) throws -> Rule {
    struct Suggested: Decodable {
      let name, senders, include, exclude, waiting, finish, scope, grouping, stage: String
      let days: Int
      let all: Bool
    }
    guard let r = try? JSONDecoder().decode(Suggested.self, from: Data(raw.utf8)),
      ["thread", "number", "sender", "single"].contains(r.grouping),
      ["subject", "body"].contains(r.scope), ["todo", "waiting", "check"].contains(r.stage),
      (0...365).contains(r.days)
    else { throw Problem(L("无法解析追踪规则，请检查 JSON 字段、关联方式、状态和跟进天数。")) }
    return Rule(
      name: r.name, senders: r.senders, include: r.include, exclude: r.exclude, waiting: r.waiting,
      finish: r.finish, scope: r.scope, grouping: r.grouping, stage: r.stage, days: r.days,
      all: r.all)
  }
}

// Workflow reminders can have their own Mail conversation each day.
// Only attach a countdown when it identifies exactly one assignment.
struct AllocationKey: Hashable {
  let account, sender, task, assignee, due: String
}

extension Event {
  var allocation: (key: AllocationKey, reminder: Bool)? {
    guard source == "general", !sender.isEmpty,
      subject.localizedCaseInsensitiveContains("allocated for")
    else { return nil }
    let fields = key.split(separator: ":")
    guard fields.count == 3 else { return nil }
    let line = subject.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard
      let match = line.wholeMatch(
        of:
          #/(?:fyi: ?)?(reminder ?[-–:] ?)?task (.+?) allocated for (.+?) (was assigned to you|is due in ([0-9]{1,3}) days?)[.!]?/#
      )
    else { return nil }
    let reminder = match.5 != nil
    let deadline: String
    if let count = match.5, let days = Int(count),
      let date = Calendar.current.date(byAdding: .day, value: days, to: date)
    {
      deadline = dayFormat.string(from: date)
      if !due.isEmpty && due != deadline { return nil }
    } else {
      guard match.1 == nil, !due.isEmpty else { return nil }
      deadline = due
    }
    return (
      AllocationKey(
        account: String(fields[1]), sender: sender.lowercased(), task: String(match.2),
        assignee: String(match.3), due: deadline), reminder
    )
  }
}

extension History {
  var groupedEvents: [String: [Event]] {
    let visible = messages.values.filter { hiddenEventIDs?.contains($0.id) != true }
    var assignments = [AllocationKey: [Event]]()
    var reminders = [String: AllocationKey]()
    for event in visible {
      guard let allocation = event.allocation else { continue }
      if allocation.reminder {
        reminders[event.id] = allocation.key
      } else {
        assignments[allocation.key, default: []].append(event)
      }
    }
    return Dictionary(grouping: visible) { event in
      if let key = reminders[event.id], let matches = assignments[key], matches.count == 1,
        let original = matches.first, original.received <= event.received
      {
        return original.group
      }
      return event.group
    }
  }
}

struct ShareRule: View {
  let rule: Rule
  @Environment(\.dismiss) private var dismiss
  @State private var error = ""
  @State private var data = Data()
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(L("导出追踪模板")).font(.title2.bold())
      Text(L("已移除发件人和自动分析设置。请检查规则名称与关键词，确认可以分享。")).foregroundStyle(.secondary)
      ScrollView {
        Text(verbatim: String(decoding: data, as: UTF8.self)).font(
          .system(.callout, design: .monospaced)
        ).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).padding(12)
      }
      .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
      if !error.isEmpty { Text(error).foregroundStyle(.red) }
      HStack {
        Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Spacer()
        Button(L("导出 JSON…")) {
          let panel = NSSavePanel()
          panel.allowedContentTypes = [.json]
          panel.nameFieldStringValue = "tracking-rule.json"
          if panel.runModal() == .OK, let url = panel.url {
            do {
              try data.write(to: url, options: .atomic)
              dismiss()
            } catch { self.error = error.localizedDescription }
          }
        }.buttonStyle(.borderedProminent).disabled(data.isEmpty || !error.isEmpty)
      }
    }.frame(width: 470, height: 395).padding(20)
      .onAppear {
        do {
          data = try rule.templateJSON()
          if Rule.terms(rule.include).isEmpty { error = L("仅按发件人匹配的规则无法匿名导出，请先添加关键词。") }
        } catch { self.error = error.localizedDescription }
      }
  }
}

struct ActionSummary {
  let title: String
  let details: String
  let label: String
  let generated: Bool
}
extension Event {
  var isReferenceOnly: Bool {
    guard source == "general" else { return false }
    return ["用量查询指南", "使用手册", "usage guide", "getting started guide"].contains {
      subject.localizedCaseInsensitiveContains($0)
    }
      || ["cancel your subscription", "取消订阅", "unsubscribe here"].contains {
        excerpt.localizedCaseInsensitiveContains($0)
      }
  }
  var actionSentence: String? {
    let body = String(excerpt.prefix(1400))
    let front =
      body.range(
        of:
          #"(?i)\s(?:>\s|from: |sent: |发件人：|-----original message|best regards,|kind regards,|best wishes,|sincerely,)"#,
        options: .regularExpression
      ).map { String(body[..<$0.lowerBound]) } ?? body
    let text: String
    if let start = front.range(of: "Task Description ", options: .caseInsensitive) {
      let rest = String(front[start.upperBound...])
      let end = rest.range(
        of: #"(?i)\s(?:performer|owner|required|status|start date|due date|url)\b"#,
        options: .regularExpression)
      text = String(rest[..<(end?.lowerBound ?? rest.endIndex)])
    } else {
      guard
        let start = front.range(
          of:
            #"(?i)\b(?:please (?:check|review|update|confirm|submit|send|return|complete|provide|respond|pay|sign|approve|upload|select|schedule|read|fill|reply|share|do not|avoid)|kindly (?:ensure|submit|send|confirm|complete|provide)|(?:could|would|can) you (?:please )?(?:send|confirm|share|review|provide|check|update)|(?:i|we)(?: will|['’]ll) (?:send|submit|provide|share|follow|reply|review|deliver|get back)|you (?:must|need to|are required to)|your (?:review|payment) is due)\b|请(?:您|于|在|尽快|确认|完成|提交|提供|回复|安排|签署|查收|查看|处理|审核|审批|支付|更新)|麻烦(?:你|您)|我(?:们)?(?:将|会|明天|今天|后天)"#,
          options: .regularExpression)
      else { return nil }
      text = String(front[start.lowerBound...])
    }
    let end = text.range(of: #"[。！？!?]|\.(?=\s|$)"#, options: .regularExpression)
    let line = text[..<(end?.upperBound ?? text.endIndex)].trimmingCharacters(
      in: .whitespacesAndNewlines)
    return line.isEmpty ? nil : String(line.prefix(210))
  }
}
extension History {
  func action(for item: Item) -> ActionSummary {
    if let result = ai[item.event.id] {
      let lines = result.split(whereSeparator: \.isNewline).map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
      }.filter { !$0.isEmpty }
      if let first = lines.first {
        return ActionSummary(
          title: first, details: lines.dropFirst().joined(separator: "\n"), label: L("AI 行动摘要"),
          generated: true)
      }
    }
    if item.stage == .todo, let hint = item.event.replyHint {
      return ActionSummary(
        title: readerNote(hint), details: item.event.subject, label: L("往来识别"), generated: false)
    }
    if !item.stage.finished, !item.referenceOnly, let line = item.event.actionSentence {
      return ActionSummary(title: line, details: "", label: L("原信行动句 · 本机提取"), generated: false)
    }
    return ActionSummary(
      title: item.title, details: "", label: item.stage.finished ? L("邮件主题") : L("邮件主题"),
      generated: false)
  }
}
