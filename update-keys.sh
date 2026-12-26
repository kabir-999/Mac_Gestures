#!/bin/zsh
# Copies the Groq keys from .env into the app's private settings folder (no reinstall needed).
set -euo pipefail
cd "$(dirname "$0")"
SUPPORT="$HOME/Library/Application Support/GestureZones"
if [[ ! -s .env ]]; then echo "⚠️  .env is empty — save it in your editor first (⌘S)."; exit 1; fi
n=$(grep -ciE '^[[:space:]]*(export[[:space:]]+)?[A-Z0-9_]*GROQ[A-Z0-9_]*[[:space:]]*=[[:space:]]*["'"'"']?[^[:space:]"'"'"']+' .env || true)
if [[ "$n" -eq 0 ]]; then echo "⚠️  No GROQ...=key lines found. Use the format GROQ_FREE_API_KEY=gsk_..."; exit 1; fi
mkdir -p "$SUPPORT"
install -m 600 .env "$SUPPORT/.env"
echo "✅ Copied $n Groq key(s). AI Analyze will use them right away."
