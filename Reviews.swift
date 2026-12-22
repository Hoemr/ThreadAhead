import SwiftUI

struct ReviewInfo: Codable, Hashable {
  let title: String
  let proposed: String
  let days: Int?
  let outcome: ReviewOutcome?
}

enum ReviewOutcome: String, Codable {
  case submitted, declined, cancelled
  var label: String {
    switch self {
    case .submitted: L("已提交")
    case .declined: L("已拒绝")
    case .cancelled: L("已撤销")
    }
  }
}

// This is a projection of the existing per-manuscript record. No group-level decision.
struct ReviewPaper {
  let base, title, replyDue, reportDue: String
  let interval: Int?
  let outcome: ReviewOutcome?
  init?(events: [Event], chosen: Decision?) {
    let e = events[0]
    guard e.source == "review" else { return nil }
    let names = events.compactMap { $0.reviewInfo?.title }.filter { !$0.isEmpty }
    guard !e.number.isEmpty || e.key.hasPrefix("title:") || !names.isEmpty else { return nil }
    base =
      e.number.isEmpty
      ? e.group
      : e.number.replacingOccurrences(
        of: #"(?<=\d)[.-]?R\d{1,2}$"#, with: "", options: .regularExpression)
    title = names.first ?? (e.number.isEmpty ? e.subject : e.number)
    let invitation = events.first { $0.stage == "invite" }
    if let chosen, chosen.stage == .invite {
      replyDue = chosen.due
    } else {
      replyDue = invitation?.due ?? ""
    }
    let confirmed = events.first { $0.stage == "review" && !$0.due.isEmpty }?.due
    let proposed = events.compactMap { $0.reviewInfo?.proposed }.first { !$0.isEmpty }
    if let chosen, chosen.stage == .review {
      reportDue = chosen.due
    } else {
      reportDue = chosen?.reportDue ?? confirmed ?? proposed ?? ""
    }
    interval = invitation?.reviewInfo?.days
    outcome = chosen == nil ? e.reviewInfo?.outcome : chosen?.outcome
  }
  func dateLine(stage: Stage) -> String {
    let report =
      stage == .invite && !reportDue.isEmpty ? L("接受后交审 ") + reportLabel : L("交审 ") + reportLabel
    if stage == .invite {
      return L("回应 ") + (replyDue.isEmpty ? L("未注明") : replyDue) + "  ·  " + report
    }
    if stage.finished && reportDue.isEmpty { return "" }
    return report
  }
  var reportLabel: String {
    if !reportDue.isEmpty { return reportDue }
    if let interval { return L("接受后 %@ 天", interval) }
    return L("未注明")
  }
}

extension Item {
  var reviewLabel: String {
    if stage == .closed { return paper?.outcome?.label ?? L("已结束") }
    if paper != nil && stage == .review { return L("审稿中") }
    return stage.label
  }

  func reviewDecision(_ status: Stage, outcome: ReviewOutcome? = nil) -> Decision {
    let activeDate =
      status == .invite ? paper?.replyDue : status == .review ? paper?.reportDue : nil
    return Decision(
      anchor: event.id, stage: status, due: activeDate ?? "", note: decision?.note ?? "",
      outcome: outcome, reportDue: status == .review ? nil : paper?.reportDue)
  }
}

struct ReviewStatusMenu: View {
  let item: Item
  let model: Model
  var body: some View {
    Menu {
      Section(L("仅更新本机记录")) {
        Button(L("待回应")) { model.change(item, item.reviewDecision(.invite)) }
        Button(L("已接受 · 审稿中")) { model.change(item, item.reviewDecision(.review)) }
        Button(L("已提交审稿意见")) {
          model.change(item, item.reviewDecision(.closed, outcome: .submitted))
        }
        Button(L("已拒绝邀请")) { model.change(item, item.reviewDecision(.closed, outcome: .declined)) }
        Button(L("已结束")) { model.change(item, item.reviewDecision(.closed)) }
      }
      Button(L("编辑期限与备注…")) { model.editing = item }
      if item.decision != nil { Button(L("恢复自动判断")) { model.change(item, nil) } }
    } label: {
      Text(item.reviewLabel).font(.callout.weight(.medium)).foregroundStyle(item.stage.color)
    }.menuStyle(.borderlessButton).fixedSize().help(L("修改这一轮的本地状态或截止日期"))
  }
}
