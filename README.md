<p align="center">
  <img src="docs/icon.png" width="108" alt="ThreadAhead paper T">
</p>
<h1 align="center">ThreadAhead</h1>
<p align="center"><strong>Your inbox remembers what matters.</strong></p>
<p align="center">A local-first companion for Apple Mail that turns conversations into tasks and tracks what happens next.</p>
<h3 align="center">
  <a href="https://github.com/Hoemr/ThreadAhead/releases/latest/download/ThreadAhead.dmg">↓ Download for Mac (.dmg)</a> &nbsp;·&nbsp;
  <a href="#homebrew">Homebrew</a> &nbsp;·&nbsp;
  <a href="#install-with-an-agent">Install with an agent</a>
</h3>
<p align="center"><sub>Apple Silicon &nbsp;·&nbsp; macOS 15+</sub></p>
<p align="center">
  <strong>English</strong> &nbsp;·&nbsp; <a href="README.zh-CN.md">简体中文</a>
</p>
<p align="center">
  <a href="#quick-start">Quick start</a> &nbsp; / &nbsp;
  <a href="#how-it-works">How it works</a> &nbsp; / &nbsp;
  <a href="#privacy">Privacy</a> &nbsp; / &nbsp;
  <a href="examples/delivery.json">Sample rule</a> &nbsp; / &nbsp;
  <a href="LICENSE">MIT</a>
</p>

![ThreadAhead's job search demo showing three applications and the next step for the selected role](docs/preview.png)

**Three applications. Who needs a reply today?** One recruiter wants you to confirm Thursday, another owes you feedback, and the third has closed the role. ThreadAhead keeps each application together and puts the next action in view.

## Quick start

**Apple Silicon (M-series) · macOS 15 or later** · No Xcode, Rust or API key required.

### Homebrew

With [Homebrew](https://brew.sh/) installed, run one command to install the current build from the [project tap](https://github.com/Hoemr/homebrew-tap/blob/main/Casks/threadahead.rb).

```sh
brew install --cask hoemr/tap/threadahead
```

Open **ThreadAhead** from Applications. To update later, run `brew upgrade --cask hoemr/tap/threadahead`. If you already installed the DMG, skip the second installation.

### Direct download

1. [Download ThreadAhead.dmg](https://github.com/Hoemr/ThreadAhead/releases/latest/download/ThreadAhead.dmg) and double-click it.
2. Drag **ThreadAhead** onto **Applications** in the disk window, then eject the disk.
3. Open **ThreadAhead** from Applications. Try the fictional examples before connecting Apple Mail.

### Staying up to date

Using 1.16.0? Upgrade once with the DMG or Homebrew above. From 1.17.0, open **Settings → About → Check for updates** to see the latest stable release. You can download the DMG, use the Homebrew command, ask for a reminder tomorrow or skip that version.

### First launch

> [!IMPORTANT]
> This build is ad hoc signed and has **not been notarized by Apple**. If macOS cannot verify the developer, check the [release](https://github.com/Hoemr/ThreadAhead/releases/latest) and [checksum](https://github.com/Hoemr/ThreadAhead/releases/latest/download/SHA256SUMS). Only if you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) under **System Settings → Privacy & Security → Open Anyway**. Stop if the file is damaged or macOS reports malware.

When you’re ready, sync Apple Mail and choose a tracking preset. Grant Full Disk Access to the installed app, reopen it and check **Today**.

**Language** · Switch between System default, English and 简体中文 on the welcome screen or under **Settings → General → Interface language**. Reply language is a separate preference under **Writing**.

## Install with an agent

Copy this prompt into a coding agent that can work on your Mac.

```text
Check for Apple Silicon and macOS 15+, download ThreadAhead.dmg and SHA256SUMS from the same release at https://github.com/Hoemr/ThreadAhead/releases/latest, verify the SHA-256, copy ThreadAhead to Applications, eject the disk and open the demo, stopping to ask me if an installation already exists, verification fails or macOS prompts for security or permissions, without bypassing protections or accessing my email.
```

<details>
<summary><strong>Build from source instead</strong></summary>

Install Xcode and a stable Rust toolchain with Rust 2024 support. From the repository root, run `make demo` to try the sample data. Quit with <kbd>⌘</kbd> <kbd>Q</kbd> before opening the full app.

```sh
make test
open build/ThreadAhead.app
```

To package a local build, run `make dmg`. This generates `build/ThreadAhead.dmg` and `build/SHA256SUMS` without notarization.

</details>

## How it works

![Today in ThreadAhead with priorities and recent activity, shown with sample data](docs/workspace.png)

| What you’re tracking | What stays together | What to look for |
| --- | --- | --- |
| Job applications | Messages in the same Mail conversation | Interview requests, replies and follow-ups |
| Peer reviews | Invitations, reminders and receipts by manuscript ID | Separate response and report deadlines, including revisions |
| Client work | Contract or ticket numbers across threads | Approval, handoff and completion |
| Expenses | Claims and payment updates | Missing receipts and reimbursement status |

### Follow the work

- **Today** orders priorities by deadline or personal follow-up date. Use **Remind me** to check back in three days without changing a promised delivery date.
- **Tracking rules** recognize new items and update their status. Import the [delivery template](examples/delivery.json) under **Settings → Tracking rules → New rule** and preview matches locally before saving.
- **Smart groups** collect existing items by sender, keywords, source, status or date. A task can appear in several groups. Mark it done once and every group updates.
- **Sender history** brings earlier conversations into view. Choose which messages to include in a reply, compare drafts, and check recipients before returning to Mail.

### Optional AI

Bring a Chat Completions endpoint or select a compatible CC Switch profile. Use **Settings → AI Services** to test the connection and choose what runs automatically. Interactive drafting requires streaming support. The local rules, groups and reminders work without a model.

## Agent access · MCP and CLI

Open **Settings → Agent Access**. Enable access, select accounts and save. Keep ThreadAhead running. The agent receives data from the app’s local index without a second Mail scan.

- **CC Switch** — select one or more agents and confirm the import in CC Switch.
- **Direct** — choose a client such as Codex, Claude Code or DSH, then install and restart the client. Use **Copy MCP config** for other stdio hosts.
- **CLI** — click **Install CLI** to link `~/.local/bin/threadahead`. If the directory is missing from your PATH, use the full path.

```sh
threadahead tools
threadahead search_emails --from alex --limit 5
threadahead call list_tasks '{"status":"todo"}'
```

MCP runs as `threadahead mcp` over stdio. Both interfaces use the same tool names, arguments and permissions. Use `read_email`, `get_conversation`, `list_attachments` and `save_attachment` with a returned `mail_id`. See the [tool guide](GUIDE.md#agent-接入).

**Access is off by default.** When enabled, other local processes under your Mac login can also call the tools. Attachment export, memory and local draft creation have separate permissions. There is no send, delete or mark-read tool. Agents may share results with their own model providers. Treat messages and attachments as untrusted data.

## Privacy

| Capability | Access and limits |
| --- | --- |
| Local tracking | Reads Apple Mail’s local V10 index and synced messages. Full Disk Access is broad. Changes to Mail’s private storage format or incomplete sync can cause missed items. Check important dates in the original. |
| Update checks | Once a day by default while running after you connect Apple Mail. The app requests public release information from GitHub without sending mail content or credentials. Disable under **Settings → General**. Installation is manual. |
| AI assistance | Off by default. Selected content goes to the service you configure. Review automatic sharing under **Settings → Data & privacy**. |
| Mark as Read | Browsing and completing a task leave read status unchanged. Choose **Mark as Read** to update Apple Mail via Automation. In **Unread**, one click marks all messages matching the current account and search filters as read. |
| Reply in Mail | Uses Automation and Accessibility to open the original thread and paste a reply. This replaces the clipboard. You send the message yourself. A Sent copy does not confirm delivery. |
| Local history | Excerpts, decisions and drafts live in `~/Library/Application Support/ThreadAhead/` without separate encryption. Keep this directory out of issue reports. |

## Contributing

ThreadAhead uses SwiftUI for the interface and Rust for local mail parsing and classification. Start with [Tracking.swift](Tracking.swift), [SmartGroups.swift](SmartGroups.swift) or [src/tracking.rs](src/tracking.rs). For a new workflow, include fictional subjects, expected state transitions and one message that should be ignored.

Run `make test` before submitting changes. The [detailed guide in Chinese](GUIDE.md) covers configuration, upgrades and local diagnostics.

[MIT License](LICENSE)
