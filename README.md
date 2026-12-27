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
  <sub>Forked from <a href="https://github.com/kenveroworks/benson">Benson by Kenvero Works</a> (MIT License).</sub>
</p>

<p align="center">
  <a href="https://github.com/sskarz/cue/releases/latest"><strong>Releases</strong></a>
  &nbsp;·&nbsp; <a href="#what-it-can-do">What it can do</a>
  &nbsp;·&nbsp; <a href="#install">Install</a>
  &nbsp;·&nbsp; <a href="docs/building.md">Build from source</a>
</p>

<p align="center">
  <img src="docs/hud-states.png" width="560" alt="Cue's bar: Listening, Thinking, Opening Mail, Waiting for you" />
</p>

<p align="center">
  <strong>"By far the best open source skydive I have used!"</strong><br/>
  <sub><a href="https://github.com/kenveroworks/benson/issues/1">@ribeck18</a> on GitHub</sub>
</p>

https://github.com/user-attachments/assets/741c644b-6151-4a25-bf29-160ae0257f5a

<p align="center">
  <strong>"I've been experimenting with a lot of the Skydive alternatives today, this is the best I've tried so far"</strong><br/>
  <sub><a href="https://x.com/AarohMankad/status/2136672365576913294">@AarohMankad</a> on X</sub>
</p>

<p align="center">
  <strong>"i've pretty much stopped using SkyDive"</strong><br/>
  <sub><a href="https://x.com/freddxcode">@freddxcode</a></sub>
</p>

## What it can do

- **Starts before you finish:** say "open Calendar and..." and it can open while you're still talking
- **Works in your apps:** clicks, types and scrolls in your browser, email, documents and settings
- **Answers about your screen:** point at something and ask "what is this?"
- **Shows you how:** draws on your screen and guides you step by step
- **Tells you when it's done:** ask it to let you know when something on screen finishes
- **Learns skills:** tell Cue what a skill should do, or do the task once and say "save that as a skill called morning setup". After that, just say "Cue, morning setup" (Mac)
- **Runs your shortcuts:** say "when I say good morning, open Mail then open Calendar" once, then just say "good morning" (Mac)
- **Does the basics for free:** opening apps, scrolling, dictation and undo use no AI credits
- **Asks first:** you confirm before it deletes files, pays or sends a message it wrote, and you can say what to change
- **Watches the cost:** it asks before paid models go over your daily limit
- **Uses the AI you choose:** Claude, GPT or a model from OpenRouter, with your own key
- **DeepSeek with zero data retention:** the DeepSeek quick pick (through OpenRouter) runs only at American companies that store nothing you send, never at DeepSeek itself
- **Works with coding agents:** Claude Code, Cursor and Codex can use it to control your computer (MCP)

## Five things to try

1. **"Cue, open my calendar and show me what's on tomorrow"**
2. **"What is this?"** while pointing at something
3. **"Reply to the last email and say thanks"**
4. **"Tell me when this build finishes"**
5. **"When I say good morning, open Mail then open Calendar"** (Mac)

Say "Cue" once, then keep talking: it listens until you have not used it for five minutes (1 minute to 1 hour, your choice in Settings), or until you say "sleep".

To talk without saying "Cue", press **Option + Space** (Mac), **Alt + Space** (Windows) or **Ctrl + Shift + Space** (Linux), and again to stop. Prefer typing? Press it twice.

## How it differs from OpenAI's Skydive

| | Cue | Skydive |
|---|---|---|
| **Cost** | Your own API key. Most tasks cost under a cent | ChatGPT Pro or Business Premium, with a weekly limit |
| **Runs on** | macOS 14+, Windows 10 and 11, Linux | macOS 26+, Windows |
| **Where** | Anywhere your API key works | Not on Pro in the EU, the UK or Switzerland |
| **Your voice** | Recognized on your computer by default | Sent to the cloud |
| **Your screen** | Screenshots, only when needed | Live video stream |
| **Best at** | Everyday tasks: browsing, email, documents | Fast, visual work: games, 3D tools |

## Privacy in one line

Speech is recognized on your computer unless you choose cloud transcription, and screenshots go only to the AI providers whose keys you add, with passwords, keys and card numbers masked first.

## How to stop it

- **Stop:** press **Esc twice** or say **"stop"**
- **Pause:** move your mouse
- **Undo:** say **"undo that"**
- **End the conversation:** say **"sleep"**

On Linux with Wayland, use the Stop button or `cue --stop`.

## Install

[Download the latest release](https://github.com/sskarz/cue/releases/latest) or [build from source](docs/building.md), then:

| | Needs | Do this |
|---|---|---|
| **Mac** | Apple Silicon, macOS 14+ | Open `Cue.dmg` and drag **Cue.app** into **Applications** (or build the DMG from source with `./scripts/build_dmg.sh` — set `CUE_SKIP_LLAMA_SERVER=1` to skip `llama.cpp`) |
| **Windows** | Windows 10 (2004+) or 11 | Unzip and run `Cue.exe`. If SmartScreen appears, click **More info**, then **Run anyway** |
| **Linux** | Ubuntu 22.04+, Debian 12, Fedora 40+ or similar | Unpack and run `./install.sh`. X11 works fully, Wayland is experimental |

Cue walks you through the rest. You need an API key from [OpenRouter](https://openrouter.ai/settings/keys) (recommended: **DeepSeek V4.1 Flash** is the best model for Cue overall), [Anthropic](https://console.anthropic.com/settings/keys) (Claude Haiku 5.5, the second best) or OpenAI.

On the Mac, setup has a switch for automatic updates. It is on, and you can turn it off there or later in Settings. On Windows and Linux, Cue asks once. New versions then install when you quit or when Cue is idle. Every update has to be signed by us.

## Learn more

- [Guide](docs/guide.md): setup, costs, shortcuts, updates and troubleshooting
- [How it works](docs/how-it-works.md): models, voice, privacy and the MCP server
- [Build from source](docs/building.md), and the [Windows](windows/README.md) and [Linux](linux/README.md) apps
- Optional local click model: [Swooplet-Omni-2B](https://huggingface.co/kareemgameel/Swooplet-Omni-2B) by [Kareem Gameel](https://github.com/kareem-g)

[Report a bug](https://github.com/sskarz/cue/issues/new) or open a pull request.

## Credits & Attribution

Aere Cue is a fork of [Benson by Kenvero Works](https://github.com/kenveroworks/benson), the open-source voice and computer-use assistant this project is built on. Huge thanks to the Kenvero Works team and contributors for creating and open-sourcing the foundation under the MIT License.

Upstream sponsors: [OpenRouter](https://openrouter.ai) (API credits), [InstaBox](https://instabox.sh) (YC, cloud machines for cross-platform testing), and [Revyl](https://revyl.com) (cloud Macs with audio for voice testing).

## License

[MIT](LICENSE). Licenses of the models and libraries Cue uses are [listed here](docs/how-it-works.md#licenses).
