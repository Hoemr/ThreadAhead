use super::*;

// These reasons are shown to the reader. A single "unsubscribe" or "review"
// is not enough to move a message out of the normal inbox.
pub fn reason(subject: &str, text: &str) -> Option<&'static str> {
    if re!(r"(?i)^(?:re:|回复[:：]|答复[:：])|(?:invitation|invited) to (?:re-?)?review (?:a |the )?(?:revised )?(?:manuscript|paper|article)|reviewer invitation for|your review (?:is|was) due|thank you for (?:agreeing|the review)|(?:review|submission|manuscript) (?:decision|confirmation)|decision on (?:your |the )?manuscript|review assignment|assigned to you|投稿确认|审稿意见|审稿邀请函|稿件处理决定|验证码|安全提醒|password reset|verification code|order confirmation|invoice (?:#|for)|payment received|面试邀请|账单通知").is_match(subject){
        return None
    }
    let body = text.chars().take(1100).collect::<String>();
    let message = format!("{subject} {body}");
    if re!(r"(?i)reviewer (?:invitation|deadline)|review deadline|manuscript (?:id|no\.|number)[: ]|your review (?:would be|is) due|you previously reviewed|review (?:this|the) (?:revised )?(?:manuscript|paper)|请您审阅稿件|稿件编号").is_match(&message){
        return None
    }
    if re!(r"社保|公积金|工资补贴|个税退税|薪资补贴").is_match(subject)
        && re!(r"返还|补领|逾期失效|领取补贴|限时领取").is_match(&message)
        && re!(r"在线办理|在线登记|点击.{0,8}(?:链接|办理)|复制.{0,12}浏览器").is_match(&message)
    {
        return Some("以返还或补贴为由，要求通过链接登记");
    }
    if re!(r"(?i)中奖通知|领取奖金|免审放款|保本高收益|无抵押秒贷|代开发票|you (?:have |are )?won .{0,24}(?:prize|lottery)|claim your (?:cash )?prize|guaranteed (?:investment )?returns|unclaimed inheritance").is_match(&message){
        return Some("含中奖、放款或高收益招揽用语")
    }
    if re!(r"论文代写|代写论文|论文代投|论文代发|代发论文|保证录用|包录用|保录用|快速见刊|引文提升|引文激活|引用量提升|提升引用|引用互助|代写代发|论文发表服务|发表渠道|快速发表通道|期刊加急|文章代投|投递稿件同时担任|担任编委或审稿人").is_match(&message){
        return Some("疑似论文发表服务或批量编委招募")
    }
    if re!(r"(?i)submit (?:your |an? )?(?:research |scientific |unpublished )?(?:article|abstract|manuscript|paper|chapter)|call for (?:papers|chapters|articles|manuscripts)|invitation to (?:publish|submit|contribute)|contribute (?:an? |your )?(?:article|chapter)|accepting (?:papers|submissions)|join (?:our |the )?editorial board|publish (?:your|with us)|提交您的章节|征集稿件|邀请您投稿|征稿启事|特刊征稿").is_match(&message)
        && re!(r"(?i)unsubscribe|cancel your subscription|special issue|open[- ]access|article processing charge|publication fee|impact factor|waiver|discount|rapid publication|issn|editorial board|scopus|退订|版面费|影响因子|发表优惠|快速审稿|开放获取").is_match(&message){
        return Some("同时含征稿邀请和群发推广特征")
    }
    if re!(r"(?i)follow.up|reminder|remind you|initial query|last request|final call|awaiting your response").is_match(subject)
        && re!(r"(?i)journal|article|manuscript|editorial office").is_match(&body)
        && re!(r"(?i)cancel your subscription|reply .{0,36}unsubscribe|submission link|submit your article").is_match(&body) {
        return Some("批量催促投稿并附退订或投稿入口")
    }
    if re!(r"(?i)(?:\d{2,3}\s*%\s*off\b|flash sale|limited.time (?:offer|sale)|last chance to save|buy one get one|exclusive deal|shop (?:now|the sale)|clearance sale|black friday sale|限时折扣|立减\d+|限时抢购|最后.{0,5}抢购|优惠券即将|全场.{0,4}折|特惠促销|低至\d折)").is_match(subject)
        && re!(r"(?i)unsubscribe|opt out|shop now|promo code|offer ends|use code|redeem now|退订|立即抢购|领券|点击购买|限时优惠").is_match(&message){
        return Some("限时促销或折扣群发")
    }
    None
}

// Patterns are derived from the user's current per-message choices, never from
// previous predictions. Undoing a correction therefore also removes its vote.
use std::collections::{BTreeMap, HashSet};

#[derive(Serialize)]
pub struct Pattern {
    sender: String,
    template: String,
    keys: Vec<String>,
    specific: bool,
    #[serde(skip)]
    terms: HashSet<String>,
}

fn template(subject: &str) -> String {
    let lower = subject.to_lowercase();
    let cleaned = re!(r"^(?:(?:re|fw|fwd|回复|转发)\s*[:：]\s*)+").replace(&lower, "");
    let numbered = re!(r"[0-9０-９]+").replace_all(&cleaned, "#");
    re!(r"[\s\p{P}&&[^#]]+")
        .replace_all(&numbered, " ")
        .trim()
        .to_owned()
}

fn features(title: &str) -> HashSet<String> {
    let mut terms = HashSet::new();
    for m in re!(r"\p{Han}+|[a-z]{3,}").find_iter(title) {
        let word = m.as_str();
        if word.is_ascii() {
            if !matches!(
                word,
                "the"
                    | "this"
                    | "your"
                    | "and"
                    | "for"
                    | "from"
                    | "with"
                    | "you"
                    | "our"
                    | "email"
                    | "update"
                    | "reminder"
                    | "notification"
                    | "please"
                    | "notice"
                    | "important"
                    | "new"
                    | "subject"
                    | "urgent"
                    | "action"
                    | "required"
            ) {
                terms.insert(word.to_string());
            }
        } else {
            let chars = word.chars().collect::<Vec<_>>();
            for pair in chars.windows(2) {
                let term = pair.iter().collect::<String>();
                if !matches!(
                    term.as_str(),
                    "通知" | "提醒" | "邮件" | "重要" | "请您" | "您的" | "最新"
                ) {
                    terms.insert(term);
                }
            }
        }
    }
    terms
}

pub fn patterns(junk: &HashMap<String, bool>) -> Vec<Pattern> {
    let mut groups = BTreeMap::<(String, String), Vec<String>>::new();
    for key in junk.keys() {
        let mut fields = key.splitn(3, ':');
        let (Some(_), Some(sender), Some(subject)) = (fields.next(), fields.next(), fields.next())
        else {
            continue;
        };
        groups
            .entry((sender.to_lowercase(), template(subject)))
            .or_default()
            .push(key.clone());
    }
    groups
        .into_iter()
        .map(|((sender, template), mut keys)| {
            keys.sort_by(|a, b| b.cmp(a));
            let terms = features(&template);
            let specific = sender.contains('@')
                && terms.len() >= 2
                && (template
                    .chars()
                    .filter(|c| !c.is_ascii() && c.is_alphabetic())
                    .count()
                    >= 5
                    || terms.iter().map(|t| t.len()).sum::<usize>() >= 9);
            Pattern {
                sender,
                template,
                keys,
                terms,
                specific,
            }
        })
        .collect()
}

pub struct Advice {
    pub keep: bool,
    pub note: String,
}

pub fn advice(
    patterns: &[Pattern],
    plan: &tracking::Plan,
    sender: &str,
    subject: &str,
    received: i64,
    reason: &str,
    body: &str,
) -> Option<Advice> {
    if plan.pause_learning || !patterns.iter().any(|p| p.specific && p.sender == sender) {
        return None;
    }
    let title = template(subject);
    let terms = features(&title);
    let mut exact = 0;
    let mut restored = 0;
    let mut rejected = false;
    for pattern in patterns.iter().filter(|p| p.specific && p.sender == sender) {
        let same = pattern.template == title;
        if !same {
            let common = terms.intersection(&pattern.terms).count();
            let total = terms.len() + pattern.terms.len() - common;
            if common < 3 || common * 100 < total * 60 {
                continue;
            }
        }
        for key in &pattern.keys {
            if plan.excluded_samples.contains(key) {
                continue;
            }
            let Some(date) = key.split(':').next().and_then(|v| v.parse::<i64>().ok()) else {
                continue;
            };
            if plan.junk[key] {
                rejected = true
            } else if date < received {
                restored += 1;
                exact += usize::from(same)
            }
        }
    }
    if restored == 0 || rejected {
        return None;
    }
    let risk= !matches!(reason,"同时含征稿邀请和群发推广特征"|"批量催促投稿并附退订或投稿入口"|"限时促销或折扣群发")
        || re!(r"(?i)密码|验证码|转账|汇款|银行账号|钱包地址|验证账户|verify your account|password|one.time code|bank details|wire transfer|gift card|crypto wallet").is_match(&format!("{subject} {body}"));
    let keep = !risk && (exact > 0 || restored >= 2);
    let how = if exact == restored {
        "相同格式"
    } else {
        "相似主题"
    };
    let note = format!("你曾恢复该发件人的 {restored} 封{how}邮件。");
    Some(Advice { keep, note })
}

#[cfg(test)]
mod tests {
    use super::*;
    fn config() -> tracking::Plan {
        serde_json::from_str(
            r#"{"general":true,"reviews":false,"papers":false,"threads":[],"rules":[]}"#,
        )
        .unwrap()
    }
    #[test]
    fn learns_template_without_allowlisting() {
        let mut plan = config();
        let key = "100:events@example.org:Robotics Forum 2026: Call for Papers";
        plan.junk.insert(key.into(), false);
        let patterns = patterns(&plan.junk);
        let decide =
            |p: &tracking::Plan, sender: &str, subject: &str, t, reason: &str, text: &str| {
                advice(&patterns, p, sender, subject, t, reason, text)
            };
        let who = "events@example.org";
        let topic = "Robotics Forum 2027: Call for Papers";
        let local = "同时含征稿邀请和群发推广特征";
        assert!(decide(&plan, who, topic, 101, local, "").unwrap().keep);
        assert!(decide(&plan, who, topic, 99, local, "").is_none());
        assert!(decide(&plan, who, "New prizes for you", 101, local, "").is_none());
        assert!(decide(&plan, "sales@example.org", topic, 101, local, "").is_none());
        assert!(
            !decide(&plan, who, topic, 101, "邮箱已标为垃圾邮件", "")
                .unwrap()
                .keep
        );
        assert!(
            !decide(&plan, who, topic, 101, local, "Verify your account")
                .unwrap()
                .keep
        );
        plan.pause_learning = true;
        assert!(decide(&plan, who, topic, 101, local, "").is_none());
        plan.pause_learning = false;
        plan.excluded_samples.insert(key.into());
        assert!(decide(&plan, who, topic, 101, local, "").is_none());
    }
    #[test]
    fn needs_repetition_for_related_titles_and_respects_conflicts() {
        let mut p = config();
        let who = "weekly@sample.org";
        let topic = "Systems engineering weekly journal: autumn";
        let decide = |p: &tracking::Plan| {
            advice(
                &patterns(&p.junk),
                p,
                who,
                topic,
                900,
                "限时促销或折扣群发",
                "",
            )
        };
        p.junk.insert(
            format!("100:{who}:Systems engineering weekly journal: spring"),
            false,
        );
        assert!(!decide(&p).unwrap().keep);
        p.junk.insert(
            format!("200:{who}:Systems engineering weekly journal: summer"),
            false,
        );
        assert!(decide(&p).unwrap().keep);
        p.junk.insert(
            format!("300:{who}:Systems engineering weekly journal: winter"),
            true,
        );
        assert!(decide(&p).is_none());
        p.junk.clear();
        assert!(decide(&p).is_none());
    }
    #[test]
    fn chinese_templates_and_weak_subjects() {
        let mut p = config();
        p.junk
            .insert("1:mail@sample.org:项目进度周报 第13期".into(), false);
        p.junk.insert("2:mail@sample.org:通知".into(), false);
        let entries = patterns(&p.junk);
        assert!(
            advice(
                &entries,
                &p,
                "mail@sample.org",
                "项目进度周报 第14期",
                5,
                "限时促销或折扣群发",
                ""
            )
            .unwrap()
            .keep
        );
        assert!(
            advice(
                &entries,
                &p,
                "mail@sample.org",
                "通知",
                5,
                "限时促销或折扣群发",
                ""
            )
            .is_none()
        );
    }
    #[test]
    fn separates_solicitation_from_requested_work() {
        assert!(reason("Submit your research article for our Special Issue", "").is_some());
        assert!(
            reason(
                "Reminder about my initial query",
                "Editorial office, reply to cancel your subscription"
            )
            .is_some()
        );
        assert!(reason("请提交您的章节", "Open Access").is_some());
        assert!(reason("关于公积金通知", "补贴返还，请在线办理登记").is_some());
        assert!(reason("Limited time offer: 35% off", "Use code ABC").is_some());
        assert!(reason("课程安排", "周三上课，退订").is_none());
        assert!(reason("Invoice for July", "payment received").is_none());
        assert!(
            reason(
                "Invitation to re-review a revised manuscript",
                "Open Access: submit your paper, unsubscribe"
            )
            .is_none()
        );
        assert!(reason("关于社保及公积金的常见问题", "请在员工系统中查阅").is_none());
        assert!(reason("Re: 请提交您的章节", "Open access").is_none());
        assert!(
            reason(
                "Task declaration was assigned to you",
                "Submit your article, ISSN"
            )
            .is_none()
        );
    }
}
