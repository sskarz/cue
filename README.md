<p align="center">
  <img src="docs/logo.svg" width="96" height="96" alt="Cue logo" />
</p>

<h1 align="center">Aere Cue</h1>

<p align="center">
  <strong>Open-source voice and computer-use assistant for macOS, Windows and Linux.</strong><br/>
  Tell it what you want, and it looks at your screen, then clicks and types to get it done.<br/>
  Local-first voice, streaming actions that start before you finish speaking, BYOK, zero subscription.
</p>

<p align="center">
  <a href="https://github.com/sskarz/cue/releases/latest"><strong>Download Cue (macOS)</strong></a>
  &nbsp; · &nbsp; <a href="docs/building.md">Build from source</a>
  &nbsp; · &nbsp; <a href="#meet-cue">Meet Cue</a>
  &nbsp; · &nbsp; <a href="docs/guide.md">Guide</a>
</p>

<p align="center">
  <img src="docs/cue-preview.gif" width="480" alt="Illustrated preview of Cue's ready, listening, thinking, acting, needs you, and done states" /><br/>
  <sub>Product preview · illustrated Cue states · silent</sub>
</p>

---

## Meet Cue

Cue brings voice and computer use together: ask a question about your screen, open an app, or talk through a task while you work. Bring your own API key and choose the model that works for you.

## What it can do

- **Work across your apps:** click, type, scroll, and open apps as you speak.
- **Understand your screen:** ask about what you see or get step-by-step guidance.
- **Keep you in control:** confirm sensitive actions (or toggle **"I like to live dangerously"** while keeping site checkouts & payments strictly guarded), stop or undo, and set a daily spending limit.
- **Make it yours:** use your own API key, save skills and shortcuts on Mac, or connect coding agents through MCP.
- **Keep an eye on tasks:** ask Cue to tell you when something on screen finishes.

## Five things to try

1. **"Cue, open my calendar and show me what's on tomorrow"**
2. **"What is this?"** while pointing at something
3. **"Reply to the last email and say thanks"**
4. **"Tell me when this build finishes"**
5. **"When I say good morning, open Mail then open Calendar"** (Mac)

Say "Cue" once, then keep talking: it listens until you have not used it for five minutes (1 minute to 1 hour, your choice in Settings), or until you say "sleep".

To talk without saying "Cue", press **Option + Space** (Mac), **Alt + Space** (Windows) or **Ctrl + Shift + Space** (Linux), and again to stop. Prefer typing? Press it twice.

## Privacy

Cue can recognize speech locally. Cloud transcription is optional, and screen context may be sent to the AI provider you configure. See [how it works](docs/how-it-works.md) for details.

## How to stop it

- **Stop:** press **Esc twice** or say **"stop"**
- **Pause:** move your mouse
- **Undo:** say **"undo that"**
- **End the conversation:** say **"sleep"**

On Linux with Wayland, use the Stop button or `cue --stop`.

## Install

Download the signed macOS Apple Silicon installer (`Cue-v1.1.1-macos-arm64.dmg`) from [GitHub Releases](https://github.com/sskarz/cue/releases/latest), or build Cue from source using the [build guide](docs/building.md). For platform-specific setup and prerequisites, see the [Windows](windows/README.md) and [Linux](linux/README.md) guides. The Mac build supports Apple Silicon and macOS 14 or later.

To use AI features, add your own API key from a supported provider such as [OpenRouter](https://openrouter.ai/settings/keys), [Anthropic](https://console.anthropic.com/settings/keys), or OpenAI. See [how it works](docs/how-it-works.md) for details.

## Learn more

- [Guide](docs/guide.md): setup, costs, shortcuts, updates and troubleshooting
- [How it works](docs/how-it-works.md): models, voice, privacy and the MCP server
- [Build from source](docs/building.md), and the [Windows](windows/README.md) and [Linux](linux/README.md) apps
- Optional local click model: [Swooplet-Omni-2B](https://huggingface.co/kareemgameel/Swooplet-Omni-2B) by [Kareem Gameel](https://github.com/kareem-g)

[Report a bug](https://github.com/sskarz/cue/issues/new) or open a pull request.

## License

[MIT](LICENSE). Licenses of the models and libraries Cue uses are [listed here](docs/how-it-works.md#licenses).

---

<sub>Aere Cue is built on <a href="https://github.com/kenveroworks/benson">Benson</a>, the open-source voice and computer-use assistant by Kenvero Works and its contributors. Thank you for sharing the foundation under the MIT License.</sub>
