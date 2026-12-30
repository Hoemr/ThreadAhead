import AppKit
import CoreServices
import ServiceManagement
import SwiftUI
import UserNotifications

@_silgen_name("review_scan") func reviewScan(_ keys: UnsafePointer<CChar>) -> UnsafeMutablePointer<
  CChar
>
@_silgen_name("review_free") func reviewFree(_ ptr: UnsafeMutablePointer<CChar>)
struct Event: Codable, Identifiable, Hashable {
  var id, original, sender, subject: String
  var received: Int
  var key, stage, due, evidence, excerpt: String
  var flagged: Bool
  var replyHint: String? = nil
  enum ReplyStatus: String, Codable { case answered, sent }
  var replyStatus: ReplyStatus? = nil
  var reviewInfo: ReviewInfo? = nil
  var date: Date { Date(timeIntervalSince1970: TimeInterval(received)) }
  var group: String { key.isEmpty ? id : key }
  var mailKey: String { "\(received):\(sender.lowercased()):\(subject)" }
  var number: String { key.contains(":") ? "" : key }
  var kind: String {
    if key.hasPrefix("rule:") { return L("自定义") }
    if key.hasPrefix("paper:") { return L("投稿") }
    if key.hasPrefix("thread:") { return L("往来") }
    return L("审稿")
  }
  func openMail() {
    guard !original.isEmpty,
      let encoded = original.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
      let url = URL(string: "message://%3C\(encoded)%3E")
    else { return }
    NSWorkspace.shared.open(url)
  }
}
struct Batch: Decodable {
  let checked, missing: Int
  let events: [Event]
  var letters: [Letter] = []
  var sent: [Letter] = []
  var patterns: [JunkPattern] = []
  static func read(_ tracked: [String], plan: TrackingConfig) throws -> Self {
    let ptr = try plan.payload(threads: tracked).withCString { reviewScan($0) }
    defer { reviewFree(ptr) }
    let data = Data(bytes: ptr, count: strlen(ptr))
    if let err = try? JSONDecoder().decode([String: String].self, from: data),
      let reason = err["error"]
    {
      throw Problem(readerNote(reason))
    }
    return try JSONDecoder().decode(Self.self, from: data)
  }
}
struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
enum Stage: String, CaseIterable, Codable {
  case invite, review, revise, todo, waiting, check, accepted, closed, notice
  var finished: Bool { self == .closed || self == .accepted }
  var label: String {
    switch self {
    case .revise: L("待返修")
    case .todo: L("待办")
    case .waiting: L("等回复")
    case .accepted: L("已录用")
    case .invite: L("待回应")
    case .review: L("待交审")
    case .check: L("需你决定")
    case .closed: L("已结束")
    case .notice: L("通知")
    }
  }
  var icon: String {
    switch self {
    case .revise: "doc.badge.clock"
    case .todo: "checklist"
    case .waiting: "hourglass"
    case .accepted: "checkmark.seal"
    case .invite: "envelope.open"
    case .review: "doc.text"
    case .check: "questionmark.bubble"
    case .closed: "checkmark.circle"
    case .notice: "info.circle"
    }
  }
  var color: Color {
    switch self {
    case .revise: .pink
    case .todo: .teal
    case .waiting: .indigo
    case .accepted: .green
    case .invite: .orange
    case .review: .blue
    case .check: .purple
    case .closed: .teal
    case .notice: .secondary
    }
  }
}
let dayFormat: DateFormatter = {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = "yyyy-MM-dd"
  return f
}()
struct Decision: Codable {
  var anchor: String
  var stage: Stage
  var due: String
  var note: String
  var outcome: ReviewOutcome? = nil
  var reportDue: String? = nil
}
struct Item: Identifiable {
  let events: [Event]
  let decision: Decision?
  let event: Event
  var newest: Event { events[0] }
  var id: String { event.group }
  var current: Bool { decision?.anchor == event.id }
  let paper: ReviewPaper?
  let referenceOnly: Bool
  let due: String
  let deadline: Date?
  let days: Int?
  let stage: Stage
  var title: String { event.number.isEmpty ? event.subject : event.number }

  init(events: [Event], decision: Decision?) {
    self.events = events
    self.decision = decision
    // A countdown is activity, not a new task or a reason to undo the user's decision.
    let latest =
      events.first { $0.replyStatus != .sent && $0.allocation?.reminder != true } ?? events[0]
    event = latest
    let chosen = decision.flatMap { $0.anchor == latest.id ? $0 : nil }
    paper = ReviewPaper(events: events, decision: decision)
    referenceOnly = latest.isReferenceOnly
    let detected = latest.stage == "review" ? paper?.reportDue ?? latest.due : latest.due
    let answered = latest.replyStatus == .answered && latest.stage == "todo"
    due = chosen?.due ?? (referenceOnly || answered ? "" : detected)
    deadline = due.isEmpty ? nil : dayFormat.date(from: due)
    days = deadline.map {
      Calendar.current.dateComponents(
        [.day], from: Calendar.current.startOfDay(for: Date()), to: $0
      ).day ?? 0
    }
    let age = -latest.date.timeIntervalSinceNow / 86400
    if let chosen {
      stage = chosen.stage
    } else if answered {
      stage = .closed
    } else if latest.stage == "todo" && (referenceOnly || (age > 14 && (days ?? -1) < 0)) {
      stage = .check
    } else if latest.stage == "invite" && age > 7 && (days ?? -1) < 0 {
      stage = .check
    } else if latest.stage == "review" && ((days ?? 0) < -14 || (deadline == nil && age > 45)) {
      stage = .check
    } else {
      stage = Stage(rawValue: latest.stage) ?? .check
    }
  }
  var decisionReason: String {
    if current { return L("手动留待决定") }
    if let days, days < 0 { return L("已过截止日 %@ 天", -days) }
    switch event.stage {
    case "invite": return L("邀请暂无后续")
    case "review": return L("审稿进度不明")
    case "todo": return L("两周以上无更新")
    default: return event.key.hasPrefix("rule:") ? L("规则指定") : L("下一步不明确")
    }
  }
  var decisionExplanation: String {
    if current { return L("你把这件事留到稍后决定。") }
    if let days, days < 0 { return L("原截止日是 %@，已过 %@ 天。邮件里没有明确的完成记录。", due, -days) }
    let date = event.date.uiDate(date: .abbreviated, time: .omitted)
    switch event.stage {
    case "invite": return L("%@ 收到邀请后，超过 7 天没找到接受或拒绝的记录。", date)
    case "review": return L("%@ 之后已超过 45 天，没找到明确的审稿期限或提交回执。", date)
    case "todo": return L("上次更新是 %@，超过 14 天没找到完成记录。", date)
    default: return event.key.hasPrefix("rule:") ? L("这条追踪规则要求你手动决定下一步。") : L("从现有邮件看不出下一步该由谁处理。")
    }
  }
  func followUp(waiting: Bool) -> Decision {
    let previous = Stage(rawValue: event.stage) ?? .todo
    let action: Stage = [.invite, .review, .revise].contains(previous) ? previous : .todo
    return Decision(
      anchor: event.id, stage: waiting ? .waiting : action, due: (days ?? -1) >= 0 ? due : "",
      note: decision?.note ?? "")
  }
  static func earlier(_ a: Item, _ b: Item) -> Bool {
    if a.stage.finished != b.stage.finished { return b.stage.finished }
    if (a.stage == .check) != (b.stage == .check) { return b.stage == .check }
    if a.stage != .check && a.deadline != b.deadline {
      return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
    }
    if a.event.received != b.event.received { return a.event.received > b.event.received }
    return a.id < b.id
  }
  var timing: String {
    if stage.finished { return stage.label }
    if stage == .waiting && due.isEmpty { return L("等待中") }
    if stage == .check { return decisionReason }
    guard let days else { return L("未确认日期") }
    if days < 0 { return L("已过 %@ 天", abs(days)) }
    if days == 0 { return L("今天") }
    return L("%@ 天后", days)
  }
}
struct History: Codable {
  var messages: [String: Event] = [:]
  var hiddenEventIDs: Set<String>?
  var decisions: [String: Decision] = [:]
  var ai: [String: String] = [:]
  var brief: TaskBrief?
  var tracking: TrackingConfig?
  var smartGroups: [SmartGroup]?
  var followUps: [String: String]?
  var memory: String?
  var aliases: [String: String]?
  var pinned: Set<String>?
  var drafts: [Draft]?
  var last: Date?
  var count = 0, missing = 0
  static let folder = URL.applicationSupportDirectory.appending(path: "ThreadAhead")
  static let file = folder.appending(path: "history.json")
  static func read() throws -> History {
    if !FileManager.default.fileExists(atPath: file.path) { return History() }
    return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
  }
  func save() throws {
    try FileManager.default.createDirectory(
      at: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
  }
  mutating func update(_ batch: Batch) {
    for var e in batch.events {
      if let old = messages[e.id], e.key.isEmpty { e.key = old.key }
      if let old = messages[e.id], old.group != e.group, let d = decisions[old.group],
        decisions[e.group] == nil,
        d.anchor == e.id
      {
        decisions[e.group] = d
        decisions[old.group] = nil
      }
      e.replyStatus = messages[e.id]?.replyStatus
      messages[e.id] = e
    }
    matchSentReplies(batch)
    // Preserve past events and manual decisions while isolating their source messages.
    let classifications = Dictionary(
      batch.letters.lazy.map { ($0.mailKey, $0.junk != nil) }, uniquingKeysWith: { $0 || $1 })
    var hidden = hiddenEventIDs ?? []
    for e in messages.values {
      guard let suspect = classifications[e.mailKey] else { continue }
      if suspect { hidden.insert(e.id) } else { hidden.remove(e.id) }
    }
    hiddenEventIDs = hidden
    count = batch.checked
    missing = batch.missing
    last = Date()
  }
  var tracked: [String] {
    Array(
      Set(
        messages.values.filter {
          hiddenEventIDs?.contains($0.id) != true && $0.key.hasPrefix("thread:")
            && (config.general || decisions[$0.group] != nil)
        }.map(\.key)))
  }
  var items: [Item] {
    groupedEvents.map { key, rows in
      let sorted = rows.sorted { a, b in
        if a.received == b.received {
          if a.stage == b.stage { return a.id < b.id }
          let order = ["closed", "review", "invite", "check"]
          return (order.firstIndex(of: a.stage) ?? 4) < (order.firstIndex(of: b.stage) ?? 4)
        }
        return a.received > b.received
      }
      var seen = Set<String>()
      let unique = sorted.filter {
        if $0.key.hasPrefix("thread:") {
          if $0.excerpt.isEmpty { return true }
          return seen.insert("\($0.sender)|\($0.received)|\($0.subject.lowercased())|\($0.excerpt)")
            .inserted
        }
        return seen.insert(
          "\($0.stage)|\($0.subject)|\($0.excerpt.prefix(160))|\($0.received / 86400)"
        ).inserted
      }
      return Item(events: unique, decision: decisions[key])
    }.sorted(by: Item.earlier)
  }
}

struct Completion {
  struct Entry {
    let id: String
    let anchor: String
    let before: Decision?
  }
  let entries: [Entry]
  let outcome: ReviewOutcome?
  var label: String {
    switch outcome {
    case .submitted: L("已提交审稿意见")
    case .declined: L("已拒绝邀请")
    default: L("已处理 %@ 项", entries.count)
    }
  }
}

extension History {
  mutating func finish(_ items: [Item], outcome: ReviewOutcome? = nil) -> Completion {
    let entries = items.filter { !$0.stage.finished }.map { item in
      let entry = Completion.Entry(id: item.id, anchor: item.event.id, before: decisions[item.id])
      decisions[item.id] = Decision(
        anchor: item.event.id, stage: .closed, due: "", note: entry.before?.note ?? "",
        outcome: outcome, reportDue: item.paper?.reportDue)
      return entry
    }
    return Completion(entries: entries, outcome: outcome)
  }
  mutating func restore(_ completion: Completion) {
    for e in completion.entries
    where decisions[e.id]?.anchor == e.anchor && decisions[e.id]?.stage == .closed {
      decisions[e.id] = e.before
    }
  }
}

final class MailWatch {
  var stream: FSEventStreamRef?
  let change: () -> Void
  init(_ change: @escaping () -> Void) {
    self.change = change
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
      copyDescription: nil)
    let dir = NSHomeDirectory() + "/Library/Mail/V10"
    stream = FSEventStreamCreate(
      nil,
      { _, info, _, _, _, _ in
        guard let info else { return }
        Unmanaged<MailWatch>.fromOpaque(info).takeUnretainedValue().change()
      }, &context, [dir] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 4, 0)
    if let s = stream {
      FSEventStreamSetDispatchQueue(s, .main)
      if !FSEventStreamStart(s) {
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
      }
    }
  }
  deinit {
    if let s = stream {
      FSEventStreamStop(s)
      FSEventStreamInvalidate(s)
      FSEventStreamRelease(s)
    }
  }
}
@MainActor final class Model: ObservableObject {
  @Published var history = History()
  @Published var items: [Item] = []
  @Published var letters: [Letter] = []
  private(set) var sent: [Letter] = []
  @Published var junkLetters: [Letter] = []
  @Published var sortingJunk = false
  @Published var markingRead = false
  @Published var readError = ""
  @Published var mailChange: MailChange?
  private(set) var mailLookup: [String: Letter] = [:]
  @Published var draft: Draft?
  @Published var assistant: Prompt?
  @Published var replySource: Correspondence?
  let shortcut = ReplyShortcut()
  let updates = SoftwareUpdates()
  let agent = AgentService()
  @Published var editing: Item?
  @Published var revision = 0
  @Published var loading = false
  @Published var access = false
  @Published var settings: SettingsPage?
  @Published var completion: Completion?
  private(set) var unreadCount = 0
  private(set) var accounts: [String] = []
  var ruleFrom: String?
  @Published var notify = false
  @Published var reminderPreferences = ReminderPreferences.current
  @Published var thinking = false
  @Published var error = ""
  @Published var aiError = ""
  @Published var briefTarget: String?
  @Published var briefError = ""
  var briefJob: Task<Void, Never>?
  var watch: MailWatch?
  var blocked = false, pending = false
  var active: [Item] { items.filter { !$0.stage.finished } }
  var remindersNeeded: [Item] {
    let now = Date()
    return active.filter { history.needsAttention($0, on: now) }
  }
  func start() {
    do {
      history = try History.read()
      items = history.displayItems
    } catch {
      self.error = L("无法读取本地记录，已停止写入。%@", error.localizedDescription)
      blocked = true
      return
    }
    do { try agent.connect(self, access: agent.access) } catch {
      self.error = error.localizedDescription
    }
    Task {
      let status = await UNUserNotificationCenter.current().notificationSettings()
        .authorizationStatus
      notify = status == .authorized
      scan()
    }
  }
  func scan() {
    if blocked { return }
    if loading {
      pending = true
      return
    }
    loading = true
    Task { [self] in
      defer {
        loading = false
        if pending {
          pending = false
          scan()
        } else {
          refreshBrief()
        }
      }
      do {
        let tracked = history.tracked
        let plan = history.config
        let batch = try await Task.detached(priority: .utility) {
          try Batch.read(tracked, plan: plan)
        }.value
        guard history.config == plan else { return }
        access = false
        if watch == nil { watch = MailWatch { [weak self] in self?.scan() } }
        let previous = history
        var next = previous
        next.tracking = plan
        next.update(batch)
        setLetters(batch.letters, sent: batch.sent, patterns: batch.patterns)
        try commit(next)
        if watch?.stream == nil { error = L("未能开始监听本地 Mail 变化，请手动扫描。") }
        let fresh = remindersNeeded.filter {
          previous.messages[$0.event.id] == nil && $0.event.date.timeIntervalSinceNow > -7 * 86400
        }
        if previous.tracking != nil && !fresh.isEmpty {
          if notify && reminderPreferences.arrivals {
            schedule("arrival", L("有 %@ 项新动态需要查看", fresh.count), nil)
          }
          for item in fresh
          where item.stage != .check && item.event.date > (previous.last ?? Date()) {
            let autoTask =
              UserDefaults.standard.bool(forKey: "summarizeNewTasks") && Page.tasks.matches(item)
            if Assistant.configured && (autoTask || history.config.automatic(item.event))
              && history.config.enabled(item.event) && history.ai[item.event.id] == nil
            {
              await analyze(item)
            }
          }
        }
      } catch {
        self.error = error.localizedDescription
        access = error is Problem
      }
    }
  }
  private(set) var patterns: [JunkPattern] = []
  private(set) var learnedInboxCount = 0
  private(set) var suggestionCount = 0
  func setLetters(_ mail: [Letter], sent: [Letter] = [], patterns: [JunkPattern] = []) {
    self.sent = sent
    self.patterns = patterns
    learnedInboxCount = mail.lazy.filter { $0.junk == nil && $0.learning != nil }.count
    suggestionCount = mail.lazy.filter { $0.junk != nil && $0.learning != nil }.count
    accounts = Set(mail.map(\.account)).sorted()
    junkLetters = mail.filter { $0.junk != nil }
    letters = mail.filter { $0.junk == nil }
    unreadCount = letters.lazy.filter(\.unread).count
    mailLookup = Dictionary(letters.map { ($0.mailKey, $0) }, uniquingKeysWith: { a, _ in a })
    revision += 1
  }
  func commit(_ next: History, changed: Set<String>? = nil) throws {
    try next.save()
    history = next
    if let changed {
      items = items.map {
        changed.contains($0.id) ? Item(events: $0.events, decision: next.decisions[$0.id]) : $0
      }.sorted(by: Item.earlier)
    } else {
      items = next.displayItems
    }
    error = ""
    applyReminders()
    refreshBrief()
  }
  @discardableResult func finish(_ chosen: [Item], outcome: ReviewOutcome? = nil) -> Bool {
    guard !blocked && !chosen.isEmpty else { return false }
    var next = history
    let undo = next.finish(chosen, outcome: outcome)
    guard !undo.entries.isEmpty else { return false }
    do {
      try commit(next, changed: Set(undo.entries.map(\.id)))
      mailChange = nil
      completion = undo
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }
  func undoCompletion() {
    guard !blocked, let completion else { return }
    var next = history
    next.restore(completion)
    do {
      try commit(next)
      self.completion = nil
    } catch { self.error = error.localizedDescription }
  }
  func change(_ item: Item, _ decision: Decision?) {
    if blocked { return }
    var next = history
    if decision != nil && next.messages[item.event.id] == nil {
      next.messages[item.event.id] = item.event
    }
    next.decisions[item.id] = decision
    do {
      try commit(next)
      if completion?.entries.contains(where: { $0.id == item.id }) == true { completion = nil }
    } catch { self.error = error.localizedDescription }
  }
  func analyze(_ item: Item) async {
    if thinking { return }
    thinking = true
    aiError = ""
    defer { thinking = false }
    do {
      let reply = try await Assistant.analyze(item, sent: sent)
      var next = history
      next.ai[item.event.id] = reply
      try commit(next)
    } catch { aiError = error.localizedDescription }
  }
  func checkNotifications() async {
    let allowed =
      await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
      == .authorized
    if allowed != notify {
      notify = allowed
      applyReminders()
    }
  }
  func openNotificationSettings() {
    let id = Bundle.main.bundleIdentifier ?? "org.threadahead.desktop"
    guard
      let url = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)"),
      NSWorkspace.shared.open(url)
    else {
      error = L("无法打开系统设置，请前往「通知 → ThreadAhead」。")
      return
    }
  }

  func schedule(_ id: String, _ text: String, _ trigger: UNNotificationTrigger?) {
    let c = UNMutableNotificationContent()
    c.title = "ThreadAhead"
    c.body = text
    if reminderPreferences.sound { c.sound = .default }
    UNUserNotificationCenter.current().add(
      UNNotificationRequest(identifier: id, content: c, trigger: trigger)
    ) { [weak self] err in
      if let err { Task { @MainActor in self?.error = err.localizedDescription } }
    }
  }
}

struct Editor: View {
  let item: Item
  let model: Model
  @Environment(\.dismiss) var dismiss
  @State private var stage: Stage
  @State private var includeDate: Bool
  @State private var when: Date
  @State private var note: String
  @State private var reportDate: Date?
  init(_ item: Item, model: Model) {
    self.item = item
    self.model = model
    _stage = State(initialValue: item.stage)
    _includeDate = State(initialValue: item.deadline != nil)
    _when = State(initialValue: item.deadline ?? Date())
    _note = State(initialValue: item.decision?.note ?? "")
    _reportDate = State(initialValue: item.paper.flatMap { dayFormat.date(from: $0.reportDue) })
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(L("编辑事项")).font(.title2.bold())
      Text(item.paper?.title ?? item.title).lineLimit(2)
      Picker(L("状态"), selection: $stage) {
        ForEach(item.event.availableStages, id: \.self) { s in Text(s.label).tag(s) }
      }.pickerStyle(.menu)
        .onChange(of: stage) {
          guard let paper = item.paper else { return }
          if stage == .review && reportDate == nil {
            reportDate = dayFormat.date(from: item.reviewDecision(.review).due)
          } else if stage != .review && paper.reportDue.isEmpty,
            reportDate.map({ dayFormat.string(from: $0) }) == paper.dueOnAcceptance(Date())
          {
            reportDate = nil
          }
          let date = stage == .invite ? dayFormat.date(from: paper.replyDue) : nil
          includeDate = date != nil
          when = date ?? Date()
        }
      if !stage.finished && !(stage == .review && item.paper != nil) {
        Toggle(stage == .invite ? L("设置回应期限") : L("设置截止日期"), isOn: $includeDate)
        if includeDate { DatePicker(L("日期"), selection: $when, displayedComponents: .date) }
      }
      if item.paper != nil && (stage == .invite || stage == .review) {
        Toggle(
          L("设置交审期限"),
          isOn: Binding(
            get: { reportDate != nil },
            set: { enabled in
              let suggested = item.paper.flatMap {
                dayFormat.date(from: $0.dueOnAcceptance(Date()))
              }
              reportDate = enabled ? (suggested ?? Date()) : nil
            }))
        if reportDate != nil {
          DatePicker(
            L("交审日期"), selection: Binding(get: { reportDate ?? Date() }, set: { reportDate = $0 }),
            displayedComponents: .date)
        }
      }
      TextField(L("留一条备注，例如已向对方确认交付时间"), text: $note, axis: .vertical).textFieldStyle(
        .roundedBorder
      )
      .lineLimit(2...6)
      Text(L("只更新本地记录。关联新邮件后会重新判断进度，备注仍保留。")).font(.callout).foregroundStyle(.secondary)
      HStack {
        if item.decision != nil {
          Button(L("恢复自动判断")) {
            model.change(item, nil)
            dismiss()
          }
        }
        Spacer()
        Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L("保存")) {
          let report = reportDate.map { dayFormat.string(from: $0) } ?? ""
          let due =
            stage == .review && item.paper != nil
            ? report : includeDate && !stage.finished ? dayFormat.string(from: when) : ""
          model.change(
            item,
            Decision(
              anchor: item.event.id, stage: stage, due: due, note: note,
              outcome: stage == .closed ? item.paper?.outcome : nil,
              reportDue: item.paper != nil && stage != .review ? report : nil))
          dismiss()
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: Interface.shared.english ? 535 : 460)
  }
}
struct RelatedMessages: View {
  let item: Item
  let directions: [String: String]
  @State private var expanded = true

  var body: some View {
    DisclosureGroup(isExpanded: $expanded) {
      VStack(spacing: 0) {
        ForEach(item.events) { event in
          if event.id != item.newest.id { Divider() }
          RelatedMailRow(event: event, direction: directions[event.id])
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(L("相关邮件 · %@ 封", item.events.count)).font(.callout.weight(.semibold)).fixedSize()
        Spacer(minLength: 0)
        if !item.current && !item.event.evidence.isEmpty {
          Text(L("期限依据  %@", readerNote(item.event.evidence))).lineLimit(2).multilineTextAlignment(
            .trailing
          )
          .help(readerNote(item.event.evidence)).textSelection(.enabled)
        } else if item.event.source == "paper" && !item.event.key.contains("thread:")
          && !item.event.key.contains("title:")
        {
          Text(item.event.key.dropFirst(6)).monospaced().lineLimit(1).textSelection(.enabled)
        }
      }.font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }
  }
}

struct RelatedMailRow: View {
  let event: Event
  var direction: String? = nil
  @State private var expanded = false

  var body: some View {
    let full = expanded || event.excerpt.isEmpty
    VStack(alignment: .leading, spacing: 4) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        MailDate(date: event.date, direction: direction)
        if event.flagged { Image(systemName: "flag.fill").font(.caption).foregroundStyle(.red) }
        Text(verbatim: event.subject.isEmpty ? L("（无主题）") : event.subject)
          .font(.body.weight(.medium)).lineLimit(full ? nil : 1)
          .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled).help(
            event.subject)
      }
      HStack(alignment: .firstTextBaseline, spacing: 14) {
        if event.replyStatus == .sent {
          Text(L("已发送")).font(.caption).foregroundStyle(.secondary)
        } else if event.replyStatus == .answered {
          Text(L("已处理")).font(.caption).foregroundStyle(.secondary)
        } else if let step = Stage(rawValue: event.stage) {
          Text(event.reviewInfo?.outcome?.label ?? step.label).font(.caption.weight(.medium))
            .foregroundStyle(step.color).fixedSize().help(L("这封邮件对应的进展"))
        }
        Text(verbatim: event.sender).lineLimit(full ? nil : 1).truncationMode(.middle)
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
          .textSelection(.enabled).help(event.sender)
        if !event.excerpt.isEmpty {
          Button {
            expanded.toggle()
          } label: {
            HStack(spacing: 3) {
              Text(expanded ? L("收起") : L("摘录"))
              Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2)
            }
          }.buttonStyle(.link).fixedSize()
            .accessibilityLabel(expanded ? L("收起摘录") : L("查看摘录"))
        }
        Button {
          event.openMail()
        } label: {
          HStack(spacing: 3) {
            Text(L("原信"))
            Image(systemName: "arrow.up.right").font(.caption2)
          }
        }.buttonStyle(.link).fixedSize().disabled(event.original.isEmpty).help(L("在 Mail 中打开原信"))
      }
      if expanded {
        Text(verbatim: event.excerpt).font(.callout).lineSpacing(3).textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5)
      }
    }.font(.caption).padding(.vertical, 8)
  }
}

struct Details: View {
  let item: Item
  @ObservedObject var model: Model
  var bulk = false
  @State private var edit = false
  @State private var ask = false
  @State private var conversation: Correspondence?
  var body: some View {
    let summary = model.history.action(for: item)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 8) {
          Label(item.reviewLabel, systemImage: item.stage.icon).foregroundStyle(item.stage.color)
            .font(.headline)
          Text("·").foregroundStyle(.tertiary)
          Text(model.history.config.label(item.event.source)).foregroundStyle(.secondary)
          Spacer()
          if !item.stage.finished {
            FollowUpButton(model: model, item: item).controlSize(.small).fixedSize()
          }
          if summary.generated {
            Label(L("AI 摘要"), systemImage: "sparkles").foregroundStyle(.teal)
          } else if item.event.number.isEmpty && summary.title != item.title {
            Text(item.event.replyHint == nil ? L("摘自原信") : L("往来识别")).foregroundStyle(.secondary)
          }
        }.font(.callout)
        Text(
          verbatim: item.paper?.title
            ?? (item.event.number.isEmpty ? summary.title : model.history.rowTitle(item))
        )
        .font(.system(size: 21, weight: .semibold)).textSelection(.enabled).fixedSize(
          horizontal: false, vertical: true)
        if let paper = item.paper {
          HStack(spacing: 12) {
            if !item.event.number.isEmpty {
              Text(verbatim: item.event.number).textSelection(.enabled)
            }
            Text(paper.dateLine(stage: item.stage))
          }.font(.callout).foregroundStyle(.secondary)
        }
        if item.stage == .check {
          Text(verbatim: model.history.aliases?[item.event.sender] ?? item.event.sender).font(
            .callout
          ).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
          VStack(alignment: .leading, spacing: 9) {
            Text(L("还要跟进这件事吗？")).font(.headline)
            Text(item.decisionExplanation).foregroundStyle(.secondary).fixedSize(
              horizontal: false, vertical: true)
            HStack(spacing: 10) {
              Button(L("加入待办")) { model.change(item, item.followUp(waiting: false)) }.buttonStyle(
                .borderedProminent)
              Button(L("等回复")) { model.change(item, item.followUp(waiting: true)) }
              Button(L("无需跟进")) { model.finish([item]) }
            }
          }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.purple.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
        } else if item.paper == nil && !item.stage.finished && !item.due.isEmpty {
          Label(L("%@ 截止 · %@", item.due, item.timing), systemImage: "calendar")
            .font(.callout.weight(.medium)).foregroundStyle(
              (item.days ?? 9) < 3 ? Color.orange : .secondary)
        }
        if !summary.details.isEmpty {
          let details = Text(verbatim: summary.details).lineSpacing(5).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
          if item.event.stage == "invite" && item.stage != .invite && summary.generated {
            DisclosureGroup(L("原邀请摘要")) { details }
          } else {
            details
          }
        }
        if let note = item.decision?.note, !note.isEmpty {
          Label(note, systemImage: "note.text").textSelection(.enabled).foregroundStyle(.secondary)
        }
        HStack(spacing: 9) {
          if !bulk {
            switch item.stage {
            case .invite:
              Button(L("已接审")) { model.change(item, item.reviewDecision(.review)) }
                .buttonStyle(.borderedProminent).help(L("仅在本机标记已接受，仍需提交审稿意见。"))
              Button(L("已拒审")) { model.finish([item], outcome: .declined) }
                .help(L("仅在本机标记已拒绝邀请。"))
            case .review:
              Button(L("已交审")) { model.finish([item], outcome: .submitted) }
                .buttonStyle(.borderedProminent).help(L("仅在本机标记已提交审稿意见。"))
            default: EmptyView()
            }
          }
          ViewThatFits(in: .horizontal) {
            controls(summary)
            controls(summary, compact: true)
            controls(summary).labelStyle(.iconOnly)
          }
        }.fixedSize(horizontal: false, vertical: true)
        if item.current { Button(L("撤销手动标记")) { model.change(item, nil) }.buttonStyle(.link) }
        if !model.aiError.isEmpty { Text(model.aiError).foregroundStyle(.red) }
        Divider()
        CorrespondenceView(model: model, item: item, conversation: conversation)
      }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }.task(id: model.revision) {
      let inbox = model.letters
      let sent = model.sent
      let c = await Task.detached(priority: .userInitiated) {
        Correspondence(item: item, inbox: inbox, sent: sent)
      }.value
      if !Task.isCancelled { conversation = c }
    }.sheet(isPresented: $edit) { Editor(item, model: model) }
      .sheet(isPresented: $ask) {
        VStack(alignment: .leading, spacing: 14) {
          Text(L("确认 AI 将收到的内容")).font(.title2.bold())
          Text(Assistant.destination).foregroundStyle(.secondary)
          ScrollView { Text(Assistant.input(item, sent: model.sent)).textSelection(.enabled) }
            .padding(12).background(
              .quaternary, in: RoundedRectangle(cornerRadius: 8))
          Text(L("仅供分析和起草，不会发送邮件。请确认上述材料可以交给该服务。")).font(.callout)
          HStack {
            Spacer()
            Button(L("取消")) { ask = false }
            Button(L("发送给模型")) {
              ask = false
              Task { await model.analyze(item) }
            }.buttonStyle(.borderedProminent)
          }
        }.padding(22).frame(width: 570, height: 480)
      }
  }
  private func controls(_ summary: ActionSummary, compact: Bool = false) -> some View {
    HStack(spacing: 9) {
      if [.todo, .waiting, .revise].contains(item.stage) && !bulk {
        Button(L("已处理"), systemImage: "checkmark.circle") { model.finish([item]) }.buttonStyle(
          .borderedProminent)
      }
      if let conversation {
        Button(L("AI 回复"), systemImage: "arrowshape.turn.up.left") {
          var source = conversation
          source.summary = model.history.ai[item.event.id]
          model.replySource = source
        }.help(L("选择往来邮件，预览后起草回复"))
      }
      if compact {
        secondaryControls(summary).labelStyle(.iconOnly)
      } else {
        secondaryControls(summary)
      }
    }.fixedSize()
  }
  private func secondaryControls(_ summary: ActionSummary) -> some View {
    HStack(spacing: 9) {
      Button(L("打开原信"), systemImage: "envelope") { item.event.openMail() }.disabled(
        item.event.original.isEmpty)
      Button(L("编辑"), systemImage: "pencil") { edit = true }.help(L("修改状态、日期或备注"))
      if let letter = model.mailLookup[item.event.mailKey] {
        Button(L("移到垃圾邮件"), systemImage: "exclamationmark.octagon") {
          model.moveMail(letter, toJunk: true)
        }.labelStyle(.iconOnly).help(L("将这封邮件移到 ThreadAhead 垃圾邮件")).disabled(model.sortingJunk)
      }
      let label = Assistant.configured ? (summary.generated ? L("重新总结") : L("AI 总结")) : L("设置 AI")
      Button(label, systemImage: "sparkles") {
        if Assistant.configured { ask = true } else { model.settings = .ai }
      }.disabled(model.thinking).help(label)
      if model.thinking { ProgressView().controlSize(.small) }
    }.fixedSize(horizontal: true, vertical: false)
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  var reopen: (() -> Void)?
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
  func applicationDidFinishLaunching(_ notification: Notification) {
    UNUserNotificationCenter.current().delegate = self
  }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    await MainActor.run {
      NSApp.activate(ignoringOtherApps: true)
      self.reopen?()
    }
  }
}
@main struct ThreadAhead: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @StateObject private var model = Model()
  private let demo = CommandLine.arguments.contains("--demo")
  @State private var connected = FileManager.default.fileExists(atPath: History.file.path)
  @State private var guide = false
  @State private var setupError = ""
  @Environment(\.openWindow) var openWindow
  init() {
    if CommandLine.arguments.contains("--audit") {
      do {
        try audit()
        exit(0)
      } catch {
        print(error)
        exit(1)
      }
    }
    if CommandLine.arguments.contains("--status") {
      let center = UNUserNotificationCenter.current()
      center.getNotificationSettings { s in
        center.getPendingNotificationRequests { pending in
          center.getDeliveredNotifications { seen in
            print(
              "accessibility", AXIsProcessTrusted(), "authorized",
              s.authorizationStatus == .authorized, "status",
              s.authorizationStatus.rawValue, "pending", pending.count,
              "delivered", seen.map { $0.request.identifier })
            exit(0)
          }
        }
      }
      RunLoop.main.run()
    }
    if CommandLine.arguments.contains("--test") {
      Interface.shared.choice = .chinese
      Self.test()
      runTests()
      exit(0)
    }
  }
  var body: some Scene {
    Window("ThreadAhead", id: "inbox") {
      Group {
        if demo {
          Welcome()
        } else if !connected {
          Welcome(connect: { scene in
            do {
              if !FileManager.default.fileExists(atPath: History.file.path) {
                try (scene?.initialHistory ?? History()).save()
              }
              connected = true
            } catch { setupError = error.localizedDescription }
          }).alert(
            L("无法初始化本地数据"),
            isPresented: Binding(get: { !setupError.isEmpty }, set: { if !$0 { setupError = "" } })
          ) {
            Button(L("关闭")) { setupError = "" }
          } message: {
            Text(setupError)
          }
        } else {
          InboxView(model: model).onAppear {
            model.updates.start()
            if model.watch == nil && !model.blocked { model.start() }
            let open = openWindow
            delegate.reopen = { open(id: "inbox") }
            model.shortcut.action = { [weak model = model] in
              open(id: "inbox")
              model?.selectedMailReply()
              NSApp.activate(ignoringOtherApps: true)
            }
            do {
              try model.shortcut.configure(UserDefaults.standard.bool(forKey: "replyShortcut"))
            } catch { model.error = error.localizedDescription }
          }
          .onReceive(
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
          ) { _ in model.scan() }
          .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
          ) { _ in
            Task { await model.checkNotifications() }
          }
          .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            model.scan()
          }
          .safeAreaInset(edge: .top, spacing: 0) { UpdateBanner(updates: model.updates) }
          .sheet(isPresented: $guide) {
            Welcome(close: { guide = false }).frame(width: 850, height: 610)
          }
        }
      }.environment(\.locale, Interface.shared.locale)
    }.defaultSize(width: demo ? 875 : 1190, height: demo ? 610 : 770)
      .commands {
        CommandGroup(replacing: .help) {
          Button(L("体验示例…")) {
            openWindow(id: "inbox")
            guide = true
          }.disabled(!connected || demo)
        }
        CommandGroup(after: .newItem) {
          Button(L("打开工作台")) { openWindow(id: "inbox") }
          Button(L("回复 Mail 所选邮件")) { model.shortcut.action?() }.disabled(!connected || demo)
          Button(L("立即扫描")) { model.scan() }.disabled(!connected || demo || model.loading)
        }
        CommandGroup(replacing: .appSettings) {
          Button(L("设置…")) {
            openWindow(id: "inbox")
            model.settings = .general
          }.keyboardShortcut(",", modifiers: .command).disabled(!connected || demo)
        }
      }
  }
  static func test() {
    let now = Int(Date().timeIntervalSince1970)
    let a = Event(
      id: "invite", original: "", sender: "editor@example.org", subject: "Invitation to review",
      received: now, key: "MS-D-26-00123", stage: "invite", due: "", evidence: "",
      excerpt: "Sample", flagged: false)
    var b = a
    b.id = "accepted"
    b.received += 10
    b.stage = "review"
    b.due = dayFormat.string(from: Calendar.current.date(byAdding: .day, value: 7, to: Date())!)
    var c = b
    c.id = "receipt"
    c.received += 10
    c.stage = "closed"
    c.due = ""
    var old = b
    old.due = "2020-01-03"
    precondition(Item(events: [old], decision: nil).stage == .check)
    var h = History()
    h.update(Batch(checked: 2, missing: 0, events: [b, a]))
    precondition(h.items.count == 1 && h.items[0].stage == .review && h.items[0].due == b.due)
    h.decisions[a.group] = Decision(anchor: b.id, stage: .check, due: "", note: "memo")
    precondition(h.items[0].stage == .check)
    h.update(Batch(checked: 4, missing: 0, events: [a, b, c, c]))
    let roundtrip = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
    precondition(
      roundtrip.items[0].stage == .closed && roundtrip.items[0].decision?.note == "memo"
        && roundtrip.items[0].events.count == 3)
    precondition((try? Assistant.endpoint("http://example.com/v1")) == nil)
    precondition(
      (try? Assistant.endpoint("http://127.0.0.1:11434/v1"))?.path == "/v1/chat/completions")
    print("History and endpoint tests passed")
  }
}
