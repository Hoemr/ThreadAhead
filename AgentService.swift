import Foundation

@_silgen_name("agent_native") private func agentNative(_ request: UnsafePointer<CChar>)
  -> UnsafeMutablePointer<CChar>

func agentOperation(_ request: AgentJSON) throws -> AgentJSON {
  let input = String(decoding: try AgentProtocol.data(request), as: UTF8.self)
  let raw = input.withCString { agentNative($0) }
  defer { reviewFree(raw) }
  guard
    let output = try JSONSerialization.jsonObject(with: Data(bytes: raw, count: strlen(raw)))
      as? AgentJSON
  else { throw AgentError("Invalid local result") }
  if let error = output["error"] as? String { throw AgentError(error) }
  return output
}

struct AgentAccess: Codable, Equatable {
  var enabled = false
  var accounts = Set<String>()
  var export = false
  var directory = FileManager.default.homeDirectoryForCurrentUser.appending(
    path: "Downloads/ThreadAhead"
  ).path
  var memory = false
  var drafts = false
  static let key = "threadAheadAgentAccess"
  static var current: Self {
    guard let data = UserDefaults.standard.data(forKey: key) else { return Self() }
    return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
  }
  static func resolved(_ path: String) -> String? {
    guard let actual = realpath(path, nil) else { return nil }
    defer { free(actual) }
    return String(cString: actual)
  }
  func validate() throws {
    if enabled && accounts.isEmpty { throw AgentError(L("请至少选择一个邮箱账户。")) }
    if enabled && export {
      let dir = URL(fileURLWithPath: directory, isDirectory: true)
      try FileManager.default.createDirectory(
        at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      guard Self.resolved(directory) == directory,
        FileManager.default.isWritableFile(atPath: directory)
      else { throw AgentError(L("请选择可写入的附件目录。")) }
    }
  }
}

extension Letter {
  var agentID: String { "\(isSent ? "s":"i")-\(row)-\(received)" }
  var agentInfo: AgentJSON {
    [
      "mail_id": agentID, "account": account, "folder": isSent ? "sent" : "inbox", "from": sender,
      "name": name,
      "to": sentTo ?? [], "subject": subject,
      "date": ISO8601DateFormatter().string(from: displayDate),
      "unread": unread, "flagged": flagged, "preview": String(summary.prefix(420)),
      "downloaded": !path.isEmpty,
    ]
  }
}

// Copy the app's current value types on the main actor; do not rescan Mail for each call.
struct AgentSnapshot {
  let access: AgentAccess
  let inbox: [Letter]
  let sent: [Letter]
  let items: [Item]
  let history: History

  @MainActor init(_ model: Model, access: AgentAccess) {
    self.access = access
    inbox = model.letters
    sent = model.sent
    items = model.items
    history = model.history
  }

  func perform(_ name: String, _ args: AgentJSON, saveDraft: (Draft) throws -> Void) throws
    -> AgentJSON
  {
    guard access.enabled else { throw AgentError("Agent access is disabled.") }
    try AgentProtocol.validate(name, args)
    let visible = (inbox + sent).filter { access.accounts.contains($0.account) && $0.junk == nil }
    let offset = args["offset"] as? Int ?? 0
    let limit = args["limit"] as? Int ?? 25
    let query = args["query"] as? String ?? ""
    func matches(_ text: String) -> Bool {
      query.isEmpty || text.localizedCaseInsensitiveContains(query)
    }
    func page<T>(_ rows: [T], map: (T) -> AgentJSON) -> AgentJSON {
      let slice = rows.dropFirst(offset).prefix(limit)
      var result: AgentJSON = ["items": slice.map(map), "total": rows.count]
      if offset + slice.count < rows.count { result["next_offset"] = offset + slice.count }
      return result
    }
    func date(_ key: String) throws -> Date? {
      guard let string = args[key] as? String else { return nil }
      let format = DateFormatter()
      format.locale = Locale(identifier: "en_US_POSIX")
      format.dateFormat = "yyyy-MM-dd"
      guard let date = format.date(from: string), format.string(from: date) == string else {
        throw AgentError("Expected YYYY-MM-DD for \(key)")
      }
      return date
    }
    switch name {
    case "list_accounts":
      return [
        "accounts": access.accounts.sorted().map {
          ["id": $0, "label": history.aliases?[$0] ?? String($0.prefix(8))]
        }
      ]
    case "search_emails":
      let folder = args["folder"] as? String ?? "all"
      let since = try date("since")
      let end = try date("until").flatMap {
        Calendar.current.date(byAdding: .day, value: 1, to: $0)
      }
      let hits = visible.filter { l in
        if let box = args["account"] as? String, box != l.account { return false }
        if folder != "all" && (folder == "sent") != l.isSent { return false }
        if let flag = args["unread"] as? Bool, l.unread != flag { return false }
        if let sender = args["from"] as? String,
          !(l.sender + " " + l.name).localizedCaseInsensitiveContains(sender)
        {
          return false
        }
        if let since, l.displayDate < since { return false }
        if let end, l.displayDate >= end { return false }
        return matches(
          ([l.subject, l.name, l.sender, l.summary] + (l.sentTo ?? [])).joined(separator: " "))
      }.sorted { a, b in
        a.displayDate == b.displayDate ? a.agentID > b.agentID : a.displayDate > b.displayDate
      }
      return page(hits) { $0.agentInfo }
    case "list_tasks", "get_event", "search_memory":
      // Do not expose a cross-account summary if even one source cannot be scoped.
      let denied = Set(
        (inbox + sent).lazy.filter { !access.accounts.contains($0.account) || $0.junk != nil }.map(
          \.mailKey))
      let byKey = Dictionary(
        visible.filter { !denied.contains($0.mailKey) }.map { ($0.mailKey, $0) },
        uniquingKeysWith: { a, _ in a })
      let allowed = items.filter { item in item.events.allSatisfy { byKey[$0.mailKey] != nil } }
      func describe(_ item: Item) -> AgentJSON {
        [
          "event_id": item.id, "title": history.rowTitle(item), "status": item.stage.rawValue,
          "due": item.due, "mail_id": byKey[item.event.mailKey]!.agentID,
        ]
      }
      if name == "search_memory" {
        guard access.memory else { throw AgentError("Work memory is not shared.") }
        var results = [AgentJSON]()
        for line in (history.memory ?? "").components(separatedBy: .newlines) where matches(line) {
          results.append(["text": String(line.prefix(2000))])
        }
        for item in allowed {
          if let note = item.decision?.note, !note.isEmpty, matches(note) {
            results.append(["event_id": item.id, "text": String(note.prefix(2000))])
          }
        }
        return page(results) { $0 }
      }
      if name == "get_event" {
        guard let item = allowed.first(where: { $0.id == args["event_id"] as? String }) else {
          throw AgentError("Event unavailable or outside shared accounts.")
        }
        var result = describe(item)
        result["messages"] = page(item.events) { byKey[$0.mailKey]!.agentInfo }
        result["summary"] = history.ai[item.event.id]
        return result
      }
      let status = args["status"] as? String ?? "todo"
      let hits = allowed.filter { item in
        if !matches(history.rowTitle(item) + " " + item.event.subject + " " + item.event.sender) {
          return false
        }
        switch status {
        case "todo": return Page.tasks.matches(item)
        case "all": return true
        case "closed": return item.stage.finished
        default: return item.stage.rawValue == status
        }
      }
      return page(hits, map: describe)
    default:
      guard let letter = visible.first(where: { $0.agentID == args["mail_id"] as? String }) else {
        throw AgentError("Message unavailable or outside shared accounts.")
      }
      if name == "get_conversation" {
        let rows = visible.filter { $0.thread == letter.thread && $0.account == letter.account }
          .sorted { a, b in
            a.displayDate == b.displayDate ? a.agentID < b.agentID : a.displayDate < b.displayDate
          }
        return page(rows) { $0.agentInfo }
      }
      guard !letter.path.isEmpty else {
        throw AgentError("Download this message in Apple Mail first.")
      }
      if name == "draft_reply" {
        guard access.drafts, !letter.isSent, let text = args["body"] as? String else {
          throw AgentError("Local drafting is disabled or this is not an incoming message.")
        }
        var draft = Draft.reply(letter, try letter.content())
        draft.text = text
        try saveDraft(draft)
        return [
          "draft_id": draft.id.uuidString, "sent": false, "recipient": draft.recipient,
          "subject": draft.subject,
        ]
      }
      var request: AgentJSON = ["op": name, "path": letter.path, "offset": offset]
      if name == "save_attachment" {
        guard access.export else { throw AgentError("Attachment export is disabled.") }
        request["directory"] = access.directory
        request["attachment_id"] = args["attachment_id"]
      }
      var result = try agentOperation(request)
      result["message"] = letter.agentInfo
      return result
    }
  }
}

// The stdio helper never opens Mail or the history database. The running app is the only
// process that resolves opaque mail IDs to paths and checks the user's current permissions.
@MainActor final class AgentService {
  var access = AgentAccess.current
  private weak var model: Model?
  private var port: CFMessagePort?
  private let queue = DispatchQueue(label: "ThreadAhead.agent", qos: .userInitiated)
  func connect(_ model: Model, access next: AgentAccess) throws {
    self.model = model
    if !next.enabled {
      if let port { CFMessagePortInvalidate(port) }
      port = nil
    } else if port == nil {
      var context = CFMessagePortContext(
        version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
        copyDescription: nil)
      guard
        let endpoint = CFMessagePortCreateLocal(
          nil, AgentProtocol.port as CFString,
          { _, _, data, info in
            guard let data, let info else { return nil }
            let service = Unmanaged<AgentService>.fromOpaque(info).takeUnretainedValue()
            let answer = service.handle(data as Data)
            return Unmanaged.passRetained(answer as CFData)
          }, &context, nil)
      else { throw AgentError(L("无法启动 Agent 接口，请检查是否已运行另一份 ThreadAhead。")) }
      port = endpoint
      CFMessagePortSetDispatchQueue(endpoint, queue)
    }
    access = next
  }
  nonisolated func handle(_ data: Data) -> Data {
    do {
      guard data.count <= AgentProtocol.maxRequest,
        let object = try JSONSerialization.jsonObject(with: data) as? AgentJSON,
        let name = object["name"] as? String, let args = object["arguments"] as? AgentJSON
      else { throw AgentError("Invalid request") }
      let snapshot = try DispatchQueue.main.sync { () throws -> AgentSnapshot in
        guard let model, !model.blocked, !model.access, !model.letters.isEmpty || !model.loading
        else { throw AgentError("Mail not ready. Check ThreadAhead.") }
        return AgentSnapshot(model, access: access)
      }
      let output = try snapshot.perform(name, args) { draft in
        try DispatchQueue.main.sync {
          guard let model, access == snapshot.access, access.enabled, access.drafts else {
            throw AgentError("Draft permission changed.")
          }
          try model.saveDraft(draft)
        }
      }
      return try AgentProtocol.data(output)
    } catch {
      return (try? AgentProtocol.data(["error": error.localizedDescription])) ?? Data()
    }
  }
}
