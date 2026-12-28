#!/usr/bin/env bash
set -euo pipefail
LABEL="ai.opencode.autofailover"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$UID/$LABEL" >/dev/null 2>&1 || true
rm -f "$PLIST"
cat <<DONE
Stopped and removed the LaunchAgent.
Kept config and installed files:
  ~/.config/opencode-autofailover
  ~/Library/Application Support/opencode-autofailover
Remove those directories manually if you want a full purge.
DONE
