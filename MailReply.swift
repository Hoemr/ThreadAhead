import AppKit
import Carbon
import SwiftUI

struct MailTarget: Codable, Equatable {
  let row: Int
  let messageID: String
}

enum MailReply {
  // Pass all message data as Apple event arguments, never as script source.
  static let source = """
    on compose(rowNumber, headerID, allPeople, people, copyAddresses, newSubject)
      tell application "Mail"
        set originalMessage to first message of inbox whose id is rowNumber
        considering case
          if (message id of originalMessage as text) is not headerID then return "changed"
        end considering
        if (count of (windows whose name is newSubject)) > 0 then return "existing"
        set oldWindows to id of every window
        activate
        if allPeople then
          set created to reply originalMessage with opening window and reply to all
        else
          set created to reply originalMessage with opening window without reply to all
        end if
        set draftNumber to id of created
        -- Mail creates the outgoing object before its compose editor is ready.
        delay 0.8
        set draftMessage to first outgoing message whose id is draftNumber
        tell draftMessage
          if (address of every to recipient) is not people or (address of every cc recipient) is not copyAddresses then
            delete every to recipient
            delete every cc recipient
            repeat with a in people
              make new to recipient at end of to recipients with properties {address:(contents of a)}
            end repeat
            repeat with a in copyAddresses
              make new cc recipient at end of cc recipients with properties {address:(contents of a)}
            end repeat
          end if
          if subject is not newSubject then set subject to newSubject
          if (address of every to recipient) is not people or (address of every cc recipient) is not copyAddresses then return "people"
        end tell
        set targetWindow to front window
        if (id of targetWindow) is in oldWindows or (name of targetWindow) is not newSubject then return "window"
        if (count of (windows whose name is newSubject)) is not 1 then return "window"
        return {draftNumber, name of targetWindow}
      end tell
    end compose
    """
  static func run(_ source: String, handler: String, args: NSAppleEventDescriptor) throws
    -> NSAppleEventDescriptor
  {
    let event = NSAppleEventDescriptor(
      eventClass: AEEventClass(kASAppleScriptSuite),
      eventID: AEEventID(kASSubroutineEvent), targetDescriptor: nil,
      returnID: AEReturnID(kAutoGenerateReturnID),
      transactionID: AETransactionID(kAnyTransactionID))
    event.setParam(.init(string: handler), forKeyword: AEKeyword(keyASSubroutineName))
    event.setParam(args, forKeyword: AEKeyword(keyDirectObject))
    var failure: NSDictionary?
    guard let script = NSAppleScript(source: source) else { throw Problem(L("无法加载 Mail 操作脚本。")) }
    let result = script.executeAppleEvent(event, error: &failure)
    if let code = failure?[NSAppleScript.errorNumber] as? Int {
      if code == -1743 { throw Problem(L("请在系统设置的「隐私与安全性 → 自动化」允许 ThreadAhead 控制 Mail。")) }
      if handler == "markread" { throw Problem(L("Mail 未完成已读同步（%@）。", code)) }
      throw Problem(L("Mail 未完成原信回复（%@）。请检查原信是否还在收件箱，以及 Mail 是否已打开草稿。", code))
    }
    return result
  }

  // Use Mail's message class code because "message id" is also an RFC header property.
  static let readScript = """
    on markread(targets)
      set confirmed to {}
      tell application "Mail"
        repeat with entry in targets
          set rowNumber to item 1 of entry
          set expectedSender to item 2 of entry
          set expectedSubject to item 3 of entry
          try
            set msg to «class mssg» id rowNumber of inbox
            set actualSender to extract address from (sender of msg)
            if (id of msg is rowNumber) and (actualSender is expectedSender) and ((subject of msg as text) is expectedSubject) then
              set read status of msg to true
              if read status of msg then set end of confirmed to rowNumber
            end if
          on error number errCode
            if errCode is -1743 then error number errCode
          end try
        end repeat
      end tell
      return confirmed
    end markread
    """

  static func markRead(_ letters: [Letter]) throws -> Set<Int> {
    let targets = NSAppleEventDescriptor.list()
    for letter in letters {
      guard !letter.isSent, letter.unread, letter.junk == nil, let row = Int32(exactly: letter.row),
        row > 0
      else { continue }
      let entry = NSAppleEventDescriptor.list()
      entry.insert(.init(int32: row), at: 0)
      entry.insert(.init(string: letter.sender), at: 0)
      entry.insert(.init(string: letter.subject), at: 0)
      targets.insert(entry, at: 0)
    }
    guard targets.numberOfItems > 0 else { return [] }
    let args = NSAppleEventDescriptor.list()
    args.insert(targets, at: 0)
    let result = try run(readScript, handler: "markread", args: args)
    var confirmed = Set<Int>()
    for i in 0..<result.numberOfItems {
      if let row = result.atIndex(i + 1)?.int32Value { confirmed.insert(Int(row)) }
    }
    return confirmed
  }

  static func open(_ draft: Draft) throws -> Int {
    guard AXIsProcessTrusted() else { throw Problem(L("请在系统设置的「辅助功能」里允许 ThreadAhead 粘贴正文。")) }
    let (to, cc) = try draft.checkedRecipients()
    guard let target = draft.target, target.row > 0, let row = Int32(exactly: target.row),
      !target.messageID.isEmpty
    else {
      throw Problem(L("这份草稿没有原信标识，请从收件箱重新选择原信。"))
    }
    guard !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Problem(L("请先写好回信正文。"))
    }
    func list(_ values: [String]) -> NSAppleEventDescriptor {
      let items = NSAppleEventDescriptor.list()
      for s in values { items.insert(.init(string: s), at: 0) }
      return items
    }
    let args = NSAppleEventDescriptor.list()
    args.insert(.init(int32: row), at: 0)
    args.insert(.init(string: target.messageID), at: 0)
    args.insert(.init(boolean: draft.replyAll == true), at: 0)
    args.insert(list(to), at: 0)
    args.insert(list(cc), at: 0)
    args.insert(.init(string: draft.subject), at: 0)
    let result = try run(source, handler: "compose", args: args)
    if result.stringValue == "changed" { throw Problem(L("原信标识有变化，请刷新后重新选择。")) }
    if result.stringValue == "existing" {
      throw Problem(L("Mail 已打开同名窗口。请复制修改后的正文到原窗口，或关闭原窗口后再试。"))
    }
    if result.stringValue == "people" { throw Problem(L("Mail 的收件人或抄送不一致，请在 Mail 核对草稿。")) }
    guard let n = result.atIndex(1)?.int32Value, let title = result.atIndex(2)?.stringValue,
      title == draft.subject
    else {
      throw Problem(L("无法唯一确认新开的 Mail 窗口，未粘贴。请核对是否有同名窗口。"))
    }
    try paste(draft.text, into: title)
    return Int(n)
  }

  static func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
    var result: CFTypeRef?
    AXUIElementCopyAttributeValue(node, key as CFString, &result)
    return result
  }
  static func children(_ node: AXUIElement) -> [AXUIElement] {
    attribute(node, kAXChildrenAttribute) as? [AXUIElement] ?? []
  }
  static func editor(_ node: AXUIElement) -> AXUIElement? {
    if attribute(node, kAXRoleAttribute) as? String == "AXWebArea" { return node }
    for child in children(node) { if let found = editor(child) { return found } }
    return nil
  }
  static func visibleText(_ node: AXUIElement) -> String {
    if let value = attribute(node, kAXValueAttribute) as? String, !value.isEmpty { return value }
    return children(node).map(visibleText).joined()
  }
  static func paste(_ text: String, into title: String) throws {
    let wrongWindow = Problem(L("Mail 未聚焦在目标回复正文，已停止粘贴。草稿已保留。"))
    guard let mail = NSWorkspace.shared.frontmostApplication,
      mail.bundleIdentifier == "com.apple.mail"
    else { throw wrongWindow }
    let pid = mail.processIdentifier
    let app = AXUIElementCreateApplication(pid)
    guard let focused = attribute(app, kAXFocusedWindowAttribute) else { throw wrongWindow }
    let window = focused as! AXUIElement
    guard attribute(window, kAXTitleAttribute) as? String == title, let body = editor(window) else {
      throw wrongWindow
    }
    AXUIElementSetAttributeValue(body, kAXFocusedAttribute as CFString, kCFBooleanTrue)
    func verifyFocus() throws {
      guard mail.isActive, let focused = attribute(app, kAXFocusedUIElementAttribute),
        CFEqual(focused, body),
        let front = attribute(app, kAXFocusedWindowAttribute), CFEqual(front, window),
        attribute(window, kAXTitleAttribute) as? String == title
      else { throw wrongWindow }
    }
    func command(_ code: Int) throws {
      try verifyFocus()
      let source = CGEventSource(stateID: .combinedSessionState)
      guard
        let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: true),
        let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: false)
      else { throw Problem(L("无法生成粘贴快捷键。")) }
      down.flags = .maskCommand
      up.flags = .maskCommand
      down.postToPid(pid)
      up.postToPid(pid)
    }
    try command(kVK_UpArrow)
    let board = NSPasteboard.general
    let item = NSPasteboardItem()
    item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
    item.setString(text + "\n\n", forType: .string)
    board.clearContents()
    guard board.writeObjects([item]) else { throw Problem(L("无法复制正文。")) }
    try command(kVK_ANSI_V)
    Thread.sleep(forTimeInterval: 0.45)
    let expected = text.filter { !$0.isWhitespace }
    guard visibleText(body).filter({ !$0.isWhitespace }).hasPrefix(expected) else {
      throw Problem(L("未能在 Mail 中确认粘贴结果，请先核对回复窗口。正文仍在剪贴板，本机草稿已保留。"))
    }
  }
}

struct OpenInMail: View {
  let model: Model
  let draft: Draft
  var baseline: String?
  @Binding var error: String
  @Binding var opening: Bool
  var done: (() -> Void)? = nil
  var body: some View {
    Button(
      draft.replyContext == nil ? L("交给 Apple Mail") : L("在 Mail 中回复"),
      systemImage: "arrow.up.right"
    ) {
      error = ""
      opening = true
      Task {
        defer { opening = false }
        do {
          _ = try draft.checkedRecipients()
          try model.saveDraft(draft, baseline: baseline)
          if draft.replyContext != nil {
            guard AXIsProcessTrusted() else {
              NSWorkspace.shared.open(
                URL(
                  string:
                    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
              )
              throw Problem(L("已保留草稿。请在辅助功能里添加并开启 ThreadAhead，回来后再点「在 Mail 中回复」。"))
            }
            _ = try await Task.detached(priority: .userInitiated) { try MailReply.open(draft) }
              .value
          } else {
            guard
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.mail")
            else { throw Problem(L("未找到 Apple Mail。")) }
            _ = try await NSWorkspace.shared.open(
              [try draft.newMessageURL()], withApplicationAt: app,
              configuration: NSWorkspace.OpenConfiguration())
          }
          done?()
        } catch { self.error = error.localizedDescription }
      }
    }.buttonStyle(.borderedProminent).disabled(
      opening
        || (draft.replyContext != nil
          && (draft.toList.isEmpty
            || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
    )
  }
}

@MainActor final class ReplyShortcut {
  private var hotKey: EventHotKeyRef?
  private var handler: EventHandlerRef?
  var action: (() -> Void)?
  func configure(_ enabled: Bool) throws {
    if let hotKey {
      UnregisterEventHotKey(hotKey)
      self.hotKey = nil
    }
    guard enabled else { return }
    if handler == nil {
      var event = EventTypeSpec(
        eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
      let result = InstallEventHandler(
        GetApplicationEventTarget(),
        { _, _, ptr in
          guard let ptr else { return OSStatus(eventNotHandledErr) }
          let shortcut = Unmanaged<ReplyShortcut>.fromOpaque(ptr).takeUnretainedValue()
          Task { @MainActor in shortcut.action?() }
          return noErr
        }, 1, &event, Unmanaged.passUnretained(self).toOpaque(), &handler)
      guard result == noErr else { throw Problem(L("无法启用 Mail 快捷键。")) }
    }
    let key = EventHotKeyID(signature: 0x4d50_5354, id: 1)
    guard
      RegisterEventHotKey(
        UInt32(kVK_ANSI_R), UInt32(controlKey | optionKey), key, GetApplicationEventTarget(), 0,
        &hotKey) == noErr
    else { throw Problem(L("⌃⌥R 已被占用，请检查系统快捷键。")) }
  }
  deinit {
    if let hotKey { UnregisterEventHotKey(hotKey) }
    if let handler { RemoveEventHandler(handler) }
  }
}

extension Model {
  func selectedMailReply() {
    guard NSApp.windows.allSatisfy({ $0.attachedSheet == nil }) else { return }
    let source = """
      tell application "Mail"
        set chosen to selection
        if (count of chosen) is not 1 then return 0
        return id of item 1 of chosen
      end tell
      """
    var failure: NSDictionary?
    let result = NSAppleScript(source: source)?.executeAndReturnError(&failure)
    guard failure == nil else {
      error = L("无法读取所选邮件。请允许 ThreadAhead 控制 Mail。")
      return
    }
    guard let n = result?.int32Value, n > 0 else {
      error = L("请先在 Apple Mail 选中一封来信。")
      return
    }
    guard let target = letters.first(where: { $0.row == Int(n) }) else {
      error = L("选中的邮件不在当前已同步的收件箱。")
      return
    }
    replySource = Correspondence(target: target, inbox: letters, sent: sent)
  }
}
