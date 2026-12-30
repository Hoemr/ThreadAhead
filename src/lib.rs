use chrono::{Local, NaiveDate, TimeZone};
use mail_parser::MessageParser;
use regex::Regex;
use rusqlite::{Connection, OpenFlags};
use serde::Serialize;
use std::{
    collections::HashMap,
    ffi::{CString, c_char},
    fs,
    io::{BufRead, BufReader, Read},
    path::{Path, PathBuf},
    sync::LazyLock,
};

macro_rules! re {
    ($pat:literal) => {{
        static RX: LazyLock<Regex> = LazyLock::new(|| Regex::new($pat).unwrap());
        &*RX
    }};
}

mod agent;
mod inbox;
mod junk;
mod tracking;
#[derive(Serialize, Debug, Clone)]
struct Event {
    id: String,
    original: String,
    sender: String,
    subject: String,
    received: i64,
    key: String,
    stage: String,
    due: String,
    evidence: String,
    excerpt: String,
    flagged: bool,
    #[serde(rename = "replyHint", skip_serializing_if = "Option::is_none")]
    reply_hint: Option<String>,
    #[serde(rename = "reviewInfo", skip_serializing_if = "Option::is_none")]
    review_info: Option<ReviewInfo>,
}
#[derive(Serialize, Debug, Clone)]
struct ReviewInfo {
    title: String,
    proposed: String,
    days: Option<u32>,
    acceptance: bool,
    outcome: Option<&'static str>,
}
#[derive(Serialize)]
struct Scan {
    checked: usize,
    missing: usize,
    events: Vec<Event>,
    letters: Vec<inbox::Letter>,
    sent: Vec<inbox::Letter>,
    patterns: Vec<junk::Pattern>,
}

fn clean(s: &str) -> String {
    let plain = s
        .replace("&nbsp;", " ")
        .replace("&#160;", " ")
        .replace("&amp;", "&");
    let no_links =
        re!(r#"(?i)(?:https?://|www\.)\S+|[\w.+%-]+@[\w.-]+\.\w+"#).replace_all(&plain, "[…]");
    let hidden=re!(r"(?i)\b(?:sk-[a-z0-9_.-]{12,}|bearer\s+[a-z0-9._-]{10,}|(?:api[ _-]?key|access[ _-]?token|password|密钥|密码)\s*[:：=]\s*\S+)").replace_all(&no_links,"[已隐藏凭据]");
    hidden.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn candidate(s: &str) -> bool {
    re!(r"(?i)review|referee|邀审|催审|审稿|审阅|评审|评阅|外审|审理稿|稿件.*邀请|invitation|(?:request|reminder).*(?:paper|manuscript|article)|(?:manuscript|submission) (?:id|no\.|number)").is_match(s)
}

fn acceptance(text: &str) -> bool {
    re!(r"(?i)thank you for (?:agreeing|accepting).{0,55}(?:review|referee)|(?:you have|you.ve) (?:agreed|accepted).{0,50}review|感谢您.{0,8}(?:接受|同意).{0,10}(?:审|评阅)").is_match(text)
}

fn classify(subject: &str, body: &str) -> Option<&'static str> {
    let head: String = body.chars().take(1100).collect();
    let text = format!("{subject}\n{head}");
    if re!(r"(?i)reviewer (?:notification|notice) of editor decision|on (?:a |your )?paper you are reviewing|on your (?:submitted )?(?:paper|submission)|reviewer response has|pull request|review requested on|product review|weekly review|literature review|please review your proof|invitation to submit|征稿启事|担任编委或审稿人|invitation to review journal\b|reviewer bidding|bidding reminder").is_match(subject){return None}
    if re!(r"(?i)thank you for declining (?:the |this )?(?:invitation|request) to review|thank (?:you|s) for (?:the review of|submitting (?:your |the |a )?(?:review|report)|reviewing (?:the |this |manuscript|article|paper)|your (?:completed )?review (?:of|for))|(?:your (?:review|report)|review report) (?:has been |was |is )?(?:successfully )?(?:submitted|received)|(?:we have|we.ve) received your (?:review|report)|(?:review|invitation|request) (?:has been |is |was )?(?:cancelled|canceled|withdrawn|rescinded|no longer (?:needed|required))|no longer (?:need|require) your review|declined (?:the |this )?invitation|thank you for your review on\b|感谢您(?:提交|完成|审阅)|已收到您.{0,10}(?:意见|报告)|(?:审稿|邀审).{0,5}取消|取消.{0,5}(?:邀审|审稿)|无需.{0,6}审稿").is_match(&text){return Some("closed")}
    if acceptance(&text) {
        return Some("review");
    }
    if re!(r"(?i)(?:invitation|invited|invite you|request) (?:you )?to (?:peer[- ]|re-?)?(?:review|referee)|(?:peer[- ]?)?review(?:er)? (?:invitation|request)|request for (?:a |your )?(?:re-?)?(?:review|evaluation of .*manuscript)|invitation (?:to act|to serve) as (?:a )?(?:reviewer|referee)|invitation (?:as|for) (?:a )?(?:reviewer|referee)|(?:审稿|评审|审阅|外审|评阅)邀[请约]|邀[请您].{0,16}(?:审稿|评审|审阅|评阅)|邀审|请您审[阅理]|response to (?:our|the) invitation").is_match(subject) {return Some("invite")}
    if re!(r"(?i)(?:your |the )?review (?:assignment |report )?(?:is |will be |was )?(?:overdue|due|deadline)|review assignment for|review reminder|reminder.{0,45}(?:your review|to submit.{0,12}review)|review for .{1,100} - (?:due|reminder)|(?:审稿|评审|审阅|外审).{0,8}(?:催|逾期|到期|期限|截止|提醒)|催审|请尽快.{0,10}审稿").is_match(subject){return Some("review")}
    if re!(r"(?i)invite you to (?:peer[- ]|re-?)?review|would you (?:be (?:able|willing) to )?(?:review|referee)|willing to (?:undertake|review)|respond to (?:this|our) invitation|accept or decline (?:this|the) invitation|诚邀您.{0,16}审|邀请您.{0,20}(?:审稿|评审)").is_match(&head){return Some("invite")}
    if re!(r"(?i)your review (?:is |was )?(?:overdue|due)|please submit your review by|review deadline:|review assignment is due|请您.{0,24}提交审稿意见").is_match(&head){return Some("review")}
    if re!(r"(?i)reviewer invitation|reviewer assignment|assigned .{0,20}review|invitation.{0,35}review|review.{0,15}(?:reminder|extension)|referee request|审稿通知|稿件评审|外审通知|审稿函|评阅邀请").is_match(subject){return Some("check")}
    None
}

fn paper_id(s: &str) -> Option<String> {
    let pattern = re!(
        r"(?i)\b(?:[a-z]{2,14}(?:[-.][a-z]{1,7})?[-.](?:\d{2,4}[-.])?\d{4,8}(?:[.-]?r\d{1,2})?|[a-z]{2,10}-\d{2}-\d{2}-\d{3,7})\b"
    );
    pattern.find_iter(s).find(|m|!re!(r"(?i)^(?:issn|isbn|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|january|february|march|april|june|july|august|september|october|november|december|doi|utf|covid|iclr|icml|neurips)-").is_match(m.as_str())).map(|m|m.as_str().to_uppercase())
}
fn date_value(s: &str) -> Option<NaiveDate> {
    let v = s
        .replace([',', '年', '月', '日', '/', '-', '.'], " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    ["%Y %m %d", "%B %d %Y", "%b %d %Y", "%d %B %Y", "%d %b %Y"]
        .iter()
        .find_map(|fmt| NaiveDate::parse_from_str(&v, fmt).ok())
}
fn deadline(stage: &str, subject: &str, body: &str, received: i64) -> (String, String) {
    if stage == "closed" {
        return Default::default();
    }
    let base = Local.timestamp_opt(received, 0).unwrap().date_naive();
    let text = format!("{subject}. {body}");
    let marker = if stage == "proposed" {
        re!(
            r"(?i)(?:(?:review|report|comments|feedback) (?:will be |would be |is )?(?:due|deadline|by\b)|(?:send|submit|receiv\w*) (?:your |the )?(?:review|report|comments)|提交审稿意见|审稿截止|审回日期)"
        )
    } else if stage == "invite" {
        re!(
            r"(?i)(?:respond|reply|accept or decline|let us know|response (?:due|deadline)|请于|答复|回复|确认是否接受)"
        )
    } else {
        re!(
            r"(?i)(?:receiving your review by|due(?: date)?|deadline|submit (?:the |your )?(?:review|report)|complete (?:the |your )?review|extend(?:ed)? (?:the |your )?(?:review|deadline)|请于|截止|审回日期|提交时间)"
        )
    };
    let dates = re!(
        r"(?i)(?:20\d\d[-./年]\d{1,2}[-./月]\d{1,2}日?|[a-z]{3,9}[ -]\d{1,2},?[ -]20\d\d|\d{1,2}[ -][a-z]{3,9},?[ -]20\d\d)"
    );
    for mark in marker.find_iter(&text) {
        let rest: String = text[mark.start()..].chars().take(100).collect();
        let line = rest.split(['。', ';', '!', '?']).next().unwrap();
        for m in dates.find_iter(line) {
            let prefix = &line[..m.start()];
            if prefix.contains(". ") || (stage=="invite" && re!(r"(?i)(?:review|report|comments) (?:would|will|is|due|deadline)|submit (?:the |your )?review|提交审稿|审稿意见").is_match(prefix))
                || (stage=="proposed" && re!(r"(?i)respond|accept or decline|reply by|within \d+ days").is_match(prefix))
                || re!(r"(?i)(?:from (?:acceptance|the date)|within \d+ days)")
                    .is_match(prefix)
            {
                continue;
            }
            if let Some(d) = date_value(m.as_str()) {
                if (d - base).num_days().abs() < 370 {
                    return (d.to_string(), line[..m.end()].to_string());
                }
            }
        }
        if stage=="invite" && let Some(c)=re!(r"(?i)^(?:respond|reply|let us know)[^.!?]{0,42}?within (?:the next )?(\d{1,2}) (?:calendar )?days").captures(line) {
            let days=c[1].parse::<i64>().unwrap();
            if days>0 && !subject.to_lowercase().contains("reminder") {
                return ((base+chrono::Duration::days(days)).to_string(),format!("估算 · {}",&c[0]))
            }
        }
    }
    Default::default()
}

fn review_info(stage: &str, subject: &str, raw: &str, received: i64) -> ReviewInfo {
    let text = clean(&raw.chars().take(6000).collect::<String>());
    let source = format!("{subject} {text}");
    let quoted = re!(
        r#"(?i)(?:ref:|invitation to review|manuscript:|(?:paper|manuscript) (?:titled|entitled)|review on|title(?: is)?:|review of|report on|reviewer invitation for|reviewing the manuscript|entitled|题目[：:])\s*["“《]([^"”》]{10,350})["”》]"#
    );
    let line = re!(r"(?im)(?:(?:manuscript )?title|论文题目|稿件题目)\s*[:：]\s*([^\r\n]{10,350})");
    let numbered =
        re!(r"(?i)(?:manuscript number:|ref\.: ms\. no\.)\s*\S+\s+(.{12,300}?)\s+dear\b");
    let title = if let Some(c) = quoted.captures(&source) {
        c[1].to_owned()
    } else if let Some(c) = line.captures(raw) {
        clean(c[1].split(" Dear ").next().unwrap_or_default())
    } else if let Some(c) = numbered.captures(&text) {
        c[1].to_owned()
    } else {
        String::new()
    };
    let proposed = if stage == "invite" {
        deadline("proposed", subject, &text, received).0
    } else {
        String::new()
    };
    let days=re!(r"(?i)(?:due date is |(?:review|report|comments) (?:would be |is )?(?:due )?within )(\d{1,3}) (?:calendar )?days(?: (?:from|of|after) (?:your )?(?:acceptance|accepting)|\b)")
        .captures(&text).and_then(|c|c[1].parse().ok()).filter(|d|*d>0);
    let outcome=if stage!="closed" {None}
        else if re!(r"(?i)declined (?:the |this )?invitation|declining (?:the |this )?(?:invitation|request)|拒绝邀审").is_match(&source){Some("declined")}
        else if re!(r"(?i)(?:review|invitation|request) (?:has been |is |was )?(?:cancelled|canceled|withdrawn|rescinded|no longer)|no longer (?:need|require) your review|取消邀审|无需审稿").is_match(&source){Some("cancelled")}
        else if re!(r"(?i)thank you (?:so much )?for (?:submitting|reviewing|your (?:completed )?review|the review of|taking the time to review)|(?:review|report) (?:has been |was |is )?(?:successfully )?(?:submitted|received)|received your (?:review|report)|已收到您.{0,10}(?:意见|报告)|感谢您(?:提交|完成|审阅)").is_match(&source){Some("submitted")}
        else {None};
    ReviewInfo {
        title,
        proposed,
        days,
        acceptance: stage == "review"
            && !re!(r"(?i)reminder|overdue|催审|提醒|逾期").is_match(subject)
            && acceptance(&format!(
                "{subject}\n{}",
                text.chars().take(1100).collect::<String>()
            )),
        outcome,
    }
}

fn files(folder: &Path, map: &mut HashMap<i64, PathBuf>) -> std::io::Result<()> {
    for entry in fs::read_dir(folder)? {
        let entry = entry?;
        let ty = entry.file_type()?;
        let name = entry.file_name();
        let n = name.to_string_lossy();
        if ty.is_dir() && !matches!(n.as_ref(), "MailData" | "Attachments" | "Signatures") {
            files(&entry.path(), map)?
        } else if ty.is_file()
            && n.ends_with(".emlx")
            && let Ok(k) = n.split('.').next().unwrap().parse()
        {
            map.insert(k, entry.path());
        }
    }
    Ok(())
}

fn normalize_title(title: &str) -> String {
    title
        .chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(char::to_lowercase)
        .collect()
}
fn connect_titles(events: &mut [Event]) {
    let mut titles: HashMap<String, Vec<String>> = HashMap::new();
    for e in events.iter().filter(|e| !e.key.contains(':')) {
        let s = format!("{} {}", e.subject, e.excerpt);
        for c in re!(r#"(?i)(?:invitation to review|manuscript:|(?:paper|manuscript) titled|review on|(?:paper|manuscript) entitled|title(?: is)?:|review of|report on|reviewer invitation for)\s*["“]([^"”]{22,300})["”]"#).captures_iter(&s) {
            let t=normalize_title(&c[1]);
            if t.len()>=25 {
                let keys=titles.entry(t).or_default();
                if !e.key.is_empty() && !keys.contains(&e.key){keys.push(e.key.clone())}
            }
        }
    }
    for e in events.iter_mut().filter(|e| e.key.is_empty()) {
        let text = normalize_title(&format!("{} {}", e.subject, e.excerpt));
        let mut matches = titles.iter().filter(|(t, _)| text.contains(*t));
        if let Some((title, keys)) = matches.next()
            && matches.next().is_none()
            && keys.len() < 2
        {
            e.key = keys
                .first()
                .cloned()
                .unwrap_or_else(|| format!("title:{title}"));
        }
    }
}
fn scan(root: &Path, plan: &tracking::Plan) -> Result<Scan, Box<dyn std::error::Error>> {
    let db = Connection::open_with_flags(
        root.join("MailData/Envelope Index"),
        OpenFlags::SQLITE_OPEN_READ_ONLY,
    )?;
    inbox::collect(root, &db, plan)
}
fn run(threads: &str) -> Result<Scan, Box<dyn std::error::Error>> {
    scan(
        &PathBuf::from(std::env::var("HOME")?).join("Library/Mail/V10"),
        &serde_json::from_str(threads)?,
    )
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn review_scan(keys: *const c_char) -> *mut c_char {
    let threads = unsafe { std::ffi::CStr::from_ptr(keys) }.to_string_lossy();
    let s = match std::panic::catch_unwind(|| run(&threads)) {
        Ok(Ok(data)) => serde_json::to_string(&data).unwrap(),
        Ok(Err(e)) => serde_json::json!({"error":e.to_string()}).to_string(),
        Err(_) => r#"{"error":"解析邮件失败"}"#.to_string(),
    };
    CString::new(s).unwrap().into_raw()
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn review_free(p: *mut c_char) {
    drop(unsafe { CString::from_raw(p) });
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn states() {
        for (s, stage) in [
            ("Reviewer Invitation for XX-D-26-01555", "invite"),
            ("Invitation to re-review a revised manuscript", "invite"),
            ("Reminder of our invitation to review", "invite"),
            ("审稿邀请函", "invite"),
            ("Thank you for agreeing to review", "review"),
            ("A reminder about your review due date", "review"),
            ("Thank you for the review of XX-D-26-01555", "closed"),
            ("Your review has been submitted", "closed"),
            ("审稿邀请已取消", "closed"),
        ] {
            assert_eq!(classify(s, ""), Some(stage), "{s}")
        }
    }
    #[test]
    fn noise() {
        for s in [
            "Review requested on pull request",
            "[ICLR] A comment on a paper you are reviewing",
            "New review on your submission",
            "Literature review",
            "Your review is now online",
        ] {
            assert_eq!(classify(s, ""), None, "{s}")
        }
    }
    #[test]
    fn distinct_rounds() {
        assert_eq!(
            paper_id("12-Dec-2026 Journal: XYZ-D-26-01234R1").as_deref(),
            Some("XYZ-D-26-01234R1")
        );
        assert_eq!(paper_id("May-2026"), None);
    }
    #[test]
    fn dates() {
        let now = Local
            .with_ymd_and_hms(2026, 12, 10, 12, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(deadline("invite","","Please respond to this invitation within the next 7 days. Review due December 31, 2026",now).0,"2026-12-17");
        assert_eq!(
            deadline(
                "invite",
                "",
                "If accepted, your review would be due within 14 days.",
                now
            )
            .0,
            ""
        );
        assert_eq!(
            deadline("review", "", "Your review deadline: 14 Dec 2026", now).0,
            "2026-12-14"
        );
        assert_eq!(
            deadline(
                "review",
                "",
                "Please submit your review by January 17, 2027.",
                now
            )
            .0,
            "2027-01-17"
        );
        assert_eq!(
            deadline("review", "", "截止日期：2027年1月3日", now).0,
            "2027-01-03"
        );
    }
    #[test]
    fn review_dates_are_independent() {
        let time = Local
            .with_ymd_and_hms(2026, 12, 10, 12, 0, 0)
            .unwrap()
            .timestamp();
        let message = "Title: A Study of Interval Forecasts\nExample Journal\nPlease respond by December 15, 2026. If you accept this invitation, your comments will be due by Jan 04, 2027.";
        let info = review_info("invite", "Reviewer Invitation", message, time);
        assert_eq!(info.title, "A Study of Interval Forecasts");
        assert_eq!(info.proposed, "2027-01-04");
        assert_eq!(deadline("invite", "", message, time).0, "2026-12-15");
        let terms = review_info(
            "invite",
            "",
            "Please reply within 7 days. We appreciate receiving your review within 28 days of accepting.",
            time,
        );
        assert_eq!(terms.days, Some(28));
        let invitation = review_info(
            "invite",
            "",
            "The due date is 7 days from your acceptance.",
            time,
        );
        assert_eq!(invitation.days, Some(7));
        assert!(!invitation.acceptance);
        let accepted = "Thank you for agreeing to review this paper.";
        assert!(review_info("review", "", accepted, time).acceptance);
        assert!(!review_info("review", "Review reminder", accepted, time).acceptance);
        assert_eq!(
            deadline(
                "invite",
                "",
                "Please respond, your comments will be due by Jan 04, 2027.",
                time
            )
            .0,
            ""
        );
        assert_eq!(
            classify("Thank you for declining the invitation to review", ""),
            Some("closed")
        );
        assert!(terms.proposed.is_empty());
        assert_eq!(
            deadline(
                "review",
                "",
                "I would appreciate receiving your review by Jan 03, 2027.",
                time
            )
            .0,
            "2027-01-03"
        );
        assert_eq!(
            review_info("closed", "", "Thank you for submitting your report.", time).outcome,
            Some("submitted")
        );
        assert_eq!(
            review_info("closed", "", "The invitation has been withdrawn.", time).outcome,
            Some("cancelled")
        );
    }

    #[test]
    fn reminders_and_requests() {
        assert_eq!(
            classify("Request for review of revised manuscript", ""),
            Some("invite")
        );
        assert_eq!(
            classify("Invitation to serve as a reviewer", ""),
            Some("invite")
        );
        assert_eq!(
            classify("Invitation", "Would you be willing to review this paper?"),
            Some("invite")
        );
        assert_eq!(classify("诚邀担任编委或审稿人", ""), None);
        assert_eq!(classify("催审通知", ""), Some("review"));
        let day = Local
            .with_ymd_and_hms(2026, 12, 10, 12, 0, 0)
            .unwrap()
            .timestamp();
        assert_eq!(
            deadline(
                "invite",
                "",
                "Please respond soon, your review is due January 5, 2027",
                day
            )
            .0,
            ""
        );
        assert_eq!(
            deadline("invite", "", "请于2026年12月18日前回复", day).0,
            "2026-12-18"
        );
    }
    #[test]
    fn links() {
        assert_eq!(
            clean("a https://example.com/token?a=1  person@example.com"),
            "a […] […]"
        )
    }
    #[test]
    #[ignore]
    fn local_report() {
        let data = run(r#"{"general":true,"papers":true,"reviews":true,"threads":[],"rules":[]}"#)
            .unwrap();
        println!(
            "checked {} missing {} events {}",
            data.checked,
            data.missing,
            data.events.len()
        );
        let mut groups = HashMap::new();
        for e in data.events {
            let n = groups.len();
            let g = *groups.entry(e.key.clone()).or_insert(n);
            println!(
                "{} {} {:2} {} {} {}",
                Local.timestamp_opt(e.received, 0).unwrap().format("%m-%d"),
                e.stage,
                g,
                re!(r"[A-Z]").replace_all(
                    &re!(r"\d").replace_all(
                        &if e.key.starts_with("title:") {
                            "TITLE"
                        } else {
                            &e.key
                        },
                        "0"
                    ),
                    "X"
                ),
                e.due,
                e.flagged
            );
        }
    }
}
