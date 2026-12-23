#!/bin/bash
# Shows the output of start.sh, and follows it until it finishes.

tail -n +1 -f --pid="$(cat /tmp/start.pid)" /tmp/start.log

if [ -f .devcontainer/db-installed.flag ]; then
  echo "Setup is complete."
else
  echo "Setup stopped before it finished. See the error above, or read /tmp/start.log."
fi
