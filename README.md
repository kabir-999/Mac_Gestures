# GestureZones

GestureZones turns your MacBook trackpad into a control panel. Slide along the edges, hold the corners, or draw shapes to change volume and brightness, open apps, jump between tabs, and ask AI about your screen.
It runs in the background from the ✋ icon in the menu bar and starts by itself when you log in.

## Install

1. Open Terminal in this folder and run:
   ```sh
   ./install.sh
   ```
2. Go to **System Settings → Privacy & Security** and turn on **GestureZones** under:
   - **Accessibility**: needed for the gestures to work.
   - **Screen & System Audio Recording**: needed for the AI features.
   - **Microphone**: needed for voice questions. macOS asks the first time you use it.
3. For the AI features, put your Groq keys in `.env` (for example `GROQ_FREE_API_KEY=gsk_...`), save the file, then run:
   ```sh
   ./update-keys.sh
   ```

After updating the code, run `./install.sh` again and turn Accessibility back on.

## Uninstall

```sh
./uninstall.sh
```

## Features

**Edges and corners**

| Gesture | What it does |
|---|---|
| Slide up/down on the **right edge** | Volume up/down |
| Slide up/down on the **left edge** | Screen brightness up/down |
| Slide sideways on the **bottom edge** | Skip back/forward in the video in the tab you're looking at (5 s a step) |
| Slide sideways on the **top edge**, then lift | Shows a button bar: **Screenshot**, **Record** (screen recording), **Play/Pause**, **AI Analyze**. Lift on the one you want. |
| **Double-tap** the top area | Play or pause the video in the tab/window you're looking at (not some tab in the background). For any website in Chrome: View → Developer → **Allow JavaScript from Apple Events** (Safari: Develop menu). |
| **Tap** any corner | Mute or unmute |
| **Hold the bottom-left corner** and speak, then lift | Ask AI a question out loud about what's on your screen |
| **Hold the top-left corner** | Shows the last things you copied. Slide down to pick one, lift to paste it. |
| **Rest 4 fingers**, then twist them | A fidget spinner appears. Twist to spin it. |

**Shapes:** hold one finger still in the middle of the trackpad until the drawing window appears, then draw.

| Draw | What it does |
|---|---|
| **C** | Opens Calculator |
| **S** | Opens Spotify |
| **Triangle** | Opens Chrome |
| **Circle** | Opens VS Code |
| **W** | Opens Microsoft Word |
| **P** | Opens PowerPoint |
| **a** (small) | Opens Antigravity |
| **✉️ Envelope** (a box, then a V inside) | AI writes a reply to the email or chat on screen and copies it. Press ⌘V to paste. |
| **B** | AI explains the code on screen and shows how to fix bugs |
| **D** | Dark mode: dark theme, warmer colours, dimmer screen |
| **L** | Light mode: light theme, normal colours, brighter screen |
| **2–9** | Switches apps like ⌘Tab: 2 = the app you used before this one, 3 = the one before that, and so on (1 = a straight line down = the current app) |

**Shape not recognized?** Click ✋ in the menu bar → **Teach My Handwriting**, pick the shape, and draw it 5 times your way. After that, the app recognizes your version.

**AI Analyze** (from the top-edge button bar) reads your screen. If there's a question, it answers it; otherwise it summarizes the page. You can ask follow-up questions in the window that opens.
