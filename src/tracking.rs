use super::*;
use serde::Deserialize;

#[derive(Deserialize)]
pub struct Plan {
    #[serde(default)]
    pub junk: HashMap<String, bool>,
    #[serde(default)]
    pub pause_learning: bool,
    #[serde(default)]
    pub excluded_samples: std::collections::HashSet<String>,
    pub general: bool,
    pub reviews: bool,
    pub papers: bool,
    pub threads: Vec<String>,
    pub rules: Vec<Rule>,
}
#[derive(Deserialize, Clone)]
pub struct Rule {
    pub id: String,
    pub senders: Vec<String>,
    pub include: Vec<String>,
    pub exclude: Vec<String>,
    pub finish: Vec<String>,
    pub waiting: Vec<String>,
    pub scope: String,
    pub grouping: String,
    pub stage: String,
    pub days: i64,
    pub all: bool,
}

fn any(words: &[String], text: &str) -> bool {
    words.iter().any(|w| !w.is_empty() && text.contains(w))
}
impl Rule {
    pub fn from(&self, sender: &str) -> bool {
        self.senders.is_empty()
            || self.senders.iter().any(|s| {
                if s.starts_with('@') {
                    sender.ends_with(s)
                } else {
                    sender == s
                }
            })
    }
    pub fn classify(&self, subject: &str, body: &str, known: bool) -> Option<&str> {
        if self.include.is_empty() && self.senders.is_empty() {
            return None;
        }
        let text = if self.scope == "subject" {
            subject.to_lowercase()
        } else {
            format!("{subject}\n{body}").to_lowercase()
        };
        if any(&self.exclude, &text) {
            return None;
        }
        let matches = self.include.is_empty()
            || if self.all {
                self.include.iter().all(|w| text.contains(w))
            } else {
                any(&self.include, &text)
            };
        if !matches && !known {
            return None;
        }
        if any(&self.finish, &text) {
            return Some("closed");
        }
        if any(&self.waiting, &text) {
            return Some("waiting");
        }
        if matches { Some(&self.stage) } else { None }
    }
    pub fn key(&self, thread: &str, sender: &str, subject: &str, id: &str) -> String {
        let token = match self.grouping.as_str() {
            "sender" if !sender.is_empty() => sender.to_owned(),
            "single" => id.to_owned(),
            "number" => reference(subject).unwrap_or_else(|| thread.to_owned()),
            _ => thread.to_owned(),
        };
        format!("rule:{}:{token}", self.id)
    }
    pub fn new_event(
        &self,
        source: &Event,
        thread: &str,
        body: &str,
        known: &mut std::collections::HashSet<String>,
    ) -> Option<Event> {
        if !self.from(&source.sender) {
            return None;
        }
        let key = self.key(thread, &source.sender, &source.subject, &source.id);
        let stage = self.classify(&source.subject, body, known.contains(&key))?;
        known.insert(key.clone());
        let mut e = source.clone();
        e.id = format!("rule:{}:{}", self.id, e.id);
        e.key = key;
        e.stage = stage.into();
        if stage != "closed" {
            (e.due, e.evidence) = when(&e.subject, body, e.received);
            if e.due.is_empty() && self.days > 0 {
                e.due = (Local.timestamp_opt(e.received, 0).single()?.date_naive()
                    + chrono::Duration::days(self.days))
                .to_string();
                e.evidence = format!("规则设置 · 收信后 {} 天跟进", self.days);
            }
        }
        Some(e)
    }
}
fn reference(subject: &str) -> Option<String> {
    let rx = re!(
        r"(?i)(?:\b(?:order|invoice|ticket|case|project|request|ref|po|issue|task|shipment|booking)|订单|工单|合同|发票|申请|编号|单号|项目)(?:\s*(?:number|no\.?|id|号|编号))?\s*[:：#-]?\s*([a-z]{0,10}[-_]?\d{3,}[a-z0-9_-]*)\b|(?:#|\b)([a-z]{2,10}-\d{2,}|#?\d{5,})\b"
    );
    rx.captures(subject)
        .and_then(|c| c.get(1).or(c.get(2)))
        .map(|x| x.as_str().to_uppercase())
}

pub fn noise(text: &str) -> bool {
    re!(r"(?i)unsubscribe|取消订阅|退订|call for papers|征稿|special issue|one.time (?:code|password)|verification code|用量查询指南|使用手册|cancel your subscription|验证码|登录提醒|自动回复|out of office|newsletter|每日简报|促销|限时优惠|click to claim|new sign-in|security alert|on a paper you are reviewing|to your (?:submitted )?paper number|view (?:this|the) (?:discussion|comment)|^.{0,55} -> .{0,32} in .{0,30}@|please (?:do not|don.t) reply|邀请.{0,10}投稿|特刊征集").is_match(text)
}
pub fn own_text(body: &str) -> &str {
    let delimiter = re!(
        r"(?im)^(?:>|\s*-{2,}\s*(?:original message|forwarded message|原始邮件)|On .{1,220} wrote:|在.{0,140}写道[：:]|发件人[:：]|From: .{0,100}\n(?:Sent:|Date:))"
    );
    delimiter.split(body).next().unwrap_or_default()
}
// Only applied to a reply in a conversation in which the user has sent mail.
pub fn reply_hint(body: &str, who: &str) -> Option<String> {
    let text = own_text(body);
    if noise(text)
        || re!(r"(?i)no (?:need to reply|response required)|无需回复|不必回复").is_match(text)
    {
        return None;
    }
    let questions=re!(r"(?i)(?:\b(?:do you|did you|would you|could you|are you|can we|shall we|is that|is this|is the|how about|what (?:are|is|do|would)|when (?:are|can|would)|if I understand|any thoughts)\b[^?！。\n]{0,240}\?|(?:,\s*right|your thoughts)\?|(?:你|您|咱们|我们|能否|是否|可否|要不要|方便|可以|怎么看|如何)[^?？。\n]{0,120}[?？])").is_match(text);
    let meet=re!(r"(?i)(?:would be (?:nice|great|good|helpful)|would (?:love|like)|could we|can we|let.s|shall we|are you available|would you be (?:free|available)|how about).{0,65}\b(?:call|meet|meeting|chat|discuss|zoom)\b|(?:约个?|找个|安排|要不要|方便).{0,20}(?:开会|讨论|聊聊|碰面|通话|会议)").is_match(text);
    let invite=re!(r"(?i)(?:feel free to|please|could you|can you|would you).{0,20}(?:add|invite|include) me\b|(?:可以|麻烦|请).{0,15}(?:拉我|加我|邀请我|把我加)").is_match(text);
    if !questions && !meet && !invite {
        return None;
    }
    let mut actions = Vec::new();
    if questions {
        actions.push("回应提问")
    }
    if meet {
        actions.push("约时间讨论")
    }
    if invite {
        actions.push("确认协作邀请")
    }
    Some(format!("回复 {}：{}", who.trim(), actions.join("、")))
}
pub fn general(subject: &str, preview: &str, incoming: bool, follow: bool) -> Option<&'static str> {
    let head = own_text(preview);
    let head = head.chars().take(650).collect::<String>();
    let text = format!("{subject}\n{head}");
    if noise(&text)
        && !re!(r"(?i)^(?:action required|invoice .{0,30}due|payment due|付款提醒|待审批|面试邀请)")
            .is_match(subject)
    {
        return None;
    }
    if incoming
        && (re!(
            r"(?i)\btask\b.{0,180}\b(?:allocated for|assigned to you)\b|新任务已分配|分配给您的任务"
        )
        .is_match(subject)
            || re!(r"(?i)\btask name\b.{1,150}\btask description\b.{1,450}\brequired\s+yes\b")
                .is_match(&head))
    {
        return Some(
            if re!(r"(?i)\bstatus\s+(?:completed|cancelled|canceled|closed)\b").is_match(&head) {
                "closed"
            } else {
                "todo"
            },
        );
    }
    let ask=re!(r"(?i)\b(?:could|can|would) you (?:please )?(?:send|confirm|share|provide|review|approve|check|sign|return|update|reply|let me know|help)|\bplease (?:respond|confirm|approve|reply|sign|provide|complete|send|submit|pay|return|share|upload|schedule|choose a time|check .{2,70} and update|review and sign)\b|请(?:您|你|务必|尽快|协助)?(?:(?:于|在).{1,22}前)?(?:回复|确认|审批|审核|签署|签字|处理|反馈|提供|发送|提交|上传|补充|安排|缴费|付款)|麻烦(?:您|你)?.{0,10}(?:发给|确认|回复|提供|处理|提交)|(?:回复|提交|报名|缴费)截止").is_match(&text);
    let promise=re!(r"(?i)\b(?:i|we)(?: will|.ll) (?:send|provide|share|submit|prepare|deliver|confirm|review|check|follow up|reply|respond|get back to you)|我(?:们)?(?:将|会|承诺|明天|今天|后天).{0,18}(?:发给|发送|提交|反馈|提供|回复|交付|确认|处理)").is_match(&head);
    if !incoming {
        if promise {
            return Some("todo");
        }
        return (ask || follow).then_some("waiting");
    }
    if re!(r"(?i)^(?:re:\s*)?(?:(?:ticket|case|request|issue|payment|order|application|invoice|contract|approval|task)\b.{0,46}\b(?:resolved|closed|approved|paid|completed|delivered|cancelled)|(?:审批|工单|申请|订单|合同|付款|报销).{0,24}(?:已通过|已完成|已解决|已关闭|已签收|已取消|已支付|已批准|已办结)|(?:payment|approval) (?:confirmed|received)|no (?:further )?action (?:is )?(?:needed|required))").is_match(subject){return Some("closed")}
    if re!(r"(?i)^(?:re:\s*)?(?:action (?:required|needed)|response required|signature requested|please review and (?:sign|approve)|approval (?:needed|required|request)|payment (?:due|reminder)|invoice .{0,24}(?:due|overdue)|deadline (?:notice|reminder)|interview invitation|meeting invitation|reminder: .{0,28}(?:due|deadline)|待审批|待签署|待处理|审批请求|面试邀请|会议邀请|缴费提醒|付款提醒|到期提醒|截止提醒|邀请您参加)").is_match(subject)||ask{return Some("todo")}
    if promise || re!(r"(?i)^(?:(?:your )?(?:application|request|ticket|case|order|claim).{0,35}(?:received|pending|under review|in progress|submitted|opened)|(?:申请|报销|订单|工单).{0,20}(?:已受理|审核中|待审批|已提交))").is_match(subject){return Some("waiting")}
    if re!(r"(?i)no (?:need to reply|response required)|无需回复|不必回复").is_match(&head)
        || re!(r"(?i)^(?:thanks(?: a lot)?|thank you(?: very much)?|got it|noted|收到|好的|谢谢|没问题)[!！。.,，\s]*$").is_match(head.trim()) {
        return None;
    }
    follow.then_some("todo")
}
pub fn when(subject: &str, body: &str, received: i64) -> (String, String) {
    let due = super::inbox::task_date("todo", subject, body, received);
    if !due.0.is_empty() {
        return due;
    }
    let Some(base) = Local
        .timestamp_opt(received, 0)
        .single()
        .map(|d| d.date_naive())
    else {
        return Default::default();
    };
    let text = format!("{subject}. {}", body.chars().take(1200).collect::<String>());
    let Some(m)=re!(r"(?i)(?:by |before |due |deadline:?\s*|请于|请在|最晚|截止(?:至|日期)?[：:]?|于|我(?:们)?(?:会|将)?|请)(?:today|tomorrow|今天|今日|明天|明日|后天|\d{1,2}月\d{1,2}日)|(?:send|submit|pay|reply|deliver)(?: [a-z]+){0,5} tomorrow|(?:within |请在|请于)\d{1,2}\s*(?:calendar days|days|天内)").find(&text) else{return Default::default()};
    let phrase = m.as_str().to_lowercase();
    let due = if let Some(c) = re!(r"(\d{1,2})月(\d{1,2})日").captures(&phrase) {
        use chrono::Datelike;
        let month = c[1].parse().unwrap_or(0);
        let day = c[2].parse().unwrap_or(0);
        let year = base.year() + i32::from(month == 1 && base.month() == 12);
        NaiveDate::from_ymd_opt(year, month, day)
    } else {
        let days =
            if phrase.contains("tomorrow") || phrase.contains("明天") || phrase.contains("明日")
            {
                1
            } else if phrase.contains("后天") {
                2
            } else {
                re!(r"\d+")
                    .find(&phrase)
                    .and_then(|n| n.as_str().parse().ok())
                    .unwrap_or(0)
            };
        base.checked_add_signed(chrono::Duration::days(days))
    };
    due.map(|d| (d.to_string(), format!("按收件日推算 · {}", m.as_str())))
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;
    fn rule() -> Rule {
        serde_json::from_str(r#"{"id":"qa","senders":["@example.org"],"include":["ticket","bug"],"waiting":["pending"],"finish":["resolved"],"exclude":["test"],"scope":"subject","grouping":"number","stage":"todo","all":false,"days":3}"#).unwrap()
    }
    fn event(s: &str) -> Event {
        Event {
            id: "mail".into(),
            original: "mail".into(),
            sender: "ops@example.org".into(),
            subject: s.into(),
            received: Local
                .with_ymd_and_hms(2026, 12, 30, 10, 0, 0)
                .unwrap()
                .timestamp(),
            key: String::new(),
            stage: String::new(),
            due: String::new(),
            evidence: String::new(),
            excerpt: String::new(),
            flagged: false,
            reply_hint: None,
            review_info: None,
        }
    }
    #[test]
    fn requests() {
        assert_eq!(general("Reply", "我明天发给你", false, false), Some("todo"));
        assert_eq!(
            general("Reply", "我明天发给你", true, false),
            Some("waiting")
        );
        assert_eq!(
            general(
                "Reply",
                "Thanks\nOn Thu, Alice wrote:\nPlease confirm",
                true,
                false
            ),
            None
        );
        assert_eq!(
            general("签署合同", "请于明天前确认", true, false),
            Some("todo")
        );
        assert_eq!(
            general("Quote", "Can you send a quote?", false, false),
            Some("waiting")
        );
        assert_eq!(
            general("Delivery", "I will send the report tomorrow.", false, false),
            Some("todo")
        );
        assert_eq!(
            general("Delivery", "I will send the report tomorrow.", true, false),
            Some("waiting")
        );
        assert_eq!(
            general(
                "Invoice 177 reminder",
                "Please pay by December 31, 2026",
                true,
                false
            ),
            Some("todo")
        );
        assert_eq!(general("工单 #4321 已解决", "", true, true), Some("closed"));
        assert_eq!(
            general("Interview invitation", "", true, false),
            Some("todo")
        );
        assert_eq!(
            general("Please confirm", "优惠 取消订阅", true, false),
            None
        );
        assert_eq!(general("验证码", "请确认", true, false), None);
    }
    #[test]
    fn collaborative_replies() {
        let text = format!(
            "{} Is that what you had in mind? Feel free to add me when the draft is ready. It would be nice to have a meeting soon.",
            "Progress went well. ".repeat(45)
        );
        let hint = reply_hint(&text, "Alex Example").unwrap();
        for marker in ["Alex Example", "提问", "协作", "讨论"] {
            assert!(hint.contains(marker))
        }
        assert!(reply_hint("我们约个时间讨论一下，可以吗？", "小林").is_some());
        assert!(reply_hint("Thanks for the update. Have a great week!", "Alex").is_none());
        assert!(
            reply_hint(
                "Thanks!\nOn Tuesday, Chris wrote:\nWould you like to meet?",
                "Alex"
            )
            .is_none()
        );
        assert!(reply_hint("Thank you. No need to reply. Can we meet?", "Alex").is_none());
        assert!(reply_hint("Would you like to meet? Unsubscribe", "Alex").is_none());
        assert_eq!(general("Re: Project", "Thanks!", true, true), None);
    }
    #[test]
    fn allocated_tasks() {
        assert_eq!(
            general(
                "FYI: Task Sign form Allocated for Employee Was Assigned to You",
                "",
                true,
                false
            ),
            Some("todo")
        );
        assert_eq!(
            general("Task assigned to you", "Status Completed", true, false),
            Some("closed")
        );
        assert_eq!(
            general(
                "Welcome",
                "Please check the last notification and update the travel details.",
                true,
                false
            ),
            Some("todo")
        );
        assert_eq!(
            general(
                "Report",
                "Task Name Review handbook Task Description Review the handbook Required Yes Status Initiated",
                true,
                false
            ),
            Some("todo")
        );
    }
    #[test]
    fn transitions() {
        let r = rule();
        let mut set = std::collections::HashSet::new();
        let a = r
            .new_event(&event("Ticket #45678"), "abc", "", &mut set)
            .unwrap();
        assert_eq!(a.stage, "todo");
        assert_eq!(a.due, "2027-01-02");
        let b = r
            .new_event(&event("Pending #45678"), "def", "", &mut set)
            .unwrap();
        assert_eq!(a.key, b.key);
        assert_eq!(b.stage, "waiting");
        let c = r
            .new_event(&event("Resolved #45678"), "ghi", "", &mut set)
            .unwrap();
        assert_eq!(a.key, c.key);
        assert_eq!(c.stage, "closed");
        assert!(c.due.is_empty());
        assert!(
            r.new_event(&event("Resolved #12345"), "j", "", &mut set)
                .is_none()
        );
        assert!(
            r.new_event(&event("Ticket #45678 TEST"), "j", "", &mut set)
                .is_none()
        );
        assert!(!r.from("fake@badexample.org"));
    }
    #[test]
    fn matching() {
        let mut r = rule();
        r.all = true;
        assert!(r.classify("Ticket", "Bug", false).is_none());
        r.scope = "body".into();
        assert_eq!(r.classify("Ticket", "Bug", false), Some("todo"));
        assert_eq!(
            r.classify("Ticket", "Bug pending resolved", false),
            Some("closed")
        );
        r.grouping = "single".into();
        assert_ne!(
            r.key("one", "a", "Ticket", "one"),
            r.key("one", "a", "Ticket", "two")
        );
        r.grouping = "sender".into();
        assert_eq!(
            r.key("one", "a", "Topic A", "one"),
            r.key("two", "a", "Topic B", "two")
        );
    }
    #[test]
    fn relative_deadlines() {
        let now = event("x").received;
        assert_eq!(when("Re", "我明天发给你", now).0, "2026-12-31");
        assert_eq!(when("请于明天前确认", "", now).0, "2026-12-31");
        assert_eq!(when("请在1月4日前提交", "", now).0, "2027-01-04");
        assert_eq!(when("Please reply within 5 days", "", now).0, "2027-01-04");
        assert_eq!(
            when("Please respond by February 5, 2027", "", now).0,
            "2027-02-05"
        );
    }
}
