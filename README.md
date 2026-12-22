<p align="center">
  <img src="docs/icon.png" width="108" alt="ThreadAhead paper T">
</p>
<h1 align="center">ThreadAhead</h1>
<p align="center"><strong>Your inbox remembers what matters.</strong></p>
<p align="center">A local-first companion for Apple Mail that turns conversations into tasks and tracks what happens next.</p>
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

On an **Apple Silicon Mac** running **macOS 15 or later**, install Xcode and a stable Rust toolchain with Rust 2024 support. Run this from the project root to try the app with fictional messages. The first build downloads dependencies.

```sh
make demo
```

Try **Job search** or **Research**, then select a contract email and watch its status change. The demo needs neither mailbox access nor an AI key. Quit the demo with <kbd>⌘</kbd> <kbd>Q</kbd> before launching the full app.

```sh
make test
open build/ThreadAhead.app
```

1. Sync an account in Apple Mail. Choose general tracking or start with a preset.
2. Grant ThreadAhead **Full Disk Access** in System Settings → Privacy & Security, then reopen the app.
3. Open **Today**. Select a task to inspect the messages behind it.

**Language** · Use the welcome screen or **Settings → General → Interface language** to choose System default, English or 简体中文. Reply language is a separate preference under **Writing**.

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

## Privacy

| Capability | Access and limits |
| --- | --- |
| Local tracking | Reads Apple Mail’s local V10 index and synced messages. Full Disk Access is broad. Changes to Mail’s private storage format or incomplete sync can cause missed items. Check important dates in the original. |
| AI assistance | Off by default. Selected content goes to the service you configure. Review automatic sharing under **Settings → Data & privacy**. |
| Reply in Mail | Uses Automation and Accessibility to open the original thread and paste a reply. This replaces the clipboard. You send the message yourself. A Sent copy does not confirm delivery. |
| Local history | Excerpts, decisions and drafts live in `~/Library/Application Support/ThreadAhead/` without separate encryption. Keep this directory out of issue reports. |

## Contributing

ThreadAhead uses SwiftUI for the interface and Rust for local mail parsing and classification. Start with [Tracking.swift](Tracking.swift), [SmartGroups.swift](SmartGroups.swift) or [src/tracking.rs](src/tracking.rs). For a new workflow, include fictional subjects, expected state transitions and one message that should be ignored.

Run `make test` before submitting changes. The [detailed guide in Chinese](GUIDE.md) covers configuration, upgrades and local diagnostics.

[MIT License](LICENSE)
