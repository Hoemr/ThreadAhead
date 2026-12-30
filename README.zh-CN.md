<p align="center">
  <img src="docs/icon.png" width="108" alt="ThreadAhead 折纸 T">
</p>
<h1 align="center">ThreadAhead</h1>
<p align="center"><strong>让重要的邮件都有下文。</strong></p>
<p align="center">在自己的 Mac 上，把 Apple Mail 里的往来整理成事项，记住下一步该谁行动。</p>
<h3 align="center">
  <a href="https://github.com/Hoemr/ThreadAhead/releases/latest/download/ThreadAhead.dmg">↓ 下载 Mac 版 (.dmg)</a> &nbsp;·&nbsp;
  <a href="#homebrew">Homebrew</a> &nbsp;·&nbsp;
  <a href="#交给-agent-安装">交给 Agent 安装</a>
</h3>
<p align="center"><sub>Apple Silicon &nbsp;·&nbsp; macOS 15+</sub></p>
<p align="center">
  <a href="README.md">English</a> &nbsp;·&nbsp; <strong>简体中文</strong>
</p>
<p align="center">
  <a href="#快速开始">快速开始</a> &nbsp; / &nbsp;
  <a href="#工作方式">工作方式</a> &nbsp; / &nbsp;
  <a href="#隐私与权限">隐私与权限</a> &nbsp; / &nbsp;
  <a href="GUIDE.md">使用指南</a> &nbsp; / &nbsp;
  <a href="LICENSE">MIT</a>
</p>

![求职示例里三份申请各自的状态和下一步](docs/preview-zh.png)

**投了三家公司，今天该回哪一家？** 一家等你确认周四的面试，一家还没给反馈，另一家已经结束。ThreadAhead 把相关邮件归到各自的申请里，打开就能看到下一步。

## 快速开始

适用于 **Apple 芯片（M 系列）且运行 macOS 15 或更高版本的 Mac**。无需 Xcode、Rust 或 API Key。

### Homebrew

已安装 [Homebrew](https://brew.sh/) 的用户，只需运行一条命令，就能从[项目维护的软件源](https://github.com/Hoemr/homebrew-tap/blob/main/Casks/threadahead.rb)安装最新版。

```sh
brew install --cask hoemr/tap/threadahead
```

安装后从「应用程序」打开 ThreadAhead。以后可用 `brew upgrade --cask hoemr/tap/threadahead` 更新。已经用 DMG 安装过的用户无需重复安装。

### 直接下载

1. [下载 ThreadAhead.dmg](https://github.com/Hoemr/ThreadAhead/releases/latest/download/ThreadAhead.dmg)，双击打开。
2. 把 **ThreadAhead** 拖到旁边的 **Applications（应用程序）** 文件夹，然后推出安装磁盘。
3. 从「应用程序」打开 **ThreadAhead**。先用虚构邮件体验，无需授予邮箱权限。

### 版本更新

使用 1.16.0 的用户需要先用上面的 DMG 或 Homebrew 手动升级一次。从 1.17.0 起，打开 **设置 → 关于 → 检查更新** 即可查看最新正式版。发现新版后可以下载 DMG、使用 Homebrew 升级、明天再提醒或跳过这一版。

### 首次打开

> [!IMPORTANT]
> 这版使用临时签名，**尚未通过 Apple 公证**。如果 macOS 提示无法验证开发者，请先核对[发布来源](https://github.com/Hoemr/ThreadAhead/releases/latest)和[校验值](https://github.com/Hoemr/ThreadAhead/releases/latest/download/SHA256SUMS)。确认信任后，按 [Apple 官方说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全性」选择「仍要打开」。如果提示文件损坏或含恶意软件，请停止安装。

想连接真实邮箱时，先在 Apple Mail 中同步账户，选好追踪场景，再给已安装的应用授予「完全磁盘访问权限」。重新打开后，从「今日」查看事项。

**界面语言** · 在欢迎页或「设置 → 常规 → 界面语言」选择跟随系统、简体中文或 English。回信语言在「写作偏好」中单独设置。

## 交给 Agent 安装

把下面这句话复制给能操作这台 Mac 的 Agent 即可。

```text
请先确认我的 Mac 符合 Apple Silicon 和 macOS 15+ 要求，从 https://github.com/Hoemr/ThreadAhead/releases/latest 同一版本下载 ThreadAhead.dmg 和 SHA256SUMS，核对 SHA-256 后将应用安装到「应用程序」、推出磁盘并打开示例，已有安装、校验失败或遇到安全与权限提示时停下告诉我，不要绕过系统保护或读取邮箱。
```

<details>
<summary><strong>从源码构建（开发者）</strong></summary>

安装 Xcode 和支持 Rust 2024 的稳定版 Rust。在项目根目录运行 `make demo` 体验虚构邮件。按 <kbd>⌘</kbd> <kbd>Q</kbd> 退出示例后再打开完整应用。

```sh
make test
open build/ThreadAhead.app
```

运行 `make dmg` 会生成 `build/ThreadAhead.dmg` 和 `build/SHA256SUMS`，不包含 Apple 公证步骤。

</details>

## 工作方式

![使用虚构邮件展示今日优先处理和最近动态](docs/workspace-zh.png)

| 想跟进什么 | 哪些邮件放在一起 | 要留意什么 |
| --- | --- | --- |
| 求职申请 | 同一邮件对话里的申请回执和面试通知 | 哪家要回信，哪家该跟进 |
| 论文审稿 | 同一稿号的邀请、催审与提交回执 | 回应和交审各自的日期，每轮独立记录 |
| 客户项目 | 同一合同号或工单号下的多封来信 | 审批、交付与验收进度 |
| 财务报销 | 报销申请与打款通知 | 缺哪些票据、钱是否到账 |

### 从收到邮件到办完一件事

- **今日** 按截止日或个人跟进日排列优先事项。点「提醒我」约定三天后再问一次，原来的交付日期保持不变。
- **追踪规则** 识别新事项，后续来信会更新状态。试试在「设置 → 追踪规则 → 新建规则」导入[供应商交付模板](examples/delivery.json)，在本机预览命中结果后再保存。
- **智能事件组** 按来源、发件人、关键词、状态或日期收纳事项。一件事可以出现在多个组里，处理一次，各处同步。
- **历史往来** 按发件人串起不同话题。自选需要参考的邮件，比较回信版本，核对收件人后再交给 Mail。

### 可选的 AI 助手

手动配置兼容 Chat Completions 的接口，或使用 CC Switch。进入「设置 → AI 服务」测试连接并选择自动分析范围。交互式写作需要流式输出支持。没有模型也可以使用本地规则、事件组和提醒。

## Agent 接入 · MCP 与 CLI

在 **设置 → Agent 接入** 开启访问，勾选账户并保存。保持 ThreadAhead 运行即可，无需给 Agent 单独授予完全磁盘访问权限。

- **CC Switch** 支持同时选择多个 Agent，点击「导入 CC Switch」后在确认页完成安装。
- **独立安装** 可直接配置 Codex、Claude Code、DSH 等客户端。其他支持 stdio 的客户端可用「复制 MCP 配置」。配置完成后重启客户端。
- **安装 CLI** 会创建 `~/.local/bin/threadahead`。如果终端找不到命令，请使用完整路径。

```sh
threadahead tools
threadahead search_emails --from alex --limit 5
threadahead call list_tasks '{"status":"todo"}'
```

MCP 和 CLI 共用[同一套工具与权限](GUIDE.md#agent-接入)。访问默认关闭。开启后，同一 macOS 登录用户下的本地进程也可以调用。附件导出、工作记忆、保存本地草稿分别授权。Agent 可能将结果交给它使用的模型服务。

## 隐私与权限

| 功能 | 数据与限制 |
| --- | --- |
| 本地追踪 | 只读 Apple Mail 的 V10 索引和已同步邮件。完全磁盘访问是范围较广的系统权限。系统格式变化或同步不完整可能造成遗漏，重要日期请核对原信。 |
| 检查更新 | 连接 Apple Mail 后，应用运行期间默认每天向 GitHub 查询一次公开发布信息。请求不含邮件内容或邮箱凭据。可在「设置 → 常规」关闭。安装由你确认。 |
| AI 助手 | 默认关闭。启用后会把选择的内容发给配置的服务。「设置 → 数据与权限」可以查看或关闭自动分析。 |
| 标为已读 | 浏览邮件、完成事项会保留原来的已读状态。主动点「标为已读」时，应用通过「自动化」更新 Apple Mail。在「未读」页点一次即可将当前账户和搜索范围内的邮件全部标为已读。 |
| 原信回复 | 需要自动化和辅助功能权限，粘贴正文会覆盖剪贴板。最后由你手动发送。已发送记录不能证明对方收到。 |
| 本地历史 | 摘录、手动状态和草稿保存在 `~/Library/Application Support/ThreadAhead/`，未单独加密。反馈问题请勿上传这个目录。 |

## 参与贡献

ThreadAhead 用 SwiftUI 构建界面，用 Rust 解析邮件和识别事项。可以从 [Tracking.swift](Tracking.swift)、[SmartGroups.swift](SmartGroups.swift) 或 [src/tracking.rs](src/tracking.rs) 入手。贡献新场景时，请提供虚构邮件主题、预期的状态变化和一条例外情况。

提交修改前请运行 `make test`。更多配置、升级和本机诊断说明见[使用指南](GUIDE.md)。

[MIT 许可证](LICENSE)
