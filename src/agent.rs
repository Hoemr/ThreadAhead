use super::*;
use mail_parser::MimeHeaders;
use serde_json::{Value, json};
use std::{ffi::CStr, io::Write, os::unix::fs::OpenOptionsExt};
use toml_edit::{Array, DocumentMut, Item, Table, value};

type ResultJson = Result<Value, String>;

// Parse Codex TOML instead of replacing text in unrelated profiles.
fn codex(text: &str, command: &str, remove: bool) -> ResultJson {
    let mut doc = text
        .parse::<DocumentMut>()
        .map_err(|_| "Invalid Codex TOML")?;
    if !doc.contains_key("mcp_servers") {
        if remove {
            return Ok(json!({"text":text}));
        }
        doc["mcp_servers"] = Item::Table(Table::new());
    }
    let servers = doc["mcp_servers"]
        .as_table_like_mut()
        .ok_or("Invalid mcp_servers")?;
    if let Some(exists) = servers.get("threadahead") {
        if exists.get("command").and_then(Item::as_str) != Some(command)
            || !exists
                .get("args")
                .and_then(Item::as_array)
                .is_some_and(|args| {
                    args.len() == 1 && args.get(0).and_then(|v| v.as_str()) == Some("mcp")
                })
        {
            return Err("A different threadahead entry exists".into());
        }
        if remove {
            servers.remove("threadahead");
        }
    } else if !remove {
        let mut t = Table::new();
        t["command"] = value(command);
        let mut args = Array::new();
        args.push("mcp");
        t["args"] = value(args);
        servers.insert("threadahead", Item::Table(t));
    }
    Ok(json!({"text":doc.to_string()}))
}

fn safe_name(raw: &str) -> String {
    let last = raw
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or_default()
        .trim()
        .trim_start_matches('.');
    let clean: String = last
        .chars()
        .filter(|c| !c.is_control() && *c != ':' && !('\u{202a}'..='\u{202e}').contains(c))
        .collect();
    if clean.is_empty() || clean.len() > 220 {
        "attachment.bin".into()
    } else {
        clean
    }
}

const MAX_MAIL: u64 = 64 * 1024 * 1024;

// Mail stores detached parts beside Messages, under Attachments/<row>/<part>/.
fn detached(root: &Path, path: &Path) -> Result<Vec<PathBuf>, String> {
    let row = path
        .file_name()
        .and_then(|n| n.to_str())
        .and_then(|n| n.split('.').next())
        .filter(|n| !n.is_empty() && n.bytes().all(|b| b.is_ascii_digit()))
        .ok_or("Invalid mail ID")?;
    let dir = path
        .parent()
        .and_then(Path::parent)
        .ok_or("Invalid mailbox")?
        .join("Attachments")
        .join(row);
    if !dir.exists() {
        return Ok(vec![]);
    }
    if !dir.starts_with(root) || dir.canonicalize().ok().as_ref() != Some(&dir) {
        return Err("Invalid attachment directory".into());
    }
    let mut files = Vec::new();
    for entry in fs::read_dir(dir)
        .map_err(|_| "Cannot read attachments")?
        .flatten()
    {
        if !entry.file_type().is_ok_and(|t| t.is_dir()) {
            continue;
        }
        for file in fs::read_dir(entry.path())
            .map_err(|_| "Cannot read part")?
            .flatten()
        {
            if file.file_type().is_ok_and(|t| t.is_file())
                && !file.file_name().to_string_lossy().starts_with('.')
            {
                files.push(file.path());
            }
        }
    }
    files.sort();
    Ok(files)
}

fn export(dir: &Path, name: &str, bytes: &[u8]) -> ResultJson {
    if dir.canonicalize().ok().as_deref() != Some(dir) || !dir.is_dir() {
        return Err("Reselect the attachment folder in ThreadAhead".into());
    }
    let dest = dir.join(safe_name(name));
    let mut out = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(&dest)
        .map_err(|e| format!("Cannot create attachment: {e}"))?;
    if let Err(e) = out.write_all(bytes) {
        let _ = fs::remove_file(&dest);
        return Err(e.to_string());
    }
    Ok(json!({"path":dest,"size":bytes.len()}))
}

fn mail(root: &Path, request: &Value) -> ResultJson {
    let path = inbox::mail_path(root, request["path"].as_str().ok_or("Message unavailable")?)?;
    let (bytes, total) = inbox::read_emlx(&path, MAX_MAIL).ok_or("Cannot read message")?;
    if total != bytes.len() as u64 {
        return Err("Message incomplete or larger than 64 MiB. Open it in Mail.".into());
    }
    let m = MessageParser::default()
        .parse(&bytes)
        .ok_or("Cannot parse message")?;
    if request["op"] == "read_email" {
        let text = m.body_text(0).unwrap_or_default();
        let offset = request["offset"].as_u64().unwrap_or(0) as usize;
        let mut chars = text.chars().skip(offset);
        let body: String = chars.by_ref().take(24000).collect();
        let next = chars.next().map(|_| offset + 24000);
        return Ok(
            json!({"text":body,"next_offset":next,"attachment_count":m.attachment_count(),
         "to":inbox::address_list(m.to()),"cc":inbox::address_list(m.cc()),"reply_to":inbox::address_list(m.reply_to().or_else(||m.from()))}),
        );
    }
    let mut parts = detached(root, &path)?;
    let save = request["op"] == "save_attachment";
    let wanted = request["attachment_id"].as_u64().unwrap_or(0) as usize;
    let mut entries = vec![];
    let mut add = |name: &str,
                   mime: &str,
                   embedded: &[u8],
                   external: Option<&Path>|
     -> Result<Option<Value>, String> {
        let id = entries.len() + 1;
        let size = if let Some(p) = external {
            p.metadata().map_err(|_| "File unavailable")?.len()
        } else {
            embedded.len() as u64
        };
        let name = safe_name(name);
        let available = size > 0 && size <= MAX_MAIL;
        entries.push(
            json!({"attachment_id":id,"name":name,"mime":mime,"size":size,"available":available}),
        );
        if save && wanted == id {
            if !available {
                return Err("Attachment unavailable or too large. Download it in Mail.".into());
            }
            let dir = Path::new(request["directory"].as_str().ok_or("Export disabled")?);
            if let Some(p) = external {
                if p.canonicalize().ok().as_deref() != Some(p) {
                    return Err("Invalid attachment path".into());
                }
                return export(
                    dir,
                    &name,
                    &fs::read(p).map_err(|_| "Cannot read attachment")?,
                )
                .map(Some);
            }
            return export(dir, &name, embedded).map(Some);
        }
        Ok(None)
    };
    for part in m.attachments() {
        let name = part.attachment_name().unwrap_or("attachment.bin");
        let mime = part
            .content_type()
            .map(|c| format!("{}/{}", c.ctype(), c.subtype().unwrap_or("unknown")))
            .unwrap_or("application/octet-stream".into());
        let external = parts
            .iter()
            .position(|p| p.file_name().and_then(|s| s.to_str()) == Some(name))
            .map(|i| parts.remove(i));
        let data = part.contents();
        let file = if data.is_empty() {
            external.as_deref()
        } else {
            None
        };
        if let Some(result) = add(name, &mime, data, file)? {
            return Ok(result);
        }
    }
    for part in parts {
        if let Some(result) = add(
            &part.file_name().unwrap().to_string_lossy(),
            "application/octet-stream",
            &[],
            Some(&part),
        )? {
            return Ok(result);
        }
    }
    if save {
        return Err("Unknown attachment ID".into());
    }
    Ok(json!({"attachments":entries}))
}

fn run(raw: &str) -> ResultJson {
    let r: Value = serde_json::from_str(raw).map_err(|_| "Invalid local request")?;
    match r["op"].as_str() {
        Some("codex") => codex(
            r["text"].as_str().ok_or("Missing config")?,
            r["command"].as_str().ok_or("Missing command")?,
            r["remove"] == true,
        ),
        Some("read_email" | "list_attachments" | "save_attachment") => {
            let root = PathBuf::from(std::env::var_os("HOME").ok_or("No home directory")?)
                .join("Library/Mail/V10");
            mail(&root, &r)
        }
        _ => Err("Invalid native operation".into()),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn agent_native(request: *const c_char) -> *mut c_char {
    let request = unsafe { CStr::from_ptr(request) }.to_string_lossy();
    let result = std::panic::catch_unwind(|| run(&request))
        .unwrap_or_else(|_| Err("Cannot process local request".into()))
        .unwrap_or_else(|error| json!({"error":error}));
    CString::new(result.to_string()).unwrap().into_raw()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn codex_edit() {
        let original = "# preserve\nmodel = \"a\"\n[mcp_servers.other]\ncommand = \"other\"\n";
        let add = codex(original, "/App With Spaces/bin", false).unwrap();
        let text = add["text"].as_str().unwrap();
        assert!(text.contains("# preserve") && text.contains("mcp_servers.other"));
        assert_eq!(codex(text, "/App With Spaces/bin", false).unwrap(), add);
        assert!(codex(text, "/different", true).is_err());
        assert!(
            !codex(text, "/App With Spaces/bin", true).unwrap()["text"]
                .as_str()
                .unwrap()
                .contains("threadahead")
        );
    }
    #[test]
    fn agent_parts() {
        let d = std::env::temp_dir().join(format!("threadahead-agent-{}", std::process::id()));
        fs::create_dir(&d).unwrap();
        let root = d.canonicalize().unwrap();
        fs::create_dir(root.join("Messages")).unwrap();
        let detached = root.join("Attachments/42/3");
        fs::create_dir_all(&detached).unwrap();
        fs::write(detached.join("separate.pdf"), b"document").unwrap();
        let mime = "From: hello@example.org\r\nMIME-Version: 1.0\r\nContent-Type: multipart/mixed; boundary=test\r\n\r\n--test\r\nContent-Type: text/plain\r\n\r\nHello\r\n--test\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename=\"../proof.txt\"\r\nContent-Transfer-Encoding: base64\r\n\r\nYWJj\r\n--test--\r\n";
        fs::write(
            root.join("Messages/42.emlx"),
            format!("{}\n{mime}", mime.len()),
        )
        .unwrap();
        let mut req = json!({"op":"list_attachments","path":"Messages/42.emlx","directory":root});
        assert_eq!(
            mail(&root, &req).unwrap()["attachments"]
                .as_array()
                .unwrap()
                .len(),
            2
        );
        req["op"] = json!("save_attachment");
        req["attachment_id"] = json!(1);
        mail(&root, &req).unwrap();
        assert_eq!(fs::read(root.join("proof.txt")).unwrap(), b"abc");
        assert!(mail(&root, &req).is_err());
        req["attachment_id"] = json!(2);
        mail(&root, &req).unwrap();
        assert_eq!(fs::read(root.join("separate.pdf")).unwrap(), b"document");
        req["path"] = json!("../42.emlx");
        assert!(mail(&root, &req).is_err());
        fs::remove_dir_all(&root).unwrap();
    }
}
