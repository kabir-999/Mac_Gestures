#!/bin/zsh
set -uo pipefail
LABEL=com.gesturezones.agent
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
pkill -x GestureZones 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/GestureZones.app"
tccutil reset Accessibility com.gesturezones.app >/dev/null 2>&1
echo "GestureZones removed. (Settings kept in ~/Library/Application Support/GestureZones)"
