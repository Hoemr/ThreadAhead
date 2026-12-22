import Foundation
import SQLite3

enum AIProtocol: String, Codable {
  case chat, responses, anthropicKey, anthropicToken
  var label: String {
    switch self {
    case .chat: "Chat Completions"
    case .responses: "Responses"
    case .anthropicKey, .anthropicToken: "Messages"
    }
  }

  func endpoint(_ base: String) throws -> URL {
    var url = try Assistant.baseURL(base)
    switch self {
    case .chat: return url.appending(path: "chat/completions")
    case .responses: return url.appending(path: "responses")
    case .anthropicKey, .anthropicToken:
      if url.lastPathComponent != "v1" { url.append(path: "v1") }
      return url.appending(path: "messages")
    }
  }

  func request(
    url: URL, model: String, secret: String, system: String, prompt: String,
    conversation: UUID = UUID(), previous: [ChatTurn] = [], stream: Bool = false
  ) throws
    -> URLRequest
  {
    var req = URLRequest(url: url, timeoutInterval: 55)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if url.host?.lowercased() == "opencode.ai" {
      let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
      req.setValue(
        "ThreadAhead/\(version) (macOS; email assistant)", forHTTPHeaderField: "User-Agent")
      req.setValue(conversation.uuidString, forHTTPHeaderField: "x-opencode-session")
    }
    if !secret.isEmpty {
      if self == .anthropicKey {
        req.setValue(secret, forHTTPHeaderField: "x-api-key")
      } else {
        req.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
      }
    }
    var messages = previous.flatMap { turn in
      [
        ["role": "user", "content": turn.request], ["role": "assistant", "content": turn.response],
      ]
    }
    messages.append(["role": "user", "content": prompt])
    var body: [String: Any]
    switch self {
    case .chat:
      body = [
        "model": model,
        "messages": [["role": "system", "content": system]] + messages,
      ]
    case .responses:
      body = ["model": model, "instructions": system, "input": messages, "store": false]
    case .anthropicKey, .anthropicToken:
      req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
      body = [
        "model": model, "system": system, "messages": messages,
        "max_tokens": 4096,
      ]
    }
    if stream {
      body["stream"] = true
      req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    }
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    return req
  }

  // nil ends a response. Metadata and keep-alives contribute no text.
  func delta(_ line: String) throws -> String? {
    guard line.hasPrefix("data:") else { return "" }
    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    if payload == "[DONE]" { return nil }
    typealias Obj = [String: Any]
    guard let event = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? Obj else {
      throw Problem(L("模型返回了无效的流式数据。"))
    }
    let kind = event["type"] as? String ?? ""
    guard event["error"] == nil,
      !["error", "response.failed", "response.incomplete"].contains(kind)
    else { throw Problem(L("模型中断了生成，请检查模型和额度。")) }
    switch self {
    case .chat:
      let choice = (event["choices"] as? [Obj])?.first
      if let stop = choice?["finish_reason"] as? String, stop != "stop" {
        throw Problem(L("模型未完成正文生成。"))
      }
      return (choice?["delta"] as? Obj)?["content"] as? String ?? ""
    case .responses:
      if kind == "response.completed" { return nil }
      return kind == "response.output_text.delta" ? (event["delta"] as? String ?? "") : ""
    case .anthropicKey, .anthropicToken:
      if kind == "message_stop" { return nil }
      let delta = event["delta"] as? Obj
      if delta?["stop_reason"] as? String == "max_tokens" { throw Problem(L("正文超出生成长度。")) }
      return kind == "content_block_delta" && delta?["type"] as? String == "text_delta"
        ? (delta?["text"] as? String ?? "") : ""
    }
  }

  func text(_ data: Data) throws -> String {
    typealias Object = [String: Any]
    guard let json = try JSONSerialization.jsonObject(with: data) as? Object else {
      throw Problem(L("模型响应不是 JSON 对象。"))
    }
    let parts: [String]
    switch self {
    case .chat:
      let first = (json["choices"] as? [Object])?.first
      parts = [(first?["message"] as? Object)?["content"] as? String].compactMap { $0 }
    case .responses:
      parts = (json["output"] as? [Object] ?? []).filter { $0["type"] as? String == "message" }
        .flatMap { $0["content"] as? [Object] ?? [] }.filter {
          $0["type"] as? String == "output_text"
        }.compactMap { $0["text"] as? String }
    case .anthropicKey, .anthropicToken:
      parts = (json["content"] as? [Object] ?? []).filter { $0["type"] as? String == "text" }
        .compactMap { $0["text"] as? String }
    }
    let result = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !result.isEmpty else { throw Problem(L("模型没有返回可读文本，请检查接口与模型。")) }
    return result
  }
}

struct CCSwitch {
  // Claude Code's context-window marker is not part of the upstream model ID.
  static func modelID(_ model: String, app: String) -> String {
    let value = model.trimmingCharacters(in: .whitespacesAndNewlines)
    guard app == "claude", value.lowercased().hasSuffix("[1m]") else { return value }
    return String(value.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
  }
  struct Profile: Identifiable {
    let app, provider, title: String
    let endpoint: URL
    let api: AIProtocol
    let models: [String]
    let current: Bool
    var id: String { app + ":" + provider }
    var label: String {
      let group =
        ["claude": "Claude", "codex": "Codex", "opencode": "OpenCode", "dsh": "DSH"][app] ?? app
      return "\(group) · \(title)" + (current ? L("（当前）") : "")
    }
  }
  // Only the selected endpoint and model are saved. Keys stay in CC Switch.
  struct Selection: Codable {
    let app, provider, title, model: String
    let endpoint: URL
    let api: AIProtocol
    var id: String { app + ":" + provider }
    init(_ profile: Profile, model: String) throws {
      let value = CCSwitch.modelID(model, app: profile.app)
      guard !value.isEmpty else { throw Problem(L("请输入模型名称。")) }
      self.model = value
      app = profile.app
      provider = profile.provider
      title = profile.title
      endpoint = profile.endpoint
      api = profile.api
    }
    var destination: String { "CC Switch · \(title) · \(model) · \(endpoint.host ?? "")" }
  }
  static let preference = "ccSwitchSelection"
  static var saved: Selection? {
    guard let data = UserDefaults.standard.data(forKey: preference) else { return nil }
    return try? JSONDecoder().decode(Selection.self, from: data)
  }
  static let database = URL.homeDirectory.appending(path: ".cc-switch/cc-switch.db")
  static func profiles(at file: URL = database) throws -> [Profile] {
    try query(file, selection: nil).map(\.0)
  }
  static func secret(_ selection: Selection, at file: URL = database) throws -> String {
    guard let (profile, key) = try query(file, selection: selection).first,
      profile.endpoint == selection.endpoint, profile.api == selection.api,
      !key.isEmpty, !key.hasPrefix("$"), !key.hasPrefix("{"), !key.contains(where: \.isNewline)
    else { throw Problem(L("CC Switch 配置已删除或接口已变化，请在 AI 服务中重新选择。")) }
    return key
  }

  // CC Switch writes Codex's model and provider as quoted TOML scalars.
  static func codex(_ config: String) -> (base: String, model: String, api: AIProtocol)? {
    var section = ""
    var fields = [String: [String: String]]()
    for line in config.components(separatedBy: .newlines) {
      let s = line.trimmingCharacters(in: .whitespaces)
      if s.hasPrefix("[") {
        guard let end = s.firstIndex(of: "]") else { return nil }
        section = String(s[s.index(after: s.startIndex)..<end]).replacingOccurrences(
          of: "\"", with: ""
        ).replacingOccurrences(of: "'", with: "")
        continue
      }
      guard let i = s.firstIndex(of: "=") else { continue }
      let key = s[..<i].trimmingCharacters(in: .whitespaces)
      guard ["model", "model_provider", "base_url", "wire_api"].contains(key) else { continue }
      let rest = s[s.index(after: i)...].trimmingCharacters(in: .whitespaces)
      guard let quote = rest.first, quote == "\"" || quote == "'",
        let close = rest.dropFirst().firstIndex(of: quote)
      else { continue }
      fields[section, default: [:]][key] = String(rest[rest.index(after: rest.startIndex)..<close])
    }
    guard let name = fields[""]?["model_provider"],
      let settings = fields["model_providers." + name],
      let base = settings["base_url"], let model = fields[""]?["model"],
      let wire = settings["wire_api"], wire == "responses" || wire == "chat"
    else { return nil }
    return (base, model, wire == "responses" ? .responses : .chat)
  }

  private static func query(_ file: URL, selection: Selection?) throws -> [(Profile, String)] {
    var db: OpaquePointer?
    let result = sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil)
    defer { sqlite3_close(db) }
    guard result == SQLITE_OK else {
      throw Problem(L("无法只读打开 ~/.cc-switch/cc-switch.db，请先在 CC Switch 配置供应商。"))
    }
    let sql = """
      WITH configs AS (
        SELECT id,app_type,name,is_current,sort_index,settings_config AS c,
          json_extract(meta,'$.apiFormat') AS format,
          CASE app_type
            WHEN 'claude' THEN CASE
              WHEN json_extract(meta,'$.apiKeyField')='ANTHROPIC_AUTH_TOKEN' OR
                (json_extract(meta,'$.apiKeyField') IS NULL AND coalesce(json_extract(settings_config,'$.env.ANTHROPIC_AUTH_TOKEN'),'')!='')
              THEN '$.env.ANTHROPIC_AUTH_TOKEN' ELSE '$.env.ANTHROPIC_API_KEY' END
            WHEN 'codex' THEN '$.auth.OPENAI_API_KEY'
            ELSE '$.options.apiKey'
          END AS field
        FROM providers
        WHERE app_type IN ('claude','codex','opencode','dsh') AND coalesce(category,'') != 'official'
          AND json_extract(meta,'$.authBinding') IS NULL
          AND (?1 IS NULL OR (app_type=?1 AND id=?2))
      )
      SELECT app_type,id,name,is_current,field,format,
        CASE WHEN app_type='claude' THEN json_extract(c,'$.env.ANTHROPIC_BASE_URL') ELSE json_extract(c,'$.options.baseURL') END,
        CASE WHEN app_type='codex' THEN json_extract(c,'$.config') END,
        json_array(json_extract(c,'$.env.ANTHROPIC_MODEL'), json_extract(c,'$.env.ANTHROPIC_DEFAULT_SONNET_MODEL'),
                   json_extract(c,'$.env.ANTHROPIC_DEFAULT_HAIKU_MODEL'),json_extract(c,'$.env.ANTHROPIC_DEFAULT_OPUS_MODEL')),
        CASE WHEN app_type='codex' THEN (SELECT json_group_array(json_extract(value,'$.model')) FROM json_each(c,'$.modelCatalog.models') WHERE type='object')
          ELSE (SELECT json_group_array(key) FROM json_each(c,'$.models')) END,
        coalesce(json_extract(c,'$.npm'),json_extract(c,'$.api')),
        CASE WHEN ?1 IS NOT NULL THEN json_extract(c,field) END
      FROM configs
      WHERE length(trim(json_extract(c,field)))>0
      ORDER BY is_current DESC,app_type,sort_index,name
      """
    var st: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else {
      throw Problem(L("无法读取 CC Switch 的供应商列表。"))
    }
    defer { sqlite3_finalize(st) }
    if let selection {
      let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
      sqlite3_bind_text(st, 1, selection.app, -1, copy)
      sqlite3_bind_text(st, 2, selection.provider, -1, copy)
    }
    func col(_ i: Int32) -> String {
      guard let raw = sqlite3_column_text(st, i) else { return "" }
      return String(cString: raw)
    }
    func ids(_ i: Int32) -> [String] {
      guard let values = try? JSONDecoder().decode([String?].self, from: Data(col(i).utf8)) else {
        return []
      }
      return values.compactMap { $0 }.filter { !$0.isEmpty }
    }
    var rows: [(Profile, String)] = []
    while true {
      let status = sqlite3_step(st)
      if status == SQLITE_DONE { return rows }
      guard status == SQLITE_ROW else { throw Problem(L("CC Switch 配置读取失败，请检查数据库格式。")) }
      let app = col(0)
      var base = col(6)
      let api: AIProtocol
      var models = ids(9)
      switch app {
      case "codex":
        guard let options = codex(col(7)) else { continue }
        api = options.api
        base = options.base
        models.insert(options.model, at: 0)
      case "claude":
        models = ids(8).map { modelID($0, app: app) }.filter { !$0.isEmpty }
        switch col(5) {
        case "anthropic", "": api = col(4).hasSuffix("AUTH_TOKEN") ? .anthropicToken : .anthropicKey
        case "openai_chat": api = .chat
        case "openai_responses": api = .responses
        default: continue
        }
      default:
        switch col(10) {
        case "@ai-sdk/openai-compatible", "openai-completions": api = .chat
        case "@ai-sdk/openai", "openai-responses": api = .responses
        case "@ai-sdk/anthropic", "anthropic-messages": api = .anthropicKey
        default: continue
        }
      }
      guard let url = try? api.endpoint(base) else { continue }
      var seen = Set<String>()
      let profile = Profile(
        app: app, provider: col(1), title: col(2), endpoint: url, api: api,
        models: models.filter { seen.insert($0).inserted }, current: sqlite3_column_int(st, 3) != 0)
      rows.append((profile, col(11)))
    }
  }
}
