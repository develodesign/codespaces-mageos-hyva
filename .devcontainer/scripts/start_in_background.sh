#!/bin/bash
# Runs start.sh each time the Codespace starts, with or without an editor open.
# It runs in the background so that opening the Codespace can show its progress.
set -eu

setsid nohup .devcontainer/scripts/start.sh > /tmp/start.log 2>&1 < /dev/null &
echo $! > /tmp/start.pid
# Codespaces kills the script if this step ends before it has detached.
sleep 2
echo "start.sh is running. Follow it with: .devcontainer/scripts/show_progress.sh"
