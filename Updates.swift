import SwiftUI
import UserNotifications

struct SoftwareRelease: Codable, Identifiable {
  let tag_name: String
  let body: String?
  let draft: Bool
  let prerelease: Bool
  struct Asset: Codable { let name: String }
  let assets: [Asset]

  static let project = "https://github.com/Hoemr/ThreadAhead"
  static let installed =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
  var id: String { tag_name }
  var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
  var download: URL {
    URL(string: "\(Self.project)/releases/download/\(tag_name)/ThreadAhead.dmg")!
  }
  var page: URL { URL(string: "\(Self.project)/releases/tag/\(tag_name)")! }

  static func numbers(_ value: String) -> [Int]? {
    let parts = value.split(separator: ".", omittingEmptySubsequences: false)
    let numbers = parts.compactMap { Int($0) }
    guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
      numbers.map(String.init).joined(separator: ".") == value
    else { return nil }
    return numbers
  }
  var valid: Bool {
    !draft && !prerelease && Self.numbers(version) != nil
      && assets.contains { $0.name == "ThreadAhead.dmg" }
  }
  func newer(than installed: String) -> Bool {
    guard valid, let local = Self.numbers(installed), let remote = Self.numbers(version) else {
      return false
    }
    return local.lexicographicallyPrecedes(remote)
  }
  func notes(english: Bool) -> String {
    let text = body ?? ""
    let heading = english ? "## What's new" : "## 更新内容"
    let section =
      text.components(separatedBy: heading).dropFirst().first?
      .components(separatedBy: "\n## ").first ?? text
    return String(section.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3000))
  }
  static func latest() async throws -> Self {
    let url = URL(string: "https://api.github.com/repos/Hoemr/ThreadAhead/releases/latest")!
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.setValue("ThreadAhead", forHTTPHeaderField: "User-Agent")
    request.httpShouldHandleCookies = false
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
      throw URLError(.badServerResponse)
    }
    let release = try JSONDecoder().decode(Self.self, from: data)
    guard release.valid else { throw URLError(.cannotParseResponse) }
    return release
  }
}

@MainActor final class SoftwareUpdates: ObservableObject {
  static let day: TimeInterval = 86400
  private let defaults: UserDefaults
  private var timer: Timer?
  @Published private(set) var latest: SoftwareRelease?
  @Published private(set) var checking = false
  @Published private(set) var failed = false
  @Published private(set) var notice: SoftwareRelease?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    defaults.register(defaults: ["updates.enabled": true])
    if let data = defaults.data(forKey: "updates.latest"),
      let cached = try? JSONDecoder().decode(SoftwareRelease.self, from: data), cached.valid
    {
      latest = cached
    }
  }
  var enabled: Bool { defaults.bool(forKey: "updates.enabled") }
  var available: SoftwareRelease? {
    guard let latest, latest.newer(than: SoftwareRelease.installed) else { return nil }
    return latest
  }
  func setEnabled(_ value: Bool) {
    guard enabled != value else { return }
    defaults.set(value, forKey: "updates.enabled")
    if value {
      defaults.removeObject(forKey: "updates.next")
    } else {
      UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [
        "software-update"
      ])
    }
    start()
  }
  func shouldOffer(_ release: SoftwareRelease, now: Date = Date()) -> Bool {
    enabled && release.newer(than: SoftwareRelease.installed)
      && defaults.string(forKey: "updates.skip") != release.id
      && (defaults.string(forKey: "updates.later") != release.id
        || defaults.double(forKey: "updates.after") <= now.timeIntervalSince1970)
  }
  func postpone(_ release: SoftwareRelease, skip: Bool) {
    if skip {
      defaults.set(release.id, forKey: "updates.skip")
    } else {
      let after = Date().timeIntervalSince1970 + Self.day
      defaults.set(release.id, forKey: "updates.later")
      defaults.set(after, forKey: "updates.after")
      defaults.set(after, forKey: "updates.next")
    }
    notice = nil
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [
      "software-update"
    ])
    start()
  }
  func start() {
    timer?.invalidate()
    guard enabled else {
      notice = nil
      return
    }
    let delay = defaults.double(forKey: "updates.next") - Date().timeIntervalSince1970
    if delay <= 0 {
      Task { await check(manual: false) }
    } else {
      notice = latest.flatMap { shouldOffer($0) ? $0 : nil }
      timer = Timer.scheduledTimer(withTimeInterval: min(delay, Self.day), repeats: false) {
        [weak self] _ in
        Task { await self?.check(manual: false) }
      }
    }
  }
  func check(manual: Bool) async {
    guard !checking, manual || enabled else { return }
    checking = true
    failed = false
    defer {
      checking = false
      defaults.set(Date().timeIntervalSince1970 + Self.day, forKey: "updates.next")
      start()
    }
    do {
      let release = try await SoftwareRelease.latest()
      latest = release
      defaults.set(try JSONEncoder().encode(release), forKey: "updates.latest")
      notice = shouldOffer(release) ? release : nil
      if !manual, notice != nil, !NSApp.isActive {
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .authorized {
          let content = UNMutableNotificationContent()
          content.title = L("ThreadAhead %@ 可用", release.version)
          content.body = L("打开 ThreadAhead 查看更新内容。")
          try? await center.add(
            UNNotificationRequest(identifier: "software-update", content: content, trigger: nil))
        }
      }
    } catch { failed = true }
  }
}

struct UpdateBanner: View {
  @ObservedObject var updates: SoftwareUpdates
  @State private var details: SoftwareRelease?
  var body: some View {
    if let release = updates.notice {
      HStack {
        Label(L("ThreadAhead %@ 可用", release.version), systemImage: "arrow.down.circle.fill")
          .font(.headline)
        Spacer()
        Button(L("稍后提醒")) { updates.postpone(release, skip: false) }
        Button(L("查看更新")) { details = release }.buttonStyle(.borderedProminent)
      }.padding(.horizontal, 18).padding(.vertical, 9).background(.bar)
        .sheet(item: $details) { UpdateDetails(release: $0, updates: updates) }
    }
  }
}

struct UpdateCheck: View {
  @ObservedObject var updates: SoftwareUpdates
  @State private var details: SoftwareRelease?
  var body: some View {
    VStack(spacing: 9) {
      HStack {
        Button(L("检查更新")) {
          Task {
            await updates.check(manual: true)
            if !updates.failed { details = updates.available }
          }
        }.disabled(updates.checking)
        if updates.checking {
          ProgressView().controlSize(.small)
        } else if let release = updates.available {
          Button(L("查看更新")) { details = release }.buttonStyle(.borderedProminent)
        }
      }
      if updates.failed {
        Text(L("检查失败，请检查网络或稍后重试。")).foregroundStyle(.orange)
      } else if let latest = updates.latest {
        if latest.version == SoftwareRelease.installed {
          Label(L("已是最新版本"), systemImage: "checkmark.circle").foregroundStyle(.secondary)
        } else {
          Text(
            updates.available == nil
              ? L("最新正式版 %@", latest.version) : L("ThreadAhead %@ 可用", latest.version)
          )
          .foregroundStyle(.secondary)
        }
      }
    }.font(.callout).sheet(item: $details) { UpdateDetails(release: $0, updates: updates) }
  }
}

private struct UpdateDetails: View {
  let release: SoftwareRelease
  let updates: SoftwareUpdates
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(L("ThreadAhead %@ 可用", release.version)).font(.title2.bold())
        Spacer()
        Link(L("发布说明"), destination: release.page)
      }
      ScrollView {
        Text(verbatim: release.notes(english: Interface.shared.english)).textSelection(.enabled)
          .lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading)
      }.frame(maxHeight: 180)
      Divider()
      Text(L("下载后退出 ThreadAhead，打开 DMG 并替换原应用。通过 Homebrew 安装的用户请运行下方命令。"))
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Text(verbatim: "brew upgrade --cask hoemr/tap/threadahead").font(
        .system(.callout, design: .monospaced)
      )
      .textSelection(.enabled)
      HStack {
        Button(L("跳过此版本")) {
          dismiss()
          updates.postpone(release, skip: true)
        }
        Spacer()
        Button(L("稍后提醒")) {
          dismiss()
          updates.postpone(release, skip: false)
        }
        .keyboardShortcut(.cancelAction)
        Link(L("下载更新"), destination: release.download).buttonStyle(.borderedProminent)
      }
    }.padding(22).frame(width: 510)
  }
}
