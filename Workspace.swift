import AppKit
import SwiftUI

enum Page: String, Identifiable, CaseIterable {
  case today = "今日"
  case people = "发件人"
  case all = "全部邮件"
  case unread = "未读"
  case flag = "旗标"
  case pins = "置顶"
  case sent = "已发送"
  case drafts = "草稿"
  case junk = "垃圾邮件"
  case tracking = "全部追踪"
  case smart = "智能事件组"
  case tasks = "我的待办"
  case waiting = "等回复"
  case check = "需你决定"
  case done = "已结束"
  var id: Self { self }
  var icon: String {
    switch self {
    case .today: "sun.max"
    case .people: "person.2"
    case .all: "tray"
    case .unread: "envelope.badge"
    case .flag: "flag"
    case .pins: "pin"
    case .sent: "paperplane"
    case .drafts: "doc"
    case .junk: "exclamationmark.octagon"
    case .tracking: "scope"
    case .smart: "square.stack"
    case .tasks: "checklist"
    case .waiting: "clock"
    case .check: "questionmark.bubble"
    case .done: "checkmark.circle"
    }
  }
  var folder: String? {
    switch self {
    case .sent: "sent"
    case .people: "people"
    case .all: "all"
    case .unread: "unread"
    case .junk: "junk"
    case .flag: "flag"
    case .pins: "pins"
    default: nil
    }
  }
  func matches(_ item: Item) -> Bool {
    switch self {
    case .tasks: return [.todo, .invite, .review, .revise].contains(item.stage)
    case .waiting: return item.stage == .waiting
    case .check: return item.stage == .check
    case .done: return item.stage.finished
    default: return true
    }
  }
}

extension Item {
  var rowDate: String {
    if let deadline, !stage.finished && stage != .check {
      switch days {
      case 0: return L("今天截止")
      case 1: return L("明天截止")
      case let n? where n < 0: return L("逾期 %@ 天", -n)
      default:
        return Interface.shared.english
          ? "Due " + deadline.uiDate(.dateTime.month().day())
          : deadline.uiDate(.dateTime.month().day()) + L(" 截止")
      }
    }
    let date = event.date.uiDate(.dateTime.month().day())
    return stage == .check ? L("%@ 来信", date) : date
  }
}
extension History {
  func rowTitle(_ item: Item) -> String {
    if let paper = item.paper, paper.title != item.event.number { return paper.title }
    let summary = action(for: item)
    if summary.generated { return summary.title }
    if !item.event.number.isEmpty {
      switch item.stage {
      case .invite: return L("回复审稿邀请 · ") + item.event.number
      case .review: return L("提交审稿意见 · ") + item.event.number
      case .check:
        return (item.event.stage == "invite" ? L("审稿邀请 · ") : L("审稿进度 · ")) + item.event.number
      default: return item.event.number
      }
    }
    return summary.title
  }
}
// List needs exactly one stable row per element, including during a live scan.
enum TrackedRow: Identifiable {
  case item(Item)
  case collection(EventCollection)
  var id: String {
    switch self {
    case .item(let i): i.id
    case .collection(let c): c.id
    }
  }
  static func list(_ records: [Item], grouping: TaskGrouping) -> [Self] {
    var rows = [Self]()
    for item in records {
      for collection in grouping.starts[item.id] ?? [] { rows.append(.collection(collection)) }
      if !grouping.covered.contains(item.id) { rows.append(.item(item)) }
    }
    return rows
  }
}

struct EventRow: View {
  let item: Item
  let page: Page
  let history: History
  var body: some View {
    let showStage = page == .tracking || page == .today || (page == .tasks && item.stage != .todo)
    let urgent = item.stage != .check && !item.stage.finished && (item.days ?? 99) < 3
    VStack(alignment: .leading, spacing: 5) {
      Text(verbatim: history.rowTitle(item)).font(.system(size: 14, weight: .medium))
        .lineLimit(2).fixedSize(horizontal: false, vertical: true).frame(
          maxWidth: .infinity, alignment: .leading)
      HStack(spacing: 6) {
        if item.stage == .check {
          Text(item.decisionReason).foregroundStyle(.secondary).lineLimit(1)
        } else {
          if showStage {
            Text(item.stage.label).foregroundStyle(item.stage.color).fontWeight(.medium)
          }
          let sender = history.aliases?[item.event.sender] ?? item.event.sender
          Text(verbatim: sender).lineLimit(1).truncationMode(.middle)
        }
        Spacer(minLength: 4)
        if let follow = history.followDate(item) {
          Label(
            follow.uiDate(.dateTime.month(.twoDigits).day(.twoDigits)), systemImage: "bell.fill"
          ).foregroundStyle(.teal).help(L("个人跟进日"))
        }
        Text(page == .tasks ? item.priorityDate : item.rowDate).foregroundStyle(
          urgent ? Color.orange : Color.secondary
        ).fixedSize()
      }.font(.system(size: 12)).foregroundStyle(.secondary)
    }.fixedSize(horizontal: false, vertical: true).contentShape(Rectangle()).help(
      item.event.subject)
  }
}

struct InboxView: View {
  @ObservedObject var model: Model
  @State var page: Page =
    Page(rawValue: UserDefaults.standard.string(forKey: "launchPage") ?? "") ?? .today
  @State private var selected: String?
  @State private var jumping: String?
  @State private var sentQuery = ""
  @State private var account = ""
  @State private var search = ""
  @State private var filter: Stage?
  @State private var source = ""
  @State private var junkFilter = "全部"
  @State private var groups: [Conversation] = []
  @State private var bulk = false
  @State private var checked = Set<String>()
  @State private var working = false
  @State private var editingGroup: SmartGroup?
  var drafts: [Draft] {
    (model.history.drafts ?? []).filter { d in
      search.isEmpty
        || "\(d.subject) \(d.text) \(d.recipient)".localizedCaseInsensitiveContains(search)
    }
  }
  var items: [Item] {
    let records = page == .today ? model.remindersNeeded.sorted(by: Item.latestFirst) : model.items
    return records.filter { item in
      page.matches(item) && (source.isEmpty || item.event.source == source)
        && (filter == nil || item.stage == filter)
        && (search.isEmpty || (item.decision?.note ?? "").localizedCaseInsensitiveContains(search)
          || item.events.contains { e in
            "\(e.key) \(e.sender) \(e.subject) \(e.replyHint ?? "") \(e.excerpt) \(model.history.ai[e.id] ?? "")"
              .localizedCaseInsensitiveContains(
                search)
          })
    }
  }
  var collections: [EventCollection] {
    model.history.eventGroups.filter {
      $0.enabled
        && (page != .smart || search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
    }
    .map { EventCollection($0, items: model.items, history: model.history) }
  }
  var queryKey: String {
    "\(junkFilter)|\(model.revision)|\(page.rawValue)|\(account)|\(search)|\(model.history.pinned?.hashValue ?? 0)|\(model.history.aliases?.hashValue ?? 0)"
  }
  var count: Int {
    if page == .smart { return collections.count }
    if page == .unread { return groups.reduce(0) { $0 + $1.unread } }
    if page.folder != nil { return groups.count }
    if page == .drafts { return drafts.count }
    return items.count
  }
  var body: some View {
    NavigationSplitView {
      sidebar.navigationSplitViewColumnWidth(
        min: Interface.shared.english ? 186 : 166, ideal: Interface.shared.english ? 208 : 182,
        max: 260)
    } content: {
      middle.navigationSplitViewColumnWidth(
        min: Interface.shared.english ? 318 : 273, ideal: Interface.shared.english ? 355 : 330,
        max: 490)
    } detail: {
      detail
    }
    .navigationTitle("ThreadAhead")
    .navigationSubtitle(L("让重要的邮件都有下文"))
    .onChange(of: page) {
      junkFilter = "全部"
      bulk = false
      checked.removeAll()
      selected = jumping
      jumping = nil
      source = ""
      filter = nil
      search = page == .sent ? sentQuery : ""
      sentQuery = ""
      groups = []
      if page.folder == nil || page == .sent || !model.accounts.contains(account) { account = "" }
    }
    .onChange(of: search) {
      if page == .unread { working = true }
      selected = nil
      checked.removeAll()
    }
    .onChange(of: account) {
      if page == .unread { working = true }
      selected = nil
    }
    .onChange(of: junkFilter) { selected = nil }
    .onChange(of: model.suggestionCount) {
      if model.suggestionCount == 0 && junkFilter == "建议复查" { junkFilter = "全部" }
    }
    .onChange(of: filter) { selected = nil }
    .onChange(of: source) { filter = nil }
    .onChange(of: model.history.tracking) {
      source = ""
      filter = nil
    }
    .task(id: queryKey) { await reload() }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let change = model.mailChange {
        HStack(spacing: 12) {
          Label(
            change.movedToJunk ? L("已移到垃圾邮件") : L("已恢复到收件箱"),
            systemImage: change.movedToJunk ? "exclamationmark.octagon" : "tray")
          Button(L("查看记忆")) { model.settings = .memory }.buttonStyle(.link)
          Button(L("撤销")) { model.moveMail(change.letter, toJunk: !change.movedToJunk, undo: true) }
            .buttonStyle(.link).disabled(model.sortingJunk)
          Spacer()
          Button(L("关闭"), systemImage: "xmark") { model.mailChange = nil }.labelStyle(.iconOnly)
            .buttonStyle(.plain)
        }.padding(.horizontal, 18).padding(.vertical, 9).background(.bar)
      } else if let undo = model.completion {
        HStack(spacing: 14) {
          Label(undo.label, systemImage: "checkmark.circle.fill")
            .foregroundStyle(.teal)
          Button(L("撤销")) { model.undoCompletion() }.buttonStyle(.link)
          Spacer()
          Button(L("关闭"), systemImage: "xmark") { model.completion = nil }.labelStyle(.iconOnly)
            .buttonStyle(.plain)
        }.padding(.horizontal, 18).padding(.vertical, 9).background(.bar)
      }
    }
    .toolbar {
      ToolbarItemGroup {
        Button(L("写邮件"), systemImage: "square.and.pencil") { model.draft = Draft() }
          .keyboardShortcut(
            "n")
        Button(L("待办简报"), systemImage: "sparkles") {
          page = .tasks
          selected = nil
          jumping = nil
          search = ""
        }.help(L("查看自动更新的待办简报"))
        Button(L("刷新"), systemImage: "arrow.clockwise") { model.scan() }.keyboardShortcut("r")
          .disabled(model.loading)
        if model.loading || model.sortingJunk { ProgressView().controlSize(.small) }
      }
    }
    .safeAreaInset(edge: .top) {
      if !model.error.isEmpty {
        HStack {
          Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
          Text(
            model.access
              ? L("读取 Mail 失败。请在完全磁盘访问权限中允许 ThreadAhead，退出后重新打开。") + model.error : model.error
          ).font(.callout).textSelection(.enabled)
          Spacer()
          if model.access {
            Button(L("显示应用")) { MailAccess.showApp() }
            Button(L("权限设置")) { MailAccess.openSettings() }
          } else {
            Button(L("关闭")) {
              model.error = ""
            }
          }
        }.padding(12).background(.orange.opacity(0.12))
      }
    }
    .alert(
      L("已读同步未完成"),
      isPresented: Binding(
        get: { !model.readError.isEmpty }, set: { if !$0 { model.readError = "" } })
    ) {
      Button(L("确定")) {}
    } message: {
      Text(model.readError)
    }
    .sheet(item: $editingGroup) { group in
      SmartGroupEditor(
        model: model, group: group, existing: model.history.eventGroups,
        sources: model.history.config.rules
      ) { value, remove in
        try model.saveGroup(value, remove: remove)
        if remove || !value.enabled {
          selected = nil
        } else if page == .smart {
          search = ""
          selected = value.tag
        }
      }
    }
    .sheet(item: $model.settings) { section in SettingsPanel(model: model, initial: section) }
    .sheet(item: $model.draft) { d in Composer(model: model, draft: d) }
    .sheet(item: $model.replySource) { c in ReplyPicker(model: model, conversation: c) }
    .sheet(item: $model.assistant) { p in AskView(model: model, prompt: p) }
    .sheet(item: $model.editing) { i in Editor(i, model: model) }
    .frame(minWidth: Interface.shared.english ? 1090 : 990, minHeight: 660)
  }
  func reload() async {
    let letters =
      page == .junk
      ? model.junkLetters.filter {
        junkFilter == "全部" || $0.junkSource == junkFilter
          || (junkFilter == "建议复查" && $0.learning != nil)
      }
      : page == .sent ? model.sent : model.letters
    guard let folder = page.folder else {
      working = false
      return
    }
    working = true
    let box = account
    let q = search
    let pins = model.history.pinned ?? []
    let aliases = model.history.aliases ?? [:]
    let result = await Task.detached(priority: .userInitiated) {
      Conversation.list(letters, folder: folder, box: box, q: q, pins: pins, aliases: aliases)
    }.value
    guard !Task.isCancelled else { return }
    groups = result
    working = false
  }
  @ViewBuilder func nav(_ p: Page, _ n: Int = 0) -> some View {
    Label(
      p == .people && Interface.shared.english ? L("发件人列表") : L(p.rawValue), systemImage: p.icon
    ).badge(n).tag(p)
  }
  var sidebar: some View {
    List(selection: $page) {
      nav(.today, model.remindersNeeded.count)
      Section(L("邮件")) {
        nav(.people)
        nav(.all)
        nav(.unread, model.unreadCount)
        nav(.flag)
        nav(.pins)
        nav(.sent)
        nav(.drafts, model.history.drafts?.count ?? 0)
        nav(.junk)
      }
      Section(L("工作")) {
        nav(.tracking)
        nav(.smart)
        nav(.tasks, model.active.filter { Page.tasks.matches($0) }.count)
        nav(.waiting, model.active.filter { $0.stage == .waiting }.count)
        nav(.check, model.active.filter { $0.stage == .check }.count)
        nav(.done)
      }
    }.safeAreaInset(edge: .bottom) {
      VStack(alignment: .leading, spacing: 10) {
        Button {
          model.settings = .general
        } label: {
          HStack {
            Label(L("设置"), systemImage: "gearshape")
            Spacer()
            Text("⌘,").foregroundStyle(.secondary).font(.caption)
          }
          .contentShape(Rectangle())
        }
        Divider()
        HStack {
          Circle().fill(model.watch?.stream != nil && !model.access ? Color.teal : Color.orange)
            .frame(width: 7, height: 7)
          Text(model.watch?.stream != nil && !model.access ? L("监听中") : L("未连接"))
          if let last = model.history.last {
            Text(last.uiDate(date: .omitted, time: .shortened)).foregroundStyle(.secondary)
          }
        }.font(.caption)
        Text(L("%@ 个账户", model.accounts.count) + " · " + L("%@ 封", model.letters.count)).font(
          .caption
        )
        .foregroundStyle(
          .secondary)

      }.buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading).padding(14)
    }
  }
  var middle: some View {
    VStack(spacing: 0) {
      HStack {
        Text(page == .people && Interface.shared.english ? L("发件人列表") : L(page.rawValue)).font(
          .title2.bold())
        if page == .tasks && (selected != nil || !search.isEmpty) {
          Button(L("返回简报"), systemImage: "sparkles") {
            selected = nil
            search = ""
          }.buttonStyle(.link)
        }
        if page == .smart {
          Spacer(minLength: 4)
          NewGroupMenu { editingGroup = $0 }
          Button(L("管理"), systemImage: "gearshape") { model.settings = .groups }.labelStyle(
            .iconOnly
          )
          .help(L("管理智能事件组"))
        }
        if page == .waiting { Text("\(count)").foregroundStyle(.secondary).monospacedDigit() }
        Spacer()
        if page == .waiting {
          Button(bulk ? L("取消") : L("批量处理")) {
            bulk.toggle()
            checked.removeAll()
          }.disabled(items.isEmpty && !bulk)
        }
        if page == .unread && !groups.isEmpty {
          Button(search.isEmpty && account.isEmpty ? L("全部标为已读") : L("结果标为已读")) {
            model.markRead(groups.flatMap(\.mail))
          }.disabled(working || model.markingRead)
        }
        if working || model.markingRead {
          ProgressView().controlSize(.small)
        } else if page != .waiting && page != .junk && page != .smart {
          Text("\(count)").font(.headline.monospacedDigit()).foregroundStyle(.secondary)
        }
      }.padding(.horizontal, 16).padding(.top, 16)
      if page == .today {
        Text(Date.now.uiDate(.dateTime.year().month().day().weekday())).font(.callout)
          .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(
            .horizontal, 16
          ).padding(.top, 4)
      } else if page == .check {
        Text(L("选一条，决定是否继续跟进。")).font(.callout).foregroundStyle(.secondary).frame(
          maxWidth: .infinity, alignment: .leading
        ).padding(.horizontal, 16).padding(.top, 6)
      } else if page.folder != nil {
        let choices = page == .sent ? Set(model.sent.map(\.account)).sorted() : model.accounts
        Picker(L("邮箱"), selection: $account) {
          Text(L("全部账户")).tag("")
          ForEach(choices, id: \.self) { a in Text(model.boxName(a)).tag(a) }
        }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14)
          .padding(.top, 10)
      } else if page == .tracking {
        Picker(L("追踪来源"), selection: $source) {
          Text(L("全部规则")).tag("")
          Text(L("通用追踪")).tag("general")
          if model.history.config.reviews { Text(L("审稿")).tag("review") }
          if model.history.config.papers { Text(L("投稿与返修")).tag("paper") }
          ForEach(model.history.config.rules) { r in Text(r.name).tag(r.id) }
        }.labelsHidden().padding(.horizontal, 14).padding(.top, 9)
        Picker(L("阶段"), selection: $filter) {
          Text(L("全部阶段")).tag(nil as Stage?)
          ForEach(Stage.allCases.filter { model.items.map(\.stage).contains($0) }, id: \.self) {
            s in Text(s.label).tag(Optional(s))
          }
        }.labelsHidden().padding(.top, 10).padding(.horizontal, 15)
      }
      HStack(spacing: 5) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField(
          page == .smart
            ? L("搜索事件组")
            : page == .sent ? L("收件人、主题或摘要") : page.folder == nil ? L("搜索记录") : L("发件人、主题或摘要"),
          text: $search
        ).textFieldStyle(.plain)
        if !search.isEmpty {
          Button(L("清除"), systemImage: "xmark.circle.fill") { search = "" }.buttonStyle(.plain)
            .labelStyle(.iconOnly).foregroundStyle(.secondary)
        }
      }.padding(8).background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 9))
        .padding(12)
      if page == .junk {
        if model.suggestionCount > 0 || junkFilter == "建议复查" {
          Button {
            junkFilter = junkFilter == "建议复查" ? "全部" : "建议复查"
          } label: {
            Label(
              junkFilter == "建议复查" ? L("查看全部垃圾邮件") : L("建议复查 · 与已恢复邮件相似"),
              systemImage: "brain")
          }.buttonStyle(.link).font(.callout).padding(.bottom, 8)
        }
        if junkFilter != "建议复查" {
          Picker(L("来源"), selection: $junkFilter) {
            ForEach(["全部", "本机识别", "邮箱已判", "手动标记"], id: \.self) { s in Text(L(s)).tag(s) }
          }.pickerStyle(.segmented).labelsHidden().controlSize(.small).padding(.horizontal, 12)
            .padding(.bottom, 11)
        }
      }
      if page == .waiting && bulk {
        let current = items
        let targets = current.filter { checked.contains($0.event.id) }
        HStack(spacing: 8) {
          Button(targets.count == current.count && !targets.isEmpty ? L("取消全选") : L("全选")) {
            checked = targets.count == current.count ? [] : Set(current.map(\.event.id))
          }.buttonStyle(.link).disabled(current.isEmpty).help(L("选择当前搜索结果中的全部事项"))
          Text(L("已选 %@", targets.count)).font(.caption).foregroundStyle(.secondary)
          Spacer()
          Button(L("已处理")) {
            if model.finish(targets) {
              checked.removeAll()
              bulk = false
              selected = nil
            }
          }.buttonStyle(.borderedProminent).disabled(targets.isEmpty)
        }.padding(.horizontal, 14).padding(.bottom, 10)
      }
      Divider()
      if page == .smart {
        List(collections, selection: $selected) { collection in
          GroupSummaryRow(collection: collection).tag(collection.id)
            .contextMenu { Button(L("编辑组…")) { editingGroup = collection.group } }
        }.listStyle(.inset)
      } else if page.folder != nil {
        List(groups, selection: $selected) { g in
          SenderRow(
            group: g, name: model.title(g.newest),
            pin: !g.newest.isSent && model.history.pinned?.contains(g.newest.contact) == true,
            junkFilter: junkFilter
          ).tag(g.id)
            .contextMenu {
              if !g.newest.isSent && page != .junk {
                if g.unread > 0 {
                  Button(g.unread == 1 ? L("标为已读") : L("标记 %@ 封为已读", g.unread)) {
                    model.markRead(g.mail)
                  }
                  .disabled(working || model.markingRead)
                }
                Button(L("切换置顶")) { model.togglePin(g.newest.contact) }
              }
              if !g.newest.isSent && g.mail.count == 1 {
                Button(page == .junk ? L("不是垃圾邮件") : L("移到垃圾邮件")) {
                  model.moveMail(g.newest, toJunk: page != .junk)
                }.disabled(model.sortingJunk)
              }
            }
        }.listStyle(.inset)
      } else if page == .drafts {
        List(drafts, selection: $selected) { d in
          VStack(alignment: .leading, spacing: 5) {
            Text(d.subject.isEmpty ? L("（无主题）") : d.subject).font(.headline).lineLimit(2)
            Text(d.recipient).foregroundStyle(.secondary).lineLimit(1)
            Text(d.date.uiDate()).font(.caption)
          }.padding(.vertical, 6).tag(d.id.uuidString)
        }.listStyle(.inset)
      } else {
        let records = items
        let grouped =
          page == .tasks && search.isEmpty
          ? TaskGrouping(records: records, collections: collections) : TaskGrouping()
        List(TrackedRow.list(records, grouping: grouped), selection: $selected) { row in
          switch row {
          case .collection(let collection):
            GroupSummaryRow(collection: collection).tag(collection.id)
              .contextMenu { Button(L("编辑组…")) { editingGroup = collection.group } }
          case .item(let item):
            HStack(alignment: .top, spacing: 10) {
              if page == .waiting && bulk {
                Toggle(
                  L("选择此项"),
                  isOn: Binding(
                    get: { checked.contains(item.event.id) },
                    set: { flag in
                      if flag {
                        checked.insert(item.event.id)
                      } else {
                        checked.remove(item.event.id)
                      }
                    })
                ).labelsHidden().toggleStyle(.checkbox).padding(.top, 2)
              }
              EventRow(item: item, page: page, history: model.history)
            }.padding(.vertical, 8).tag(item.id).contextMenu {
              GroupMembership(item: item, model: model) { editingGroup = $0 }
              if let l = model.mailLookup[item.newest.mailKey] {
                Button(L("将最新来信移到垃圾邮件")) { model.moveMail(l, toJunk: true) }.disabled(
                  model.sortingJunk)
              }
            }
          }
        }.listStyle(.inset).id(page)
      }
    }.overlay {
      if count == 0 && !model.loading && !working {
        Text(
          page == .smart && search.isEmpty
            ? L("暂无启用的事件组") : page == .today && search.isEmpty ? L("暂无需要提醒的事项") : L("没有匹配的记录")
        ).font(.callout)
          .foregroundStyle(.secondary)
      }
    }
  }
  @ViewBuilder var detail: some View {
    if page.folder != nil, let g = groups.first(where: { $0.id == selected }) ?? groups.first {
      Reader(model: model, group: g).id("\(page.rawValue)/\(g.id)/\(g.newest.row)/\(search)")
    } else if page == .drafts,
      let d = drafts.first(where: { $0.id.uuidString == selected }) ?? drafts.first
    {
      DraftDetails(model: model, draft: d) {
        sentQuery = d.subject.isEmpty ? d.toList.first ?? "" : d.subject
        page = .sent
      }.id(d.id)
    } else if page == .smart || (page == .tasks && selected?.hasPrefix("group:") == true) {
      if let collection = collections.first(where: {
        $0.id == selected && (page == .smart || $0.group.inTasks)
      })
        ?? (page == .smart ? collections.first : nil)
      {
        SmartGroupBoard(
          collection: collection, edit: { editingGroup = collection.group },
          create: { editingGroup = $0 }, model: model
        ).id(collection.id)
      } else if page == .tasks {
        TaskOverview(model: model, selected: $selected)
      } else {
        ContentUnavailableView {
          Label(search.isEmpty ? L("智能事件组") : L("没有匹配的组"), systemImage: "square.stack")
        } description: {
          Text(search.isEmpty ? L("按来源、发件人、关键词或期限，把已追踪的事项归到一起。") : L("换个名称搜索，或清空搜索框。"))
        } actions: {
          NewGroupMenu { editingGroup = $0 }
          Button(L("管理事件组")) { model.settings = .groups }
        }
      }
    } else if page == .tasks && !items.contains(where: { $0.id == selected }) && search.isEmpty {
      TaskOverview(model: model, selected: $selected)
    } else if page == .today && !items.contains(where: { $0.id == selected }) && search.isEmpty {
      Today(model: model, page: $page, selected: $selected, jumping: $jumping)
    } else if page.folder == nil && page != .drafts,
      let i = items.first(where: { $0.id == selected }) ?? items.first
    {
      let related = collections.filter { $0.contains(i.id) }
      if i.paper != nil || !related.isEmpty {
        VStack(spacing: 0) {
          HStack {
            if !related.isEmpty {
              Menu(L("所在事件组"), systemImage: "square.stack") {
                ForEach(related) { collection in
                  Button(collection.group.name) {
                    jumping = collection.id
                    page = .smart
                  }
                }
              }.fixedSize()
            }
            Spacer()
            if i.paper != nil { ReviewStatusMenu(item: i, model: model) }
          }.padding(.horizontal, 20).padding(.vertical, 12)
          Divider()
          Details(item: i, model: model, bulk: bulk && page == .waiting).id(i.event.id)
        }
      } else {
        Details(item: i, model: model, bulk: bulk && page == .waiting).id(i.event.id)
      }
    } else {
      ContentUnavailableView(
        model.loading ? L("正在读取本地邮件") : L("这里还没有内容"), systemImage: "tray",
        description: Text(page == .drafts ? L("按 ⌘N 写一封新邮件。") : L("可切换账户或调整搜索词。")))
    }
  }
}

extension Item {
  static func deadlineFirst(_ a: Item, _ b: Item) -> Bool {
    if a.deadline == b.deadline { return latestFirst(a, b) }
    return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
  }

  var priorityDate: String {
    guard let deadline else { return L("未设期限") }
    let date =
      Calendar.current.isDate(deadline, equalTo: Date(), toGranularity: .year)
      ? String(due.suffix(5)) : due
    if Interface.shared.english {
      return ((days ?? 0) < 0 ? "Overdue " : "Due ")
        + deadline.uiDate(
          Calendar.current.isDate(deadline, equalTo: Date(), toGranularity: .year)
            ? .dateTime.month().day() : .dateTime.month().day().year(.twoDigits))
    }
    let day = date.replacingOccurrences(of: "-", with: "/")
    return day + ((days ?? 0) < 0 ? L(" 逾期") : L(" 截止"))
  }

  static func latestFirst(_ a: Item, _ b: Item) -> Bool {
    if a.newest.received != b.newest.received { return a.newest.received > b.newest.received }
    return a.id < b.id
  }
}

struct TodayEntry {
  let event: String
  let task: String?

  init(item: Item, history: History) {
    let subject = item.event.subject
      .replacingOccurrences(
        of: #"(?i)^(?:(?:re|fw|fwd|回复|转发)\s*[:：]\s*)+"#, with: "", options: .regularExpression
      )
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let action = history.rowTitle(item).trimmingCharacters(in: .whitespacesAndNewlines)
    var title = subject
    if subject.lowercased().hasPrefix("fyi: task "),
      let end = subject.range(of: " allocated for ", options: .caseInsensitive)
    {
      title = String(subject[..<end.lowerBound].dropFirst("FYI: Task ".count))
    }
    if title.isEmpty || action == subject || action == item.event.subject || action == title
      || action == item.event.number
    {
      event = title.isEmpty ? (action.isEmpty ? L("（无主题）") : action) : title
      task = nil
    } else {
      event = title
      task = action.isEmpty ? nil : action
    }
  }
}

private struct TodayRow: View {
  let item: Item
  let history: History
  let priority: Bool
  let open: () -> Void

  var body: some View {
    let entry = TodayEntry(item: item, history: history)
    let days = priority ? item.days ?? Int.max : Int.max
    let dateColor: Color = days < 0 ? .red : days < 3 ? .orange : .secondary
    Button(action: open) {
      HStack(alignment: .firstTextBaseline, spacing: 10) {
        Text(
          priority
            ? history.priorityLabel(item)
            : item.newest.date.uiDate(
              .dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(
                .twoDigits))
        )
        .font(.system(size: 12).monospacedDigit()).foregroundStyle(dateColor)
        .fixedSize().frame(minWidth: 74, alignment: .leading)
        Group {
          if let task = entry.task {
            ViewThatFits(in: .horizontal) {
              HStack(spacing: 6) {
                Text(verbatim: entry.event).fontWeight(.medium)
                Text("·").foregroundStyle(.tertiary)
                Text(verbatim: task).foregroundStyle(.secondary)
              }.fixedSize()
              VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: entry.event).fontWeight(.medium).lineLimit(1)
                Text(verbatim: task).font(.callout).foregroundStyle(.secondary).lineLimit(1)
              }
            }
          } else {
            Text(verbatim: entry.event).fontWeight(.medium).lineLimit(1)
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
        Text(item.stage.label).font(.system(size: 12, weight: .medium))
          .foregroundStyle(item.stage.finished ? Color.secondary : item.stage.color).fixedSize()
      }.padding(.vertical, 7).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .help([item.event.subject, entry.task].compactMap { $0 }.joined(separator: "\n"))
  }
}

struct Today: View {
  @AppStorage("recentCount") private var recentCount = 8
  @ObservedObject var model: Model
  @Binding var page: Page
  @Binding var selected: String?
  @Binding var jumping: String?
  var body: some View {
    let priority = model.remindersNeeded.sorted(by: model.history.attentionFirst)
    let recent = model.items.sorted(by: Item.latestFirst).prefix(recentCount)
    let scheduled = model.active.filter {
      model.history.followDate($0) != nil && !model.history.needsAttention($0, on: Date())
    }.sorted(by: model.history.attentionFirst)
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Label(L("今日概览"), systemImage: "sun.max.fill").foregroundStyle(.teal).font(.headline)
          Spacer()
          Button(L("追踪设置"), systemImage: "slider.horizontal.3") { model.settings = .tracking }
            .buttonStyle(.plain)
          Text(L("近 90 天")).font(.callout).foregroundStyle(.secondary)
        }
        Text(
          model.loading && model.items.isEmpty
            ? L("正在检查邮件…")
            : priority.isEmpty
              ? (model.access ? L("连接 Mail 后查看待办") : L("今天没有需要提醒的事项"))
              : L("还有 %@ 件事待处理", priority.count)
        ).font(.system(size: 25, weight: .bold))
        HStack(spacing: 12) {
          metric(
            L("我的待办"), .tasks,
            model.active.filter { Page.tasks.matches($0) }.count, .blue)
          metric(L("等回复"), .waiting, model.active.filter { $0.stage == .waiting }.count, .indigo)
          metric(L("需你决定"), .check, model.active.filter { $0.stage == .check }.count, .purple)
        }
        if !priority.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            Text(L("优先处理")).font(.headline).padding(.bottom, 4)
            ForEach(priority) { item in
              TodayRow(item: item, history: model.history, priority: true) { selected = item.id }
            }
          }
        }
        if !scheduled.isEmpty {
          VStack(alignment: .leading, spacing: 0) {
            Text(L("已安排跟进")).font(.headline).padding(.bottom, 4)
            ForEach(scheduled) { item in
              TodayRow(item: item, history: model.history, priority: true) {
                jumping = item.id
                page = .tracking
              }
            }
          }
        }
        if !model.notify && !model.access {
          Button(L("开启系统通知，及时收到新事项提醒"), systemImage: "bell.badge") { model.enableReminders() }
            .buttonStyle(
              .link)
        }
        if !recent.isEmpty {
          Divider()
          VStack(alignment: .leading, spacing: 0) {
            Text(L("最近动态")).font(.headline).padding(.bottom, 4)
            ForEach(recent) { item in
              TodayRow(item: item, history: model.history, priority: false) {
                jumping = item.id
                page = .tracking
              }
            }
          }
        }
      }.padding(26).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  func metric(_ title: String, _ target: Page, _ n: Int, _ color: Color) -> some View {
    Button {
      page = target
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Text(title).font(.callout).lineLimit(1)
        Spacer(minLength: 0)
        Text("\(n)").font(.system(size: 19, weight: .semibold, design: .rounded)).foregroundStyle(
          color)
      }.frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 9).background(
        color.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
    }.buttonStyle(.plain)
  }
}
struct DraftDetails: View {
  @ObservedObject var model: Model
  let draft: Draft
  let findSent: () -> Void
  @State private var remove = false
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Text(draft.subject.isEmpty ? L("无主题") : draft.subject).font(.title2.bold())
      Text(draft.recipient).foregroundStyle(.secondary)
      HStack {
        Button(L("继续编辑"), systemImage: "pencil") { model.draft = draft }.buttonStyle(
          .borderedProminent)
        Button(L("查已发送"), systemImage: "paperplane", action: findSent)
        Button(L("删除草稿"), role: .destructive) { remove = true }
      }
      Divider()
      ScrollView {
        Text(verbatim: draft.text).textSelection(.enabled).frame(
          maxWidth: .infinity, alignment: .leading)
      }
    }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .alert(L("删除本地草稿？"), isPresented: $remove) {
        Button(L("取消"), role: .cancel) {}
        Button(L("删除"), role: .destructive) {
          model.update { h in h.drafts?.removeAll { $0.id == draft.id } }
        }
      }
  }
}
