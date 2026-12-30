import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

enum SettingsPage: String, CaseIterable, Identifiable {
  case general = "常规"
  case reminders = "提醒与角标"
  case privacy = "数据与权限"
  case tracking = "追踪规则"
  case groups = "智能事件组"
  case ai = "AI 服务"
  case writing = "写作偏好"
  case memory = "工作记忆"
  case accounts = "邮箱账户"
  case agents = "Agent 接入"
  case about = "关于"
  var id: Self { self }
  var icon: String {
    switch self {
    case .general: "gearshape"
    case .reminders: "bell"
    case .privacy: "hand.raised"
    case .tracking: "scope"
    case .groups: "square.stack"
    case .ai: "sparkles"
    case .writing: "pencil.line"
    case .memory: "brain"
    case .accounts: "at"
    case .agents: "terminal"
    case .about: "info.circle"
    }
  }
}

struct SettingsPanel: View {
  @ObservedObject var model: Model
  @Environment(\.dismiss) private var dismiss
  @State private var page: SettingsPage
  @State private var automaticUpdates: Bool
  @State private var agentAccess: AgentAccess
  @State private var languageChoice = Interface.shared.choice
  @State private var reminders: ReminderPreferences
  @State private var plan: TrackingConfig
  @State private var labels: [String: String]
  @State private var memory: String
  @State private var style = WritingStyle.current
  @State private var shortcut = UserDefaults.standard.bool(forKey: "replyShortcut")
  @State private var classification = true
  @State private var login = SMAppService.mainApp.status == .enabled
  @State private var launchPage =
    UserDefaults.standard.string(forKey: "launchPage") ?? Page.today.rawValue
  @State private var recentCount = UserDefaults.standard.object(forKey: "recentCount") as? Int ?? 8
  @State private var base = UserDefaults.standard.string(forKey: "base") ?? ""
  @State private var name = UserDefaults.standard.string(forKey: "model") ?? ""
  @State private var secret = ""
  @State private var useSwitch = CCSwitch.saved != nil
  @State private var profiles: [CCSwitch.Profile] = []
  @State private var profileID = CCSwitch.saved?.id ?? ""
  @State private var switchModel =
    CCSwitch.saved.map { CCSwitch.modelID($0.model, app: $0.app) } ?? ""
  @State private var switchError = ""
  @State private var testPassed = false
  @State private var switchLoaded = false
  @State private var clear = false
  @State private var autoBrief = UserDefaults.standard.bool(forKey: "autoTaskBrief")
  @State private var autoTasks = UserDefaults.standard.bool(forKey: "summarizeNewTasks")
  @State private var edit: Rule?
  @State private var exporting: Rule?
  @State private var groups: [SmartGroup]
  @State private var editingGroup: SmartGroup?
  @State private var removing: Rule?
  @State private var descriptionText = ""
  @State private var drafting = false
  @State private var busy = false
  @State private var error = ""
  init(model: Model, initial: SettingsPage) {
    self.model = model
    _page = State(initialValue: initial)
    _automaticUpdates = State(initialValue: model.updates.enabled)
    _agentAccess = State(initialValue: model.agent.access)
    _plan = State(initialValue: model.history.config)
    _reminders = State(initialValue: model.reminderPreferences)
    _groups = State(initialValue: model.history.eventGroups)
    _labels = State(initialValue: model.history.aliases ?? [:])
    _memory = State(initialValue: model.history.memory ?? "")
  }
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 5) {
        Text(L("设置")).font(.title2.bold()).padding(.leading, 10).padding(.bottom, 15)
        ForEach(SettingsPage.allCases) { entry in
          if entry == .about { Spacer() }
          Button {
            page = entry
          } label: {
            HStack(spacing: 10) {
              Image(systemName: entry.icon).frame(width: 18)
              Text(L(entry.rawValue)).fontWeight(page == entry ? .semibold : .regular).lineLimit(1)
                .fixedSize()
              Spacer()
            }.foregroundStyle(page == entry ? Color.accentColor : Color.primary)
              .padding(.horizontal, 10).frame(height: 34)
              .background(
                page == entry ? Color.accentColor.opacity(0.12) : Color.clear,
                in: RoundedRectangle(cornerRadius: 8)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }.padding(.horizontal, 12).padding(.vertical, 22).frame(
        width: Interface.shared.english ? 185 : 156
      ).background(.bar)
      Divider()
      VStack(spacing: 0) {
        HStack {
          Text(L(page.rawValue)).font(.title2.bold())
          Spacer()
          if page == .groups { NewGroupMenu { editingGroup = $0 } }
          if page == .tracking {
            Menu(L("新建规则")) {
              Button(L("手动新建"), systemImage: "plus") { edit = Rule() }
              Button(L("用 AI 起草"), systemImage: "sparkles") { drafting = true }
              Button(L("导入模板…"), systemImage: "square.and.arrow.down") { importRule() }
              Divider()
              Section(L("从模板创建")) { ForEach(Rule.examples) { r in Button(r.name) { edit = r } } }
            }.fixedSize()
          }
        }.padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 6)
        Form {
          switch page {
          case .general: general
          case .reminders: ReminderForm(model: model, prefs: $reminders)
          case .privacy: privacy
          case .tracking: tracking
          case .groups: groupSettings
          case .ai: service
          case .writing: writing
          case .accounts: accounts
          case .memory: notes
          case .agents: AgentSettings(model: model, access: $agentAccess)
          case .about: about
          }
        }.formStyle(.grouped).toggleStyle(.switch).controlSize(.regular).id(page)
        Divider()
        HStack(spacing: 10) {
          if !error.isEmpty { Text(error).foregroundStyle(.red).font(.callout).lineLimit(3) }
          Spacer()
          if busy { ProgressView().controlSize(.small) }
          Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
          Button(L("保存")) { save() }.keyboardShortcut(.defaultAction)
        }.padding(.horizontal, 20).padding(.vertical, 14)
      }
    }.frame(width: Interface.shared.english ? 815 : 745, height: 610)
      .disabled(busy).interactiveDismissDisabled()
      .onAppear {
        if let sender = model.ruleFrom {
          model.ruleFrom = nil
          edit = Rule(name: sender, senders: sender)
        }
      }
      .sheet(item: $editingGroup) { group in
        SmartGroupEditor(model: model, group: group, existing: groups, sources: plan.rules) {
          value, remove in
          if remove { groups.removeAll { $0.id == value.id } } else { groups.upsert(value) }
        }
      }
      .sheet(item: $edit) { rule in
        RuleEditor(
          rule: rule, classification: plan, groups: groups,
          createGroup: !plan.rules.contains { $0.id == rule.id }
            && !groups.contains { $0.name == rule.name }
        ) { r, createGroup in
          if createGroup { groups.append(SmartGroup(name: r.name, source: r.id)) }
          if let i = plan.rules.firstIndex(where: { $0.id == r.id }) {
            plan.rules[i] = r
          } else {
            plan.rules.append(r)
          }
        }
      }
      .sheet(item: $exporting) { rule in ShareRule(rule: rule) }
      .sheet(isPresented: $drafting) { proposal }
      .alert(
        L("移除这条规则？"),
        isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
        presenting: removing
      ) { r in
        Button(L("取消"), role: .cancel) {}
        Button(L("移除"), role: .destructive) { plan.rules.removeAll { $0.id == r.id } }
      } message: { _ in
        Text(L("保存后移除这条规则的自动记录。原邮件和手动核对的记录会保留。"))
      }
  }
  private var about: some View {
    VStack(spacing: 8) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
        .accessibilityHidden(true)
      Text("ThreadAhead").font(.system(size: 25, weight: .bold))
      Text(L("版本 %@ · MIT 许可证", SoftwareRelease.installed)).foregroundStyle(.secondary)
      VStack(spacing: 6) {
        Text(L("让重要的邮件都有下文。")).font(.title3.weight(.semibold))
        Text(L("将 Apple Mail 中的往来按事项归在一起，帮你看清下一步该做什么、在等谁回复。"))
          .foregroundStyle(.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
      }.multilineTextAlignment(.center).frame(maxWidth: 335).padding(.vertical, 15)
      UpdateCheck(updates: model.updates)
      Link(destination: URL(string: SoftwareRelease.project)!) {
        HStack(spacing: 6) {
          Text(L("在 GitHub 上查看项目"))
          Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
        }
      }.buttonStyle(.link).padding(.top, 8)
    }.frame(maxWidth: .infinity, minHeight: 390).listRowBackground(Color.clear)
  }
  @ViewBuilder var groupSettings: some View {
    if groups.isEmpty {
      ContentUnavailableView(
        L("还没有事件组"), systemImage: "square.stack", description: Text(L("新建组，按条件自动归类已追踪的事项。")))
    } else {
      Section {
        ForEach($groups) { $group in
          HStack(spacing: 10) {
            Toggle(group.name, isOn: $group.enabled).labelsHidden()
            Text(verbatim: group.name).lineLimit(1)
            if group.inTasks { Image(systemName: "checklist").help(L("在我的待办中合并显示")) }
            Spacer()
            Text(
              L(
                "%@ 项",
                EventCollection(group, items: model.items, history: model.history).entries.count)
            ).foregroundStyle(.secondary).monospacedDigit()
            Button(L("编辑")) { editingGroup = group }
          }
        }
      } footer: {
        Text(L("关闭或删除组不影响原事项。勾选「在我的待办中合并显示」后，匹配的待办会收在组内。"))
      }
    }
  }
  @ViewBuilder var writing: some View {
    Section(L("默认写法")) {
      Picker(L("语气"), selection: $style.tone) {
        ForEach(["自然", "随意", "正式"], id: \.self) { Text(L($0)).tag($0) }
      }
      Picker(L("语言"), selection: $style.language) {
        ForEach(["跟随来信", "中文", "英文"], id: \.self) { Text(L($0)).tag($0) }
      }
      Picker(L("篇幅"), selection: $style.length) {
        ForEach(["自动", "简短", "详细"], id: \.self) { Text(L($0)).tag($0) }
      }
      TextField(L("落款"), text: $style.signoff, prompt: Text(L("参考自己的历史邮件")))
      TextField(L("个人偏好"), text: $style.notes, prompt: Text(L("例如：直接说事，少用感叹号")), axis: .vertical)
        .lineLimit(1...3)
    }
    Section {
      Toggle(L("从我修改过的 AI 回信中学习"), isOn: $style.learning)
      if !style.samples.isEmpty {
        ForEach(style.samples.keys.sorted(), id: \.self) { key in
          if let stats = style.samples[key] {
            HStack {
              Text(verbatim: key).lineLimit(1).truncationMode(.middle)
              Spacer()
              Text(stats.summary.isEmpty ? L("正在学习") : stats.summary).foregroundStyle(.secondary)
              Button(L("删除")) { style.samples[key] = nil }
            }
          }
        }
      }
    } footer: {
      Text(L("只在保存或交给 Mail 时，按收件人统计明显缩短正文和删去寒暄的次数。同一习惯出现两次后用于单人回信。仅发送偏好，不附带地址或修改记录。"))
    }
  }
  @ViewBuilder var privacy: some View {
    Section(L("本地数据")) {
      LabeledContent(L("事项与历史")) {
        Button(L("在 Finder 中查看")) { NSWorkspace.shared.activateFileViewerSelecting([History.file]) }
      }
      Text(L("事项摘录、草稿、分组和备注保存在本机，未单独加密。")).font(.callout).foregroundStyle(.secondary)
    }
    Section(L("系统权限")) {
      LabeledContent(L("读取本机邮件")) {
        Button(L("显示应用")) { MailAccess.showApp() }
        Button(L("完全磁盘访问权限")) { MailAccess.openSettings() }
      }
      LabeledContent(L("读取所选邮件、标为已读和回复")) {
        Button(L("自动化")) {
          NSWorkspace.shared.open(
            URL(
              string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
          )
        }
      }
      LabeledContent(L("粘贴回复正文")) {
        Button(AXIsProcessTrusted() ? L("已允许 · 辅助功能") : L("辅助功能")) {
          NSWorkspace.shared.open(
            URL(
              string:
                "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
      }
    }
    Section(L("自动发送给 AI 的内容")) {
      let count = plan.rules.filter { $0.enabled && $0.autoAI }.count
      let analyze =
        autoTasks || (plan.general && plan.autoGeneral)
        || (plan.autoResearch && (plan.reviews || plan.papers)) || count > 0
      LabeledContent(L("单项邮件摘录"), value: analyze ? L("已开启") : L("已关闭"))
      LabeledContent(L("汇总待办摘要"), value: autoBrief ? L("已开启") : L("已关闭"))
      if analyze || autoBrief {
        Text(L("已保存的服务 · ") + Assistant.destination).font(.callout).foregroundStyle(.secondary)
          .textSelection(.enabled)
        Button(L("关闭全部自动分析")) {
          autoTasks = false
          autoBrief = false
          plan.autoGeneral = false
          plan.autoResearch = false
          for i in plan.rules.indices { plan.rules[i].autoAI = false }
        }
      }
    }
  }
  @ViewBuilder var general: some View {
    Section {
      Picker(L("界面语言"), selection: $languageChoice) {
        ForEach(InterfaceLanguage.allCases, id: \.self) { lang in Text(lang.label).tag(lang) }
      }
      Toggle(L("登录时启动 ThreadAhead"), isOn: $login)
      Toggle(L("每天自动检查更新"), isOn: $automaticUpdates)
        .help(L("仅向 GitHub 查询正式版，不发送邮件内容。"))
      Picker(L("启动时打开"), selection: $launchPage) {
        ForEach([Page.today, .tasks, .smart, .people, .unread, .waiting]) { p in
          Text(L(p.rawValue)).tag(p.rawValue)
        }
      }
      Stepper(L("最近动态 · %@ 项", recentCount), value: $recentCount, in: 3...20)
      Toggle(L("全局快捷键 ⌃⌥R · 回复 Mail 所选邮件"), isOn: $shortcut)
    } header: {
      Text(L("启动与快捷键"))
    }
    Section {
      LabeledContent("Apple Mail") {
        let connected = model.watch?.stream != nil && !model.access
        Label(connected ? L("监听中") : L("未连接"), systemImage: "circle.fill").foregroundStyle(
          connected ? Color.teal : Color.orange)
      }
      if let last = model.history.last {
        LabeledContent(L("上次扫描"), value: last.uiDate(date: .abbreviated, time: .shortened))
      }
      LabeledContent(L("近 90 天"), value: L("%@ 封", model.history.count))
      if model.history.missing > 0 {
        LabeledContent(L("缺少正文"), value: L("%@ 封", model.history.missing))
      }
    } header: {
      Text(L("本机邮件"))
    } footer: {
      Text(L("浏览和处理事项不会自动设为已读。点击「标为已读」会同步到 Mail。"))
    }
  }
  @ViewBuilder var tracking: some View {
    Section {
      Toggle(L("通用事项"), isOn: $plan.general)
      Toggle(L("审稿邀请与交审"), isOn: $plan.reviews)
      Toggle(L("投稿、返修与录用"), isOn: $plan.papers)
    } header: {
      Text(L("自动识别"))
    } footer: {
      Text(L("通用事项包括请求、承诺、待回复和截止日期。修改规则后会在本机回查近 90 天。"))
    }
    Section(L("自定义规则")) {
      if plan.rules.isEmpty {
        VStack(alignment: .leading, spacing: 6) {
          Text(L("还没有自定义规则")).fontWeight(.medium)
          Text(L("从右上角新建，或试试工单、面试、合同等模板。")).foregroundStyle(.secondary).font(.callout)
        }.padding(.vertical, 5)
      }
      ForEach($plan.rules) { $r in
        HStack {
          Toggle(r.name, isOn: $r.enabled)
          Menu {
            Button(L("编辑")) { edit = r }
            Button(L("导出模板…")) { exporting = r }
            Button(L("移除"), role: .destructive) { removing = r }
          } label: {
            Image(systemName: "ellipsis.circle")
          }.menuStyle(.borderlessButton).fixedSize()
        }
      }
    }
  }
  func importRule() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    panel.allowsMultipleSelection = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    error = ""
    do {
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      edit = try Rule.imported(file.read(upToCount: 65537) ?? Data())
    } catch { self.error = error.localizedDescription }
  }
  var chosenProfile: CCSwitch.Profile? { profiles.first { $0.id == profileID } }
  func refreshProfiles() {
    switchLoaded = true
    testPassed = false
    switchError = ""
    do {
      profiles = try CCSwitch.profiles()
      if profiles.isEmpty {
        switchError = L("没有找到兼容的 API Key 配置。登录账户不在此列表中。")
      } else if !profileID.isEmpty && chosenProfile == nil {
        switchError = L("上次的配置已不可用，请重新选择。")
      }
    } catch {
      profiles = []
      switchError = error.localizedDescription
    }
  }
  func selection() throws -> CCSwitch.Selection {
    guard let p = chosenProfile else { throw Problem(L("请先选择 CC Switch 供应商。")) }
    return try CCSwitch.Selection(p, model: switchModel)
  }
  func testConnection() {
    busy = true
    testPassed = false
    switchError = ""
    Task {
      defer { busy = false }
      do {
        let prompt = MailPrompt.analysis(L("连接测试，只回复 OK。"), context: "ping")
        if useSwitch {
          _ = try await Assistant.send(using: selection(), prompt: prompt)
        } else {
          let url = try Assistant.endpoint(base)
          let token = try clear ? "" : secret.isEmpty ? Assistant.key(url.absoluteString) : secret
          _ = try await Assistant.send(
            api: .chat, url: url, model: name, secret: token, prompt: prompt, conversation: UUID(),
            previous: [], progress: nil)
        }
        testPassed = true
      } catch { switchError = error.localizedDescription }
    }
  }
  @ViewBuilder var service: some View {
    Picker(L("配置来源"), selection: $useSwitch) {
      Text(L("手动配置")).tag(false)
      Text("CC Switch").tag(true)
    }.labelsHidden().pickerStyle(.segmented)
      .onChange(of: useSwitch) {
        error = ""
        testPassed = false
        switchError = ""
      }
      .onChange(of: [base, name, secret, String(clear)]) {
        testPassed = false
        switchError = ""
      }
    if useSwitch {
      Section {
        Picker(
          L("供应商"),
          selection: Binding(
            get: { profileID },
            set: { id in
              profileID = id
              switchModel = chosenProfile?.models.first ?? ""
              testPassed = false
              switchError = ""
              error = ""
            })
        ) {
          Text(L("请选择")).tag("")
          if !profileID.isEmpty && chosenProfile == nil { Text(L("配置不可用")).tag(profileID) }
          ForEach(profiles) { p in Text(verbatim: p.label).tag(p.id) }
        }.onAppear { if !switchLoaded { refreshProfiles() } }
        if let p = chosenProfile {
          HStack {
            TextField(L("模型名称"), text: $switchModel, prompt: Text(L("输入模型 ID"))).onChange(
              of: switchModel
            ) { testPassed = false }
            if !p.models.isEmpty {
              Menu {
                ForEach(p.models, id: \.self) { id in Button(id) { switchModel = id } }
              } label: {
                Image(systemName: "chevron.down.circle")
              }
              .menuStyle(.borderlessButton).fixedSize().help(L("从 CC Switch 中选择模型"))
            }
          }
          LabeledContent(p.api.label) {
            Text(verbatim: p.endpoint.host ?? "").lineLimit(1).truncationMode(.middle).help(
              p.endpoint.absoluteString)
          }
        }
        HStack {
          Button(L("刷新列表"), systemImage: "arrow.clockwise") { refreshProfiles() }
          Button(L("打开 CC Switch")) {
            guard
              let app = NSWorkspace.shared.urlForApplication(
                withBundleIdentifier: "com.ccswitch.desktop")
            else {
              switchError = L("未找到 CC Switch。")
              return
            }
            NSWorkspace.shared.open(app)
          }
          Spacer()
          Button(testPassed ? L("已连通") : L("测试连接")) { testConnection() }.disabled(
            chosenProfile == nil || switchModel.isEmpty)
        }
        if !switchError.isEmpty { Text(switchError).foregroundStyle(.red).font(.callout) }
      } header: {
        Text(L("供应商连接"))
      } footer: {
        Text(L("固定所选供应商，调用时从 CC Switch 读取密钥。只列出兼容的 API 配置。测试仅发送 ping，不附带邮件。"))
      }
    } else {
      Section {
        TextField(L("服务地址"), text: $base, prompt: Text(verbatim: "https://example.org/v1"))
        TextField(L("模型名称"), text: $name, prompt: Text(L("输入模型 ID")))
        SecureField("API Key", text: $secret, prompt: Text(L("留空保留已有密钥"))).disabled(clear)
        if !base.isEmpty {
          Button(clear ? L("取消移除密钥") : L("移除此地址的密钥")) {
            clear.toggle()
            if clear { secret = "" }
          }.foregroundStyle(clear ? Color.orange : Color.secondary)
        }
        Button(testPassed ? L("已连通") : L("测试连接")) { testConnection() }.disabled(
          base.isEmpty || name.isEmpty)
        if !switchError.isEmpty { Text(switchError).foregroundStyle(.red).font(.callout) }
      } header: {
        Text(L("模型连接"))
      } footer: {
        Text(L("支持 Chat Completions。测试只发送 ping，不保存密钥。"))
      }
    }
    Section {
      Toggle(L("总结新待办"), isOn: $autoTasks)
      Toggle(L("自动更新待办简报"), isOn: $autoBrief)
      Toggle(L("分析通用事项"), isOn: $plan.autoGeneral).disabled(!plan.general)
      if plan.reviews || plan.papers { Toggle(L("分析学术事项"), isOn: $plan.autoResearch) }
    } header: {
      Text(L("自动分析"))
    } footer: {
      Text(L("待办简报仅发送未完成待办的已有摘要、状态与期限。单项自动分析会发送最近 3 封相关邮件的日期、标题及每封最多 1,300 字的摘录。"))
    }
  }
  @ViewBuilder var accounts: some View {
    Section {
      if model.accounts.isEmpty { Text(L("尚未读取到本机账户")).foregroundStyle(.secondary) }
      ForEach(model.accounts, id: \.self) { a in
        TextField(
          String(a.prefix(8)),
          text: Binding(get: { labels[a] ?? "" }, set: { labels[a] = $0.isEmpty ? nil : $0 }),
          prompt: Text(L("输入别名")))
      }
    } header: {
      Text(L("账户别名"))
    } footer: {
      Text(L("别名只在本机显示，账户登录与同步仍由 Apple Mail 管理。"))
    }
  }
  @ViewBuilder var notes: some View {
    Picker(L("记忆类型"), selection: $classification) {
      Text(L("分类记忆")).tag(true)
      Text(L("个人说明")).tag(false)
    }.pickerStyle(.segmented).labelsHidden()
    if classification {
      Section {
        Toggle(
          L("参考我的垃圾邮件纠正记录"),
          isOn: Binding(
            get: { plan.pauseLearning != true }, set: { plan.pauseLearning = !$0 }))
        HStack {
          let samples = plan.junkChoices ?? [:]
          Text(L("已恢复 %@ 封", samples.values.filter { !$0 }.count))
          Spacer()
          Text(L("自动保留 %@ 封", model.learnedInboxCount))
          Spacer()
          Text(L("建议复查 %@ 封", model.suggestionCount))
        }.font(.callout).foregroundStyle(.secondary)
      } footer: {
        Text(L("仅在本机根据发件地址、主题和收信时间归纳。关闭后仍记住单封选择，不再用于判断其他邮件。"))
      }
      Section {
        if model.patterns.isEmpty {
          Label(L("还没有纠正记录"), systemImage: "tray")
          Text(L("在垃圾邮件中点「不是垃圾邮件」，这里会显示你保留的来信类型。")).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        } else {
          ForEach(model.patterns) { pattern in
            PatternRow(pattern: pattern, plan: $plan)
          }
        }
      } header: {
        Text(L("发件人和主题 · %@ 组", model.patterns.count))
      } footer: {
        Text(L("主题里的 # 代表变化的数字。相近主题需要多次一致的纠正。邮箱已判和高风险来信仅提示复查。"))
      }
    } else {
      Section {
        TextEditor(text: $memory).font(.body).scrollContentBackground(.hidden).frame(minHeight: 235)
          .overlay(alignment: .topLeading) {
            if memory.isEmpty {
              Text(L("例如：我习惯用简短的中文回复，英文邮件署名使用全名。")).foregroundStyle(.tertiary).padding(
                .horizontal, 5
              )
              .allowsHitTesting(false)
            }
          }
      } header: {
        Text(L("给邮件助理的背景信息"))
      } footer: {
        Text(L("可记录常用署名、项目背景和写作习惯。只有在提问时勾选「附带工作记忆」，这些内容才会发送给模型。"))
      }
    }
  }
  var proposal: some View {
    VStack(alignment: .leading, spacing: 16) {
      Label(L("用 AI 起草规则"), systemImage: "sparkles").font(.title2.bold())
      TextField(L("例如，跟踪客户合同，3 天后提醒，收到已签署时结束"), text: $descriptionText, axis: .vertical).lineLimit(
        3...6
      ).textFieldStyle(.roundedBorder)
      Text(L("只向已保存的服务发送上面的描述，不附带邮件。")).font(.callout).foregroundStyle(.secondary)
      Text(Assistant.destination).font(.caption)
      HStack {
        Spacer()
        Button(L("取消")) { drafting = false }.keyboardShortcut(.cancelAction)
        Button(L("发送描述并起草")) {
          busy = true
          error = ""
          drafting = false
          Task {
            defer { busy = false }
            do { edit = try await Rule.fromInstruction(descriptionText) } catch {
              self.error = error.localizedDescription
            }
          }
        }.disabled(
          descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !Assistant.configured)
      }
    }.padding(22).frame(width: 460)
  }
  func save() {
    busy = true
    error = ""
    Task {
      defer { busy = false }
      do {
        let defaults = UserDefaults.standard
        let agentChanged = agentAccess != model.agent.access
        if agentChanged { try agentAccess.validate() }
        let changed =
          base != (defaults.string(forKey: "base") ?? "")
          || name != (defaults.string(forKey: "model") ?? "")
        var savedProfile: Data?
        if useSwitch {
          if switchLoaded {
            savedProfile = try JSONEncoder().encode(selection())
          } else {
            savedProfile = defaults.data(forKey: CCSwitch.preference)
          }
        } else if (changed && (!base.isEmpty || !name.isEmpty)) || clear || !secret.isEmpty {
          let endpoint = try Assistant.endpoint(base)
          if clear || !secret.isEmpty {
            _ = try Assistant.key(endpoint.absoluteString, save: clear ? "" : secret)
          }
        }
        if login != (SMAppService.mainApp.status == .enabled) {
          if login {
            try SMAppService.mainApp.register()
          } else {
            try await SMAppService.mainApp.unregister()
          }
        }
        try await model.apply(
          plan, memory: memory, labels: labels, accounts: model.accounts, groups: groups)
        if defaults.bool(forKey: "replyShortcut") != shortcut {
          try model.shortcut.configure(shortcut)
          defaults.set(shortcut, forKey: "replyShortcut")
        }
        defaults.set(try JSONEncoder().encode(style), forKey: WritingStyle.key)
        defaults.set(launchPage, forKey: "launchPage")
        defaults.set(recentCount, forKey: "recentCount")
        defaults.set(autoTasks, forKey: "summarizeNewTasks")
        defaults.set(autoBrief, forKey: "autoTaskBrief")
        if useSwitch {
          defaults.set(savedProfile, forKey: CCSwitch.preference)
        } else {
          defaults.removeObject(forKey: CCSwitch.preference)
          defaults.set(base, forKey: "base")
          defaults.set(name, forKey: "model")
        }
        defaults.set(try JSONEncoder().encode(reminders), forKey: ReminderPreferences.key)
        let languageChanged = languageChoice != Interface.shared.choice
        if languageChanged { Interface.shared.select(languageChoice) }
        if reminders != model.reminderPreferences || languageChanged {
          model.reminderPreferences = reminders
          model.applyReminders()
        }
        if agentChanged {
          let data = try JSONEncoder().encode(agentAccess)
          try model.agent.connect(model, access: agentAccess)
          defaults.set(data, forKey: AgentAccess.key)
        }
        model.updates.setEnabled(automaticUpdates)
        model.refreshBrief()
        dismiss()
      } catch { self.error = error.localizedDescription }
    }
  }
}

struct JunkPattern: Decodable, Identifiable {
  let sender, template: String
  let keys: [String]
  let specific: Bool
  var id: String { sender + ":" + template }
  func summary(_ plan: TrackingConfig) -> String {
    let active = keys.filter { plan.excludedSamples?.contains($0) != true }
    let restored = active.filter { plan.junkChoices?[$0] == false }.count
    if active.isEmpty { return L("已停用全部样本") }
    if plan.pauseLearning == true { return L("已暂停学习") }
    if !specific { return L("主题信息不足，仅记住单封选择") }
    if restored == 0 { return L("已标记垃圾，阻止同类自动放行") }
    if restored != active.count { return L("纠正记录有分歧，不自动放行") }
    return L("恢复过 %@ 封 · 优先保留同类来信", restored)
  }
}
private struct PatternRow: View {
  let pattern: JunkPattern
  @Binding var plan: TrackingConfig
  var body: some View {
    DisclosureGroup {
      ForEach(pattern.keys, id: \.self) { key in
        let parts = key.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3, let t = Double(parts[0]) {
          VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: parts[2].isEmpty ? L("（无主题）") : String(parts[2])).font(.callout)
              .textSelection(.enabled)
            HStack {
              Text(plan.junkChoices?[key] == false ? L("已恢复") : L("已标垃圾"))
              Text(
                Date(timeIntervalSince1970: t).uiDate(date: .abbreviated, time: .shortened)
                  + L(" 收到"))
              Spacer()
              Toggle(
                L("用于学习"),
                isOn: Binding(
                  get: { plan.excludedSamples?.contains(key) != true },
                  set: { flag in
                    var disabled = plan.excludedSamples ?? []
                    if flag { disabled.remove(key) } else { disabled.insert(key) }
                    plan.excludedSamples = disabled
                  })
              ).controlSize(.small).fixedSize()
            }.foregroundStyle(.secondary).font(.caption)
          }.padding(.vertical, 4)
        }
      }
    } label: {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: pattern.sender.isEmpty ? L("未知发件人") : pattern.sender).font(
          .body.weight(.medium)
        ).lineLimit(1).truncationMode(.middle)
        Text(verbatim: pattern.template.isEmpty ? L("（无主题）") : pattern.template).font(.callout)
          .lineLimit(2)
        Text(pattern.summary(plan)).font(.caption).foregroundStyle(.secondary)
      }.padding(.vertical, 3)
    }
  }
}
