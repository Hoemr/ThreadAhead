use super::*;
use std::ffi::CStr;

#[derive(Serialize, Clone)]
pub(super) struct Letter {
    row: i64,
    #[serde(rename = "sentTo", skip_serializing_if = "Option::is_none")]
    sent_to: Option<Vec<String>>,
    #[serde(flatten)]
    delivery: Option<SentHeader>,
    #[serde(rename = "messageToken")]
    message_token: i64,
    #[serde(rename = "replyAddress", skip_serializing_if = "Option::is_none")]
    reply_address: Option<String>,
    account: String,
    sender: String,
    name: String,
    subject: String,
    received: i64,
    unread: bool,
    flagged: bool,
    summary: String,
    thread: String,
    path: String,
    junk: Option<String>,
    learning: Option<String>,
}
#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct SentHeader {
    sent_at: i64,
    sent_names: Vec<String>,
    local_copy: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    in_reply_to: Option<String>,
}
#[derive(Serialize)]
struct Content {
    #[serde(skip)]
    parent: Option<String>,
    original: String,
    reply: String,
    recipients: String,
    cc: String,
    text: String,
    #[serde(rename = "ownText")]
    own_text: String,
    attachments: usize,
    limited: bool,
}

pub(super) fn address_list(header: Option<&mail_parser::Address<'_>>) -> String {
    header
        .into_iter()
        .flat_map(|list| list.iter())
        .filter_map(|addr| addr.address())
        .collect::<Vec<_>>()
        .join(", ")
}

pub(super) fn read_emlx(path: &Path, limit: u64) -> Option<(Vec<u8>, u64)> {
    let mut file = BufReader::new(fs::File::open(path).ok()?);
    let mut size = String::new();
    file.read_line(&mut size).ok()?;
    let total = size.trim().parse::<u64>().ok()?;
    let mut bytes = Vec::new();
    file.take(total.min(limit)).read_to_end(&mut bytes).ok()?;
    Some((bytes, total))
}

fn content(path: &Path) -> Option<Content> {
    let (bytes, total) = read_emlx(path, 8_000_000)?;
    let m = MessageParser::default().parse(&bytes)?;
    let body = m.body_text(0).unwrap_or_default();
    let reply = address_list(m.reply_to().or_else(|| m.from()));
    let to = address_list(m.to());
    let subject = m.subject().unwrap_or_default();
    let parent = if re!(r"(?i)^\s*(?:fwd?|转发|轉寄|自动回复|auto(?:matic)?[- ]reply)\s*[:：]")
        .is_match(subject)
        || m.header_raw("Auto-Submitted")
            .is_some_and(|s| !s.trim().eq_ignore_ascii_case("no"))
    {
        None
    } else {
        match m.in_reply_to().as_text_list() {
            Some([id]) => Some(id.as_ref()),
            None if re!(r"(?i)^\s*(?:re|回复|回覆)\s*[:：]").is_match(subject) => {
                m.references().as_text()
            }
            _ => None,
        }
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
    };
    Some(Content {
        parent,
        original: m.message_id().unwrap_or_default().to_string(),
        reply,
        recipients: to,
        cc: address_list(m.cc()),
        own_text: String::new(),
        text: body
            .chars()
            .take(180000)
            .collect::<String>()
            .replace("\r\n", "\n"),
        attachments: m.attachment_count(),
        limited: total > bytes.len() as u64
            || body.chars().nth(180000).is_some()
            || path.to_string_lossy().ends_with(".partial.emlx"),
    })
}
pub(super) fn mail_path(root: &Path, relative: &str) -> Result<PathBuf, &'static str> {
    if Path::new(relative).is_absolute() {
        return Err("无效的本地邮件路径");
    }
    let path = root
        .join(relative)
        .canonicalize()
        .map_err(|_| "原信未下载或已经移动，请刷新收件箱。")?;
    if !path.starts_with(root) || path.extension().and_then(|s| s.to_str()) != Some("emlx") {
        return Err("无效的本地邮件路径");
    }
    Ok(path)
}
fn load(root: &Path, relative: &str) -> Result<Content, &'static str> {
    let path = mail_path(root, relative)?;
    let mut mail = content(&path).ok_or("无法解析原信，请在 Mail 中打开。")?;
    let own = tracking::own_text(&mail.text)
        .chars()
        .take(8000)
        .collect::<String>();
    mail.own_text = own
        .lines()
        .map(clean)
        .filter(|line| !line.is_empty())
        .collect::<Vec<_>>()
        .join("\n");
    Ok(mail)
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn review_body(path: *const c_char) -> *mut c_char {
    let name = unsafe { CStr::from_ptr(path) }.to_string_lossy();
    let root = PathBuf::from(std::env::var("HOME").unwrap_or_default()).join("Library/Mail/V10");
    let result = match std::panic::catch_unwind(|| load(&root, &name)) {
        Ok(Ok(data)) => serde_json::to_string(&data).unwrap(),
        Ok(Err(error)) => serde_json::json!({"error":error}).to_string(),
        Err(_) => r#"{"error":"无法解析正文"}"#.to_string(),
    };
    CString::new(result).unwrap().into_raw()
}

fn paper_state(s: &str) -> Option<&'static str> {
    let (subject, body) = s.split_once('\n').unwrap_or((s, ""));
    // An acknowledgement can quote a paper title containing "review" or "revision".
    // Decide from the actual request, not the quoted title.
    if let Some(receipt) =
        re!(r"(?i)^.{1,120}\b(?:has|have) received your submission\b").find(subject)
    {
        if re!(r"(?i)\b(?:major|minor) revision(?:s)? (?:required|requested)|revise and resubmit|请提交修改稿").is_match(body) {
            return Some("revise");
        }
        let action = tracking::general(receipt.as_str(), body, true, false) == Some("todo")
            || re!(r"(?i)(?:^|[.!?:]\s+)(?:action|response) required\b|\b(?:you|authors?) must (?:upload|submit|confirm|complete|respond|provide)\b|请(?:补交|完善)").is_match(body);
        return Some(if action { "todo" } else { "notice" });
    }
    if re!(r"(?i)reviewer invitation|invitation to (?:re-)?review|as a reviewer|reviewer notification|审稿邀请|征稿").is_match(s){return None}
    if re!(r"(?i)(?:your |the )?(?:manuscript|article|paper|submission).{0,60}(?:has been accepted|is accepted for|acceptance notification)|acceptance of (?:your |the )?(?:paper|manuscript)|(?:您的|您提交的|贵组的)(?:论文|稿件).{0,24}(?:已被录用|决定录用|已录用|接收发表)|^.{0,22}录用通知(?:书|$|[（(])").is_match(s){return Some("accepted")}
    if re!(r"(?i)(?:manuscript|submission|paper).{0,60}(?:has been rejected|was rejected|was not accepted|is not accepted)|拒稿通知")
        .is_match(s)
    {
        return Some("closed");
    }
    if re!(r"(?i)(?:major|minor) revisions?|revise and resubmit|revision (?:required|request|deadline|reminder|due)|(?:submit|upload) (?:a |your )?revised manuscript|(?:您的|您提交的)(?:论文|稿件).{0,24}(?:退修|返修)|(?:退修|返修|修回|修改)通知|返修提醒|请您.{0,16}提交修改稿").is_match(s){return Some("revise")}
    if re!(r"(?i)submission (?:confirmation|acknowledg|received|successfully submitted)|(?:received|acknowledg.{1,12}receipt of) your (?:manuscript|submission)|(?:your )?(?:manuscript|paper|revision) (?:has been |successfully )?(?:submitted|received|is under review)|投稿成功|稿件已收到|投稿确认|修回成功").is_match(s){return Some("waiting")}
    if re!(r"(?i)decision on (?:your |the )?(?:submission|manuscript|paper)|manuscript decision|稿件处理决定").is_match(s){return Some("check")}
    None
}
pub(super) fn task_date(stage: &str, s: &str, body: &str, received: i64) -> (String, String) {
    if !matches!(stage, "revise" | "todo") {
        return Default::default();
    }
    let source = format!("{s}. {body}");
    let day = Local.timestamp_opt(received, 0).unwrap().date_naive();
    for c in re!(r"(?i)(?:deadline|due|no later than|before|\bby |请于|截止|最晚).{0,32}?(20\d\d[-./年]\d{1,2}[-./月]\d{1,2}日?|[a-z]{3,9}[ -]\d{1,2},?[ -]20\d\d|\d{1,2}[ -][a-z]{3,9},?[ -]20\d\d)").captures_iter(&source){
        if let Some(d)=date_value(&c[1]) && (d-day).num_days().abs()<370 {return(d.to_string(),c[0].to_owned())}
    }
    Default::default()
}
fn topic_key(s: &str, body: &str, thread: &str) -> String {
    if let Some(c) = re!(r"(?i)^(.{2,90}) has received your submission (.{22,})$").captures(s) {
        return format!(
            "paper:title:{}:{}",
            normalize_title(&c[1]),
            normalize_title(&c[2])
        );
    }
    if let Some(id) = paper_id(s).or_else(|| paper_id(&body.chars().take(900).collect::<String>()))
    {
        let base = re!(r"[.-]?R\d+$").replace(&id, "");
        return format!("paper:{base}");
    }
    format!("paper:{thread}")
}

// Mail can save both a server-side and an On My Mac sent copy, with different Message-IDs.
// Only link a local copy if one server conversation has the same message content.
fn link_sent_copies(events: &mut [Event], local: &std::collections::HashSet<String>) {
    let fingerprint = |e: &Event| {
        (
            e.key.rsplit(':').next().unwrap_or("").to_owned(),
            e.sender.clone(),
            e.received,
            e.subject.to_lowercase(),
            e.excerpt.clone(),
        )
    };
    let mut server = HashMap::new();
    for e in events
        .iter()
        .filter(|e| e.key.starts_with("thread:") && !local.contains(&e.id) && !e.excerpt.is_empty())
    {
        let group = server.entry(fingerprint(e)).or_insert(Some(e.key.clone()));
        if group.as_ref() != Some(&e.key) {
            *group = None
        }
    }
    for e in events
        .iter_mut()
        .filter(|e| e.key.starts_with("thread:") && local.contains(&e.id))
    {
        if let Some(Some(key)) = server.get(&fingerprint(e)) {
            e.key = key.clone()
        }
    }
}

pub(super) fn collect(
    root: &Path,
    db: &Connection,
    plan: &tracking::Plan,
) -> Result<Scan, Box<dyn std::error::Error>> {
    let mut paths = HashMap::new();
    files(root, &mut paths)?;
    let mut stmt=db.prepare("WITH boxes AS (SELECT ROWID AS box FROM mailboxes WHERE url LIKE '%/INBOX'),
      sentboxes AS (SELECT ROWID AS box FROM mailboxes WHERE url LIKE '%/Sent%' OR url LIKE '%/已发送%' OR lower(url) LIKE '%/%e5%b7%b2%e5%8f%91%e9%80%81%'),
      junkboxes AS (SELECT ROWID AS box FROM mailboxes WHERE lower(url) LIKE '%/junk' OR lower(url) LIKE '%/spam'
        OR lower(url) LIKE '%/junk%20e-mail' OR lower(url) LIKE '%/junk%20email' OR lower(url) LIKE '%/junk%20mail'
        OR lower(url) LIKE '%/bulk%20mail' OR url LIKE '%/垃圾邮件' OR url LIKE '%/广告邮件'
        OR lower(url) LIKE '%/%e5%9e%83%e5%9c%be%e9%82%ae%e4%bb%b6')
      SELECT m.ROWID,COALESCE(m.subject_prefix,'') || s.subject, a.address, m.date_received,m.flagged,substr(t.summary,1,420),b.url,a.comment,m.read,m.conversation_id,
      (m.mailbox IN boxes OR m.ROWID IN (SELECT message_id FROM labels WHERE mailbox_id IN boxes)) AS in_box,
      (m.mailbox IN junkboxes OR m.ROWID IN (SELECT message_id FROM labels WHERE mailbox_id IN junkboxes)) AS in_junk,
      (m.mailbox IN sentboxes OR m.ROWID IN (SELECT message_id FROM labels WHERE mailbox_id IN sentboxes)) AS in_sent, m.message_id, m.date_sent
      FROM messages m JOIN subjects s ON s.ROWID=m.subject JOIN mailboxes b ON b.ROWID=m.mailbox
      LEFT JOIN addresses a ON a.ROWID=m.sender LEFT JOIN summaries t ON t.ROWID=m.summary
      WHERE m.deleted=0 AND (in_box OR in_junk OR in_sent)
      ORDER BY m.date_received,m.ROWID")?;
    let mut recipients = db.prepare("SELECT lower(a.address), coalesce(max(a.comment),'') FROM recipients r
        JOIN addresses a ON a.rowid=r.address WHERE r.message=?1 AND r.type IN (0,1) AND a.address<>''
        GROUP BY lower(a.address) ORDER BY min(r.type),min(r.rowid)")?;
    let mut rows = stmt.query([])?;
    let mut out = Scan {
        checked: 0,
        missing: 0,
        events: vec![],
        letters: vec![],
        sent: vec![],
        patterns: junk::patterns(&plan.junk),
    };
    let cutoff = Local::now().timestamp() - 90 * 86400;
    let mut tracked: std::collections::HashSet<String> = plan.threads.iter().cloned().collect();
    let mut known = std::collections::HashSet::new();
    let mut local_sent = std::collections::HashSet::new();
    // Keep an untracked outgoing message only as context for a subsequent request.
    let mut sent_context: HashMap<String, Event> = HashMap::new();
    let mut sent_threads = std::collections::HashSet::new();
    while let Some(r) = rows.next()? {
        let row: i64 = r.get(0)?;
        let received: i64 = r.get(3)?;
        let mailbox_junk: bool = r.get(11)?;
        let incoming: bool = mailbox_junk || r.get::<_, bool>(10)?;
        let url = r.get::<_, String>(6)?;
        let account = url.split('/').nth(2).unwrap_or_default().to_owned();
        let conv: i64 = r.get(9)?;
        let thread = format!("thread:{account}:{}", if conv > 0 { conv } else { -row });
        let mut letter = Letter {
            sent_to: None,
            delivery: None,
            message_token: r.get(13)?,
            reply_address: None,
            junk: None,
            learning: None,
            row,
            account,
            thread,
            subject: r.get(1)?,
            received,
            flagged: r.get(4)?,
            sender: r
                .get::<_, Option<String>>(2)?
                .unwrap_or_default()
                .to_lowercase(),
            name: r.get::<_, Option<String>>(7)?.unwrap_or_default(),
            unread: !r.get::<_, bool>(8)?,
            summary: r.get::<_, Option<String>>(5)?.unwrap_or_default(),
            path: paths
                .get(&row)
                .and_then(|p| p.strip_prefix(root).ok())
                .map(|v| v.to_string_lossy().into_owned())
                .unwrap_or_default(),
        };
        // A Sent label can coexist with Inbox (for example, mail sent to oneself).
        // Keep the sent copy separate from the incoming classification.
        let in_sent = r.get::<_, bool>(12)? && !mailbox_junk;
        let mut sent_mail = None;
        if in_sent {
            if received >= cutoff && !incoming {
                sent_mail = paths.get(&row).and_then(|p| content(p));
            }
            let mut copy = letter.clone();
            let mut to = Vec::new();
            let mut names = Vec::new();
            let mut found = recipients.query([row])?;
            while let Some(address) = found.next()? {
                to.push(address.get::<_, String>(0)?);
                names.push(address.get::<_, String>(1)?);
            }
            copy.sent_to = Some(to);
            copy.delivery = Some(SentHeader {
                sent_at: r
                    .get::<_, Option<i64>>(14)?
                    .filter(|v| *v > 0)
                    .unwrap_or(received),
                sent_names: names,
                local_copy: url.starts_with("local://"),
                in_reply_to: sent_mail.as_ref().and_then(|m| m.parent.clone()),
            });
            copy.unread = false;
            out.sent.push(copy);
        }
        let override_junk = if incoming && !plan.junk.is_empty() {
            plan.junk
                .get(&format!("{received}:{}:{}", letter.sender, letter.subject))
                .copied()
        } else {
            None
        };
        let auto = incoming && override_junk.is_none() && !letter.flagged;
        if incoming {
            let reason = match override_junk {
                Some(true) => Some("手动标记"),
                Some(false) => None,
                None if mailbox_junk => Some("邮箱已标为垃圾邮件"),
                None if auto => junk::reason(&letter.subject, &letter.summary),
                _ => None,
            };
            if let Some(reason) = reason {
                let advice = if override_junk.is_none() {
                    junk::advice(
                        &out.patterns,
                        plan,
                        &letter.sender,
                        &letter.subject,
                        received,
                        reason,
                        &letter.summary,
                    )
                } else {
                    None
                };
                let keep = advice.as_ref().is_some_and(|a| a.keep);
                letter.learning = advice.map(|a| a.note);
                if !keep {
                    letter.junk = Some(reason.to_owned());
                    out.letters.push(letter);
                    continue;
                }
            }
        }
        if received >= cutoff && (incoming || url.to_ascii_lowercase().contains("/sent")) {
            if incoming {
                out.checked += 1
            }
            let s = &letter.subject;
            let preview = &letter.summary;
            let follow = tracked.contains(&letter.thread);
            let two_way = plan.general && incoming && sent_threads.contains(&letter.thread);
            let review=plan.reviews && (candidate(s) || re!(r"(?i)invite you to review|willing to review|respond to this invitation|your review (?:is|was) due|thanks? (?:you )?for (?:submitting your report|agreeing to review)|邀请您.{0,16}(?:评审|审阅|审稿)|审稿意见").is_match(preview));
            let paper=plan.papers && re!(r"(?i)submission|manuscript|peer review|revis|decision|acceptance|paper|article|投稿|稿件|论文|修回|退修|返修|录用").is_match(s);
            let probe = plan.general
                && !tracking::noise(s)
                && (two_way
                    || tracking::general(s, preview, incoming, false).is_some()
                    || letter.flagged
                    || !incoming
                    || (preview.is_empty() && received >= cutoff + 76 * 86400));
            let custom = incoming
                && plan.rules.iter().any(|rule| {
                    rule.from(&letter.sender)
                        && (rule.scope == "body" || rule.classify(s, "", true).is_some())
                });
            if follow || probe || custom || (incoming && (review || paper)) {
                let mail = if incoming {
                    let parsed = paths.get(&row).and_then(|p| content(p));
                    letter.reply_address = parsed
                        .as_ref()
                        .map(|m| m.reply.to_lowercase())
                        .filter(|a| !a.is_empty() && *a != letter.sender);
                    parsed
                } else {
                    sent_mail
                };
                let original = mail
                    .as_ref()
                    .map(|m| m.original.clone())
                    .unwrap_or_default();
                let body = mail
                    .as_ref()
                    .map(|m| clean(&m.text.chars().take(14000).collect::<String>()))
                    .unwrap_or_default();
                let own_body = mail
                    .as_ref()
                    .map(|m| {
                        clean(
                            &tracking::own_text(&m.text)
                                .chars()
                                .take(14000)
                                .collect::<String>(),
                        )
                    })
                    .unwrap_or_default();
                if auto && let Some(reason) = junk::reason(s, &own_body) {
                    let advice = junk::advice(
                        &out.patterns,
                        plan,
                        &letter.sender,
                        s,
                        received,
                        reason,
                        &own_body,
                    );
                    let keep = advice.as_ref().is_some_and(|a| a.keep);
                    letter.learning = advice.map(|a| a.note);
                    if !keep {
                        letter.junk = Some(reason.to_owned());
                        out.letters.push(letter);
                        continue;
                    }
                }
                if body.is_empty() && incoming {
                    out.missing += 1
                }
                let head = body.chars().take(800).collect::<String>();
                let paper_stage = if incoming && paper {
                    paper_state(&format!("{s}\n{head}"))
                } else {
                    None
                };
                let review_stage = if incoming && review && paper_stage != Some("notice") {
                    classify(s, &body)
                } else {
                    None
                };
                let id = if original.is_empty() {
                    format!("row:{row}:{received}")
                } else {
                    original.clone()
                };
                let mut event = Event {
                    id,
                    original,
                    subject: s.clone(),
                    sender: letter.sender.clone(),
                    received,
                    flagged: letter.flagged,
                    reply_hint: None,
                    review_info: None,
                    key: String::new(),
                    stage: String::new(),
                    due: String::new(),
                    evidence: String::new(),
                    excerpt: body.chars().take(1300).collect(),
                };
                let mut matched = false;
                if custom {
                    for rule in &plan.rules {
                        if let Some(e) =
                            rule.new_event(&event, &letter.thread, &own_body, &mut known)
                        {
                            matched = true;
                            out.events.push(e);
                        }
                    }
                }
                let task = if !matched && (follow || probe) {
                    let own = if body.is_empty() {
                        preview.as_str()
                    } else {
                        &own_body
                    };
                    let hint = if two_way {
                        tracking::reply_hint(
                            own,
                            if letter.name.is_empty() {
                                &letter.sender
                            } else {
                                &letter.name
                            },
                        )
                    } else {
                        None
                    };
                    let stage = tracking::general(s, own, incoming, follow);
                    if hint.is_some()
                        && stage != Some("closed")
                        && review_stage.is_none()
                        && paper_stage.is_none()
                    {
                        event.reply_hint = hint;
                        Some("todo")
                    } else {
                        stage.or_else(|| (incoming && letter.flagged).then_some("todo"))
                    }
                } else {
                    None
                };
                if !incoming && plan.general {
                    sent_threads.insert(letter.thread.clone());
                    if task.is_none() && !own_body.is_empty() {
                        event.key = letter.thread.clone();
                        event.stage = "waiting".into();
                        sent_context.insert(letter.thread.clone(), event);
                        continue;
                    }
                }
                if let Some(stage) = review_stage.or(paper_stage).or(task) {
                    let (key, (due, evidence)) = if review_stage.is_some() {
                        let raw = mail.as_ref().map(|m| m.text.as_str()).unwrap_or(&body);
                        event.review_info = Some(review_info(stage, s, raw, received));
                        (
                            paper_id(s)
                                .or_else(|| paper_id(&body.chars().take(2200).collect::<String>()))
                                .unwrap_or_default(),
                            deadline(stage, s, &body, received),
                        )
                    } else if paper_stage.is_some() {
                        (
                            topic_key(s, &body, &letter.thread),
                            task_date(stage, s, &body, received),
                        )
                    } else {
                        tracked.insert(letter.thread.clone());
                        if let Some(previous) = sent_context.remove(&letter.thread) {
                            if incoming {
                                out.events.push(previous)
                            }
                        }
                        (
                            letter.thread.clone(),
                            if stage == "todo" || stage == "waiting" {
                                tracking::when(s, &own_body, received)
                            } else {
                                Default::default()
                            },
                        )
                    };
                    if !incoming && url.starts_with("local://") {
                        local_sent.insert(event.id.clone());
                    }
                    event.key = key;
                    event.stage = stage.into();
                    event.due = due;
                    event.evidence = evidence;
                    out.events.push(event);
                }
            }
        }
        if incoming {
            out.letters.push(letter)
        }
    }
    link_sent_copies(&mut out.events, &local_sent);
    out.letters.reverse();
    connect_titles(&mut out.events);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn conference_receipts() {
        let receipt = "Conference 2027 has received your submission titled A study of peer review";
        assert_eq!(paper_state(receipt), Some("notice"));
        assert_eq!(
            paper_state(&format!("Action required: {receipt}")),
            Some("todo")
        );
        assert_eq!(
            paper_state(&format!("{receipt} and Please Confirm Your Results")),
            Some("notice")
        );
        assert_eq!(
            paper_state(
                "Annual Meeting Commitment Site has received your submission titled Major revisions\nNo response required."
            ),
            Some("notice")
        );
        assert_eq!(
            paper_state(&format!(
                "{receipt}\nPlease confirm the author list by Jan 2, 2027."
            )),
            Some("todo")
        );
        assert_eq!(
            paper_state(&format!(
                "{receipt}\nYou must upload the camera-ready manuscript."
            )),
            Some("todo")
        );
        assert_eq!(
            paper_state(&format!("{receipt}\nMajor revisions required")),
            Some("revise")
        );
        assert_eq!(
            paper_state("Your manuscript is under review"),
            Some("waiting")
        );
    }
    #[test]
    fn publication() {
        assert_eq!(paper_state("Submission confirmation"), Some("waiting"));
        assert_eq!(
            paper_state("Decision on manuscript\nMajor revision required"),
            Some("revise")
        );
        assert_eq!(
            paper_state("Your manuscript has been accepted"),
            Some("accepted")
        );
        assert_eq!(
            paper_state("Reviewer invitation for a major revision"),
            None
        );
        assert_eq!(
            topic_key("Paper XYZ-D-26-01723", "", "thread:a:1"),
            topic_key(
                "Revision required",
                "Manuscript XYZ-D-26-01723",
                "thread:a:2"
            )
        );
        assert_eq!(
            tracking::general("Please confirm the appointment", "", true, false),
            Some("todo")
        );
        assert!(tracking::general("Our newsletter", "click to unsubscribe", true, false).is_none());
    }
    #[test]
    fn dedup_papers() {
        assert_eq!(
            topic_key(
                "A 2026 has received your submission A sufficiently long manuscript title",
                "",
                "thread:a:1"
            ),
            topic_key(
                "A 2026 has received your submission A sufficiently long manuscript title",
                "",
                "thread:b:2"
            )
        );
        assert_eq!(
            topic_key("Review ABC-D-26-01234R1", "", ""),
            "paper:ABC-D-26-01234"
        );
        assert_eq!(paper_state("稿件录用文章发表服务"), None);
        assert_eq!(paper_state("您的论文已被录用"), Some("accepted"));
        assert_eq!(
            paper_state("Decision\nYour paper was not accepted"),
            Some("closed")
        );
    }
    #[test]
    fn active_correspondence() {
        let dir = std::env::temp_dir().join(format!("threadahead-{}", std::process::id()));
        fs::create_dir(&dir).unwrap();
        let db = Connection::open_in_memory().unwrap();
        db.execute_batch("CREATE TABLE mailboxes(url); CREATE TABLE messages(subject_prefix,subject,sender,date_received,flagged,summary,mailbox,read,conversation_id,deleted);
        CREATE TABLE addresses(address,comment); CREATE TABLE subjects(subject); CREATE TABLE summaries(summary);
        CREATE TABLE recipients(message,address,type);
        CREATE TABLE labels(message_id,mailbox_id); INSERT INTO mailboxes VALUES ('imap://A/INBOX'),('imap://A/Sent');
        INSERT INTO subjects VALUES ('Test request'); INSERT INTO addresses VALUES ('editor@example.org','Office');
        INSERT INTO messages VALUES ('',1,1,unixepoch()-200,0,NULL,1,1,101,0),('Re: ',1,1,unixepoch()-100,0,NULL,2,1,101,0),('Re: ',1,1,unixepoch()-50,0,NULL,1,0,101,0);").unwrap();
        db.execute_batch(
            "ALTER TABLE messages ADD COLUMN date_sent INTEGER;
            UPDATE messages SET date_sent=1234 WHERE rowid=2;
            ALTER TABLE messages ADD COLUMN message_id INTEGER NOT NULL DEFAULT 0;
            INSERT INTO addresses VALUES ('OTHER@example.org','Other');
            INSERT INTO recipients VALUES (2,1,0),(2,2,1);",
        )
        .unwrap();
        for n in 1..=3 {
            let msg = format!(
                "Message-ID: <mail{n}@example.org>\r\nReply-To: helper@example.org\r\nTo: Self <self@example.org>, Other <other@example.org>\r\nCc: Team <team@example.org>, Third <third@example.org>\r\nBcc: hidden@example.org\r\nContent-Type: text/plain\r\n\r\nTest body {n}\r\n"
            );
            let path = dir.join(format!("{n}.emlx"));
            fs::write(&path, format!("{}\n{msg}", msg.len())).unwrap();
            let data = content(&path).unwrap();
            assert!(data.text.contains("Test body"));
            assert_eq!(data.reply, "helper@example.org");
            assert_eq!(data.recipients, "self@example.org, other@example.org");
            assert_eq!(data.cc, "team@example.org, third@example.org");
            assert!(
                !serde_json::to_string(&data)
                    .unwrap()
                    .contains("hidden@example.org")
            );
            fs::remove_file(path).unwrap();
        }
        let mut plan = tracking::Plan {
            junk: HashMap::new(),
            pause_learning: false,
            excluded_samples: Default::default(),
            general: true,
            reviews: false,
            papers: false,
            threads: vec!["thread:A:101".into()],
            rules: vec![],
        };
        let sent_file = dir.join("2.emlx");
        for (subject, headers, parent) in [
            (
                "Re: request",
                "In-Reply-To: <one@example.org>\r\nReferences: <old@example.org>",
                Some("one@example.org"),
            ),
            (
                "Re: request",
                "References: <old@example.org> <one@example.org>",
                Some("one@example.org"),
            ),
            ("Fwd: request", "In-Reply-To: <one@example.org>", None),
            (
                "Re: request",
                "Auto-Submitted: auto-replied\r\nIn-Reply-To: <one@example.org>",
                None,
            ),
            (
                "Re: request",
                "In-Reply-To: <one@example.org> <two@example.org>",
                None,
            ),
            ("Re: request", "X-Test: no-parent", None),
        ] {
            let msg = format!("Subject: {subject}\r\n{headers}\r\n\r\nThanks\r\n");
            fs::write(&sent_file, format!("{}\n{msg}", msg.len())).unwrap();
            let batch = collect(&dir, &db, &plan).unwrap();
            let sent = serde_json::to_value(&batch.sent[0]).unwrap();
            assert_eq!(sent["inReplyTo"].as_str(), parent, "{headers}");
        }
        fs::remove_file(sent_file).unwrap();
        let result = collect(&dir, &db, &plan).unwrap();
        assert_eq!(result.letters.len(), 2);
        assert_eq!(result.sent.len(), 1);
        let sent = serde_json::to_value(&result.sent[0]).unwrap();
        assert_eq!(sent["sentAt"], 1234);
        assert_eq!(sent["sentNames"][0], "Office");
        assert_eq!(sent["localCopy"], false);
        assert!(
            result.sent[0]
                .sent_to
                .as_ref()
                .unwrap()
                .contains(&"other@example.org".to_string())
        );
        assert_eq!(
            result
                .events
                .iter()
                .map(|e| e.stage.as_str())
                .collect::<Vec<_>>(),
            ["todo", "waiting", "todo"]
        );
        plan.threads.clear();
        assert!(collect(&dir, &db, &plan).unwrap().events.is_empty());
        // No trigger in the indexed preview or the first 650 characters.
        db.execute_batch("INSERT INTO summaries VALUES('Good news on my side.'); UPDATE messages SET summary=1 WHERE rowid=3;").unwrap();
        for (n, body) in [
            (2, "Here is an update on our project.".to_owned()),
            (
                3,
                format!(
                    "{} Would you like to meet tomorrow?",
                    "We made progress. ".repeat(50)
                ),
            ),
        ] {
            let msg = format!(
                "Message-ID: <reply{n}@example.org>\r\nContent-Type: text/plain\r\n\r\n{body}\r\n"
            );
            fs::write(
                dir.join(format!("{n}.emlx")),
                format!("{}\n{msg}", msg.len()),
            )
            .unwrap();
        }
        let recovered = collect(&dir, &db, &plan).unwrap();
        assert_eq!(recovered.events.len(), 2);
        assert_eq!(recovered.events[0].key, recovered.events[1].key);
        assert_eq!(recovered.events[1].stage, "todo");
        assert!(
            recovered.events[1]
                .reply_hint
                .as_ref()
                .unwrap()
                .contains("Office")
        );
        plan.general = false;
        assert!(collect(&dir, &db, &plan).unwrap().events.is_empty());
        plan.general = true;
        for n in [2, 3] {
            fs::remove_file(dir.join(format!("{n}.emlx"))).unwrap();
        }
        db.execute_batch("INSERT INTO mailboxes VALUES('imap://A/Junk'),('imap://A/%5BGmail%5D/Spam'),('imap://A/Junk%20E-mail');
        INSERT INTO subjects VALUES ('Action required: test payment'),('Submit your article for our special issue');
        INSERT INTO messages(subject_prefix,subject,sender,date_received,flagged,summary,mailbox,read,conversation_id,deleted) VALUES ('',2,1,unixepoch()-30,0,NULL,3,0,105,0),('',3,1,unixepoch()-20,0,NULL,1,0,106,0),('',2,1,unixepoch()-10,0,NULL,1,0,107,0),('',2,1,unixepoch()-5,0,NULL,5,0,108,1);
        INSERT INTO labels VALUES(6,4);").unwrap();
        let scan = collect(&dir, &db, &plan).unwrap();
        assert_eq!(scan.letters.iter().filter(|l| l.junk.is_some()).count(), 3);
        assert_eq!(
            scan.letters.iter().map(|l| l.row).collect::<Vec<_>>(),
            [6, 5, 4, 3, 1]
        );
        assert!(scan.events.is_empty());
        let blocked = scan.letters.iter().find(|l| l.row == 4).unwrap();
        let key = format!(
            "{}:{}:{}",
            blocked.received, blocked.sender, blocked.subject
        );
        plan.junk.insert(key.clone(), false);
        let rescued = collect(&dir, &db, &plan).unwrap();
        assert!(
            rescued
                .letters
                .iter()
                .find(|l| l.row == 4)
                .unwrap()
                .junk
                .is_none()
        );
        assert_eq!(rescued.events.len(), 1);
        assert_eq!(rescued.events[0].stage, "todo");
        plan.junk.insert(key, true);
        let manual = collect(&dir, &db, &plan).unwrap();
        assert_eq!(
            manual
                .letters
                .iter()
                .find(|l| l.row == 4)
                .unwrap()
                .junk
                .as_deref(),
            Some("手动标记")
        );
        assert!(manual.events.is_empty());
        db.execute_batch(
            "INSERT INTO mailboxes VALUES ('imap://A/All%20Mail');
        INSERT INTO messages VALUES ('',1,1,unixepoch()-9000000,0,NULL,6,1,111,0,1234,71);
        INSERT INTO labels VALUES (8,2);INSERT INTO recipients VALUES(8,2,0);",
        )
        .unwrap();
        let archival = collect(&dir, &db, &plan).unwrap();
        assert!(archival.sent.iter().any(|m| m.message_token == 71));
        assert!(!archival.letters.iter().any(|m| m.message_token == 71));
        assert!(archival.events.is_empty());
        db.execute_batch("INSERT INTO labels VALUES(8,1); DELETE FROM recipients WHERE message=8; INSERT INTO recipients VALUES(8,1,2);").unwrap();
        let both = collect(&dir, &db, &plan).unwrap();
        let dual = both.sent.iter().find(|l| l.row == 8).unwrap();
        assert_eq!(dual.sent_to.as_ref().unwrap().len(), 0);
        assert!(
            both.letters
                .iter()
                .any(|l| l.row == 8 && l.sent_to.is_none())
        );
        db.execute_batch("DELETE FROM recipients WHERE message=8; DELETE FROM labels WHERE message_id=8; DELETE FROM messages WHERE rowid=8;").unwrap();
        // A user correction on the previous issue teaches the next one,
        // but never automatically pulls a provider-quarantined copy out.
        let sample =
            "10:editor@example.org:Submit your article for our special issue 2025".to_owned();
        plan.junk.insert(sample.clone(), false);
        db.execute_batch("INSERT INTO subjects VALUES ('Submit your article for our special issue 2026');
        INSERT INTO messages(subject_prefix,subject,sender,date_received,flagged,summary,mailbox,read,conversation_id,deleted) VALUES ('',4,1,unixepoch()-9,0,NULL,1,0,109,0),('',4,1,unixepoch()-8,0,NULL,3,0,110,0);").unwrap();
        let learned = collect(&dir, &db, &plan).unwrap();
        let local = learned.letters.iter().find(|l| l.row == 8).unwrap();
        let junk = learned.letters.iter().find(|l| l.row == 9).unwrap();
        assert!(local.junk.is_none() && local.learning.is_some());
        assert!(junk.junk.is_some() && junk.learning.is_some());
        plan.junk.remove(&sample);
        let undone = collect(&dir, &db, &plan).unwrap();
        assert!(
            undone
                .letters
                .iter()
                .filter(|l| l.row >= 8)
                .all(|l| l.junk.is_some() && l.learning.is_none())
        );
        fs::remove_dir(dir).unwrap();
    }
    #[test]
    fn duplicated_sent_copy() {
        let base = Event {
            id: "origin".into(),
            original: "origin".into(),
            sender: "sender@example.org".into(),
            subject: "Re: Joining".into(),
            received: 100,
            key: "thread:server:5".into(),
            stage: "todo".into(),
            due: String::new(),
            evidence: String::new(),
            excerpt: "I will send the forms".into(),
            flagged: false,
            reply_hint: None,
            review_info: None,
        };
        let mut duplicate = base.clone();
        duplicate.id = "copy".into();
        duplicate.key = "thread:local:5".into();
        let mut other = duplicate.clone();
        other.id = "other".into();
        other.excerpt = "A different request".into();
        let mut events = [base, duplicate, other];
        link_sent_copies(
            &mut events,
            &["copy".into(), "other".into()].into_iter().collect(),
        );
        assert_eq!(events[0].key, events[1].key);
        assert_ne!(events[0].key, events[2].key);
    }
    #[test]
    fn paths() {
        assert!(load(Path::new("/Users"), "/etc/hosts").is_err());
    }
}
