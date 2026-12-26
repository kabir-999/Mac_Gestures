#!/bin/zsh
# Builds, installs to ~/Applications, and registers a LaunchAgent so GestureZones
# starts at every login and is relaunched automatically if it ever crashes.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh

LABEL=com.gesturezones.agent
DEST="$HOME/Applications/GestureZones.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/GestureZones-crash.log"
UID_NUM=$(id -u)

# Stop the running copy, if any.
launchctl bootout "gui/$UID_NUM/$LABEL" 2>/dev/null || true
pkill -x GestureZones 2>/dev/null || true

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"

# API keys for the AI Analyzer: private copy only this user can read.
SUPPORT="$HOME/Library/Application Support/GestureZones"
mkdir -p "$SUPPORT"
if [[ -s .env ]]; then
  install -m 600 .env "$SUPPORT/.env"
  echo "Copied API keys from .env"
else
  echo "⚠️  .env is empty or missing: the AI Analyzer needs GROQ_FREE_API_KEY=... in it."
fi
rm -rf "$DEST"
cp -R build/GestureZones.app "$DEST"

# A rebuilt app has a new signature, so old permission grants no longer apply.
tccutil reset Accessibility com.gesturezones.app >/dev/null 2>&1 || true
tccutil reset ScreenCapture com.gesturezones.app >/dev/null 2>&1 || true

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$DEST/Contents/MacOS/GestureZones</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardOutPath</key><string>$LOG</string>
    <key>StandardErrorPath</key><string>$LOG</string>
</dict>
</plist>
PLIST

launchctl bootstrap "gui/$UID_NUM" "$PLIST"
echo
echo "✅ GestureZones installed and running (look for the ✋ icon in the menu bar)."
echo "   It will start automatically every time you log in."
echo
echo "👉 One-time step: System Settings → Privacy & Security → Accessibility → turn ON GestureZones."
echo "   (You'll need to do this again only after reinstalling.)"
