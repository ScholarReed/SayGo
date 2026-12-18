<div align="center">
  <img src="Resources/Artwork/Goldwing.png" width="112" alt="SayGo 图标">
  <h1>SayGo</h1>
  <p>用说话代替打字，让 Skydive 帮你操作 Mac。</p>
  <p><strong>简体中文</strong> · <a href="README.en.md">English</a></p>
</div>

![SayGo 正在执行一条语音指令](Resources/Screenshots/home.jpg)

SayGo 是一个 macOS 原生应用。开着它，你说的话会先被转成文字，再判断是不是在让电脑做事。是指令就交给 [Skydive](https://chatgpt.com) 去执行，聊天和自言自语会被忽略。执行过程中，SayGo 会把 Skydive 的每一次点击、输入和当时的屏幕都列出来，你可以随时叫停。

除了语音，Claude Code、Codex 这类工具也能通过 MCP 把任务交给它，并拿回每一步的记录和截图。

SayGo 是个人开源项目，和 OpenAI 及各家模型服务商都没有关系。真正操作电脑的是 Skydive，需要你自己的账号。

## 截图

<table>
  <tr>
    <td width="50%"><img src="Resources/Screenshots/tasks.jpg" alt="电脑任务"></td>
    <td width="50%"><img src="Resources/Screenshots/history.jpg" alt="最近记录"></td>
  </tr>
  <tr>
    <td>电脑任务：左边是任务列表，右边是 Skydive 的答复、当时的画面和每一步操作。</td>
    <td>最近记录：每句话有没有被当成指令、有多大把握、说完到交出去用了多久。</td>
  </tr>
  <tr>
    <td><img src="Resources/Screenshots/models.jpg" alt="模型与服务"></td>
    <td><img src="Resources/Screenshots/lab.jpg" alt="指令测试"></td>
  </tr>
  <tr>
    <td>模型与服务：内置离线模型，也可以换成豆包、OpenAI、DeepSeek、Ollama 等 30 多种服务。</td>
    <td>指令测试：输入一句话，看看它会不会被执行，还能让两个模型对比着判断。</td>
  </tr>
  <tr>
    <td><img src="Resources/Screenshots/ai-tools.jpg" alt="AI 工具接入"></td>
    <td><img src="Resources/Screenshots/tasks-dark.jpg" alt="深色模式"></td>
  </tr>
  <tr>
    <td>AI 工具接入：一键复制 Claude Code、Codex 的配置，决定收到任务时要不要先问你。</td>
    <td>跟随系统切换深色模式，也有英文界面。</td>
  </tr>
</table>

## 安装

需要 Apple 芯片的 Mac，系统 macOS 26 或更新。

1. 在 [Releases](../../releases) 下载 `SayGo.zip`，解压后拖进「应用程序」。安装包经过苹果公证，打开时不会被拦下。
2. 打开 SayGo，点「开始授权」。系统设置旁边会出现一个小窗口，按提示把 SayGo 拖进列表就行。

   <img src="Resources/Screenshots/access.jpg" width="520" alt="拖动授权的小窗口">

3. 点「开始监听」或按 `⌘L`，然后说「打开计算器」试试。

没装 Skydive 也能用：把「听到指令后」改成「仅记录」，SayGo 就只做转写和判断，不碰电脑。

之后有新版本会自动提醒，更新包同样带签名，装之前会校验。

## 给 Claude Code、Codex 用

在「偏好设置 → AI 工具接入」里复制配置，或者自己加到 MCP 设置里：

```json
{
  "mcpServers": {
    "saygo": {
      "command": "/Applications/SayGo.app/Contents/Helpers/saygoctl",
      "args": ["mcp", "--client", "claude-code"]
    }
  }
}
```

接好之后，AI 工具可以用 `skydive_submit` 提交任务，用 `skydive_watch` 实时看每一步和最新画面，用 `skydive_cancel` 随时停下。另外还有查进度的 `skydive_status`、等结果的 `skydive_wait` 和 `skydive_result`，以及检查整体状态的 `saygo_health`。命令行用法见 `saygoctl --help`。

默认每个任务都要你点同意。如果改成直接执行，你账号下任何本机程序都能借它操作电脑，改之前请先看[安全说明](.github/SECURITY.md)。

## 隐私

SayGo 没有统计和遥测。录音不写进硬盘，服务密钥放在钥匙串里，执行时的截图只留在内存。你选了云端服务时，音频或文字才会发给那家服务商。

它只记录 Skydive 这个进程发出的点击和按键，不记录你自己的键盘鼠标，密码框里的内容会被隐藏。任务有没有结束，是只读地查一下 Skydive 本机的任务状态得到的，它加密的对话内容不会去读。

用到的系统权限：

| 权限 | 用来做什么 | 不给会怎样 |
| --- | --- | --- |
| 麦克风 | 听你说话 | 不能监听，但还能手动新建任务 |
| 辅助功能 | 把指令填进 Skydive，读取它发出的点击和按键 | 只能用「仅记录」 |
| 屏幕录制 | 执行时显示画面，默认关闭 | 照样记录每一步操作 |

## 从源码构建

装好 Xcode 26 或更新版本。第一次构建会下载一个约 60 MB 的语音模型，并校验摘要。

```sh
git clone https://github.com/ScholarReed/SayGo.git && cd SayGo
zsh Scripts/bootstrap.sh
swift build
SAYGO_CLI="$(swift build --show-bin-path)/saygoctl" swift test
zsh Scripts/package.sh     # 生成 dist/SayGo.app
```

本地构建用的是临时签名，每次重新构建后 macOS 可能会让你重新授权。把 `SAYGO_SIGN_IDENTITY` 设成你自己的开发者签名再运行 `Scripts/package.sh`，就不会反复要权限了。

代码分成四块：

```text
Sources/SayGoCore   音频、语音服务、模型目录、指令判断
Sources/SayGo       界面、任务队列、交给 Skydive、实时画面、授权
Sources/SayGoLink   本机通信和 MCP 协议
Sources/SayGoCLI    saygoctl 命令行
```

## 参与

发现问题或有想法，欢迎提 issue 和 PR，中文英文都行。动手前可以先看看[贡献指南](.github/CONTRIBUTING.md)和[行为准则](CODE_OF_CONDUCT.md)。安全问题请按[安全说明](.github/SECURITY.md)私下联系。每个版本改了什么写在[更新日志](CHANGELOG.md)里。

## 友情链接

[LINUX DO](https://linux.do/)：新的理想型社区。

## 许可

[MIT](LICENSE)。文中提到的产品名称和标志归各自的所有者。
