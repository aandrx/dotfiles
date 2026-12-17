#!/usr/bin/env bash
set -u
# Click behavior for the Codex quota module.
#
# Left click:
# - last poll failed or is stale (N/A or ~ showing): clear caches and retry,
#   keeping the compact view
# - quota showing: toggle compact/expanded view
#
# Right click (refresh mode):
# - force a fresh quota request, keeping the current view
#
# Middle click is handled in config.jsonc and opens the Codex usage page.
dir="${XDG_CACHE_HOME:-$HOME/.cache}"
last="$dir/waybar-codex-quota.last"
view="$dir/waybar-codex-quota.view"
mode="${1:-toggle}"

if [ "$mode" = "refresh" ]; then
  rm -f "$dir/waybar-codex-quota.data" "$dir/waybar-codex-quota.retry"
  pkill -RTMIN+8 waybar
  exit 0
fi

if [ "$(cat "$last" 2>/dev/null)" = "ok" ]; then
  if [ "$(cat "$view" 2>/dev/null)" = "expanded" ]; then
    printf '%s' "compact" > "$view.tmp" && mv "$view.tmp" "$view"
  else
    printf '%s' "expanded" > "$view.tmp" && mv "$view.tmp" "$view"
  fi
else
  rm -f "$dir/waybar-codex-quota.data" "$dir/waybar-codex-quota.retry"
fi
pkill -RTMIN+8 waybar
