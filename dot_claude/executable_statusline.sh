#!/usr/bin/env bash
input=$(cat)
ESC=$'\e'

# Unit separator, not tab: read collapses consecutive whitespace delimiters
IFS=$'\x1f' read -r model pct_raw win_size cost_raw cwd five_hour seven_day spend_pct spend_used spend_limit effort < <(echo "$input" | jq -r '[.model.display_name // "Claude", .context_window.used_percentage // "", .context_window.context_window_size // "", .cost.total_cost_usd // "", .cwd // ".", .rate_limits.five_hour.used_percentage // "", .rate_limits.seven_day.used_percentage // "", .rate_limits.spend_limit.used_percentage // "", .rate_limits.spend_limit.used_usd // "", .rate_limits.spend_limit.limit_usd // "", .effort.level // ""] | map(tostring) | join("\u001f")')
remote=$(git -C "$cwd" remote get-url origin 2>/dev/null)

# Derive token count from percentage and window size
if [ -n "$pct_raw" ] && [ -n "$win_size" ]; then
  raw=$(echo "$pct_raw $win_size" | awk '{printf "%.0f", $1 * $2 / 100}')
else
  raw=0
fi

if [ "$raw" -ge 1000 ]; then
  tokens="$(( (raw + 500) / 1000 ))K"
else
  tokens="$raw"
fi

# Format percentage
if [ -z "$pct_raw" ]; then
  pct="—"
  pct_num=0
else
  pct_num="$(printf '%.0f' "$pct_raw")"
  pct="${pct_num}%"
fi

# Git branch
branch=""
if command -v git >/dev/null 2>&1 && [ -n "$cwd" ] && git -C "$cwd" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  branch=$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null || true)
fi

# Cost
cost=""
if [ -n "$cost_raw" ] && awk "BEGIN { exit !($cost_raw > 0) }" 2>/dev/null; then
  cost=$(printf '$%.2f' "$cost_raw")
fi

# Build URLs from git remote
repo_url=""
repo_name=""
if [ -n "$remote" ]; then
  repo_url=$(echo "$remote" | sed 's|git@\([^:]*\):\(.*\)\.git|https://\1/\2|; s|\.git$||')
  repo_name=$(basename "$repo_url")
fi

# Colors
C="${ESC}[1;36m"  # cyan bold
Y="${ESC}[1;33m"  # yellow bold
G="${ESC}[32m"    # green
RE="${ESC}[31m"   # red
M="${ESC}[35m"    # magenta
D="${ESC}[2m"     # dim
R="${ESC}[0m"     # reset

# Context color: green < 50%, yellow 50-79%, red 80%+
ctx_color="$G"
if [ "$pct_num" -ge 50 ] 2>/dev/null; then ctx_color="$Y"; fi
if [ "$pct_num" -ge 80 ] 2>/dev/null; then ctx_color="$RE"; fi

# OSC 8 link helper: link TEXT URL
link() { echo -n "${ESC}]8;;${2}${ESC}\\${1}${ESC}]8;;${ESC}\\"; }

# Build output
out="${C}${model}${R}"

if [ -n "$effort" ]; then
  out="${out} ${D}${effort}${R}"
fi

if [ -n "$repo_name" ]; then
  if [ -n "$repo_url" ]; then
    out="${out} ${D}|${R} ${D}$(link "$repo_name" "$repo_url")${R}"
  else
    out="${out} ${D}|${R} ${D}${repo_name}${R}"
  fi
fi

if [ -n "$branch" ]; then
  out="${out} ${D}|${R} ${M}${branch}${R}"
fi

out="${out} ${D}|${R} ${ctx_color}${tokens} ${pct}${R}"

if [ -n "$cost" ]; then
  out="${out} ${D}|${R} ${Y}${cost}${R}"
fi

# Usage limit: green < 50%, yellow 50-79%, red 80%+
limit() {
  local n
  n=$(printf '%.0f' "$2")
  local color="$G"
  if [ "$n" -ge 50 ]; then color="$Y"; fi
  if [ "$n" -ge 80 ]; then color="$RE"; fi
  echo -n "${color}${1}${n}%${R}"
}

rate=""
if [ -n "$five_hour" ]; then rate="$(limit "5h " "$five_hour")"; fi
if [ -n "$seven_day" ]; then rate="${rate:+$rate }$(limit "7d " "$seven_day")"; fi
if [ -n "$rate" ]; then
  out="${out} ${D}|${R} ${rate}"
fi

if [ -n "$spend_pct" ]; then
  if [ -n "$spend_used" ] && [ -n "$spend_limit" ]; then
    spend_label=$(printf '$%.0f/$%.0f ' "$spend_used" "$spend_limit")
  else
    spend_label="spend "
  fi
  out="${out} ${D}|${R} $(limit "$spend_label" "$spend_pct")"
fi

echo "$out"
