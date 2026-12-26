# GestureZones

Control your Mac straight from the trackpad. Only the trackpad triggers gestures; the keyboard has no effect on them.

| Gesture | Does |
|---|---|
| Start right at the **right edge** and slide up/down | Volume |
| Start right at the **left edge** and slide up/down | Screen brightness |
| Start at the **top edge**, slide sideways, then lift | Shows a button bar: Screenshot · Record · Play/Pause · **AI Analyze**. Lift on a button to run it; slide down to cancel. |
| Start at the **bottom edge** and slide sideways | Skip back/forward in video (← / →) |
| **Double-tap** the top area | Play / Pause |
| **Tap** a corner | Mute |
| In the **middle** of the trackpad: press and hold until the ink window appears, then draw | **C** → Calculator · **S** → Spotify · **triangle** → Chrome · **circle** → VS Code · **W** → Word · **P** → PowerPoint · **a** → Antigravity |

While you draw, the stroke shows on screen. It turns green with the app's name when the shape is recognized, and red when it isn't, in which case nothing happens. If the recognizer isn't sure, it does nothing rather than guess. Ordinary cursor movement, clicks, and two-finger scrolling are not affected. A gesture only starts when your finger begins right at an edge and slides along it.

To go back to needing a held key, set `"modifier": "command"` in the settings.

### More gestures

| Gesture | Does |
|---|---|
| Hold in the middle, then draw **✉️** (a box, then a V inside, without lifting) | AI drafts a reply to the email or chat on screen and copies it, ready to paste with ⌘V |
| Hold, then draw **{** or **}** | AI explains the code on screen, plus bugs and fixes |
| Hold, then draw **🌙** (crescent) | Night mode: dark mode, Night Shift on, brightness down |
| Hold, then draw **⭐** (5-point star) | Day mode: light mode, Night Shift off, brightness up |
| Hold, then draw a digit: **1** (a straight line down) through **9** | Jumps to that tab (⌘N in browsers and terminals, Ctrl+N in VS Code and Antigravity) |
| **Hold the bottom-left corner** and speak, then lift | Voice question about the screen (Groq Whisper, then AI) |
| **Hold the top-left corner** | Clipboard history: slide down to pick, lift to paste, slide sideways to cancel. Kept in memory only; passwords are skipped. |
| **Rest 4 fingers** for a moment, then twist | Fidget spinner 🌀 (it keeps spinning after you let go) |

### AI Analyze

1. Takes a screenshot of the screen you're on.
2. Sends it to **Qwen 3.8 27B** on Groq (`qwen/qwen3.8-27b`), which extracts the page content.
3. Sends that content to **GPT-OSS 120B** on Groq (`openai/gpt-oss-120b`). If the page has questions or problems, it answers them; otherwise it summarizes the page.

The results appear in a floating window where you can type follow-up questions, Copy the text, or Re-scan.

The keys come from `.env` in this folder (`GROQ_FREE_API_KEY=…`, `GROQ_FREE_API_KEY_1=…`). `./install.sh` copies the file to a private location, and the app switches to the other key when one hits a rate limit. The first time you use it, macOS asks for **Screen Recording** permission.

## Install (once)

```sh
./install.sh
```

Then go to **System Settings → Privacy & Security → Accessibility** and turn on **GestureZones**. macOS requires this so the app can press keys for you.

Once installed, it runs on its own:
- It starts every time you log in.
- launchd starts it again if it crashes.
- It has no connection to VS Code or any terminal.
- A ✋ icon in the menu bar has Enable/Disable, Settings, and Quit.
- **Quit** stops it until your next login. To start it again without logging out, run `launchctl kickstart gui/$(id -u)/com.gesturezones.agent`.

If you change the code, run `./install.sh` again. It rebuilds and reinstalls the app. Because the rebuilt app has a new code signature, you also need to turn its Accessibility switch on again.

To remove it: `./uninstall.sh`

## Settings

Use **Menu bar ✋ → Edit Settings…** to open `~/Library/Application Support/GestureZones/config.json`. Save the file, then choose **Reload Settings**.

- `modifier`: `none` (default, direct gestures), or a key to hold: `command`, `option`, `control`, `shift`, `fn`
- `aiVisionModel`, `aiAnswerModel`: Groq model IDs used by AI Analyze
- `edgeWidth`, `topBand`, `bottomBand`: zone sizes, as a fraction of the trackpad
- `volumeSensitivity`, `brightnessSensitivity`, `scrubStep`: how fast sliding changes things
- `topButtons`: the button bar. Each button is `{ "label", "icon" (an SF Symbol name), "action" }`.
- `shapes`: which action each shape runs. The shapes are `circle`, `triangle`, `square`, `check`, `caret` (^), `z`, `swipeUp`, `swipeDown`, `swipeLeft`, and `swipeRight`.
- `topTapAction`, `cornerTapAction`, `scrubBackAction`, `scrubForwardAction`
- `suppressCursor`: set to `false` if you want the cursor to keep moving while you gesture

### Actions

| Action | Does |
|---|---|
| `playPause`, `next`, `previous`, `mute`, `volumeUp`, `volumeDown`, `brightnessUp`, `brightnessDown` | Media keys |
| `missionControl`, `appWindows`, `showDesktop`, `screenshot`, `screenRecord`, `lockScreen` | System functions |
| `aiAnalyze` | Screenshot → Qwen reads the page → summary or answers |
| `open:Notes`, `open:/Applications/Safari.app`, `open:https://youtube.com` | Opens an app, path, or URL |
| `keys:cmd+shift+4`, `keys:ctrl+right`, `keys:space` | Presses a keyboard shortcut |
| `shell:say hello` | Runs a shell command |
| `none` | Does nothing |

## Troubleshooting

- **Nothing happens:** make sure Accessibility is turned on for GestureZones. If it already is, remove the entry with the "–" button and run `./install.sh` again.
- **It stopped after sleep:** choose ✋ → **Restart Trackpad Listener**. The app normally restarts the listener by itself after wake.
- **Log:** `~/Library/Logs/GestureZones.log`. It records each gesture it recognizes and each action it runs, including the score for every shape you draw.

## How it works

The app reads raw finger positions from macOS's private `MultitouchSupport` framework. It changes volume through CoreAudio and the built-in display's brightness through `DisplayServices`. If either fails, it falls back to sending media keys. A Quartz event tap holds the cursor still while you gesture. A LaunchAgent (`~/Library/LaunchAgents/com.gesturezones.agent.plist`) keeps the app running.
