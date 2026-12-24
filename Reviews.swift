import SwiftUI

struct ReviewInfo: Codable, Hashable {
  let title: String
  let proposed: String
  let days: Int?
  var acceptance: Bool? = nil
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
  init?(events: [Event], decision: Decision?) {
    let e = events[0]
    guard e.source == "review" else { return nil }
    // A new invitation may reuse a title from a completed round.
    let end = events.dropFirst().firstIndex { $0.stage == "closed" } ?? events.endIndex
    let round = events[..<end]
    let chosen = decision.flatMap { $0.anchor == e.id ? $0 : nil }
    let names = round.compactMap { $0.reviewInfo?.title }.filter { !$0.isEmpty }
    interval =
      round.first { $0.stage == "invite" && $0.reviewInfo?.days != nil }?.reviewInfo?.days
      ?? round.first { $0.reviewInfo?.acceptance == true }?.reviewInfo?.days
    guard !e.number.isEmpty || e.key.hasPrefix("title:") || !names.isEmpty || interval != nil else {
      return nil
    }
    base =
      e.number.isEmpty
      ? e.group
      : e.number.replacingOccurrences(
        of: #"(?<=\d)[.-]?R\d{1,2}$"#, with: "", options: .regularExpression)
    title = names.first ?? (e.number.isEmpty ? e.subject : e.number)
    let invitation = round.first { $0.stage == "invite" }
    if let chosen, chosen.stage == .invite {
      replyDue = chosen.due
    } else {
      replyDue = invitation?.due ?? ""
    }
    let confirmed = round.first { $0.stage == "review" && !$0.due.isEmpty }?.due
    let proposed = round.compactMap { $0.reviewInfo?.proposed }.first { !$0.isEmpty }
    let receipt = round.last { $0.reviewInfo?.acceptance == true }
    if let chosen, chosen.stage == .review {
      reportDue = chosen.due
    } else if let saved = chosen?.reportDue {
      reportDue = saved
    } else if let confirmed {
      reportDue = confirmed
    } else if e.stage == "review", let decision, decision.stage == .review,
      round.contains(where: { $0.id == decision.anchor })
    {
      reportDue = decision.due
    } else if let proposed {
      reportDue = proposed
    } else if let receipt, e.stage == "review" {
      reportDue = Self.relativeDue(from: receipt.date, days: interval)
    } else {
      reportDue = ""
    }
    outcome = chosen == nil ? e.reviewInfo?.outcome : chosen?.outcome
  }
  private static func relativeDue(from date: Date, days: Int?) -> String {
    guard let days, days > 0,
      let due = Calendar.current.date(byAdding: .day, value: days, to: date)
    else { return "" }
    return dayFormat.string(from: due)
  }

  func dueOnAcceptance(_ date: Date) -> String {
    reportDue.isEmpty ? Self.relativeDue(from: date, days: interval) : reportDue
  }

  func dateLine(stage: Stage) -> String {
    var dates: [String] = []
    if stage == .invite && !replyDue.isEmpty { dates.append(L("回应截止 %@", replyDue)) }
    if !reportDue.isEmpty {
      dates.append(L("交审截止 %@", reportDue))
    } else if !stage.finished, let interval {
      dates.append(L("接审后 %@ 天交审", interval))
    }
    return dates.joined(separator: "  ·  ")
  }
}

extension Item {
  var reviewLabel: String {
    if stage == .closed { return paper?.outcome?.label ?? L("已结束") }
    if paper != nil && stage == .review { return L("审稿中") }
    return stage.label
  }

  func reviewDecision(_ status: Stage, outcome: ReviewOutcome? = nil, acceptedOn: Date = Date())
    -> Decision
  {
    let activeDate: String?
    switch status {
    case .invite: activeDate = paper?.replyDue
    case .review:
      activeDate = stage == .review ? paper?.reportDue : paper?.dueOnAcceptance(acceptedOn)
    default: activeDate = nil
    }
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
