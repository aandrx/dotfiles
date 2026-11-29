#!/usr/bin/env bash
set -u
# Click behavior for the Claude quota module.
#
# Left click:
# - last poll failed (N/A showing): clear caches and retry, keep the compact view
# - quota showing: toggle compact/expanded view
#
# Right click (refresh mode is in config.jsonc): force a fresh request.
# Middle click is handled in config.jsonc and opens the Claude usage page.
dir="${XDG_CACHE_HOME:-$HOME/.cache}"
last="$dir/waybar-claude-quota.last"
view="$dir/waybar-claude-quota.view"
if [ "$(cat "$last" 2>/dev/null)" = "ok" ]; then
  if [ "$(cat "$view" 2>/dev/null)" = "expanded" ]; then
    printf '%s' "compact" > "$view.tmp" && mv "$view.tmp" "$view"
  else
    printf '%s' "expanded" > "$view.tmp" && mv "$view.tmp" "$view"
  fi
else
  rm -f "$dir/waybar-claude-quota.data" "$dir/waybar-claude-quota.retry" "$dir/waybar-claude-quota.auth-retry"
fi
pkill -RTMIN+11 waybar
