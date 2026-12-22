import SwiftUI
import UserNotifications

struct ReminderPreferences: Codable, Equatable {
  static let key = "reminderPreferences"
  var arrivals = true
  var daily = true
  var deadlines = true
  var sound = true
  var badge = true
  var showTitle = false
  var dailyMinutes = 9 * 60
  var alertMinutes = 10 * 60
  var leadDays = 1
  static var current: Self {
    guard let data = UserDefaults.standard.data(forKey: key),
      let prefs = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return prefs
  }

  // Merge alerts on the same day, with one entry per active item.
  func notices(items: [Item], history: History, now: Date) -> [(date: Date, body: String)] {
    let calendar = Calendar.current
    var byDate = [Date: [String: String]]()
    for item in items where !item.stage.finished {
      func add(_ date: Date, _ reason: String) {
        guard
          let time = calendar.date(
            bySettingHour: alertMinutes / 60, minute: alertMinutes % 60, second: 0, of: date),
          time > now
        else { return }
        byDate[time, default: [:]][item.id] =
          showTitle ? "\(reason) · \(history.rowTitle(item).prefix(65))" : reason
      }
      if let follow = history.followDate(item) { add(follow, L("今天跟进")) }
      if deadlines, let date = item.deadline {
        if leadDays > 0, let early = calendar.date(byAdding: .day, value: -leadDays, to: date) {
          add(early, L("%@ 天后截止", leadDays))
        }
        add(date, L("今天截止"))
      }
    }
    return byDate.keys.sorted().prefix(60).map { date in
      let lines = byDate[date]!.values.sorted()
      let body =
        lines.count == 1
        ? (showTitle ? lines[0] : L("有 1 项") + lines[0])
        : L("有 %@ 项需要跟进或即将到期，请查看今日清单。", lines.count)
      return (date, body)
    }
  }
}

extension History {
  func followDate(_ item: Item) -> Date? {
    guard !item.stage.finished, let value = followUps?[item.event.id] else { return nil }
    return dayFormat.date(from: value)
  }
  func priorityLabel(_ item: Item) -> String {
    if let follow = followDate(item), follow < (item.deadline ?? .distantFuture) {
      if Calendar.current.isDateInToday(follow) { return L("今天跟进") }
      if follow < Date() { return L("待跟进") }
      return follow.uiDate(.dateTime.month(.twoDigits).day(.twoDigits)) + L(" 跟进")
    }
    return item.priorityDate
  }
  func attentionFirst(_ a: Item, _ b: Item) -> Bool {
    let first = min(a.deadline ?? .distantFuture, followDate(a) ?? .distantFuture)
    let second = min(b.deadline ?? .distantFuture, followDate(b) ?? .distantFuture)
    return first == second ? Item.latestFirst(a, b) : first < second
  }
  func needsAttention(_ item: Item, on today: Date) -> Bool {
    guard !item.stage.finished else { return false }
    if let follow = followDate(item), follow <= Calendar.current.startOfDay(for: today) {
      return true
    }
    guard config.enabled(item.event) || (item.event.source == "general" && item.current) else {
      return false
    }
    if item.stage == .waiting && item.due.isEmpty { return false }
    return item.stage != .check || today.timeIntervalSince(item.event.date) < 7 * 86400
      || item.current
  }
}
extension Model {
  func applyReminders() {
    let prefs = reminderPreferences
    let items = remindersNeeded
    NSApp.dockTile.badgeLabel = prefs.badge && !items.isEmpty ? "\(items.count)" : nil
    guard notify else { return }
    UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
    if prefs.daily && !items.isEmpty {
      let parts = DateComponents(hour: prefs.dailyMinutes / 60, minute: prefs.dailyMinutes % 60)
      schedule(
        "morning", L("还有 %@ 项需要你处理，请查看今日清单。", items.count),
        UNCalendarNotificationTrigger(dateMatching: parts, repeats: true))
    }
    let upcoming = active.filter {
      history.followDate($0) != nil || history.needsAttention($0, on: Date())
    }
    for alert in prefs.notices(items: upcoming, history: history, now: Date()) {
      let parts = Calendar.current.dateComponents(
        [.year, .month, .day, .hour, .minute], from: alert.date)
      schedule(
        "next-\(Int(alert.date.timeIntervalSince1970))", alert.body,
        UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
    }
  }
  func setFollowUp(_ item: Item, _ date: Date?) {
    update { h in
      var dates = h.followUps ?? [:]
      dates[item.event.id] = date.map { dayFormat.string(from: $0) }
      h.followUps = dates.isEmpty ? nil : dates
    }
  }
  func enableReminders() {
    Task {
      let status = await UNUserNotificationCenter.current().notificationSettings()
        .authorizationStatus
      if status == .notDetermined {
        do {
          notify = try await UNUserNotificationCenter.current().requestAuthorization(options: [
            .alert, .sound, .badge,
          ])
          if notify { applyReminders() }
        } catch { self.error = error.localizedDescription }
      }
      openNotificationSettings()
    }
  }
}

struct FollowUpButton: View {
  let model: Model
  let item: Item
  @State private var showing = false
  @State private var picked = Date()
  var body: some View {
    let date = model.history.followDate(item)
    let label = date.map { $0.uiDate(.dateTime.month().day()) + L(" 跟进") } ?? L("提醒我")
    Button(label, systemImage: date == nil ? "bell" : "bell.fill") {
      picked = max(Date(), date ?? Date())
      showing = true
    }.help(L("设置跟进日，不更改邮件截止日期"))
      .popover(isPresented: $showing) {
        VStack(alignment: .leading, spacing: 12) {
          Text(L("下次跟进")).font(.headline)
          HStack {
            ForEach([1, 3, 7], id: \.self) { n in
              Button(n == 1 ? L("明天") : L("%@ 天后", n)) {
                if let date = Calendar.current.date(byAdding: .day, value: n, to: Date()) {
                  model.setFollowUp(item, date)
                  showing = false
                }
              }
            }
          }
          DatePicker(
            L("自选日期"), selection: $picked, in: Calendar.current.startOfDay(for: Date())...,
            displayedComponents: .date)
          HStack {
            if date != nil {
              Button(L("取消提醒")) {
                model.setFollowUp(item, nil)
                showing = false
              }
            }
            Spacer()
            Button(L("确定")) {
              model.setFollowUp(item, picked)
              showing = false
            }.buttonStyle(.borderedProminent)
          }
        }.padding(16).frame(width: 270)
      }
  }
}

struct ReminderForm: View {
  @ObservedObject var model: Model
  @Binding var prefs: ReminderPreferences
  func clock(_ value: Binding<Int>) -> Binding<Date> {
    Binding(
      get: {
        Calendar.current.date(
          bySettingHour: value.wrappedValue / 60, minute: value.wrappedValue % 60, second: 0,
          of: Date()) ?? Date()
      },
      set: { date in
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        value.wrappedValue = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
      })
  }
  var body: some View {
    Section {
      LabeledContent(L("系统通知")) {
        Button(model.notify ? L("已允许 · 打开设置") : L("开启提醒")) { model.enableReminders() }
      }
      Toggle(L("出现新事项时提醒"), isOn: $prefs.arrivals)
      Toggle(L("每天汇总待处理事项"), isOn: $prefs.daily)
      if prefs.daily {
        DatePicker(
          L("汇总时间"), selection: clock($prefs.dailyMinutes), displayedComponents: .hourAndMinute)
      }
    }
    Section(L("期限与跟进")) {
      Toggle(L("截止日提醒"), isOn: $prefs.deadlines)
      if prefs.deadlines {
        Picker(L("提前提醒"), selection: $prefs.leadDays) {
          Text(L("仅当天")).tag(0)
          ForEach([1, 2, 3, 7], id: \.self) { n in Text(L("提前 %@ 天及当天", n)).tag(n) }
        }
      }
      DatePicker(
        L("期限及手动跟进时间"), selection: clock($prefs.alertMinutes), displayedComponents: .hourAndMinute)
    }
    Section {
      Toggle(L("通知声音"), isOn: $prefs.sound)
      Toggle(L("单条提醒显示事项标题"), isOn: $prefs.showTitle)
      Toggle(L("Dock 角标显示待处理数"), isOn: $prefs.badge)
    }
  }
}
