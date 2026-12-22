import SwiftUI

// A self-contained example. No Mail access, preferences, network or persistence.
struct ExampleThread {
  let rule: Rule
  let symbol: String
  let title: String
  let topics: [String]
  let actions: [String]
  static var examples: [ExampleThread] {
    let templates = Rule.examples
    return [
      ExampleThread(
        rule: templates[1], symbol: "doc.text", title: L("设计服务合同 · 2048"),
        topics: [L("合同 2048 · 请确认最终版本"), L("合同 2048 · 已提交，待审批"), L("合同 2048 · 双方已签署")],
        actions: [L("核对付款日期，周五前确认版本"), L("等法务审批，三天后跟进"), L("双方已签署，可归档")]),
      ExampleThread(
        rule: templates[0], symbol: "bubble.left.and.bubble.right", title: L("导出功能异常 · 工单 107"),
        topics: [L("工单 107 · 请提供复现步骤"), L("工单 107 · 工程团队处理中"), L("工单 107 · 问题已解决")],
        actions: [L("补充系统版本和复现步骤"), L("等工程团队反馈，两天后跟进"), L("客户已确认修复")]),
      ExampleThread(
        rule: templates[4], symbol: "receipt", title: L("上海出差 · 报销申请"),
        topics: [L("出差报销 · 请补交电子发票"), L("出差报销 · 财务审核中"), L("出差报销 · 已打款")],
        actions: [L("补交酒店的电子发票"), L("等财务审核，五天后跟进"), L("报销款已打入账户")]),
    ]
  }
  func item(through index: Int) -> Item {
    let rows = (0...index).reversed().map { n in
      Event(
        id: "sample-\(n)", original: "", sender: "team@example.org", subject: topics[n],
        received: Int(Date().timeIntervalSince1970) - (2 - n) * 86400,
        key: "rule:\(rule.id):sample", stage: ["todo", "waiting", "closed"][n],
        due: "", evidence: "", excerpt: actions[n], flagged: false)
    }
    return Item(events: rows, decision: nil)
  }
}

// A group shows independent conversations. The other examples step through a single conversation.
struct ExampleCase {
  let name: String
  let stage: Stage
  let next: String
  let timing: String
  let history: [String]
  var label: String { stage == .review ? L("审稿中") : stage.label }
}

enum ExampleScene {
  case jobs, research
  case thread(ExampleThread)

  static var scenes: [Self] { [.jobs, .research] + ExampleThread.examples.map(Self.thread) }
  var name: String {
    switch self {
    case .jobs: L("找工作")
    case .research: L("做研究")
    case .thread(let t): t.rule.name == L("合同与审批") ? L("接项目") : t.rule.name
    }
  }
  var icon: String {
    switch self {
    case .jobs: "briefcase"
    case .research: "book"
    case .thread(let t): t.symbol
    }
  }
  var title: String {
    switch self {
    case .jobs: L("投了三家公司，今天该回哪一家？")
    case .research: L("三篇稿件，哪篇先交审？")
    case .thread: L("三封邮件，一件事。")
    }
  }
  var subtitle: String {
    switch self {
    case .jobs: L("把申请回执、面试邀请和结果放回各自的求职进程，分清哪些要回、哪些要等。")
    case .research: L("每篇论文独立跟进。回应邀请和提交审稿意见，各有自己的期限。")
    case .thread: L("把 Apple Mail 里的往来按事项整理，知道该做什么、在等谁、何时跟进。")
    }
  }
  var groupName: String {
    switch self {
    case .jobs: L("求职与面试")
    case .research: L("论文审稿")
    case .thread(let t): t.rule.name
    }
  }
  var cases: [ExampleCase] {
    switch self {
    case .jobs:
      [
        ExampleCase(
          name: L("澄屿科技 · 算法工程师"), stage: .todo, next: L("回复招聘团队，确认周四的面试时间"), timing: L("今天回复"),
          history: [L("已收到申请"), L("初筛通过"), L("面试邀请 · 请选择时间")]),
        ExampleCase(
          name: L("青禾数据 · 数据分析师"), stage: .waiting, next: L("等面试反馈，周五还没消息就跟进"), timing: L("周五跟进"),
          history: [L("面试邀请"), L("面试已完成 · 等待反馈")]),
        ExampleCase(
          name: L("远岚设计 · 产品经理"), stage: .closed, next: L("招聘团队已通知本次申请不再推进"), timing: L("无需跟进"),
          history: [L("投递成功"), L("申请结果 · 本次不再推进")]),
      ]
    case .research:
      [
        ExampleCase(
          name: L("JML-D-26-01348 · 初审"), stage: .review, next: L("提交时序预测论文的审稿意见"),
          timing: L("明天交审"),
          history: [L("收到邀请"), L("确认接受"), L("审稿期限提醒")]),
        ExampleCase(
          name: L("CSS-D-26-00215 · 初审"), stage: .invite, next: L("决定是否接受图学习论文的审稿邀请"),
          timing: L("周五前回应 · 接受后 14 天交审"), history: [L("审稿邀请"), L("回应期限提醒")]),
        ExampleCase(
          name: L("SIP-D-26-00813R1 · 返修"), stage: .closed, next: L("期刊已确认收到本轮审稿意见"),
          timing: L("已提交"),
          history: [L("返修邀请"), L("确认接受"), L("收到交审回执")]),
      ]
    case .thread: []
    }
  }
  var initialHistory: History {
    let rule: Rule
    switch self {
    case .research: return History(tracking: TrackingConfig(reviews: true), smartGroups: [.reviews])
    case .jobs: rule = Rule.examples[2]
    case .thread(let t): rule = t.rule
    }
    return History(
      tracking: TrackingConfig(rules: [rule]),
      smartGroups: [SmartGroup(name: rule.name, source: rule.id)])
  }
}

private struct ExampleGroup: View {
  let scene: ExampleScene
  @State private var index = 0
  var body: some View {
    let records = scene.cases
    let selected = records[index]
    HStack(alignment: .top, spacing: 18) {
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Label(scene.groupName, systemImage: "square.stack").font(.headline)
          Spacer()
          Text(L("智能事件组")).font(.caption).foregroundStyle(.secondary)
        }
        ForEach(records.indices, id: \.self) { i in
          let record = records[i]
          Button {
            index = i
          } label: {
            HStack(spacing: 7) {
              Text(record.name).fontWeight(i == index ? .semibold : .regular).lineLimit(1)
                .truncationMode(.middle)
              Spacer(minLength: 3)
              Text(record.label).font(.callout.weight(.medium)).foregroundStyle(record.stage.color)
                .fixedSize()
              Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }.padding(10).background(
              i == index ? Color.accentColor.opacity(0.12) : .clear,
              in: RoundedRectangle(cornerRadius: 8)
            ).contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      }.frame(maxWidth: .infinity)
      Divider()
      VStack(alignment: .leading, spacing: 10) {
        Label(selected.timing, systemImage: selected.stage.icon).foregroundStyle(
          selected.stage.color
        ).font(.headline)
        Text(selected.next).font(.system(size: 16, weight: .semibold)).fixedSize(
          horizontal: false, vertical: true)
        Divider()
        ForEach(selected.history.indices, id: \.self) { n in
          HStack(spacing: 7) {
            Image(systemName: "envelope").font(.caption)
            Text(selected.history[n]).font(.callout).lineLimit(1)
          }.foregroundStyle(n == selected.history.count - 1 ? Color.primary : Color.secondary)
        }
      }.padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.background, in: RoundedRectangle(cornerRadius: 12))
    }.padding(18).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 15))
  }
}

struct Welcome: View {
  var connect: ((ExampleScene?) -> Void)?
  var close: (() -> Void)?
  @State private var sample = 0
  @State private var step = 1
  private var scene: ExampleScene { ExampleScene.scenes[sample] }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        HStack(spacing: 12) {
          Image(nsImage: NSApplication.shared.applicationIconImage).resizable().frame(
            width: 56, height: 56)
          VStack(alignment: .leading, spacing: 2) {
            Text("ThreadAhead").font(.title2.bold())
            Text("Your inbox remembers what matters.").foregroundStyle(.secondary)
          }
          Spacer()
          if close == nil {
            Picker(
              L("界面语言"),
              selection: Binding(
                get: { Interface.shared.choice },
                set: { choice in
                  if connect != nil {
                    Interface.shared.select(choice)
                  } else {
                    Interface.shared.choice = choice
                  }
                })
            ) { ForEach(InterfaceLanguage.allCases, id: \.self) { v in Text(v.label).tag(v) } }
            .labelsHidden().fixedSize().help(L("界面语言"))
          } else {
            Label(L("本地示例"), systemImage: "lock").font(.callout).foregroundStyle(.secondary)
          }
          if let close { Button(L("关闭"), action: close).keyboardShortcut(.cancelAction) }
        }
        VStack(alignment: .leading, spacing: 7) {
          Text(scene.title).font(.system(size: Interface.shared.english ? 28 : 32, weight: .bold))
            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
          Text(scene.subtitle).foregroundStyle(.secondary)
        }
        HStack(spacing: 8) {
          ForEach(ExampleScene.scenes.indices, id: \.self) { i in
            let scenario = ExampleScene.scenes[i]
            Button {
              sample = i
              step = 1
            } label: {
              Label(scenario.name, systemImage: scenario.icon).font(.callout.weight(.medium))
                .padding(.horizontal, Interface.shared.english ? 10 : 13).padding(.vertical, 7)
                .foregroundStyle(i == sample ? Color.accentColor : Color.secondary)
                .background(
                  i == sample ? Color.accentColor.opacity(0.13) : Color.clear, in: Capsule()
                )
                .contentShape(Capsule())
            }.buttonStyle(.plain)
          }
        }
        if case .thread(let example) = scene {
          HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 7) {
              HStack {
                Text(L("邮件进展")).font(.headline)
                Spacer()
                Text(L("点选一封查看变化")).font(.caption).foregroundStyle(.secondary)
              }
              ForEach(example.topics.indices, id: \.self) { i in
                Button {
                  step = i
                } label: {
                  HStack(spacing: 9) {
                    Image(systemName: i == step ? "envelope.open.fill" : "envelope")
                      .foregroundStyle(
                        i == step ? Color.accentColor : Color.secondary)
                    Text(example.topics[i]).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer()
                    if i == step {
                      Image(systemName: "chevron.right").font(.caption).foregroundStyle(
                        Color.accentColor)
                    }
                  }.padding(11).background(
                    i == step ? Color.accentColor.opacity(0.1) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                  ).contentShape(Rectangle())
                }.buttonStyle(.plain)
              }
            }.frame(maxWidth: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 13) {
              let item = example.item(through: step)
              HStack {
                Label(item.stage.label, systemImage: item.stage.icon).foregroundStyle(
                  item.stage.color
                ).font(.headline)
                Spacer()
                Text(L("相关邮件 %@ 封", item.events.count)).font(.caption).foregroundStyle(.secondary)
              }
              Text(example.title).font(.title3.bold())
              Text(item.event.excerpt).font(.body)
              Spacer(minLength: 8)
              Label(example.rule.name, systemImage: "square.stack").foregroundStyle(.secondary)
                .font(
                  .callout)
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
              .background(.background, in: RoundedRectangle(cornerRadius: 12))
          }.padding(18).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 15))
        } else {
          ExampleGroup(scene: scene).id(sample)
        }
        if let connect {
          VStack(alignment: .leading, spacing: 8) {
            Text(L("连接后将只读扫描本机 Mail，首次使用需授予完全磁盘访问权限。AI 默认关闭。")).font(.callout).foregroundStyle(
              .secondary)
            HStack {
              Button(L("权限设置")) { MailAccess.openSettings() }
              Spacer()
              Button(L("仅用通用追踪")) { connect(nil) }
              Button(L("连接并追踪「%@」", scene.groupName)) { connect(scene) }.buttonStyle(
                .borderedProminent)
            }.controlSize(.large)
          }
        } else {
          HStack {
            Label(L("示例使用虚构邮件"), systemImage: "tray")
            Spacer()
            Label(L("无需邮箱权限"), systemImage: "lock.shield")
            Spacer()
            Label(L("无需 AI 服务"), systemImage: "bolt.horizontal")
          }.foregroundStyle(.secondary).font(.callout)
        }
      }.padding(34).frame(maxWidth: 850, alignment: .leading)
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(
      Color(nsColor: .windowBackgroundColor)
    )
    .frame(minWidth: Interface.shared.english ? 835 : 735, minHeight: 550)
  }
}

enum MailAccess {
  static func openSettings() {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
  }
  static func showApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
}
