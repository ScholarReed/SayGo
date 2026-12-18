# 贡献指南 / Contributing

欢迎提交问题、文档修正和代码改进，中英文都可以。较大的改动请先开一个 Issue 说明要解决的问题。

Issues and pull requests are welcome in English or Chinese. Please open an issue before starting a large change.

## 准备环境 / Set up

需要 Apple 芯片的 Mac、macOS 26 和 Xcode 26 以上版本。 Apple silicon, macOS 26 and Xcode 26 or later.

```sh
zsh Scripts/bootstrap.sh
swift build
SAYGO_CLI="$(swift build --show-bin-path)/saygoctl" swift test
swift format lint --strict -r Sources Tests Package.swift
```

测试使用隔离数据，不需要账号、密钥或 Skydive。 Tests run on isolated data without accounts, keys or Skydive.

## 提交前 / Before you open a pull request

1. 每个合并请求只做一件事，写清楚解决的问题和验证方式。 Keep each pull request to one change and say how you verified it.
2. 行为变化要补测试，包括失败和取消的情况。 Cover behavior changes with tests, including failure and cancellation.
3. 界面文案在源码里写简体中文，并在 `Design/Words.swift` 补英文，测试会检查遗漏。 Write UI text in Simplified Chinese and add English in `Design/Words.swift`. A test checks for gaps.
4. 界面改动运行 `zsh Scripts/shots.sh`，附上浅色、深色和英文截图。用 `SAYGO_SCENES=场景名` 只渲染受影响的画面。 Attach light, dark and English renders for UI changes.
5. 状态变化不能让页面跳动：给会变化的内容预留位置，提示用浮层。 State changes must not move the layout.
6. 新增依赖、模型或图标时，附上来源和许可证。 Include the source and license of new dependencies, models or icons.

请不要提交密钥、签名材料、真实录音、私人任务或能认出个人信息的截图。

Never commit keys, signing material, real recordings, private tasks or identifying screenshots.

## 常用工具 / Handy tools

| 命令 | 用途 |
| --- | --- |
| `SayGo --self-check` | 检查安装包和内置模型 / Verify the bundle and built-in models |
| `SayGo --access-guide accessibility screen` | 单独查看授权浮窗 / Show the permission panel on its own |
| `SayGo --speed-check 录音.wav` | 用当前设置测识别和判断耗时，不执行 / Time transcription and intent without running anything |
| `python3 Scripts/check-mcp.py` | 检查 MCP 通信 / Exercise the MCP transport |

贡献内容按[项目许可](../LICENSE)发布。安全问题请按[安全说明](SECURITY.md)私下报告。

Contributions are released under the [project license](../LICENSE). Report vulnerabilities as described in the [security policy](SECURITY.md).
