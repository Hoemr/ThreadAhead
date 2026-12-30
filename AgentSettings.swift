import SwiftUI
import UniformTypeIdentifiers

enum AgentClient: String, CaseIterable, Identifiable {
  case codex, claude, dsh, gemini, opencode, cursor, desktop, copilot, hermes, kimi, pi
  var id: String { rawValue }
  var name: String {
    switch self {
    case .codex: "Codex"
    case .claude: "Claude Code"
    case .desktop: "Claude Desktop"
    case .dsh: "DSH"
    case .gemini: "Gemini CLI"
    case .opencode: "OpenCode"
    case .cursor: "Cursor"
    case .copilot: "Copilot CLI"
    case .hermes: "Hermes"
    case .kimi: "Kimi"
    case .pi: "Pi"
    }
  }
  var direct: Bool {
    [.codex, .claude, .dsh, .gemini, .opencode, .cursor, .desktop].contains(self)
  }
  var viaSwitch: Bool { self != .cursor && self != .desktop }
}

struct AgentInstaller {
  let home: URL
  let executable: URL
  var env: [String: String] = [:]
  static var current: Self {
    Self(
      home: FileManager.default.homeDirectoryForCurrentUser,
      executable: Bundle.main.bundleURL.appending(path: "Contents/Helpers/threadahead"),
      env: ProcessInfo.processInfo.environment)
  }
  var cli: URL { home.appending(path: ".local/bin/threadahead") }
  var server: AgentJSON { ["command": executable.path, "args": ["mcp"]] }
  var config: AgentJSON { ["mcpServers": ["threadahead": server]] }
  var cliInstalled: Bool {
    (try? FileManager.default.destinationOfSymbolicLink(atPath: cli.path)) == executable.path
  }
  func toggleCLI() throws {
    let fm = FileManager.default
    if cliInstalled {
      try fm.removeItem(at: cli)
      return
    }
    guard fm.isExecutableFile(atPath: executable.path) else {
      throw AgentError(L("未找到 ThreadAhead 工具。"))
    }
    try fm.createDirectory(at: cli.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: cli.path, withDestinationPath: executable.path)
  }
  func switchURL(_ clients: Set<AgentClient>) throws -> URL {
    guard !clients.isEmpty, clients.allSatisfy(\.viaSwitch) else {
      throw AgentError(L("请选择目标 Agent。"))
    }
    let apps = clients.map(\.rawValue).sorted().joined(separator: ",")
    let config = try AgentProtocol.data(self.config).base64EncodedString()
      .addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    return URL(string: "ccswitch://v1/import?resource=mcp&apps=\(apps)&config=\(config)")!
  }
  private func dir(_ variable: String, _ suffix: String) -> URL {
    if let path = env[variable], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
    return home.appending(path: suffix)
  }
  func paths(_ client: AgentClient) -> [URL] {
    switch client {
    case .codex: return [dir("CODEX_HOME", ".codex").appending(path: "config.toml")]
    case .claude: return [dir("CLAUDE_CONFIG_DIR", "").appending(path: ".claude.json")]
    case .gemini: return [home.appending(path: ".gemini/settings.json")]
    case .cursor: return [home.appending(path: ".cursor/mcp.json")]
    case .desktop:
      return [home.appending(path: "Library/Application Support/Claude/claude_desktop_config.json")]
    case .opencode:
      return [dir("XDG_CONFIG_HOME", ".config").appending(path: "opencode/opencode.json")]
    case .dsh:
      let profiles = dir("DSH_HOME", ".dsh").appending(path: "profiles")
      return ["web", "desktop", "headless", "acp"].compactMap { name in
        let path = profiles.appending(path: name)
        return name == "web" || name == "desktop"
          || FileManager.default.fileExists(atPath: path.path)
          ? path.appending(path: "cordis.patch.yml") : nil
      }
    default: return []
    }
  }
  func changed(_ original: Data, client: AgentClient, remove: Bool) throws -> Data {
    guard let text = String(data: original, encoding: .utf8) else {
      throw AgentError("Invalid UTF-8")
    }
    let conflict = AgentError(L("配置冲突或格式不支持，原文件未改动。"))
    if client == .codex {
      let result = try agentOperation([
        "op": "codex", "text": text, "command": executable.path, "remove": remove,
      ])
      guard let new = result["text"] as? String else { throw conflict }
      return Data(new.utf8)
    }
    if client == .dsh {
      let plugin: AgentJSON = [
        "id": "threadahead-mcp", "name": "@deepseek-ai/dsh-mcp-client",
        "config": server.merging(["serverName": "threadahead", "transport": "stdio"]) { a, _ in a },
      ]
      let json = String(decoding: try AgentProtocol.data(plugin), as: UTF8.self)
      let block = "- insert:\n    - \(json)\n"
      if text.contains(block) {
        return remove ? Data(text.replacingOccurrences(of: block, with: "").utf8) : original
      }
      let lines = text.split(separator: "\n").filter {
        !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#")
          && !$0.trimmingCharacters(in: .whitespaces).isEmpty
      }
      guard !text.localizedCaseInsensitiveContains("threadahead"),
        lines.isEmpty || lines.first?.hasPrefix("- ") == true || lines == ["[]"],
        !lines.contains("...")
      else { throw conflict }
      if remove { return original }
      let base =
        lines == ["[]"] ? text.replacingOccurrences(of: "[]", with: "", options: .backwards) : text
      return Data((base + (base.isEmpty || base.hasSuffix("\n") ? "" : "\n") + block).utf8)
    }
    var doc: AgentJSON = [:]
    if !original.isEmpty {
      guard let parsed = try JSONSerialization.jsonObject(with: original) as? AgentJSON else {
        throw conflict
      }
      doc = parsed
    }
    let key = client == .opencode ? "mcp" : "mcpServers"
    guard var entries = (doc[key] ?? AgentJSON()) as? AgentJSON else { throw conflict }
    let spec: AgentJSON =
      client == .opencode
      ? ["type": "local", "command": [executable.path, "mcp"], "enabled": true] : server
    if let existing = entries["threadahead"] {
      guard let obj = existing as? AgentJSON, NSDictionary(dictionary: obj).isEqual(to: spec) else {
        throw conflict
      }
      if !remove { return original }
    } else if remove {
      return original
    }
    entries["threadahead"] = remove ? nil : spec
    doc[key] = entries
    return try JSONSerialization.data(
      withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  }
  func install(_ client: AgentClient, remove: Bool) throws {
    let fm = FileManager.default
    guard client.direct, fm.isExecutableFile(atPath: executable.path) else {
      throw AgentError(L("未找到 ThreadAhead 工具。"))
    }
    var changes = [(URL, Data)]()
    for url in paths(client) {
      if (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil {
        throw AgentError(L("配置冲突或格式不支持，原文件未改动。"))
      }
      let exists = fm.fileExists(atPath: url.path)
      if !exists && remove { continue }
      let old = exists ? try Data(contentsOf: url) : Data()
      let new = try changed(old, client: client, remove: remove)
      if old != new { changes.append((url, new)) }
    }
    for (url, data) in changes {
      let dir = url.deletingLastPathComponent()
      try fm.createDirectory(at: dir, withIntermediateDirectories: true)
      let temp = dir.appending(path: ".threadahead-" + UUID().uuidString)
      defer { try? fm.removeItem(at: temp) }
      guard
        fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]),
        rename(temp.path, url.path) == 0
      else { throw AgentError(L("无法写入 Agent 配置。")) }
    }
  }
}

struct AgentSettings: View {
  @ObservedObject var model: Model
  @Binding var access: AgentAccess
  private let installer = AgentInstaller.current
  private static let switchApp = NSWorkspace.shared.urlForApplication(
    withBundleIdentifier: "com.ccswitch.desktop")
  @State private var useSwitch = switchApp != nil
  @State private var targets = Set<AgentClient>()
  @State private var pickAccounts = false
  @State private var pickTargets = false
  @State private var direct = AgentClient.codex
  @State private var cliInstalled = AgentInstaller.current.cliInstalled
  @State private var result = ""
  @State private var failure = ""
  var body: some View {
    Section {
      Toggle(L("允许本机 Agent 访问"), isOn: $access.enabled)
      if access.enabled {
        LabeledContent(L("共享账户")) {
          Button(L("已选 %@ 个", access.accounts.count)) { pickAccounts = true }.popover(
            isPresented: $pickAccounts
          ) {
            VStack(alignment: .leading, spacing: 10) {
              HStack {
                Button(L("全选")) { access.accounts = Set(model.accounts) }
                Button(L("清空选择")) { access.accounts = [] }
                Spacer()
                Button(L("完成")) { pickAccounts = false }
              }
              Divider()
              if model.accounts.isEmpty { Text(L("尚未读取到本机账户")) }
              ForEach(model.accounts, id: \.self) { account in
                Toggle(model.boxName(account), isOn: member(account, in: $access.accounts))
              }
            }.frame(width: 240).padding(16).toggleStyle(.checkbox)
          }
        }
        Toggle(L("允许导出附件"), isOn: $access.export)
        if access.export {
          LabeledContent(L("保存到")) {
            Button((access.directory as NSString).abbreviatingWithTildeInPath) {
              let panel = NSOpenPanel()
              panel.canChooseDirectories = true
              panel.canChooseFiles = false
              panel.canCreateDirectories = true
              if panel.runModal() == .OK, let url = panel.url,
                let resolved = AgentAccess.resolved(url.path)
              {
                access.directory = resolved
              }
            }.buttonStyle(.link).lineLimit(1).truncationMode(.middle)
          }
        }
        Toggle(L("共享工作记忆与事项备注"), isOn: $access.memory)
        Toggle(L("允许保存本地回复草稿"), isOn: $access.drafts)
      }
    } footer: {
      Text(L("保存后，同一登录用户下的本地工具可读取所选账户的邮件、待办和附件清单。无法发送、删除或标记已读。"))
    }
    Section {
      if Self.switchApp != nil {
        Picker(L("安装方式"), selection: $useSwitch) {
          Text("CC Switch").tag(true)
          Text(L("独立安装")).tag(false)
        }.pickerStyle(.segmented)
      }
      if useSwitch {
        LabeledContent(L("目标 Agent")) {
          Button(
            targets.isEmpty ? L("选择 Agent") : targets.map(\.name).sorted().joined(separator: ", ")
          ) { pickTargets = true }
          .lineLimit(1).popover(isPresented: $pickTargets) {
            VStack(alignment: .leading, spacing: 12) {
              LazyVGrid(
                columns: [
                  GridItem(.flexible(), alignment: .leading),
                  GridItem(.flexible(), alignment: .leading),
                ], alignment: .leading, spacing: 12
              ) {
                ForEach(AgentClient.allCases.filter(\.viaSwitch)) { target in
                  Toggle(target.name, isOn: member(target, in: $targets))
                }
              }
              HStack {
                Spacer()
                Button(L("完成")) { pickTargets = false }
              }
            }.frame(width: 275).padding(16).toggleStyle(.checkbox)
          }
          Button(L("导入 CC Switch")) {
            run {
              guard NSWorkspace.shared.open(try installer.switchURL(targets)) else {
                throw AgentError(L("无法打开 CC Switch。"))
              }
              return L("请在 CC Switch 确认导入，再重启目标 Agent。")
            }
          }.disabled(targets.isEmpty)
        }
      } else {
        HStack {
          Picker(L("目标 Agent"), selection: $direct) {
            ForEach(AgentClient.allCases.filter(\.direct)) { Text($0.name).tag($0) }
          }
          Button(L("安装")) {
            run {
              try installer.install(direct, remove: false)
              return L("已为 %@ 配置，请重启该 Agent。", direct.name)
            }
          }
          Button(L("移除")) {
            run {
              try installer.install(direct, remove: true)
              return L("已移除 %@ 的配置。", direct.name)
            }
          }
        }
      }
      LabeledContent("CLI") {
        Button(cliInstalled ? L("移除 CLI") : L("安装 CLI")) {
          run {
            try installer.toggleCLI()
            cliInstalled = installer.cliInstalled
            return cliInstalled ? "~/.local/bin/threadahead tools" : L("已移除 CLI。")
          }
        }
        Button(L("复制 MCP 配置")) {
          run {
            let data = try AgentProtocol.data(installer.config)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
            return L("已复制 MCP 配置。")
          }
        }
      }
      if !result.isEmpty {
        Text(result).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
      }
      if !failure.isEmpty {
        Text(failure).font(.callout).foregroundStyle(.red).textSelection(.enabled)
      }
    } header: {
      Text(L("安装工具"))
    } footer: {
      Text(L("安装操作立即生效，访问权限需点「保存」。使用时请保持 ThreadAhead 运行。"))
    }
  }
  func member<T: Hashable>(_ value: T, in binding: Binding<Set<T>>) -> Binding<Bool> {
    Binding(
      get: { binding.wrappedValue.contains(value) },
      set: { flag in
        if flag { binding.wrappedValue.insert(value) } else { binding.wrappedValue.remove(value) }
      })
  }
  func run(_ action: () throws -> String) {
    result = ""
    failure = ""
    do { result = try action() } catch { failure = error.localizedDescription }
  }
}
