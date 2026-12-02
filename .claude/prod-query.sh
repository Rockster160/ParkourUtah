#!/bin/bash
# On-demand SSH tunnel + psql query against ParkourUtah production (read-only).
# Usage: bash .claude/prod-query.sh "SELECT 1"
#        echo "SELECT 1" | bash .claude/prod-query.sh
#        PROD_QUERY_FLAGS="-A -t" bash .claude/prod-query.sh "..."   # extra psql flags
set -uo pipefail

SERVER="deploy@parkourutah.com"
DB_NAME="parkourutah_production"
DB_USER="claude_readonly"

ENV_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/.env.prod"
[[ -f $ENV_FILE ]] || { echo "Missing $ENV_FILE" >&2; exit 1; }
source "$ENV_FILE"
[[ -n ${PROD_DB_PASS:-} ]] || { echo "PROD_DB_PASS is unset in $ENV_FILE" >&2; exit 1; }

QUERY="${1:-$(cat)}"
[[ -n $QUERY ]] || { echo "No query given" >&2; exit 1; }

CTL="${TMPDIR:-/tmp}/pkut-prod-$$.sock"
trap 'ssh -S "$CTL" -O exit "$SERVER" 2>/dev/null' EXIT

# ExitOnForwardFailure turns a taken local port into a hard error; without it
# ssh -f stays up with dead forwarding and psql fails with connection refused.
for attempt in 1 2 3; do
  LOCAL_PORT=$(( (RANDOM % 10000) + 50000 ))
  ssh -f -N -M -S "$CTL" -L "${LOCAL_PORT}:localhost:5432" \
    -o BatchMode=yes \
    -o ExitOnForwardFailure=yes \
    -o StrictHostKeyChecking=accept-new \
    -o ConnectTimeout=10 \
    "$SERVER" && break
  [[ $attempt == 3 ]] && { echo "SSH tunnel failed" >&2; exit 1; }
done

for _ in $(seq 1 20); do
  pg_isready -h localhost -p "$LOCAL_PORT" -q 2>/dev/null && break
  sleep 0.25
done

# The role holds SELECT only, and the session is read-only on top of that, so a
# write is refused twice over. The timeout keeps a bad join off the live server.
PGPASSWORD="$PROD_DB_PASS" \
  PGOPTIONS="-c default_transaction_read_only=on -c statement_timeout=30000" \
  psql -w -h localhost -p "$LOCAL_PORT" -U "$DB_USER" -d "$DB_NAME" \
    ${PROD_QUERY_FLAGS:-} -c "$QUERY" 2>&1
