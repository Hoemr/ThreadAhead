<p align="center">
  <img src="docs/icon.png" width="108" alt="ThreadAhead 折纸 T">
</p>
<h1 align="center">ThreadAhead</h1>
<p align="center"><strong>让重要的邮件都有下文。</strong></p>
<p align="center">在自己的 Mac 上，把 Apple Mail 里的往来整理成事项，记住下一步该谁行动。</p>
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

准备一台运行 **macOS 15 或更高版本的 Apple Silicon Mac**，安装 Xcode 和支持 Rust 2024 的稳定版 Rust。在项目根目录运行以下命令。首次构建会下载依赖。

```sh
make demo
```

先在「找工作」里切换岗位，再到「做研究」看不同稿件的期限，或点开「接项目」逐封查看合同进展。示例使用虚构邮件，无需邮箱权限或 AI 密钥。按 <kbd>⌘</kbd> <kbd>Q</kbd> 退出示例，再启动正式应用。

```sh
make test
open build/ThreadAhead.app
```

1. 在 Apple Mail 中同步账户，打开 ThreadAhead，选择通用追踪或一个工作场景。
2. 在「系统设置 → 隐私与安全性」中允许 ThreadAhead 完全磁盘访问，重新打开应用。
3. 打开「今日」，点选一项，就能核对相关邮件和期限依据。

**界面语言** · 在欢迎页或「设置 → 常规 → 界面语言」选择跟随系统、简体中文或 English。回信语言在「写作偏好」中单独设置。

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

## 隐私与权限

| 功能 | 数据与限制 |
| --- | --- |
| 本地追踪 | 只读 Apple Mail 的 V10 索引和已同步邮件。完全磁盘访问是范围较广的系统权限。系统格式变化或同步不完整可能造成遗漏，重要日期请核对原信。 |
| AI 助手 | 默认关闭。启用后会把选择的内容发给配置的服务。「设置 → 数据与权限」可以查看或关闭自动分析。 |
| 原信回复 | 需要自动化和辅助功能权限，粘贴正文会覆盖剪贴板。最后由你手动发送。已发送记录不能证明对方收到。 |
| 本地历史 | 摘录、手动状态和草稿保存在 `~/Library/Application Support/ThreadAhead/`，未单独加密。反馈问题请勿上传这个目录。 |

## 参与贡献

ThreadAhead 用 SwiftUI 构建界面，用 Rust 解析邮件和识别事项。可以从 [Tracking.swift](Tracking.swift)、[SmartGroups.swift](SmartGroups.swift) 或 [src/tracking.rs](src/tracking.rs) 入手。贡献新场景时，请提供虚构邮件主题、预期的状态变化和一条例外情况。

提交修改前请运行 `make test`。更多配置、升级和本机诊断说明见[使用指南](GUIDE.md)。

[MIT 许可证](LICENSE)
