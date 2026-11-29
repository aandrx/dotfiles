#!/usr/bin/env bash
set -u
# Click behavior for the OpenCode Go usage module.
#
# Left click:
# - last poll failed (N/A or auth showing): clear caches and retry, keep the compact view
# - quota showing: toggle compact/expanded view
#
# Right click (refresh mode is in config.jsonc): force a fresh request.
# Middle click is handled in config.jsonc and opens the OpenCode console.
dir="${XDG_CACHE_HOME:-$HOME/.cache}"
last="$dir/waybar-opencode-go.last"
view="$dir/waybar-opencode-go.view"
if [ "$(cat "$last" 2>/dev/null)" = "ok" ]; then
  if [ "$(cat "$view" 2>/dev/null)" = "expanded" ]; then
    printf '%s' "compact" > "$view.tmp" && mv "$view.tmp" "$view"
  else
    printf '%s' "expanded" > "$view.tmp" && mv "$view.tmp" "$view"
  fi
else
  rm -f "$dir/waybar-opencode-go.data" "$dir/waybar-opencode-go.summary" "$dir/waybar-opencode-go.summary.retry" "$dir/waybar-opencode-go.retry"
fi
pkill -RTMIN+9 waybar
