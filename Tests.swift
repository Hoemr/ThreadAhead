import Foundation

@MainActor func runTests() {
  try! testAgentTools()
  func letter(_ row: Int, _ sender: String, _ account: String) -> Letter {
    Letter(
      row: row, account: account, sender: sender, name: "A", subject: "Sample \(row)",
      received: row, unread: row == 2, flagged: row == 1, summary: "review note",
      thread: "thread:1", path: "")
  }
  let letters = [
    letter(3, "a@org", "work"), letter(2, "b@org", "home"), letter(1, "a@org", "home"),
  ]
  func list(_ folder: String, box: String = "", q: String = "") -> [Conversation] {
    Conversation.list(
      letters, folder: folder, box: box, q: q, pins: ["b@org"], aliases: ["a@org": "editor"])
  }
  precondition(list("people").count == 2 && list("people")[0].id == "b@org")
  precondition(list("people")[1].mail.map(\.row) == [3, 1])
  precondition(list("all", box: "home").count == 2)
  precondition(list("people", q: "editor sample").count == 1)
  precondition(list("unread").first!.unread == 1 && list("flag").first!.newest.row == 1)
  precondition(list("unread", box: "work").isEmpty)
  precondition(list("unread", box: "home", q: "sample 1").isEmpty)
  precondition(list("unread", box: "home", q: "sample 2").flatMap(\.mail).map(\.row) == [2])
  var outbound = letter(7, "self@example.org", "work")
  outbound.sentTo = ["editor@example.org", "other@example.org"]
  outbound.sentNames = ["Editorial Office", "Other"]
  outbound.sentAt = 100
  var noAddress = letter(10, "self@example.org", "home")
  noAddress.sentTo = []
  noAddress.sentAt = 20
  func sent(_ q: String = "", box: String = "") -> [Conversation] {
    Conversation.list(
      [letters[0], noAddress, outbound], folder: "sent", box: box, q: q, pins: [], aliases: [:])
  }
  precondition(sent().map(\.newest.row) == [7, 10])
  precondition(sent("editorial 7").count == 1 && sent("other@example.org").count == 1)
  precondition(sent(box: "home").first?.newest.sentLabel == "未显示收件人")
  precondition(sent("nobody").isEmpty && outbound.sentLabel == "Editorial Office 等 2 人")
  outbound.localCopy = false
  var local = Letter(
    row: 8, account: "local", sender: outbound.sender, name: "Self", subject: outbound.subject,
    received: 123, unread: false, flagged: false, summary: "", thread: "local", path: "",
    sentTo: outbound.sentTo, sentAt: 100, localCopy: true)
  func copies(_ box: String) -> [Int] {
    Conversation.list([local, outbound], folder: "sent", box: box, q: "", pins: [], aliases: [:])
      .map(\.newest.row)
  }
  precondition(copies("") == [7] && copies("local") == [8])
  local.sentAt = 101
  precondition(copies("") == [8, 7])
  let body = MessageText(
    original: "original", reply: "journal@example.org", recipients: "", text: "Hello",
    attachments: 0, limited: false)
  var draft = Draft.reply(letters[0], body)
  draft.text = "Thanks & 好\nA+B? cc=you"
  precondition((try? draft.newMessageURL()) == nil)
  let u = try! Draft(recipient: draft.recipient, subject: draft.subject, text: draft.text)
    .newMessageURL()
  let values = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!
  precondition(
    values.last!.value == draft.text && values.count == 2
      && draft.recipient == "journal@example.org")
  draft.recipient = "foo@bar?bcc=a@b"
  precondition((try? draft.checkedRecipients()) == nil)
  let first = body.event(letters[0])
  var h = History()
  h.update(Batch(checked: 3, missing: 0, events: [first]))
  h.memory = "Project A"
  h.pinned = ["a@org"]
  h.drafts = [draft]
  h.decisions[first.group] = Decision(
    anchor: first.id, stage: .waiting, due: "2027-01-05", note: "note")
  var next = first
  next.received += 1
  next.id = "reply"
  h.update(Batch(checked: 4, missing: 0, events: [next]))
  let decoded = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
  precondition(
    decoded.items.count == 1 && decoded.items[0].decision?.note == "note"
      && decoded.memory == "Project A" && decoded.drafts?.count == 1)
  precondition(History().config.general && !History().config.papers && !History().config.reviews)
  var plan = TrackingConfig()
  let r = try! Rule.parseSuggestion(
    #"{"name":"采购","senders":"","include":"合同，delivery","exclude":"","waiting":"确认中","finish":"已签署","scope":"subject","grouping":"number","stage":"todo","days":5,"all":false,"autoAI":true}"#
  )
  precondition(r.issue == nil && !r.autoAI && Rule.terms(r.include) == ["合同", "delivery"])
  precondition((try? Rule.parseSuggestion("{}")) == nil && Rule(name: "Catch").issue != nil)
  precondition(Rule.examples.allSatisfy { $0.issue == nil && !$0.autoAI })
  plan.rules = [r]
  let definition =
    try! JSONSerialization.jsonObject(with: Data(try! plan.payload(threads: []).utf8))
    as! [String: Any]
  precondition((definition["rules"] as! [[String: Any]]).count == 1)
  var m = first
  m.key = "rule:\(r.id):test"
  m.id = "rule:\(r.id):mail"
  precondition(plan.enabled(m) && !plan.automatic(m))
  var testHistory = History()
  testHistory.tracking = plan
  testHistory.update(Batch(checked: 2, missing: 0, events: [m, first]))
  precondition(
    testHistory.displayItems.count == 1 && testHistory.displayItems.first!.event.source == r.id)
  testHistory.tracking?.rules[0].enabled = false
  precondition(testHistory.displayItems.first?.event.source == "general")
  var office = first
  office.excerpt =
    "Welcome. Task Name Handbook Task Description Review the handbook. Performer Sample User Required Yes Status Initiated"
  precondition(office.actionSentence == "Review the handbook.")
  office.excerpt =
    "Dear team, Please check the portal and update your availability. Regards. > Please sign the old form."
  precondition(office.actionSentence == "Please check the portal and update your availability.")
  office.excerpt = "Thanks! > Please send the old request."
  precondition(office.actionSentence == nil)
  office.excerpt = "您好，请于周五前提交附件。谢谢！"
  precondition(office.actionSentence == "请于周五前提交附件。")
  var summaryHistory = History()
  let task = Item(events: [office], decision: nil)
  precondition(!summaryHistory.action(for: task).generated)
  summaryHistory.ai[office.id] = "提交附件\n周五前发给项目组。"
  precondition(
    summaryHistory.action(for: task).title == "提交附件" && summaryHistory.action(for: task).generated)
  var batch = History()
  var sample = [Event]()
  for index in 0..<5 {
    var mail = first
    mail.key = "thread:example:\(index)"
    mail.id = "reply-\(index)"
    mail.stage = "waiting"
    sample.append(mail)
  }
  batch.update(Batch(checked: 5, missing: 0, events: sample))
  batch.decisions[sample[0].key] = Decision(
    anchor: sample[0].id, stage: .waiting, due: "2034-06-02", note: "Follow up")
  let chosen = Set([sample[0].id, sample[2].id])
  let undo = batch.finish(batch.displayItems.filter { chosen.contains($0.event.id) })
  precondition(
    undo.entries.count == 2 && batch.displayItems.filter { $0.stage == .waiting }.count == 3)
  precondition(batch.decisions[sample[0].key]?.note == "Follow up")
  precondition(batch.messages.count == 5)
  batch.restore(undo)
  precondition(batch.decisions.count == 1 && batch.decisions[sample[0].key]?.due == "2034-06-02")
  precondition(batch.displayItems.allSatisfy { $0.stage == .waiting })
  let all = batch.finish(batch.displayItems)
  precondition(batch.displayItems.allSatisfy { $0.stage.finished })
  batch.restore(all)
  let single = batch.finish(Array(batch.displayItems.prefix(1)))
  precondition(single.entries.count == 1)
  let key = single.entries[0].id
  batch.decisions[key] = Decision(anchor: "newer", stage: .waiting, due: "", note: "New update")
  batch.restore(single)
  precondition(batch.decisions[key]?.note == "New update")
  var stale = first
  stale.received = Int(Date().addingTimeInterval(-20 * 86400).timeIntervalSince1970)
  stale.stage = "invite"
  stale.key = "EXAMPLE-2024-1523"
  let oldInvite = Item(events: [stale], decision: nil)
  precondition(oldInvite.stage == .check && oldInvite.decisionReason.contains("邀请"))
  precondition(History().rowTitle(oldInvite).contains("审稿邀请"))
  let reopened = Item(events: [stale], decision: oldInvite.followUp(waiting: false))
  precondition(Page.tasks.matches(reopened) && !Page.check.matches(reopened))
  stale.stage = "review"
  stale.due = "2020-02-20"
  let past = Item(events: [stale], decision: nil)
  precondition(past.stage == .check && past.decisionExplanation.contains("2020-02-20"))
  let wait = past.followUp(waiting: true)
  precondition(wait.stage == .waiting && wait.due.isEmpty && past.event.due == "2020-02-20")
  stale.stage = "todo"
  stale.due = ""
  let inactive = Item(events: [stale], decision: nil)
  precondition(inactive.stage == .check && inactive.decisionExplanation.contains("14 天"))
  let chosenLater = Decision(anchor: stale.id, stage: .check, due: "2099-01-01", note: "important")
  let manual = Item(events: [stale], decision: chosenLater)
  let manualTodo = manual.followUp(waiting: false)
  precondition(
    manualTodo.stage == .todo && manualTodo.note == "important" && manualTodo.due == "2099-01-01")
  precondition(manual.decisionReason.contains("手动"))
  var spam = letters[0]
  spam.junk = "批量邀约"
  let received = body.event(spam)
  var affected = History()
  affected.update(Batch(checked: 1, missing: 0, events: [received], letters: [letters[0]]))
  precondition(affected.displayItems.count == 1 && received.mailKey == spam.mailKey)
  affected.update(Batch(checked: 0, missing: 0, events: [], letters: [spam]))
  precondition(
    affected.displayItems.isEmpty && affected.messages.count == 1 && affected.tracked.isEmpty)
  let mixed = [spam, letters[1]]
  precondition(
    Conversation.list(mixed, folder: "junk", box: "work", q: "sample", pins: [], aliases: [:])
      .first?.newest.id == spam.id)
  precondition(
    Conversation.list(mixed, folder: "people", box: "", q: "", pins: [], aliases: [:]).count == 1)
  var restored = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(affected))
  precondition(restored.displayItems.isEmpty)
  restored.update(Batch(checked: 0, missing: 0, events: []))
  precondition(restored.displayItems.isEmpty)
  restored.update(Batch(checked: 1, missing: 0, events: [received], letters: [letters[0]]))
  precondition(restored.displayItems.count == 1)
  let key1 = "100:editor@example.org:Workshop: Round 12"
  let key2 = "200:editor@example.org:Workshop: Round 13"
  var pref = TrackingConfig(junkChoices: [key1: false, key2: false])
  let p = JunkPattern(
    sender: "editor@example.org", template: "workshop round #", keys: [key1, key2], specific: true)
  precondition(p.summary(pref).contains("2 封"))
  pref.junkChoices?[key2] = true
  precondition(p.summary(pref).contains("分歧"))
  pref.excludedSamples = [key2]
  precondition(p.summary(pref).contains("1 封"))
  pref.pauseLearning = true
  precondition(p.summary(pref).contains("暂停"))
  let encoded = try! JSONEncoder().encode(pref)
  let decodedPref = try! JSONDecoder().decode(TrackingConfig.self, from: encoded)
  precondition(pref == decodedPref)
  let json =
    try! JSONSerialization.jsonObject(with: Data(try! pref.payload(threads: []).utf8))
    as! [String: Any]
  precondition(
    json["pause_learning"] as? Bool == true && json["excluded_samples"] as? [String] == [key2])
  precondition((json["junk"] as? [String: Bool])?[key1] == false)
  var direct = first
  direct.id = "direct-reply"
  direct.received = Int(Date().timeIntervalSince1970)
  direct.replyHint = "回复 Alex Example：回应提问、约时间讨论"
  let conversation = Item(events: [direct, first], decision: nil)
  precondition(
    Page.tasks.matches(conversation) && History().rowTitle(conversation).contains("Alex Example"))
  let decodedDirect = try! JSONDecoder().decode(Event.self, from: JSONEncoder().encode(direct))
  precondition(decodedDirect.replyHint == direct.replyHint)
  var older = first
  older.subject = "Re: 合同评审"
  older.received = 100
  older.id = "early"
  older.key = "thread:early"
  older.due = "2026-01-01"
  var latest = older
  latest.subject = "FYI: Task Quarterly Brief Allocated for Example Person Was Assigned to You"
  latest.received = 200
  latest.id = "latest"
  latest.key = "thread:latest"
  latest.due = "2027-03-01"
  var todayHistory = History()
  todayHistory.ai[latest.id] = "整理季度报告\n确认后交给团队。"
  let a = Item(events: [older], decision: nil)
  let b = Item(events: [latest], decision: nil)
  let order = [a, b].sorted(by: Item.latestFirst)
  precondition(order.map(\.id) == [b.id, a.id])
  var noDate = latest
  noDate.due = ""
  noDate.key = "thread:noDate"
  noDate.received = 400
  let undated = Item(events: [noDate], decision: nil)
  precondition(undated.priorityDate == "未设期限")
  precondition(
    [undated, b, a].sorted(by: Item.deadlineFirst).map(\.id) == [a.id, b.id, undated.id])
  var sameDate = older
  sameDate.received = 300
  sameDate.key = "thread:sameDate"
  let sameDay = Item(events: [sameDate], decision: nil)
  precondition(Item.deadlineFirst(sameDay, a))
  precondition(a.priorityDate.contains("01/01") && b.priorityDate.contains("03/01"))
  let withoutTask = TodayEntry(item: a, history: todayHistory)
  precondition(withoutTask.event == "合同评审" && withoutTask.task == nil)
  let withTask = TodayEntry(item: b, history: todayHistory)
  precondition(withTask.event == "Quarterly Brief" && withTask.task == "整理季度报告")
  var tie = older
  tie.key = "thread:another"
  let tied = Item(events: [tie], decision: nil)
  precondition(Item.latestFirst(tied, a) != Item.latestFirst(a, tied))
  let config = """
    model = "demo"
    model_provider = "lab"
    [model_providers.other]
    base_url = "https://other.invalid"
    [model_providers.lab]
    base_url = "https://lab.invalid/v1"
    wire_api = "responses"
    """
  let route = CCSwitch.codex(config)
  precondition(
    route?.api == .responses && route?.base == "https://lab.invalid/v1" && route?.model == "demo")
  precondition(CCSwitch.codex("model = \"no-provider\"") == nil)
  let protocols: [(AIProtocol, String, String)] = [
    (.chat, "/v1/chat/completions", #"{"choices":[{"message":{"content":"OK"}}]}"#),
    (
      .responses, "/v1/responses",
      #"{"output":[{"type":"reasoning"},{"type":"message","content":[{"type":"output_text","text":"OK"}]}]}"#
    ),
    (
      .anthropicKey, "/v1/messages",
      #"{"content":[{"type":"thinking","thinking":"internal"},{"type":"text","text":"OK"}]}"#
    ),
    (.anthropicToken, "/v1/messages", #"{"content":[{"type":"text","text":"OK"}]}"#),
  ]
  for (api, path, payload) in protocols {
    let url = try! api.endpoint("https://example.org/v1")
    precondition(url.path == path)
    let req = try! api.request(
      url: url, model: "demo", secret: "fixture", system: "test", prompt: "ping")
    precondition(req.httpMethod == "POST")
    precondition(
      req.value(forHTTPHeaderField: api == .anthropicKey ? "x-api-key" : "Authorization")
        == (api == .anthropicKey ? "fixture" : "Bearer fixture"))
    let text = try! api.text(Data(payload.utf8))
    precondition(text == "OK")
    precondition((try? api.text(Data("{}".utf8))) == nil)
  }
  precondition(
    (try? AIProtocol.anthropicKey.endpoint("https://example.org/gateway"))?.path
      == "/gateway/v1/messages")
  precondition((try? AIProtocol.responses.endpoint("http://example.org")) == nil)
  precondition(CCSwitch.modelID("test-flash[1M]", app: "claude") == "test-flash")
  precondition(CCSwitch.modelID(" test-flash [1m] ", app: "claude") == "test-flash")
  precondition(CCSwitch.modelID("test-flash[1M]", app: "codex") == "test-flash[1M]")
  precondition(CCSwitch.modelID("test[1M]-other", app: "claude") == "test[1M]-other")
  let goURL = try! AIProtocol.anthropicKey.endpoint("https://opencode.ai/zen/go")
  let profile = CCSwitch.Profile(
    app: "claude", provider: "fixture", title: "Test", endpoint: goURL, api: .anthropicKey,
    models: [], current: true)
  let choice = try! CCSwitch.Selection(profile, model: "test-flash[1M]")
  let session = UUID()
  let go = try! choice.api.request(
    url: choice.endpoint, model: choice.model, secret: "test", system: "demo", prompt: "ping",
    conversation: session)
  precondition(go.value(forHTTPHeaderField: "x-opencode-session") == session.uuidString)
  precondition(go.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("ThreadAhead/") == true)
  let input = try! JSONSerialization.jsonObject(with: go.httpBody!) as! [String: Any]
  precondition(input["model"] as? String == "test-flash")
  let other = try! AIProtocol.chat.request(
    url: URL(string: "https://example.org/v1/chat/completions")!, model: "test", secret: "",
    system: "demo", prompt: "ping")
  precondition(other.value(forHTTPHeaderField: "x-opencode-session") == nil)
  let missing = Assistant.failure(
    code: 400, data: Data(#"{"error":{"type":"MissingSessionID","message":"do-not-display"}}"#.utf8)
  )
  let invalid = Assistant.failure(
    code: 400,
    data: Data(#"{"error":{"message":"Model demo isn't included in the current plan"}}"#.utf8))
  precondition(
    missing.localizedDescription.contains("x-opencode-session")
      && !missing.localizedDescription.contains("do-not-display"))
  precondition(invalid.localizedDescription.contains("不支持所选模型"))
  var briefHistory = History()
  briefHistory.memory = "private-memory"
  var briefEvents = [Event]()
  for (i, kind) in [
    "todo", "review", "invite", "revise", "waiting", "closed", "accepted", "check", "todo",
  ].enumerated() {
    var e = first
    e.key = "thread:brief-\(i)"
    e.id = "brief-\(i)"
    e.received = Int(Date().timeIntervalSince1970)
    e.stage = kind
    e.excerpt = "private-body"
    e.subject = "private-subject"
    if i != 8 { briefHistory.ai[e.id] = "task-\(i)" }
    briefEvents.append(e)
  }
  briefHistory.update(Batch(checked: 9, missing: 0, events: briefEvents))
  let snapshot = BriefInput(
    tasks: briefHistory.displayItems, history: briefHistory, destination: "A")
  precondition(snapshot.included == 4 && !snapshot.context.contains("private-"))
  for i in 0..<8 { precondition(snapshot.context.contains("task-\(i)") == ((0..<4).contains(i))) }
  let again = BriefInput(
    tasks: briefHistory.displayItems.reversed(), history: briefHistory, destination: "A")
  precondition(again.fingerprint == snapshot.fingerprint)
  let done = briefHistory.finish(briefHistory.displayItems.filter { $0.event.id == "brief-0" })
  let after = BriefInput(tasks: briefHistory.displayItems, history: briefHistory, destination: "A")
  precondition(
    after.included == 3 && !after.context.contains("task-0")
      && after.fingerprint != snapshot.fingerprint)
  briefHistory.restore(done)
  precondition(
    BriefInput(tasks: briefHistory.displayItems, history: briefHistory, destination: "A")
      .fingerprint == snapshot.fingerprint)
  briefHistory.decisions[briefEvents[0].group] = Decision(
    anchor: briefEvents[0].id, stage: .todo, due: "2030-12-02", note: "private-note")
  let dated = BriefInput(tasks: briefHistory.displayItems, history: briefHistory, destination: "A")
  precondition(
    dated.fingerprint != snapshot.fingerprint && dated.context.contains("2030-12-02")
      && !dated.context.contains("private-"))
  precondition(BriefInput.clean("**进度**[1]–[5]\n- 完成登记。") == "进度 完成登记。")
  testCorrespondence()
  testSentReplies()
  testReviewGroups()
  testMailUpdates()
  testSmartGroups()
  testReleaseFeatures()
  testSoftwareUpdates()
  testLanguages()
  testAllocations()
  testReply()
  testWriting()
  print("Inbox, classification, AI, brief and cross-topic reply tests passed")
}

func testLanguages() {
  let settings = Interface.shared
  let before = settings.choice
  defer { settings.choice = before }
  precondition(InterfaceLanguage.system.resolved(["zh-Hans-CN"]) == .chinese)
  precondition(InterfaceLanguage.system.resolved(["en-GB"]) == .english)
  precondition(InterfaceLanguage.english.resolved(["zh-Hans"]) == .english)
  let custom = SmartGroup(name: "客户 Alpha", status: .waiting, due: .week)
  let raw = try! JSONEncoder().encode(custom)
  let userInput = "示例 100% %@ / email"
  let style = WritingStyle(tone: "正式", language: "中文", length: "简短")
  settings.choice = .english
  let labels =
    Page.allCases.map { L($0.rawValue) } + SettingsPage.allCases.map { L($0.rawValue) }
    + SmartGroup.Status.allCases.map { L($0.rawValue) }
    + SmartGroup.Due.allCases.map { L($0.rawValue) }
    + Stage.allCases.map(\.label)
  precondition(
    labels.allSatisfy {
      !$0.isEmpty && $0.range(of: #"\p{Han}"#, options: .regularExpression) == nil
    })
  precondition(L("今天") == "Today" && L("%@ 封", 1) == "1 message" && L("%@ 封", 3) == "3 messages")
  precondition(L("主题：%@", userInput) == "Subject: " + userInput)
  precondition(
    readerNote("回复 Sam：回应提问、约时间讨论") == "Reply to Sam: answer questions, schedule a discussion")
  precondition(try! JSONDecoder().decode(SmartGroup.self, from: raw) == custom)
  precondition(
    ExampleScene.jobs.name == "Job search" && ExampleScene.research.groupName == "Paper reviews")
  precondition(ExampleThread.examples[0].title.hasPrefix("Design contract"))
  precondition(MailPrompt.analysis("test", context: "").system.contains("English"))
  precondition(style.instructions(Draft()).contains("Use Chinese"))
  precondition(BriefInput.instruction.contains("English"))
  let table = Interface.translations
  precondition(L("%@ 个账户", 1) == "1 account" && L("%@ 个账户", 3) == "3 accounts")
  for (key, value) in table {
    precondition(
      !value.isEmpty
        && key.components(separatedBy: "%@").count == value.components(separatedBy: "%@").count, key
    )
  }
  settings.choice = .chinese
  precondition(
    ExampleScene.jobs.name == "找工作" && ExampleThread.examples[0].title.contains("设计服务合同"))
  precondition(L("%@ 封", 2) == "2 封" && L("主题：%@", userInput) == "主题：" + userInput)
  precondition(style.instructions(Draft()).contains("使用中文"))
  print("Language switching and", table.count, "English entries verified")
}

@MainActor func testAgentTools() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  let fm = FileManager.default
  try fm.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: root) }
  let installer = AgentInstaller(home: root, executable: AgentInstaller.current.executable)
  precondition(AgentProtocol.tools.count == Set(AgentProtocol.tools.map(\.name)).count)
  try installer.toggleCLI()
  precondition(installer.cliInstalled)
  try installer.toggleCLI()
  precondition(!installer.cliInstalled)
  for client in AgentClient.allCases where client.direct {
    let file = installer.paths(client)[0]
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let prior: String
    switch client {
    case .codex: prior = "# keep\n[mcp_servers.other]\ncommand = \"other\"\n"
    case .dsh: prior = "# keep\n- id: other\n  config: {}\n"
    default: prior = #"{"keep":true,"mcpServers":{"other":{"command":"other"}}}"#
    }
    try Data(prior.utf8).write(to: file)
    try installer.install(client, remove: false)
    let added = try Data(contentsOf: file)
    try installer.install(client, remove: false)
    precondition((try? Data(contentsOf: file)) == added)
    precondition(String(decoding: added, as: UTF8.self).contains("threadahead"))
    try installer.install(client, remove: true)
    let restored = try String(contentsOf: file, encoding: .utf8)
    precondition(restored.contains("other") && !restored.contains("threadahead"))
  }
  let conflict = Data(#"{"mcpServers":{"threadahead":{"command":"other"}}}"#.utf8)
  precondition((try? installer.changed(conflict, client: .claude, remove: false)) == nil)
  let url = try installer.switchURL([.codex, .claude, .dsh])
  let params = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
  precondition(params.first { $0.name == "apps" }!.value == "claude,codex,dsh")
  let data = Data(base64Encoded: params.first { $0.name == "config" }!.value!)!
  let expected = try AgentProtocol.data(installer.config)
  precondition(data == expected)
  let model = Model()
  let inbox = [1, 2].map { i in
    Letter(
      row: i, account: "box\(i)", sender: "test@example.org", name: "Test",
      subject: "Update", received: 100 + i, unread: true, flagged: false, summary: "hello",
      thread: "test", path: "")
  }
  model.setLetters(inbox)
  let access = AgentAccess(enabled: true, accounts: ["box1"])
  let snapshot = AgentSnapshot(model, access: access)
  func call(_ name: String, _ args: AgentJSON) throws -> AgentJSON {
    try snapshot.perform(name, args) { _ in preconditionFailure("Unexpected write") }
  }
  let hits = try call("search_emails", ["query": "hello"])
  precondition(hits["total"] as? Int == 1)
  let id = inbox[0].agentID
  let thread = try call("get_conversation", ["mail_id": id])
  precondition(thread["total"] as? Int == 1)
  precondition((try? call("get_conversation", ["mail_id": inbox[1].agentID])) == nil)
  precondition((try? call("search_memory", ["query": "note"])) == nil)
  precondition((try? call("search_emails", ["limit": true])) == nil)
  precondition(
    (try? call("save_attachment", ["mail_id": id, "attachment_id": 1, "path": "/tmp"])) == nil)
  precondition((try? call("send_email", [:])) == nil)
  print("Agent tools, account isolation and direct installers passed")
}

func testSoftwareUpdates() {
  func sample(_ tag: String, preview: Bool = false, dmg: Bool = true) -> SoftwareRelease {
    SoftwareRelease(
      tag_name: tag, body: "## What's new\nFixes\n## 更新内容\n修复\n## Downloads\nDMG",
      draft: false, prerelease: preview, assets: dmg ? [.init(name: "ThreadAhead.dmg")] : [])
  }
  let next = sample("v1.20.0")
  precondition(next.newer(than: "1.9.99") && !next.newer(than: "1.20.0"))
  precondition(!next.newer(than: "2.0.0") && sample("v1.20.1").newer(than: "1.20.0"))
  precondition(next.notes(english: true) == "Fixes" && next.notes(english: false) == "修复")
  precondition(
    next.download.absoluteString
      == "https://github.com/Hoemr/ThreadAhead/releases/download/v1.20.0/ThreadAhead.dmg")
  precondition(!sample("v2.0.0", preview: true).valid && !sample("v2.0.0", dmg: false).valid)
  for tag in ["v2.0.0-rc1", "v1", "v-1.2.3", "1.2.3/other", "v02.0.1", "v2.0.0?"] {
    precondition(!sample(tag).valid)
  }
}

func testReleaseFeatures() {
  let job = ExampleScene.jobs
  precondition(job.cases.map(\.stage) == [.todo, .waiting, .closed])
  precondition(ExampleScene.research.initialHistory.config.reviews)
  precondition(ExampleScene.research.initialHistory.eventGroups == [.reviews])
  for scene in ExampleScene.scenes {
    let initial = scene.initialHistory
    precondition(initial.messages.isEmpty && initial.decisions.isEmpty && initial.ai.isEmpty)
    precondition(initial.eventGroups.count == 1 && initial.eventGroups[0].name == scene.groupName)
    if let rule = initial.config.rules.first {
      precondition(rule.id == initial.eventGroups[0].source && rule.issue == nil && !rule.autoAI)
    }
  }
  let application = job.initialHistory.config.rules[0]
  precondition(application.grouping == "thread")
  for item in job.cases {
    let subject = item.history.last!
    let words =
      item.stage == .closed
      ? application.finish : item.stage == .waiting ? application.waiting : application.include
    precondition(Rule.terms(words).contains(where: subject.contains))
  }
  for sample in ExampleThread.examples {
    let items = (0...2).map { sample.item(through: $0) }
    precondition(Set(items.map(\.id)).count == 1)
    precondition(items.map(\.stage) == [.todo, .waiting, .closed])
    precondition(items.map { $0.events.count } == [1, 2, 3])
    var original = sample.rule
    original.autoAI = true
    original.senders = "private@example.org"
    let data = try! original.templateJSON()
    precondition(!String(decoding: data, as: UTF8.self).contains(original.senders))
    let copy = try! Rule.imported(data)
    precondition(
      copy.id != original.id && !copy.autoAI && copy.senders.isEmpty
        && copy.finish == original.finish && copy.grouping == original.grouping)
  }
  precondition((try? Rule.imported(Data("{}".utf8))) == nil)
  precondition((try? Rule.imported(Data(count: 65537))) == nil)
  let today = Calendar.current.startOfDay(for: Date())
  let later = Calendar.current.date(byAdding: .day, value: 2, to: today)!
  let dayBefore = Calendar.current.date(byAdding: .day, value: 1, to: today)!
  var waiting = ExampleThread.examples[0].item(through: 1).event
  waiting.key = "thread:work:demo"
  waiting.subject = "Confidential example"
  let noDate = Item(events: [waiting], decision: nil)
  var h = History()
  h.followUps = [waiting.id: dayFormat.string(from: dayBefore)]
  precondition(!h.needsAttention(noDate, on: today) && h.needsAttention(noDate, on: dayBefore))
  waiting.due = dayFormat.string(from: later)
  let item = Item(events: [waiting], decision: nil)
  var prefs = ReminderPreferences()
  prefs.alertMinutes = 8 * 60 + 30
  let alerts = prefs.notices(items: [item], history: h, now: today)
  precondition(alerts.count == 2 && alerts.allSatisfy { !$0.body.contains("Confidential") })
  precondition(Calendar.current.component(.minute, from: alerts[0].date) == 30)
  precondition(Calendar.current.isDate(alerts[1].date, inSameDayAs: later))
  precondition(item.due == waiting.due)
  prefs.deadlines = false
  prefs.showTitle = true
  precondition(prefs.notices(items: [item], history: h, now: today).count == 1)
  let done = Item(
    events: [waiting], decision: Decision(anchor: waiting.id, stage: .closed, due: "", note: ""))
  precondition(prefs.notices(items: [done], history: h, now: today).isEmpty)
  var update = waiting
  update.id = "update"
  precondition(h.followDate(Item(events: [update, waiting], decision: nil)) == nil)
}

func testMailUpdates() {
  var err: NSDictionary?
  precondition(NSAppleScript(source: MailReply.readScript)?.compileAndReturnError(&err) == true)
  var history = History()
  history.tracking = TrackingConfig(papers: true)
  let now = Int(Date().timeIntervalSince1970)
  var first = Event(
    id: "receipt-1", original: "m1", sender: "desk@example.org",
    subject: "Conference has received your submission titled "
      + String(repeating: "text ", count: 36), received: now, key: "paper:title:a:1",
    stage: "waiting", due: "", evidence: "", excerpt: "", flagged: false)
  var second = first
  second.key = "paper:title:b:2"
  second.id = "receipt-2"
  second.received += 1
  history.update(Batch(checked: 1, missing: 0, events: [first]))
  history.update(Batch(checked: 2, missing: 0, events: [first, second]))
  let rows = TrackedRow.list(history.displayItems, grouping: TaskGrouping())
  precondition(rows.map(\.id) == [second.key, first.key])
  first.stage = "notice"
  second.stage = "notice"
  history.update(Batch(checked: 2, missing: 0, events: [first, second]))
  precondition(history.messages.count == 2 && history.displayItems.isEmpty)
  history.decisions[second.key] = Decision(
    anchor: second.id, stage: .waiting, due: "", note: "Watch")
  precondition(history.displayItems.count == 1 && history.displayItems.first?.stage == .waiting)
  first.stage = "revise"
  history.update(Batch(checked: 1, missing: 0, events: [first]))
  precondition(history.displayItems.contains { $0.stage == .revise })
}

func testSmartGroups() {
  func sample(
    _ id: String, _ title: String, _ offset: Int?, sender: String = "team@example.org",
    source: String = "thread", stage: String = "todo"
  ) -> Event {
    let date =
      offset.map {
        dayFormat.string(from: Calendar.current.date(byAdding: .day, value: $0, to: Date())!)
      } ?? ""
    return Event(
      id: id, original: id, sender: sender, subject: title,
      received: Int(Date().timeIntervalSince1970), key: source + ":" + id, stage: stage, due: date,
      evidence: "", excerpt: "", flagged: false)
  }
  var h = History()
  h.tracking = TrackingConfig(reviews: true)
  precondition(h.eventGroups == [.reviews])
  h.smartGroups = []
  precondition(h.eventGroups.isEmpty)
  let ticket = sample("ticket", "工单 42 · Project X", 2)
  let contract = sample("contract", "合同", 6, sender: "a@anotherexample.org")
  let bill = sample("bill", "Invoice", 7)
  let reply = sample("reply", "Project X", nil, source: "rule:client", stage: "waiting")
  h.update(Batch(checked: 4, missing: 0, events: [ticket, contract, bill, reply]))
  h.ai[bill.id] = "报销材料"
  var custom = SmartGroup(
    name: "项目", senders: "@EXAMPLE.org", include: "工单，Project X", requireAll: true)
  let week = SmartGroup(name: "本周", status: .active, due: .week)
  let source = SmartGroup(name: "客户", source: "client", status: .waiting)
  func ids(_ group: SmartGroup) -> Set<String> { Set(group.matches(h.items, history: h).map(\.id)) }
  precondition(
    ids(custom) == [ticket.key] && ids(week) == [ticket.key, contract.key]
      && ids(source) == [reply.key])
  precondition(
    SmartGroup(name: "   ").issue(among: []) != nil
      && SmartGroup(name: "项目", status: .done).issue(among: [custom]) != nil)
  precondition(SmartGroup(name: "错", senders: "example.org").issue(among: []) != nil)
  precondition(
    !SmartGroup.Due.week.matches(7) && !SmartGroup.Due.week.matches(-1)
      && SmartGroup.Due.week.matches(0))
  precondition(SmartGroup.Due.overdue.matches(-1) && SmartGroup.Due.missing.matches(nil))
  custom.requireAll = false
  custom.exclude = "工单"
  precondition(ids(custom) == [reply.key])
  custom.include = "合同, 报销"
  precondition(ids(custom).isEmpty)
  custom.extended = true
  precondition(ids(custom) == [bill.key])
  var manual = SmartGroup(name: "手选")
  precondition(ids(manual).isEmpty)
  manual.choose(true, id: ticket.key, automatic: false)
  precondition(ids(manual) == [ticket.key])
  manual.choose(false, id: ticket.key, automatic: false)
  precondition(ids(manual).isEmpty && manual.choices.isEmpty)
  custom.choices = [ticket.key: true, bill.key: false]
  precondition(ids(custom) == [ticket.key])
  h.smartGroups = [week, custom]
  let old = h.messages
  let restored = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
  precondition(restored.eventGroups == [week, custom])
  let lists = h.eventGroups.map { EventCollection($0, items: h.items, history: h) }
  let grouped = TaskGrouping(records: h.items, collections: lists)
  precondition(
    grouped.starts[ticket.key]?.count == 2 && grouped.covered == [ticket.key, contract.key])
  let undo = h.finish(h.items.filter { $0.id == ticket.key })
  precondition(
    ids(week) == [contract.key]
      && !EventCollection(custom, items: h.items, history: h).open.contains(where: {
        $0.id == ticket.key
      }))
  h.restore(undo)
  precondition(ids(week) == [ticket.key, contract.key])
  h.smartGroups = []
  precondition(h.messages == old && h.items.count == 4)
  let new = sample("later", "新的合同", 0)
  h.update(Batch(checked: 1, missing: 0, events: [new]))
  precondition(ids(week).contains(new.key))
}

func testReviewGroups() {
  let now = Int(Date().timeIntervalSince1970)
  let replyDate = dayFormat.string(from: Date().addingTimeInterval(3 * 86400))
  let due = dayFormat.string(from: Date().addingTimeInterval(20 * 86400))
  var invitation = Event(
    id: "invite-a", original: "a", sender: "editor@example.org", subject: "Reviewer Invitation",
    received: now, key: "EX-D-26-00123", stage: "invite", due: replyDate, evidence: "", excerpt: "",
    flagged: false)
  invitation.reviewInfo = ReviewInfo(
    title: "An Example Study", proposed: due, days: nil, outcome: nil)
  var next = invitation
  next.id = "invite-b"
  next.key = "EX-D-26-00456"
  next.reviewInfo = ReviewInfo(title: "An Example Study", proposed: "", days: 28, outcome: nil)
  var revision = invitation
  revision.key += "R1"
  revision.id = "revision"
  revision.received += 60
  var receipt = invitation
  receipt.id = "receipt"
  receipt.stage = "closed"
  receipt.received += 30
  receipt.due = ""
  receipt.reviewInfo = ReviewInfo(
    title: "An Example Study", proposed: "", days: nil, outcome: .submitted)
  var h = History()
  h.update(Batch(checked: 4, missing: 0, events: [invitation, receipt, next, revision]))
  let groups = GroupEntry.list(h.items)
  precondition(groups.count == 2)
  let first = groups.first { $0.id == invitation.key }!
  precondition(
    first.rounds.count == 2 && first.current.id == revision.key
      && first.rounds.last!.reviewLabel == "已提交")
  precondition(first.current.due == replyDate && first.current.paper?.reportDue == due)
  let second = groups.first { $0.id == next.key }!.current
  let dec24 = dayFormat.date(from: "2026-12-24")!
  precondition(second.paper?.dateLine(stage: .invite) == "回应截止 \(replyDate)  ·  接审后 28 天交审")
  precondition(second.reviewDecision(.review, acceptedOn: dec24).due == "2027-01-21")
  var seven = next
  seven.due = "2026-12-25"
  seven.reviewInfo = ReviewInfo(title: "A Second Round", proposed: "", days: 7, outcome: nil)
  let pending = Item(events: [seven, receipt, invitation], decision: nil)
  var noReply = seven
  noReply.due = ""
  precondition(
    Item(events: [noReply], decision: nil).paper?.dateLine(stage: .invite) == "接审后 7 天交审")
  precondition(pending.due == seven.due && pending.paper?.reportDue == "")
  let acceptedSeven = pending.reviewDecision(.review, acceptedOn: dec24)
  let reviewing = Item(events: [seven], decision: acceptedSeven)
  precondition(reviewing.due == "2026-12-31" && Page.tasks.matches(reviewing))
  precondition(
    reviewing.reviewDecision(.review, acceptedOn: dec24.addingTimeInterval(86400)).due
      == reviewing.due)
  var correction = acceptedSeven
  correction.due = "2027-01-03"
  precondition(
    Item(events: [seven], decision: correction).reviewDecision(.review).due == correction.due)
  var acceptance = seven
  acceptance.stage = "review"
  acceptance.id = "acceptance"
  acceptance.due = ""
  acceptance.received = Int(dec24.timeIntervalSince1970)
  acceptance.reviewInfo = ReviewInfo(
    title: "", proposed: "", days: nil, acceptance: true, outcome: nil)
  var reminder = acceptance
  reminder.id = "reminder"
  reminder.received += 86400
  reminder.reviewInfo = nil
  precondition(Item(events: [reminder, seven], decision: nil).due.isEmpty)
  precondition(Item(events: [reminder, seven], decision: acceptedSeven).due == "2026-12-31")
  precondition(Item(events: [reminder, acceptance, seven], decision: nil).due == "2026-12-31")
  reminder.due = "2027-01-06"
  precondition(Item(events: [reminder, seven], decision: acceptedSeven).due == reminder.due)
  var local = History()
  local.decisions[seven.key] = acceptedSeven
  let undo = local.finish([reviewing], outcome: .submitted)
  precondition(local.decisions[seven.key]?.outcome == .submitted)
  local.restore(undo)
  precondition(
    local.decisions[seven.key]?.due == "2026-12-31" && local.decisions[seven.key]?.stage == .review)
  local.decisions[seven.key] = nil
  let declined = local.finish([pending], outcome: .declined)
  precondition(local.decisions[seven.key]?.outcome == .declined)
  local.restore(declined)
  precondition(local.decisions[seven.key] == nil)
  h.decisions[revision.key] = first.current.reviewDecision(.review)
  let accepted = h.items.first { $0.id == revision.key }!
  precondition(accepted.stage == .review && accepted.due == due)
  h.decisions[revision.key] = accepted.reviewDecision(.closed, outcome: .submitted)
  let saved = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
  let updated = GroupEntry.list(saved.items)
  precondition(updated.filter(\.finished).count == 1 && updated.first?.current.id == next.key)
  precondition(
    updated.last?.current.reviewLabel == "已提交" && updated.last?.current.paper?.reportDue == due)
  precondition(saved.items.first { $0.id == next.key }?.stage == .invite)
  var generic = next
  generic.key = ""
  generic.reviewInfo = nil
  precondition(Item(events: [generic], decision: nil).paper == nil)
}

func testAllocations() {
  func notice(
    _ n: Int, _ days: Int? = nil, task: String = "Review and sign document(ABC)",
    person: String = "A  Lee, 123", account: String = "A", sender: String = "team@example.org"
  ) -> Event {
    let assignment = days == nil
    let subject =
      (assignment ? "FYI: Task " : "FYI: Reminder - Task ") + task + " Allocated for  " + person
      + (assignment ? " Was Assigned to You" : " Is Due in \(days!) Days")
    let base = Calendar.current.startOfDay(for: Date())
    let due = Calendar.current.date(byAdding: .day, value: 7, to: base)!
    let day = Calendar.current.date(byAdding: .day, value: -(days ?? 7), to: due)!
    return Event(
      id: "e\(n)", original: "mail\(n)", sender: sender, subject: subject,
      received: Int(day.timeIntervalSince1970),
      key: "thread:\(account):\(n)", stage: "todo",
      due: assignment ? dayFormat.string(from: due) : "", evidence: "",
      excerpt: assignment ? "Original terms" : "Reminder", flagged: false)
  }
  let original = notice(1)
  var history = History()
  let series = [
    original, notice(2, 6), notice(3, 5), notice(4, 4), notice(5, 3, person: "A\u{00a0}Lee, 123"),
  ]
  for e in series { history.messages[e.id] = e }
  history.ai[original.id] = "签署行为准则"
  history.decisions[series[1].key] = Decision(
    anchor: series[1].id, stage: .closed, due: "", note: "")
  let item = history.items[0]
  precondition(
    history.items.count == 1 && item.events.count == 5 && item.event.id == original.id
      && item.newest.id == "e5")
  precondition(
    item.stage == .todo && item.due == original.due && history.rowTitle(item) == "签署行为准则")
  precondition(Assistant.input(item, sent: []).contains("Original terms"))
  _ = history.finish([item])
  let later = notice(6, 2)
  history.messages[later.id] = later
  precondition(history.items.count == 1 && history.items[0].stage == .closed)
  for other in [
    notice(7, 4, task: "Another agreement"), notice(8, 4, person: "B Lee, 123"),
    notice(9, 4, account: "B"), notice(10, 4, sender: "other@example.org"),
  ] {
    history.messages[other.id] = other
  }
  var differentDate = notice(11, 4)
  differentDate.received += 86400
  history.messages[differentDate.id] = differentDate
  precondition(history.items.count == 6)
  var ambiguous = History()
  for e in [original, notice(12), notice(13, 3)] { ambiguous.messages[e.id] = e }
  precondition(ambiguous.items.count == 3)
}

func testReply() {
  let item = Letter(
    row: 42, account: "local", sender: "editor@example.org", name: "Example", subject: "Project",
    received: 200, unread: true, flagged: false, summary: "", thread: "thread:x", path: "")
  let copies = (1...25).map { "member\($0)@example.org" }
  let txt = MessageText(
    original: "fixture", reply: "desk@example.org",
    recipients: "ME@example.org, colleague@example.org, Desk@Example.org", text: "Request",
    attachments: 0, limited: false, ownText: "Request",
    cc: (["me+work@example.org", "COLLEAGUE@example.org", "member1@example.org"] + copies).joined(
      separator: ", "))
  var d = Draft.reply(item, txt)
  precondition(d.toList == ["desk@example.org"] && d.ccList.isEmpty)
  d.selectRecipients(all: true, own: ["me@example.org", "ME+WORK@example.org"])
  precondition(d.toList == ["desk@example.org", "colleague@example.org"])
  precondition(d.ccList == copies)
  d.text = "Thank you & see you soon."
  let json = try! JSONEncoder().encode(d)
  let restored = try! JSONDecoder().decode(Draft.self, from: json)
  precondition(restored.replyAll == true && restored.ccList == copies && restored.text == d.text)
  let url = try! Draft(
    recipient: restored.recipient, subject: restored.subject, text: restored.text, cc: restored.cc
  ).newMessageURL()
  let params = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
  precondition(params.first { $0.name == "cc" }?.value == copies.joined(separator: ","))
  precondition(params.last?.value == d.text && params.allSatisfy { $0.name != "bcc" })
  d.cc = "x@example.org\nBcc: hidden@example.org"
  precondition((try? d.checkedRecipients()) == nil)
  d.selectRecipients(all: false, own: [])
  precondition(d.toList == ["desk@example.org"] && d.ccList.isEmpty && d.text == restored.text)
  let old = try! JSONDecoder().decode(
    Draft.self,
    from: Data(
      #"{"id":"25C269C1-340F-432D-8297-DFD3364C423F","recipient":"old@example.org","subject":"test","text":"hello","date":0}"#
        .utf8))
  precondition(old.ccList.isEmpty && old.headers == nil)
  let current = txt.event(item)
  var past = current
  past.id = "previous"
  past.received = 100
  past.sender = "me@example.org"
  past.excerpt = "My offer\n> Quoted old content."
  let outgoing = Letter(
    row: 41, account: "local", sender: past.sender, name: "Me", subject: past.subject,
    received: 100, unread: false, flagged: false, summary: "", thread: "thread:x", path: "",
    sentTo: [item.sender])
  let timeline = Assistant.input(Item(events: [current, past], decision: nil), sent: [outgoing])
  precondition(timeline.contains("我发出的邮件") && timeline.contains("对方 1 来信 · 最新"))
  precondition(!timeline.contains("Quoted old content") && !timeline.contains("member1@"))
  precondition(
    timeline.range(of: "My offer")!.lowerBound < timeline.range(of: "Request")!.lowerBound)
  let note = "周五可以，问他几点。"
  let reply = MailPrompt.writing(Draft.reply(item, txt), context: timeline, note: note)
  let summary = MailPrompt.analysis("总结", context: timeline)
  precondition(reply.system != summary.system && !reply.system.contains("默认简洁中文"))
  precondition(reply.user.contains(timeline) && reply.user.hasSuffix(note))
  precondition(!reply.user.contains("多人收信") && !reply.user.contains("desk@"))
  let polish = MailPrompt.writing(restored, context: restored.text, note: "")
  precondition(polish.user.contains("润色") && polish.user.contains("多人收信"))
  precondition(!polish.user.contains("member1@"))
  let revision = MailPrompt.writing(restored, context: "", note: "只改最后一句", revising: true)
  precondition(revision.user.contains("指定的那一版") && revision.user.hasSuffix("只改最后一句"))
  precondition(!revision.user.contains("参考材料"))
  let fresh = MailPrompt.writing(Draft(), context: "主题：见面", note: note)
  precondition(!fresh.user.contains("本次回复对象") && fresh.user.hasSuffix(note))
  let prior = [
    ChatTurn(mode: "总结", request: "first context", response: "summary"),
    ChatTurn(mode: "提问", request: "explain", response: "clarified"),
  ]
  for api in [AIProtocol.chat, .responses, .anthropicKey, .anthropicToken] {
    let req = try! api.request(
      url: URL(string: "https://example.org/v1")!, model: "mock", secret: "", system: reply.system,
      prompt: reply.user, previous: prior)
    let data = try! JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
    let messages = data[api == .responses ? "input" : "messages"] as! [[String: String]]
    let system =
      api == .chat
      ? messages.first?["content"] : data[api == .responses ? "instructions" : "system"] as? String
    precondition(system == reply.system)
    let turns = messages.suffix(5)
    precondition(turns.map { $0["role"]! } == ["user", "assistant", "user", "assistant", "user"])
    precondition(
      turns.map { $0["content"]! } == [
        "first context", "summary", "explain", "clarified", reply.user,
      ])
  }
}

func testWriting() {
  var style = WritingStyle()
  var d = Draft(recipient: "j@example.org", text: "OK", replyContext: "hello")
  let long = "I hope this finds you well. OK"
  style.learn(d, from: long)
  precondition(style.samples.isEmpty)
  style.learning = true
  style.learn(d, from: long)
  precondition(style.instructions(d).isEmpty)
  style.learn(d, from: long)
  let learned = style.instructions(d)
  precondition(learned.contains("篇幅简短") && learned.contains("省去寒暄") && !learned.contains("@"))
  d.cc = "other@example.org"
  precondition(style.instructions(d).isEmpty)
  style.notes = "请用英式拼写"
  style.language = "英文"
  let reply = MailPrompt.writing(d, context: "内容", note: "问候", style: style)
  precondition(reply.system.contains(style.notes) && reply.system.contains("使用英文"))
  precondition(!MailPrompt.analysis("总结", context: "内容").system.contains(style.notes))
  let samples: [(AIProtocol, String, String)] = [
    (.chat, #"{"choices":[{"delta":{"content":"你"}}]}"#, "[DONE]"),
    (
      .responses, #"{"type":"response.output_text.delta","delta":"你"}"#,
      #"{"type":"response.completed"}"#
    ),
    (
      .anthropicKey, #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"你"}}"#,
      #"{"type":"message_stop"}"#
    ),
    (
      .anthropicToken, #"{"type":"content_block_delta","delta":{"type":"text_delta","text":"你"}}"#,
      #"{"type":"message_stop"}"#
    ),
  ]
  for (api, part, end) in samples {
    let request = try! api.request(
      url: URL(string: "https://example.org")!, model: "test", secret: "", system: "Hello",
      prompt: "test", stream: true)
    let obj = try! JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    precondition(obj["stream"] as? Bool == true)
    precondition(try! api.delta("data: " + part) == "你")
    precondition(try! api.delta("data: " + end) == nil)
    precondition(try! api.delta("event: test") == "")
    do {
      _ = try api.delta(#"data: {"type":"error"}"#)
      preconditionFailure()
    } catch {}
  }
  var err: NSDictionary?
  precondition(NSAppleScript(source: MailReply.source)?.compileAndReturnError(&err) == true)
  precondition(!MailReply.source.contains("send "))
}

func testSentReplies() {
  let now = Int(Date().timeIntervalSince1970)
  let inbox = Letter(
    row: 1, account: "A", sender: "alex@example.org", name: "Alex",
    subject: "Schedule", received: now - 180, unread: false, flagged: false,
    summary: "", thread: "thread:A:42", path: "")
  let request = Event(
    id: "request", original: "request", sender: inbox.sender, subject: inbox.subject,
    received: inbox.received, key: inbox.thread, stage: "todo", due: "", evidence: "",
    excerpt: "Please reply with your availability.", flagged: false)
  var reply = Letter(
    row: 2, account: "A", sender: "me@example.org", name: "Me",
    subject: "Re: Schedule", received: now, unread: false, flagged: false,
    summary: "", thread: inbox.thread, path: "", sentTo: [inbox.sender], sentAt: now,
    inReplyTo: request.original)
  let sentEvent = Event(
    id: "sent", original: "sent", sender: reply.sender, subject: reply.subject,
    received: now, key: request.key, stage: "waiting", due: "", evidence: "",
    excerpt: "Friday works.", flagged: false)
  func scan(_ sent: [Letter], events: [Event], incoming: Letter = inbox) -> Batch {
    Batch(checked: 1, missing: 0, events: events, letters: [incoming], sent: sent)
  }
  var h = History()
  h.update(scan([], events: [request]))
  precondition(h.items[0].stage == .todo)
  let pending = h
  let synced = scan([reply], events: [request, sentEvent])
  h.update(synced)
  precondition(
    h.items.count == 1 && h.items[0].stage == .closed && h.items[0].event.id == request.id)
  precondition(!Page.tasks.matches(h.items[0]) && h.items[0].events.count == 2)
  h = try! JSONDecoder().decode(History.self, from: JSONEncoder().encode(h))
  h.update(scan([], events: [request]))
  precondition(h.items[0].stage == .closed)
  h.decisions[request.key] = Decision(anchor: request.id, stage: .todo, due: "", note: "Reopen")
  h.update(synced)
  precondition(h.items[0].stage == .todo)
  var next = request
  next.id = "later"
  next.original = next.id
  next.received += 100
  h = pending
  h.update(scan([reply], events: [request, next, sentEvent]))
  precondition(h.items[0].event.id == next.id && h.items[0].stage == .todo)
  next.received = now + 60
  h.update(scan([reply], events: [next]))
  precondition(h.items[0].stage == .todo)
  var manual = pending
  manual.last = Date(timeIntervalSince1970: TimeInterval(now - 5))
  manual.decisions[request.key] = Decision(anchor: request.id, stage: .todo, due: "", note: "Keep")
  manual.update(synced)
  precondition(manual.items[0].stage == .closed && manual.items[0].decision?.note == "Keep")
  var separate = request
  separate.excerpt = "Please sign the contract and reply."
  precondition(!separate.expectsReply(summary: "Reply after signing"))
  h = History()
  h.update(scan([reply], events: [separate, sentEvent]))
  precondition(h.items[0].stage == .todo)
  separate.excerpt = "No response required."
  precondition(!separate.expectsReply(summary: nil))
  separate.excerpt = "周五方便吗？"
  precondition(separate.expectsReply(summary: "回复 Alex 确认时间"))
  separate.key = "EX-D-26-123"
  precondition(!separate.expectsReply(summary: "回复编辑"))
  var alias = inbox
  alias.replyAddress = "team@example.org"
  var all = reply
  all.sentTo = ["other@example.org", "team@example.org"]
  var custom = request
  custom.key = "rule:office:42"
  custom.id = "rule:office:request"
  h = History()
  h.update(scan([all], events: [custom], incoming: alias))
  precondition(h.items[0].stage == .closed)
  for n in 0..<4 {
    var wrong = reply
    switch n {
    case 0: wrong.inReplyTo = nil
    case 1: wrong.inReplyTo = "other"
    case 2: wrong.sentTo = ["other@example.org"]
    default: wrong.sentAt = now - 300
    }
    h = pending
    h.update(scan([wrong], events: [request, sentEvent]))
    precondition(h.items[0].stage == .todo)
  }
  var secondCopy = sentEvent
  secondCopy.received += 2
  secondCopy.id = "sent-local"
  let copy = Letter(
    row: 3, account: "local", sender: reply.sender, name: "Me", subject: reply.subject,
    received: secondCopy.received, unread: false, flagged: false, summary: "", thread: "local",
    path: "",
    sentTo: reply.sentTo, sentAt: now, localCopy: true, inReplyTo: request.original)
  h = pending
  h.update(scan([reply, copy], events: [request, sentEvent, secondCopy]))
  precondition(h.items.count == 1 && h.items[0].stage == .closed)
  reply.localCopy = true
  h = pending
  h.update(scan([reply], events: []))
  precondition(h.items[0].stage == .closed)
}

func testCorrespondence() {
  let peer = "person@example.org"
  func letter(
    _ row: Int, _ date: Int, _ title: String, from: String = "person@example.org",
    to: [String]? = nil, token: Int64? = nil
  ) -> Letter {
    Letter(
      row: row, account: "A", sender: from, name: "Example User", subject: title, received: date,
      unread: false, flagged: false, summary: "", thread: "thread:\(row)", path: "sample.emlx",
      sentTo: to, messageToken: token)
  }
  let latest = letter(10, 1000, "New question", token: 44)
  let mine = letter(9, 900, "Project", from: "me@example.org", to: [peer])
  let copy = letter(8, 900, "Project", from: "me@example.org", to: [peer])
  let prior = letter(7, 500, "Another topic", token: 66)
  let mirror = letter(6, 499, "Another topic", token: 66)
  let other = letter(5, 750, "Same display name", from: "other@example.org")
  var junk = letter(4, 550, "Promotion")
  junk.junk = "手动标记"
  let unrelated = letter(3, 400, "Unrelated", from: "me@example.org", to: ["other@example.org"])
  let future = letter(11, 1100, "Later topic")
  func read(_ l: Letter) -> MessageText {
    MessageText(
      original: "\(l.row)", reply: l.row == 10 ? "reply@example.org" : l.sender, recipients: "",
      text: "Quoted content must stay out", attachments: 0, limited: false,
      ownText: "Message \(l.row)")
  }
  let item = Item(events: [read(latest).event(latest), read(mine).event(mine)], decision: nil)
  let c = Correspondence(
    item: item, inbox: [future, latest, prior, other, mirror, junk], sent: [unrelated, copy, mine])!
  precondition(c.target.id == 10 && c.earlier.map(\.row) == [9, 7])
  precondition(c.history.map(\.row) == [7] && c.selectedByDefault == [7, 9])
  let p = try! c.prompt(selected: [7, 9], read: read)
  precondition(p.reply?.recipient == "reply@example.org" && p.historyCount == 3)
  let otherTarget = Correspondence(
    target: prior, inbox: [prior, latest, future, junk], sent: [mine])
  let old = try! otherTarget.prompt(selected: [9, 10, 11], read: read)
  precondition(
    old.historyCount == 1 && !old.context.contains("Message 10")
      && old.reply?.target == MailTarget(row: 7, messageID: "7"))
  let saved = try! JSONDecoder().decode(Draft.self, from: JSONEncoder().encode(p.reply!))
  precondition(saved.target == MailTarget(row: 10, messageID: "10"))
  precondition(p.context.hasSuffix("Message 10") && p.context.contains("我发出的邮件"))
  precondition(
    p.context.range(of: "Message 7")!.lowerBound < p.context.range(of: "Message 9")!.lowerBound)
  precondition(!p.context.contains("Quoted content") && !p.context.contains("Unrelated"))
  let limited = try! c.prompt(selected: [7], read: read)
  precondition(limited.historyCount == 2 && !limited.context.contains("Message 9"))
  precondition(Correspondence(item: item, inbox: [other, junk], sent: [mine]) == nil)
}

func audit() throws {
  var h = try History.read()
  let before = h
  let start = Date()
  let b = try Batch.read(h.tracked, plan: h.config)
  h.update(b)
  print(
    "matched sent replies", h.messages.values.filter { $0.replyStatus == .answered }.count,
    "closed reply tasks",
    h.displayItems.filter { $0.event.replyStatus == .answered && $0.stage == .closed }.count)
  let reviews = GroupEntry.list(h.displayItems.filter { $0.paper != nil })
  print(
    "review papers", reviews.count, "rounds", reviews.flatMap(\.rounds).count, "open",
    reviews.filter { !$0.finished }.count)
  let g = Conversation.list(b.letters, folder: "people", box: "", q: "", pins: [], aliases: [:])
  let junk = b.letters.filter { $0.junk != nil }
  let inbox = b.letters.filter { $0.junk == nil }
  precondition(g.reduce(0) { $0 + $1.mail.count } == inbox.count)
  print(
    "preferences", b.patterns.count, "kept", inbox.filter { $0.learning != nil }.count, "suggested",
    junk.filter { $0.learning != nil }.count,
    "junk by source", Dictionary(grouping: junk, by: \.junkSource).mapValues(\.count),
    "suppressed events", h.hiddenEventIDs?.count ?? 0)
  print(
    "before", before.displayItems.filter { $0.stage == .check }.count, "after",
    h.displayItems.filter { $0.stage == .check }.count)
  print(
    "inbox", inbox.count, "accounts", Set(b.letters.map(\.account)).count, "senders", g.count,
    "recent", b.checked, "missing", b.missing, "seconds", Date().timeIntervalSince(start))
  let sent = Conversation.list(b.sent, folder: "sent", box: "", q: "", pins: [], aliases: [:])
  precondition(sent.count <= b.sent.count && Set(sent.map(\.id)).count == sent.count)
  precondition(
    zip(sent, sent.dropFirst()).allSatisfy { $0.newest.displayDate >= $1.newest.displayDate })
  print(
    "sent", sent.count, "indexed", b.sent.count, "local",
    b.sent.filter { $0.localCopy == true }.count, "available",
    b.sent.filter { !$0.path.isEmpty }.count)
  for item in h.displayItems where item.events.count > 1 && item.event.allocation != nil {
    print(
      "allocation", item.events.count, "stage", item.stage.rawValue, "due", item.due, "summary",
      h.ai[item.event.id] != nil)
  }
  print("readable", try inbox.prefix(20).filter { try !$0.content().original.isEmpty }.count)
  print(
    "history", before.messages.count, h.messages.count, "notes", before.decisions.count,
    h.decisions.count)
  precondition(before.messages.keys.allSatisfy { h.messages[$0] != nil })
  precondition(
    before.decisions.allSatisfy { entry in
      h.decisions.values.contains { $0.note == entry.value.note && $0.anchor == entry.value.anchor }
    })
  for s in Stage.allCases { print(s.rawValue, h.displayItems.filter { $0.stage == s }.count) }
  print("triage", Dictionary(grouping: b.events, by: \.kind).mapValues(\.count))
  print(
    "preserved",
    before.messages.values.filter { past in
      h.messages[past.id]?.group == past.group && h.messages[past.id]?.stage == past.stage
    }.count)
}
