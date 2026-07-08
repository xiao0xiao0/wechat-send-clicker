# WeChat Send Clicker

一个 Windows 本地小工具，用于在微信桌面版中检测当前聊天窗口的绿色“发送”按钮，并在用户主动运行脚本时点击它。

> 适用场景：你已经手动或通过其他工具把消息、文件、图片等内容放入微信输入区，只需要一个本地脚本完成最后的发送按钮点击。

## 功能特点

- 支持微信桌面版窗口识别。
- 支持按窗口标题正则过滤，降低点错窗口的风险。
- 支持 `-DryRun` 试运行，只检测不点击。
- 支持 `-Once` 单次扫描。
- 支持循环监控发送按钮，并用 `-MaxClicks` 限制点击次数。
- 默认不主动激活微信窗口；如需前台图像识别，可显式开启 `-AllowActivate`。
- 不依赖第三方 PowerShell 模块，只使用 Windows 自带 .NET / Win32 API。

## 文件说明

| 文件 | 说明 |
| --- | --- |
| `click_wechat_send.cmd` | Windows 批处理入口，便于双击或命令行调用 |
| `click_wechat_send.ps1` | 主脚本，负责查找微信窗口、识别发送按钮并点击 |
| `docs/github-web-upload.md` | GitHub 网页版上传、设置和分享教程 |
| `SECURITY.md` | 安全使用说明 |
| `CHANGELOG.md` | 版本记录 |
| `LICENSE` | MIT 开源协议 |

## 环境要求

- Windows 10 / Windows 11
- PowerShell 5.1 或更高版本
- 微信 Windows 桌面版
- 当前微信聊天窗口中已有待发送内容

## 快速开始

在项目目录中打开 PowerShell：

```powershell
.\click_wechat_send.cmd -ListWindows
```

试运行，确认脚本能识别发送按钮但不点击：

```powershell
.\click_wechat_send.cmd -Once -DryRun
```

单次点击发送按钮：

```powershell
.\click_wechat_send.cmd -Once
```

只匹配标题中包含特定关键词的微信窗口：

```powershell
.\click_wechat_send.cmd -Once -WindowTitlePattern "文件传输助手|张三"
```

循环检测，每 3 秒检查一次，最多点击 1 次：

```powershell
.\click_wechat_send.cmd -IntervalSeconds 3 -CooldownSeconds 8 -MaxClicks 1
```

## 常用参数

| 参数 | 默认值 | 说明 |
| --- | --- | --- |
| `-ListWindows` | 关闭 | 列出检测到的微信窗口，不点击 |
| `-DryRun` | 关闭 | 只显示匹配结果，不发送点击 |
| `-Once` | 关闭 | 只扫描一次，适合手动触发 |
| `-WindowTitlePattern` | 空 | 用正则表达式过滤微信窗口标题 |
| `-IntervalSeconds` | `3` | 循环模式下的扫描间隔 |
| `-CooldownSeconds` | `8` | 成功点击后的冷却时间 |
| `-MaxClicks` | `0` | 最大点击次数，`0` 表示不限制 |
| `-AllowActivate` | 关闭 | 允许脚本将微信窗口切到前台以进行图像识别 |
| `-NoUiAutomation` | 关闭 | 禁用 UI Automation 检测，只使用图像检测 |
| `-AllowAnyPosition` | 关闭 | 允许匹配任意位置的绿色按钮 |
| `-TemplatePath` | 空 | 可选发送按钮参考图；为空时使用默认按钮尺寸 |
| `-MinScore` | `12.0` | 图像检测阈值，越高越严格 |

## 推荐工作流

1. 打开微信并进入目标聊天。
2. 手动确认收件人、待发送文件和文字内容。
3. 运行：

   ```powershell
   .\click_wechat_send.cmd -Once -DryRun
   ```

4. 确认检测结果正常后运行：

   ```powershell
   .\click_wechat_send.cmd -Once -WindowTitlePattern "目标聊天标题"
   ```

## 安全提醒

这个工具会真实点击微信发送按钮。请不要把它用于垃圾消息、骚扰、冒充他人、绕过平台规则或未经确认的批量发送。

建议始终：

- 先使用 `-DryRun`。
- 使用 `-WindowTitlePattern` 限定目标窗口。
- 使用 `-Once` 或 `-MaxClicks 1` 限制点击次数。
- 发送前人工确认聊天对象和内容。
- 不在无人值守状态下长时间运行。

## 常见问题

### 提示没有找到微信窗口

先打开微信桌面版，再运行：

```powershell
.\click_wechat_send.cmd -ListWindows
```

### 找不到发送按钮

请确认：

- 当前聊天输入区已有待发送内容。
- 微信窗口没有最小化。
- 发送按钮可见。
- 先尝试 `-DryRun` 或添加 `-AllowActivate`。

### 误匹配其他绿色按钮怎么办

优先使用：

```powershell
.\click_wechat_send.cmd -Once -WindowTitlePattern "目标聊天标题" -DryRun
```

必要时关闭 `-AllowAnyPosition`，并提高 `-MinScore`。

## 免责声明

本项目仅供个人本地自动化学习和效率辅助。使用者应自行确认发送内容、收件人和使用场景，并自行承担使用脚本造成的后果。

