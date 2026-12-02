#!/bin/bash
# Searches ParkourUtah production's logs. Read-only: it greps, and nothing else runs there.
#
# Usage: bash .claude/prod-logs.sh PATTERN [LINES] [FILE]
#        bash .claude/prod-logs.sh --list
#        bash .claude/prod-logs.sh "Completed 500"
#        bash .claude/prod-logs.sh "\[Sarah\] GET" 50 custom.log
#        bash .claude/prod-logs.sh "POST /checkout" 50 "nginx/access.log*"
#        bash .claude/prod-logs.sh "Error" 50 journal:sidekiq
#
# PATTERN is an extended regex. LINES is how many of the last matches to show
# (default 100). FILE (default production.log) is one of:
#   - a name under the app's log directory
#   - nginx/NAME, short for /var/log/nginx/NAME
#   - any path under /var/log
#   - journal:UNIT, that systemd unit's journal (puma, sidekiq)
# A file may end in `*` to take in its rotations too: they are read oldest
# first, gzipped ones included, so the last matches are still the newest.
# --list shows every log file there is, marking the ones the ssh user can't read.
#
# Anything shaped like a credential is blanked on the server, before it leaves:
# a log line that echoes a header, a token or a Stripe key never lands in a terminal.
set -uo pipefail

SERVER="deploy@parkourutah.com"
APP_LOG="/home/deploy/parkourutah/current/log"

REDACT='s/(bearer|basic) +[^ ,"'"'"']+/\1 <redacted>/Ig; s/eyJ[A-Za-z0-9._-]{20,}/<jwt>/g; s/\b(sk|rk|pk|whsec)_(live|test)?_?[A-Za-z0-9]{10,}/<stripe-key>/g; s/((authorization|bearer|token|secret|password|passwd|api[_-]?key|pin)[^ :=]*["'"'"']?[ :=>]+["'"'"']?)[^ ,"'"'"'&]+/\1<redacted>/Ig'

if [[ ${1:-} == "--list" ]]; then
  MODE="list"
else
  MODE="search"
  PATTERN="${1:?usage: prod-logs.sh PATTERN [LINES] [FILE] | --list}"
  LINES="${2:-100}"
  FILE="${3:-production.log}"

  [[ $LINES =~ ^[0-9]+$ ]] || { echo "LINES must be a number" >&2; exit 1; }
  [[ $FILE == *..* ]] && { echo "FILE must not climb out with .." >&2; exit 1; }
  [[ $FILE == nginx/* ]] && FILE="/var/log/$FILE"
  [[ $FILE =~ ^(journal:[A-Za-z0-9@._-]+|/var/log/[A-Za-z0-9._*/-]+|[A-Za-z0-9._*-]+)$ ]] ||
    { echo "FILE must be a log/ name, nginx/NAME, a /var/log path or journal:UNIT" >&2; exit 1; }
fi

# The remote half arrives on stdin and its arguments are quoted here, so no
# pattern or file name is ever parsed as shell on the server.
ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 "$SERVER" \
  "bash -s -- $(printf "%q " "$MODE" "${PATTERN:-}" "${LINES:-}" "${FILE:-}" "$REDACT" "$APP_LOG")" <<'REMOTE'
mode="$1"; pattern="$2"; lines="$3"; target="$4"; redact="$5"; app_log="$6"

if [[ "$mode" == "list" ]]; then
  find "$app_log" /var/log -type f \
    \( -name "*.log*" -o -name "*.txt" -o -name "syslog*" -o -name "*.gz" \) \
    \( -readable -printf "%TY-%Tm-%Td %TH:%TM %10s  %p\n" \
    -o -printf "%TY-%Tm-%Td %TH:%TM %10s  %p  (UNREADABLE)\n" \) 2>/dev/null | sort -k4
  exit 0
fi

if [[ "$target" == journal:* ]]; then
  journalctl -u "${target#journal:}" --no-pager -o short-iso 2>&1 |
    grep -E -- "$pattern" | tail -n "$lines" | sed -E "$redact"
  exit 0
fi

[[ "$target" == /* ]] || target="$app_log/$target"
# Unquoted on purpose: a trailing `*` expands to the file and its rotations,
# and `ls -tr` puts them oldest first.
files=$(ls -1tr -- $target 2>/dev/null)
[[ -n "$files" ]] || { echo "No file matches $target" >&2; exit 1; }

readable=()
while IFS= read -r file; do
  if [[ -r "$file" ]]; then
    readable+=("$file")
  else
    echo "Can't read $file as $(whoami) - it needs the adm group" >&2
  fi
done <<< "$files"
[[ ${#readable[@]} -gt 0 ]] || exit 1

# custom.log is written in terminal colors; stripping them first lets a pattern
# match the text as it reads rather than as it's stored.
zcat -f -- "${readable[@]}" | sed -E 's/\x1b\[[0-9;]*m//g' | grep -E -- "$pattern" |
  tail -n "$lines" | sed -E "$redact"
REMOTE
