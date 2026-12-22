import SwiftUI

struct SmartGroup: Codable, Identifiable, Equatable {
  enum Status: String, Codable, CaseIterable {
    case any = "全部状态"
    case active = "未结束"
    case tasks = "我的待办"
    case waiting = "等回复"
    case check = "需你决定"
    case done = "已结束"
    func matches(_ item: Item) -> Bool {
      switch self {
      case .any: true
      case .active: !item.stage.finished
      case .tasks: Page.tasks.matches(item)
      case .waiting: item.stage == .waiting
      case .check: item.stage == .check
      case .done: item.stage.finished
      }
    }
  }
  enum Due: String, Codable, CaseIterable {
    case any = "不限日期"
    case overdue = "已逾期"
    case today = "今天截止"
    case week = "未来 7 天"
    case month = "未来 30 天"
    case dated = "已设期限"
    case missing = "未设期限"
    func matches(_ days: Int?) -> Bool {
      guard let days else { return self == .any || self == .missing }
      switch self {
      case .any, .dated: return true
      case .missing: return false
      case .overdue: return days < 0
      case .today: return days == 0
      case .week: return (0...6).contains(days)
      case .month: return (0...29).contains(days)
      }
    }
  }
  var id = UUID().uuidString
  var name = ""
  var enabled = true
  var inTasks = true
  var source = ""
  var status = Status.any
  var due = Due.any
  var senders = ""
  var include = ""
  var exclude = ""
  var requireAll = false
  var extended = false
  var latestFirst = false
  var choices = [String: Bool]()
  var tag: String { "group:" + id }
  static var reviews: SmartGroup {
    SmartGroup(id: "review-papers", name: L("论文审稿"), source: "manuscripts")
  }
  static var templates: [SmartGroup] {
    [
      SmartGroup(name: L("未来 7 天"), status: .active, due: .week),
      SmartGroup(name: L("逾期事项"), status: .active, due: .overdue),
    ]
      + Rule.examples.map { SmartGroup(name: $0.name, include: $0.include, exclude: $0.exclude) }
      + [
        SmartGroup(name: L("论文审稿"), source: "manuscripts"),
        SmartGroup(name: L("投稿与返修"), source: "paper"),
      ]
  }
  var configured: Bool {
    !source.isEmpty || status != .any || due != .any
      || !Rule.terms(senders + "," + include + "," + exclude).isEmpty
  }
  func issue(among groups: [SmartGroup]) -> String? {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if title.isEmpty { return L("请输入事件组名称。") }
    if groups.contains(where: {
      $0.id != id && $0.name.caseInsensitiveCompare(title) == .orderedSame
    }) {
      return L("已有同名事件组。")
    }
    if Rule.terms(senders).contains(where: {
      $0.filter { $0 == "@" }.count != 1 || $0.hasSuffix("@") || $0.contains(where: \.isWhitespace)
    }) {
      return L("请填写邮箱地址或 @example.org 形式的域名。")
    }
    return nil
  }

  mutating func choose(_ include: Bool, id: String, automatic: Bool) {
    choices[id] = include == automatic ? nil : include
  }

  func matches(_ items: [Item], history: History, automatic: Bool = false) -> [Item] {
    let from = Rule.terms(senders)
    let words = Rule.terms(include)
    let blocked = Rule.terms(exclude)
    let hasFilter = configured
    return items.filter { item in
      if !automatic, let choice = choices[item.id] { return choice }
      guard hasFilter, status.matches(item), due.matches(item.days) else { return false }
      if source == "manuscripts" {
        guard item.paper != nil else { return false }
      } else if !source.isEmpty && item.event.source != source {
        return false
      }
      if !from.isEmpty
        && !item.events.contains(where: { event in
          let address = event.sender.lowercased()
          return from.contains { $0.hasPrefix("@") ? address.hasSuffix($0) : address == $0 }
        })
      {
        return false
      }
      guard !words.isEmpty || !blocked.isEmpty else { return true }
      var parts = [item.paper?.title ?? "", item.event.number, item.decision?.note ?? ""]
      for event in item.events {
        parts.append(event.subject)
        if extended {
          parts.append(event.excerpt)
          parts.append(history.ai[event.id] ?? "")
        }
      }
      let text = parts.joined(separator: "\n").lowercased()
      guard !blocked.contains(where: { text.contains($0) }) else { return false }
      return words.isEmpty
        || (requireAll
          ? words.allSatisfy { text.contains($0) } : words.contains { text.contains($0) })
    }
  }
}

extension History {
  var eventGroups: [SmartGroup] {
    smartGroups ?? (config.reviews ? [.reviews] : [])
  }
}
extension Model {
  func saveGroup(_ group: SmartGroup, remove: Bool = false) throws {
    guard !blocked else { throw Problem(L("历史文件不可读，未修改事件组。")) }
    var next = history
    var groups = next.eventGroups
    if remove {
      groups.removeAll { $0.id == group.id }
    } else {
      if let issue = group.issue(among: groups) { throw Problem(issue) }
      groups.upsert(group)
    }
    next.smartGroups = groups
    try commit(next, changed: [])
  }
}
extension Array where Element == SmartGroup {
  mutating func upsert(_ group: SmartGroup) {
    if let i = firstIndex(where: { $0.id == group.id }) { self[i] = group } else { append(group) }
  }
}

struct GroupEntry: Identifiable {
  let id: String
  let rounds: [Item]
  var current: Item { rounds[0] }
  var finished: Bool { current.stage.finished }
  static func list(_ items: [Item], latestFirst: Bool = false) -> [GroupEntry] {
    let records = Dictionary(
      grouping: items, by: { $0.paper.map { "paper-rounds:" + $0.base } ?? $0.id })
    func ordered(_ a: Item, _ b: Item) -> Bool {
      if a.stage.finished != b.stage.finished { return b.stage.finished }
      if !latestFirst && !a.stage.finished && a.deadline != b.deadline {
        return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
      }
      return Item.latestFirst(a, b)
    }
    return records.map {
      GroupEntry(id: $0.value[0].paper?.base ?? $0.key, rounds: $0.value.sorted(by: ordered))
    }
    .sorted { ordered($0.current, $1.current) }
  }
}

struct EventCollection: Identifiable {
  let group: SmartGroup
  let entries: [GroupEntry]
  var id: String { group.tag }
  var open: [Item] { entries.filter { !$0.finished }.map(\.current) }
  var unit: String {
    group.source == "manuscripts" && entries.allSatisfy { $0.current.paper != nil }
      ? L("篇") : L("项")
  }
  func contains(_ id: String) -> Bool { entries.contains { $0.rounds.contains { $0.id == id } } }
  var taskIDs: Set<String> {
    Set(entries.flatMap { $0.rounds }.filter { Page.tasks.matches($0) }.map(\.id))
  }
  init(_ group: SmartGroup, items: [Item], history: History) {
    self.group = group
    entries = GroupEntry.list(
      group.matches(items, history: history), latestFirst: group.latestFirst)
  }
}

struct TaskGrouping {
  var starts = [String: [EventCollection]]()
  var covered = Set<String>()
  init(records: [Item] = [], collections: [EventCollection] = []) {
    for collection in collections where collection.group.enabled && collection.group.inTasks {
      let ids = collection.taskIDs
      guard let first = records.first(where: { ids.contains($0.id) }) else { continue }
      starts[first.id, default: []].append(collection)
      covered.formUnion(ids)
    }
  }
}

struct GroupSummaryRow: View {
  let collection: EventCollection
  var summary: String {
    let counts = Dictionary(grouping: collection.open, by: \.reviewLabel).mapValues(\.count)
    if counts.isEmpty { return collection.entries.isEmpty ? L("暂无匹配") : L("全部已结束") }
    let order = counts.keys.sorted { a, b in
      let x = counts[a] ?? 0
      let y = counts[b] ?? 0
      return x == y ? a < b : x > y
    }
    return order.prefix(2).map { "\($0) \(counts[$0] ?? 0)" }.joined(separator: " · ")
  }
  var body: some View {
    let open = collection.open
    let total = collection.entries.count
    let nearest = open.filter { $0.deadline != nil }.min(by: Item.deadlineFirst)
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Label(collection.group.name, systemImage: "square.stack").font(.headline).lineLimit(1)
        Spacer(minLength: 4)
        Text(
          Interface.shared.english
            ? L("待处理数 %@", open.count) : L("%@ %@待处理", open.count, collection.unit)
        ).monospacedDigit().foregroundStyle(
          .secondary
        )
        .fixedSize().help(
          Interface.shared.english ? L("共计 %@", total) : L("共 %@ %@", total, collection.unit))
      }
      HStack {
        Text(summary).lineLimit(1)
        Spacer(minLength: 4)
        if let nearest {
          Text(nearest.priorityDate).fixedSize().foregroundStyle(
            (nearest.days ?? 99) < 3 ? Color.orange : Color.secondary)
        }
      }.font(.caption).foregroundStyle(.secondary)
    }.contentShape(Rectangle()).padding(.vertical, 7)
  }
}

struct NewGroupMenu: View {
  let create: (SmartGroup) -> Void
  var body: some View {
    Menu(L("新建组"), systemImage: "plus") {
      Button(L("自定义事件组")) { create(SmartGroup()) }
      Section(L("从模板创建")) {
        ForEach(SmartGroup.templates) { template in
          Button(template.name) { create(template) }
        }
      }
    }.fixedSize()
  }
}

struct SmartGroupEditor: View {
  @ObservedObject var model: Model
  @State var group: SmartGroup
  let existing: [SmartGroup]
  let sources: [Rule]
  let save: (SmartGroup, Bool) throws -> Void
  @Environment(\.dismiss) var dismiss
  @State private var search = ""
  @State private var showAll = false
  @State private var deleting = false
  @State private var error = ""
  var editing: Bool { existing.contains { $0.id == group.id } }
  var body: some View {
    let issue = group.issue(among: existing)
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Text(editing ? L("编辑智能事件组") : L("新建智能事件组")).font(.title2.bold())
        Spacer()
        Toggle(L("启用"), isOn: $group.enabled).toggleStyle(.switch)
      }
      TextField(L("事件组名称，例如「项目交付」"), text: $group.name).font(.headline)
      Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
        GridRow {
          Text(L("追踪来源"))
          HStack(spacing: 8) {
            Picker(L("追踪来源"), selection: $group.source) {
              Text(L("全部来源")).tag("")
              Text(L("通用追踪")).tag("general")
              Text(L("审稿 · 按论文")).tag("manuscripts")
              Text(L("审稿 · 全部通知")).tag("review")
              Text(L("投稿与返修")).tag("paper")
              if !sources.isEmpty { Divider() }
              ForEach(sources) { rule in Text(rule.name).tag(rule.id) }
              if !["", "general", "review", "manuscripts", "paper"].contains(group.source)
                && !sources.contains(where: { $0.id == group.source })
              {
                Text(L("原规则已移除")).tag(group.source)
              }
            }.labelsHidden()
            Picker(L("状态"), selection: $group.status) {
              ForEach(SmartGroup.Status.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
            }.labelsHidden()
            Picker(L("期限"), selection: $group.due) {
              ForEach(SmartGroup.Due.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
            }.labelsHidden()
          }
        }
        GridRow {
          Text(L("发件人"))
          TextField(L("邮箱或 @example.org，多项用逗号分隔"), text: $group.senders)
        }
        GridRow {
          Text(L("关键词"))
          HStack {
            TextField(L("标题、稿号或备注中的词语"), text: $group.include)
            Picker(L("关键词匹配"), selection: $group.requireAll) {
              Text(L("任一")).tag(false)
              Text(L("全部")).tag(true)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 108)
          }
        }
        GridRow {
          Text(L("排除词"))
          HStack {
            TextField(L("含任一排除词则跳过"), text: $group.exclude)
            Toggle(L("含正文摘录和 AI 摘要"), isOn: $group.extended).fixedSize()
          }
        }
      }
      HStack {
        Toggle(L("在「我的待办」中合并显示"), isOn: $group.inTasks)
        Spacer()
        Picker(L("排序"), selection: $group.latestFirst) {
          Text(L("截止时间")).tag(false)
          Text(L("最近动态")).tag(true)
        }.frame(width: Interface.shared.english ? 215 : 164)
      }
      Divider()
      preview
      if !error.isEmpty {
        Text(error).foregroundStyle(.red)
      } else if let issue, !group.name.isEmpty {
        Text(issue).foregroundStyle(.secondary).font(.callout)
      }
      HStack {
        if editing { Button(L("删除组"), role: .destructive) { deleting = true } }
        Spacer()
        Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
        Button(L("完成")) { commit(false) }.keyboardShortcut(.defaultAction).disabled(issue != nil)
      }
    }.padding(20).textFieldStyle(.roundedBorder).frame(
      width: Interface.shared.english ? 740 : 620, height: 595
    )
    .alert(L("删除「%@」？", group.name), isPresented: $deleting) {
      Button(L("取消"), role: .cancel) {}
      Button(L("删除组"), role: .destructive) { commit(true) }
    } message: {
      Text(L("保留所有事项、状态、邮件和备注。"))
    }
  }
  func commit(_ remove: Bool) {
    var value = group
    value.name = value.name.trimmingCharacters(in: .whitespacesAndNewlines)
    do {
      try save(value, remove)
      dismiss()
    } catch { self.error = error.localizedDescription }
  }
  @ViewBuilder var preview: some View {
    let automatic = Set(
      group.matches(model.items, history: model.history, automatic: true).map(\.id))
    let matches = model.items.filter { group.choices[$0.id] ?? automatic.contains($0.id) }
    let entries = GroupEntry.list(matches, latestFirst: group.latestFirst)
    let rows = showAll || !group.configured ? model.items : entries.flatMap(\.rounds)
    let visible = rows.filter {
      search.isEmpty || $0.groupSearchText(model.history).localizedCaseInsensitiveContains(search)
    }
    HStack {
      Text((group.configured ? L("预览") : L("仅手选")) + L(" · %@ 项", entries.count)).font(.headline)
      if !group.choices.isEmpty {
        Button(L("清除手选 %@", group.choices.count)) { group.choices.removeAll() }.buttonStyle(.link)
      }
      Spacer()
      if group.configured { Toggle(L("显示全部事项"), isOn: $showAll) }
      TextField(L("搜索并手选"), text: $search).frame(width: 146)
    }
    List(visible) { item in
      HStack {
        let auto = automatic.contains(item.id)
        Toggle(
          isOn: Binding(
            get: { group.choices[item.id] ?? auto },
            set: { group.choose($0, id: item.id, automatic: auto) })
        ) {
          Text(verbatim: model.history.rowTitle(item)).lineLimit(1)
        }.toggleStyle(.checkbox)
        Spacer()
        if group.choices[item.id] != nil {
          Button(group.choices[item.id] == true ? L("手动加入") : L("手动排除")) {
            group.choices[item.id] = nil
          }
          .buttonStyle(.link).help(L("恢复自动匹配"))
        }
        Text(item.reviewLabel).font(.caption).foregroundStyle(item.stage.color)
        if !item.due.isEmpty {
          Text(item.due).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
      }.padding(.vertical, 2)
    }.listStyle(.inset).overlay {
      if visible.isEmpty { Text(L("暂无匹配事项")).foregroundStyle(.secondary) }
    }
  }
}

extension Item {
  func groupSearchText(_ history: History) -> String {
    let fields = events.map { event in
      [event.sender, event.subject, event.excerpt, event.key, history.ai[event.id] ?? ""].joined(
        separator: " ")
    }
    return ([decision?.note ?? "", paper?.title ?? ""] + fields).joined(separator: " ")
  }
}

struct GroupMembership: View {
  let item: Item
  let model: Model
  let create: (SmartGroup) -> Void
  var body: some View {
    Menu(L("智能事件组"), systemImage: "square.stack") {
      ForEach(model.history.eventGroups.filter(\.enabled)) { group in
        let auto = !group.matches([item], history: model.history, automatic: true).isEmpty
        let member = group.choices[item.id] ?? auto
        Toggle(
          group.name,
          isOn: Binding(
            get: { member },
            set: { flag in
              var updated = group
              updated.choose(flag, id: item.id, automatic: auto)
              do { try model.saveGroup(updated) } catch { model.error = error.localizedDescription }
            }))
      }
      Divider()
      Button(L("用此事项新建组…")) { create(SmartGroup(choices: [item.id: true])) }
    }
  }
}

struct GroupStatus: View {
  let item: Item
  let model: Model
  var body: some View {
    if item.paper != nil {
      ReviewStatusMenu(item: item, model: model)
    } else {
      Menu {
        ForEach(item.event.availableStages, id: \.self) { stage in
          Button(stage == .closed ? L("已处理") : stage.label) {
            if stage == .closed {
              model.finish([item])
            } else {
              model.change(
                item,
                Decision(
                  anchor: item.event.id, stage: stage, due: stage.finished ? "" : item.due,
                  note: item.decision?.note ?? ""))
            }
          }
        }
        Divider()
        Button(L("编辑期限与备注…")) { model.editing = item }
        if item.decision != nil { Button(L("恢复自动判断")) { model.change(item, nil) } }
      } label: {
        Text(item.stage.label).font(.callout.weight(.medium)).foregroundStyle(item.stage.color)
      }
      .menuStyle(.borderlessButton).fixedSize()
    }
  }
}

struct SmartGroupBoard: View {
  let collection: EventCollection
  let edit: () -> Void
  let create: (SmartGroup) -> Void
  @ObservedObject var model: Model
  @State private var filter = "全部"
  @State private var search = ""
  @State private var expanded = Set<String>()
  @State private var focus: String?
  var body: some View {
    let entries = collection.entries
    let done = entries.filter(\.finished).count
    let rows = entries.filter { group in
      (filter == "全部" || group.finished == (filter == "已结束"))
        && (search.isEmpty
          || group.rounds.contains { item in
            item.groupSearchText(model.history).localizedCaseInsensitiveContains(search)
          })
    }
    if let focus, let item = model.items.first(where: { $0.id == focus }) {
      VStack(spacing: 0) {
        HStack {
          Button(collection.group.name, systemImage: "chevron.left") { self.focus = nil }
            .buttonStyle(.link)
          Spacer()
          GroupStatus(item: item, model: model)
        }.padding(.horizontal, 20).padding(.vertical, 12)
        Divider()
        Details(item: item, model: model).id(item.id)
      }
    } else {
      VStack(alignment: .leading, spacing: 12) {
        HStack(alignment: .firstTextBaseline) {
          Text(verbatim: collection.group.name).font(.title2.bold()).lineLimit(1)
          Button(L("编辑组"), systemImage: "slider.horizontal.3", action: edit).labelStyle(.iconOnly)
            .buttonStyle(.plain).help(L("编辑事件组"))
          Spacer()
          Text(
            Interface.shared.english
              ? L("待处理数 %@ 已结束数 %@", entries.count - done, done)
              : L(
                "%@ %@待处理 · %@ %@已结束", entries.count - done, collection.unit, done, collection.unit)
          )
          .foregroundStyle(.secondary).font(
            .callout)
        }
        ViewThatFits(in: .horizontal) {
          HStack {
            filters.fixedSize()
            searchField.frame(minWidth: 135)
          }
          VStack {
            filters
            searchField
          }
        }
        Divider()
        if rows.isEmpty {
          ContentUnavailableView(L("没有匹配的事项"), systemImage: "doc.text.magnifyingglass")
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(rows) { group in
                let extra = group.rounds.count - 1
                let isOpen = expanded.contains(group.id)
                entryRow(group.current, extra: extra, expanded: isOpen)
                if isOpen {
                  ForEach(group.rounds.dropFirst()) { round in
                    Divider().padding(.leading, 17)
                    entryRow(round, extra: 0, expanded: false).padding(.leading, 17)
                  }
                }
                Divider()
              }
            }.padding(.trailing, 4)
          }
        }
      }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }
  var searchField: some View {
    TextField(collection.group.source == "manuscripts" ? L("搜论文标题或稿号") : L("在组内搜索"), text: $search)
      .textFieldStyle(.roundedBorder)
  }
  var filters: some View {
    Picker(L("状态"), selection: $filter) {
      ForEach(["全部", "待处理", "已结束"], id: \.self) { Text(L($0)).tag($0) }
    }.labelsHidden().pickerStyle(.segmented)
  }
  @ViewBuilder func entryRow(_ item: Item, extra: Int, expanded: Bool) -> some View {
    let title = item.paper?.title ?? model.history.rowTitle(item)
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Button {
          focus = item.id
        } label: {
          Text(verbatim: title).font(.body.weight(.medium)).lineLimit(2)
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title)
          .contextMenu { GroupMembership(item: item, model: model, create: create) }
        GroupStatus(item: item, model: model)
      }
      if let paper = item.paper {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) {
            identification(item, extra, expanded)
            Spacer(minLength: 0)
            dates(item, paper)
          }
          VStack(alignment: .leading, spacing: 4) {
            identification(item, extra, expanded)
            dates(item, paper)
          }
        }.font(.caption).foregroundStyle(.secondary)
      } else {
        HStack {
          Text(verbatim: model.history.aliases?[item.event.sender] ?? item.event.sender).lineLimit(
            1
          ).truncationMode(.middle)
          Spacer()
          Text(item.stage.finished ? item.rowDate : model.history.priorityLabel(item))
            .monospacedDigit().fixedSize()
            .foregroundStyle(
              !item.stage.finished && (item.days ?? 99) < 3 ? Color.orange : Color.secondary)
        }.font(.caption).foregroundStyle(.secondary)
      }
    }.padding(.vertical, 10)
  }
  @ViewBuilder func identification(_ item: Item, _ extra: Int, _ isOpen: Bool) -> some View {
    HStack(spacing: 6) {
      if !item.event.number.isEmpty && item.event.number != item.paper?.title {
        Text(verbatim: item.event.number).monospacedDigit()
      }
      if extra > 0, let key = item.paper?.base {
        Button(L("%@ 轮", extra + 1), systemImage: isOpen ? "chevron.down" : "chevron.right") {
          if !expanded.insert(key).inserted { expanded.remove(key) }
        }.buttonStyle(.link)
      }
      if item.event.number.isEmpty {
        Text(item.event.date.uiDate(date: .abbreviated, time: .omitted))
      }
    }
  }
  func dates(_ item: Item, _ paper: ReviewPaper) -> some View {
    Text(paper.dateLine(stage: item.stage)).monospacedDigit()
      .foregroundStyle(
        (item.stage == .review || item.stage == .invite) && (item.days ?? 99) < 3
          ? Color.orange : Color.secondary)
  }
}
