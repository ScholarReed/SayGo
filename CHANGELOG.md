# 更新日志 / Changelog

格式参考 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/)，版本号遵循[语义化版本](https://semver.org/lang/zh-CN/)。

## [未发布]

## [2.0.0] - 2026-12-17

第一个公开版本。

- 开口说话，SayGo 判断是不是指令，是就交给 Skydive 去执行，闲聊会被忽略。
- 内置离线语音和指令模型，也可以换成豆包、OpenAI、DeepSeek、Ollama 等 30 多种云端或本机服务。
- 执行时列出 Skydive 的每一次点击、按键和输入，可以回看每一步的画面，随时停止。
- Claude Code、Codex 等工具可以通过本机 MCP 提交任务，并用 `skydive_watch` 实时收到步骤和画面。
- 电脑任务、最近记录、模型与服务、指令测试四个页面，菜单栏用系统菜单就能开关监听、切换模型。
- 授权时系统设置旁会出现一个小窗口，把 SayGo 拖进列表即可，几项权限依次完成。
- 安装包经过苹果公证，内置自动更新，更新包带签名、安装前校验。
- 支持中英文界面和深色模式。

[未发布]: https://github.com/ScholarReed/SayGo/compare/v2.0.0...HEAD
[2.0.0]: https://github.com/ScholarReed/SayGo/releases/tag/v2.0.0
