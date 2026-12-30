import Foundation

@main enum AgentCLI {
  static let usage = """
    threadahead tools
    threadahead call <tool> '{"query":"..."}'
    threadahead search_emails --from alex --limit 5
    threadahead read_email --mail_id <id>
    threadahead mcp
    """
  static func write(_ object: AgentJSON) {
    var data = (try? AgentProtocol.data(object)) ?? Data(#"{"error":"Encoding failed"}"#.utf8)
    data.append(10)
    FileHandle.standardOutput.write(data)
  }

  static func call(_ name: String, _ args: AgentJSON) throws -> AgentJSON {
    try AgentProtocol.validate(name, args)
    let request = try AgentProtocol.data(["name": name, "arguments": args])
    guard request.count <= AgentProtocol.maxRequest else { throw AgentError("Request too large") }
    guard let port = CFMessagePortCreateRemote(nil, AgentProtocol.port as CFString) else {
      throw AgentError("Open ThreadAhead and enable Settings → Agent Access, then select accounts.")
    }
    var raw: Unmanaged<CFData>?
    let result = CFMessagePortSendRequest(
      port, 1, request as CFData, 5, 60, CFRunLoopMode.defaultMode.rawValue, &raw)
    guard result == kCFMessagePortSuccess, let data = raw?.takeRetainedValue(),
      let response = try JSONSerialization.jsonObject(with: data as Data) as? AgentJSON
    else { throw AgentError("ThreadAhead did not respond.") }
    if let error = response["error"] as? String { throw AgentError(error) }
    return response
  }

  static func serve() {
    var initialized = false
    while let line = readLine() {
      guard line.utf8.count <= AgentProtocol.maxRequest,
        let raw = try? JSONSerialization.jsonObject(
          with: Data(line.utf8), options: .fragmentsAllowed)
      else {
        write([
          "jsonrpc": "2.0", "id": NSNull(),
          "error": ["code": -32700, "message": "Invalid JSON or oversized request"],
        ])
        continue
      }
      let request = raw as? AgentJSON ?? [:]
      let id: Any = request["id"] ?? NSNull()
      func send(_ result: AgentJSON) { write(["jsonrpc": "2.0", "id": id, "result": result]) }
      func fail(_ code: Int, _ message: String) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
      }
      guard request["jsonrpc"] as? String == "2.0", let method = request["method"] as? String else {
        fail(-32600, "Invalid request")
        continue
      }
      if request["id"] == nil { continue }
      let params = request["params"] as? AgentJSON ?? [:]
      if method == "ping" {
        send([:])
        continue
      }
      if method == "initialize" {
        let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
        let requested = params["protocolVersion"] as? String ?? ""
        let info: AgentJSON = ["name": "threadahead", "version": version]
        send([
          "protocolVersion": versions.contains(requested) ? requested : versions[0],
          "serverInfo": info, "capabilities": ["tools": ["listChanged": false]],
          "instructions": AgentProtocol.caution,
        ])
        initialized = true
        continue
      }
      guard initialized else {
        fail(-32002, "Initialize first")
        continue
      }
      switch method {
      case "tools/list": send(["tools": AgentProtocol.tools.map(\.schema)])
      case "tools/call":
        guard let name = params["name"] as? String,
          let args = (params["arguments"] ?? AgentJSON()) as? AgentJSON
        else {
          fail(-32602, "Invalid arguments")
          continue
        }
        do { try AgentProtocol.validate(name, args) } catch {
          fail(-32602, error.localizedDescription)
          continue
        }
        do {
          let value = try call(name, args)
          let text = String(decoding: try AgentProtocol.data(value), as: UTF8.self)
          send([
            "content": [["type": "text", "text": text]], "structuredContent": value,
            "isError": false,
          ])
        } catch {
          send([
            "isError": true, "content": [["type": "text", "text": error.localizedDescription]],
          ])
        }
      default: fail(-32601, "Method not found")
      }
    }
  }
  static var version: String {
    guard let helper = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return "dev" }
    let app = helper.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    return Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
      ?? "dev"
  }
  static func main() {
    var parts = Array(CommandLine.arguments.dropFirst())
    do {
      switch parts.first {
      case "mcp", "--mcp":
        serve()
        return
      case "tools":
        write(["tools": AgentProtocol.tools.map(\.schema)])
        return
      case "--version":
        print(version)
        return
      case nil, "--help", "help", "-h":
        print(usage)
        return
      case "call": parts.removeFirst()
      default: break
      }
      guard !parts.isEmpty else { throw AgentError(usage) }
      let name = parts.removeFirst()
      var args = AgentJSON()
      if parts.count == 1 {
        guard let object = try JSONSerialization.jsonObject(with: Data(parts[0].utf8)) as? AgentJSON
        else { throw AgentError("Expected a JSON object") }
        args = object
      } else {
        while !parts.isEmpty {
          guard parts.count >= 2, parts.first!.hasPrefix("--") else { throw AgentError(usage) }
          let key = String(parts.removeFirst().dropFirst(2)).replacingOccurrences(
            of: "-", with: "_")
          let value = parts.removeFirst()
          switch AgentProtocol.fields[key]?["type"] as? String {
          case "integer":
            guard let n = Int(value) else { throw AgentError("Expected integer") }
            args[key] = n
          case "boolean":
            guard let flag = Bool(value) else { throw AgentError("Expected true or false") }
            args[key] = flag
          default: args[key] = value
          }
        }
      }
      write(try call(name, args))
    } catch {
      write(["error": error.localizedDescription])
      exit(1)
    }
  }
}
