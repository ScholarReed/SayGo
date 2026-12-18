<div align="center">
  <img src="Resources/Artwork/Goldwing.png" width="112" alt="SayGo icon">
  <h1>SayGo</h1>
  <p>Talk instead of type, and let Skydive work your Mac.</p>
  <p><a href="README.md">简体中文</a> · <strong>English</strong></p>
</div>

![SayGo running a spoken command](Resources/Screenshots/home-en.jpg)

SayGo is a native macOS app. While it runs, what you say is transcribed and checked: is this something the computer should do? If it is, SayGo hands it to [Skydive](https://chatgpt.com). Small talk and thinking out loud are ignored. While Skydive works, SayGo lists every click, keystroke and screen so you can follow along and stop it at any point.

You don't have to use your voice. Claude Code, Codex and other MCP clients can send tasks too, and get the steps and screenshots back.

SayGo is an independent open source project. It is not affiliated with OpenAI or any model provider. Skydive does the actual work on your Mac and needs your own account.

## Screenshots

<table>
  <tr>
    <td width="50%"><img src="Resources/Screenshots/tasks-en.jpg" alt="Tasks"></td>
    <td width="50%"><img src="Resources/Screenshots/history-en.jpg" alt="History"></td>
  </tr>
  <tr>
    <td>Tasks: the list on the left; Skydive's answer, the screen and each action on the right.</td>
    <td>History: whether each sentence counted as a command, how sure SayGo was, and how long it took.</td>
  </tr>
  <tr>
    <td><img src="Resources/Screenshots/models-en.jpg" alt="Models"></td>
    <td><img src="Resources/Screenshots/lab-en.jpg" alt="Command lab"></td>
  </tr>
  <tr>
    <td>Models: offline models are built in. You can also use OpenAI, DeepSeek, Doubao, Ollama and 30+ other services.</td>
    <td>Command lab: type a sentence to see whether it would run, or compare two models side by side.</td>
  </tr>
  <tr>
    <td><img src="Resources/Screenshots/ai-tools-en.jpg" alt="AI tool access"></td>
    <td><img src="Resources/Screenshots/tasks-dark.jpg" alt="Dark mode"></td>
  </tr>
  <tr>
    <td>AI tool access: copy the setup for Claude Code or Codex, and choose whether new tasks need your OK.</td>
    <td>Follows the system's dark mode. The interface comes in English and Chinese.</td>
  </tr>
</table>

## Install

You need a Mac with Apple silicon running macOS 26 or later.

1. Download `SayGo.zip` from [Releases](../../releases) and move SayGo to Applications. Releases are notarized by Apple, so macOS will open them without complaint.
2. Open SayGo and click **Allow access**. A small window shows up next to System Settings; drag SayGo into the list as it shows you.

   <img src="Resources/Screenshots/access-en.jpg" width="520" alt="The drag-to-allow window">

3. Click **Start listening** or press `⌘L`, then say “Open Calculator”.

No Skydive? Set **After a command** to **Log only** and SayGo will just transcribe and classify, without touching your Mac.

SayGo checks for new versions on its own. Updates are signed and verified before they install.

## Use it from Claude Code or Codex

Copy the setup from **Settings → AI tool access**, or add this to your MCP settings:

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

Your AI tool can then send work with `skydive_submit`, follow each step and the latest screen with `skydive_watch`, and stop it with `skydive_cancel`. There's also `skydive_status` for progress, `skydive_wait` and `skydive_result` for the outcome, and `saygo_health` for an overall check. Run `saygoctl --help` for the command line.

By default every task waits for your approval. If you switch to running tasks directly, any app under your account can use SayGo to control the Mac, so read the [security policy](.github/SECURITY.md) first.

## Privacy

There are no analytics. Audio is never written to disk, service keys live in the Keychain, and screen captures stay in memory. Audio or text only goes to a cloud service if you pick one.

SayGo only records clicks and keys sent by the Skydive process, never your own keyboard or mouse, and it hides what's typed into password fields. To tell when a task is done, it takes a read-only look at Skydive's local task status. Skydive's encrypted conversations are never read.

Permissions it asks for:

| Permission | What it's for | Without it |
| --- | --- | --- |
| Microphone | Hearing you | No listening, but you can still create tasks by hand |
| Accessibility | Typing commands into Skydive and reading the clicks and keys it sends | Log only |
| Screen Recording | Showing the screen while a task runs. Off by default | Each step is still listed |

## Build from source

Install Xcode 26 or later. The first build downloads a speech model of about 60 MB and checks its checksum.

```sh
git clone https://github.com/ScholarReed/SayGo.git && cd SayGo
zsh Scripts/bootstrap.sh
swift build
SAYGO_CLI="$(swift build --show-bin-path)/saygoctl" swift test
zsh Scripts/package.sh     # creates dist/SayGo.app
```

Local builds are signed ad hoc, so macOS may ask for permissions again after every build. Set `SAYGO_SIGN_IDENTITY` to your own developer identity before running `Scripts/package.sh` and it won't keep asking.

## Contributing

Issues and pull requests are welcome, in English or Chinese. Have a look at [Contributing](.github/CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md) first. Please report security problems privately as described in the [security policy](.github/SECURITY.md). Changes for each version are in the [changelog](CHANGELOG.md).

## Friends

[LINUX DO](https://linux.do/), a community for developers and tinkerers.

## License

[MIT](LICENSE). Product names and logos belong to their owners.
