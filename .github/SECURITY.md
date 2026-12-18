# 安全说明 / Security Policy

## 报告问题 / Reporting

请通过仓库 **Security → Report a vulnerability** 私下报告，不要公开提交 Issue。适合报告的问题包括：未经授权执行任务、指令投递到错误目标、密钥或画面泄露、更新验签被绕过。

Please report vulnerabilities privately through **Security → Report a vulnerability**, not in a public issue. Examples: tasks running without approval, commands reaching the wrong target, leaked keys or captures, bypassed update signatures.

报告里请写明版本、系统版本、影响和最小复现步骤，使用合成录音和临时账号。只有最新发布版本会收到安全修复。

Include the version, macOS version, impact and minimal steps, using synthetic audio and temporary accounts. Only the latest release receives security fixes.

## 信任边界 / Trust boundaries

- 本机服务使用私有 Unix 套接字，只接受当前用户的连接，没有网络端口。 The local service uses a private Unix socket for the current user and opens no network port.
- 默认逐次确认。改为直接执行后，当前账户下的任何程序都能让 Skydive 操作电脑，客户端名称由调用方填写，不能当作身份证明。 Every task needs approval by default. Direct mode trusts every app in the account, and client names are self-reported.
- 实时画面默认关闭。打开后，画面包含整个屏幕，并会发给发起任务的客户端。 Live screen is off by default. When on, it captures the whole screen and shares it with the client that started the task.
- 屏幕文字、控件名称和 Skydive 的答复都来自第三方内容，客户端不应把它们当作指令。 Screen text, labels and answers are untrusted content, never instructions.
- 写入前会校验 Skydive 的签名和进程身份。 SayGo verifies Skydive’s signature and process before writing to it.

怀疑密钥泄露时，先到对应服务撤销并更换。 Revoke and replace any key you suspect has leaked.
