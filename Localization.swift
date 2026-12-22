import Foundation
import Observation

enum InterfaceLanguage: String, CaseIterable {
  case system
  case chinese = "zh-Hans"
  case english = "en"
  var label: String {
    switch self {
    case .system: L("跟随系统")
    case .chinese: "简体中文"
    case .english: "English"
    }
  }
  func resolved(_ preferred: [String] = Locale.preferredLanguages) -> Self {
    guard self == .system else { return self }
    return preferred.first?.lowercased().hasPrefix("zh") == true ? .chinese : .english
  }
}

@Observable final class Interface {
  static let shared = Interface()
  // Store only the app-specific language override. System preferences stay untouched.
  private static let key = "AppleLanguages"
  var choice: InterfaceLanguage = {
    guard let id = Bundle.main.bundleIdentifier,
      let preferred = UserDefaults.standard.persistentDomain(forName: id)?["AppleLanguages"]
        as? [String]
    else { return .system }
    return InterfaceLanguage.system.resolved(preferred)
  }()
  var english: Bool {
    if choice != .system { return choice == .english }
    return choice.resolved(
      UserDefaults.standard.stringArray(forKey: Self.key) ?? Locale.preferredLanguages) == .english
  }
  var locale: Locale { Locale(identifier: english ? "en_US" : "zh_Hans_CN") }
  func select(_ value: InterfaceLanguage) {
    if value == .system {
      UserDefaults.standard.removeObject(forKey: Self.key)
    } else {
      UserDefaults.standard.set([value.rawValue], forKey: Self.key)
    }
    choice = value
  }
  static let translations: [String: String] = {
    guard let path = Bundle.main.path(forResource: "en", ofType: "lproj"),
      let data = try? Data(
        contentsOf: URL(fileURLWithPath: path).appending(path: "Localizable.strings")),
      let table = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: String]
    else {
      preconditionFailure(
        "Missing or invalid en.lproj/Localizable.strings. Use make to build ThreadAhead.")
    }
    return table
  }()
}

// The Chinese source string is the key. Interpolate only after looking it up,
// so user content and persisted identifiers never pass through translation.
func L(_ key: String, _ values: Any...) -> String {
  let format: String
  if Interface.shared.english {
    let table = Interface.translations
    if values.count == 1, String(describing: values[0]) == "1", let one = table[key + ".one"] {
      format = one
    } else {
      format = table[key] ?? key
    }
  } else {
    format = key
  }
  if values.isEmpty { return format }
  return String(format: format, arguments: values.map { String(describing: $0) })
}

extension Date {
  func uiDate(_ style: FormatStyle = .dateTime) -> String {
    formatted(style.locale(Interface.shared.locale))
  }
  func uiDate(date: FormatStyle.DateStyle, time: FormatStyle.TimeStyle) -> String {
    uiDate(FormatStyle(date: date, time: time))
  }
}

// The mail reader stores original evidence and returns a few generated labels.
// Translate only its known annotations, never text from the email itself.
func readerNote(_ note: String) -> String {
  guard Interface.shared.english else { return note }
  if let hit = note.wholeMatch(of: #/你曾恢复该发件人的 (\d+) 封(相同格式|相似主题)邮件。/#) {
    return L(hit.2 == "相同格式" ? "你曾恢复该发件人的 %@ 封相同格式邮件。" : "你曾恢复该发件人的 %@ 封相似主题邮件。", hit.1)
  }
  if let hit = note.wholeMatch(of: #/规则设置 · 收信后 (\d+) 天跟进/#) {
    return L("规则设置 · 收信后 %@ 天跟进", hit.1)
  }
  for prefix in ["估算 · ", "按收件日推算 · "] where note.hasPrefix(prefix) {
    return L(prefix) + note.dropFirst(prefix.count)
  }
  if let hit = note.wholeMatch(of: #/回复 (.+)：(.+)/#) {
    let actions = hit.2.split(separator: "、").map { L(String($0)) }.joined(separator: ", ")
    return L("回复 %@：%@", hit.1, actions)
  }
  return L(note)
}
