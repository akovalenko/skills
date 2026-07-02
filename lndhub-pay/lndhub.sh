#!/usr/bin/env bash
# Self-contained LNbits-LNDHub wallet client, bundled with the `lndhub-pay` skill.
#
# Reads the connection string  lndhub://LOGIN:PASSWORD@BASEURL  from a config file
# (default ~/.config/lndhub/lnvps.env, override with LNDHUB_ENV), authenticates
# (POST /auth), and exposes a handful of verbs:
#
#   lndhub.sh smoke                       → config + auth + balance reachability check (NO spend)
#   lndhub.sh balance                     → available balance in sats
#   lndhub.sh getinfo                     → node alias / info (raw JSON)
#   lndhub.sh txs                         → recent transactions (raw JSON)
#   lndhub.sh decode <bolt11>             → decode an invoice (amount, description, payment_hash)
#   lndhub.sh pay <bolt11> [--yes]        → PAY, fire-and-forget — SPENDS money (guarded)
#   lndhub.sh pay-wait <bolt11> [--yes] [--timeout SEC]
#                                         → PAY, then poll wallet history until the
#                                           payment is confirmed settled or the timeout
#                                           elapses — SPENDS money (guarded)
#
# Spend guard: `pay` / `pay-wait` refuse to fire unless LNDHUB_CONFIRM=1 or --yes is
# passed. Secrets (login/password/token) never hit the argv of any child except the
# local curl to the wallet, are never printed, and are never exported to the caller —
# this script process is the containment boundary.
#
# Run `smoke` FIRST to confirm the wallet is configured and reachable before anything
# else. All verbs talk HTTPS to BASEURL; under Claude's sandbox that host must be on
# the egress allowlist.
set -euo pipefail

die() { echo "lndhub: $*" >&2; exit 1; }

ENVFILE="${LNDHUB_ENV:-$HOME/.config/lndhub/lnvps.env}"
[ -f "$ENVFILE" ] || die "config not found: $ENVFILE
  create it with a single line:
    LNDHUB_URL=lndhub://LOGIN:PASSWORD@https://your-lnbits-host/lndhub/ext"
set -a; . "$ENVFILE"; set +a
[ -n "${LNDHUB_URL:-}" ] || die "LNDHUB_URL not set in $ENVFILE"

rest="${LNDHUB_URL#lndhub://}"
creds="${rest%%@*}"; base="${rest#*@}"; base="${base%/}"   # strip trailing slash
login="${creds%%:*}"; password="${creds#*:}"
[ -n "$base" ] && [ -n "$login" ] && [ -n "$password" ] \
  || die "malformed LNDHUB_URL (expected lndhub://LOGIN:PASSWORD@BASEURL)"

_token() {
  curl -sS --max-time 25 -X POST "$base/auth?type=auth" \
       -H 'Content-Type: application/json' \
       --data-raw "{\"login\":\"$login\",\"password\":\"$password\"}" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin).get("access_token",""))'
}
auth()  { TOKEN="$(_token)"; [ -n "$TOKEN" ] || die "auth failed (check credentials / wallet reachability at $base)"; }
aget()  { curl -sS --max-time 25 "$base$1" -H "Authorization: Bearer $TOKEN"; }
apost() { curl -sS --max-time 60 -X POST "$base$1" -H "Authorization: Bearer $TOKEN" \
               -H 'Content-Type: application/json' --data-raw "$2"; }
_balance() { aget /balance | python3 -c 'import sys,json;print(json.load(sys.stdin)["BTC"]["AvailableBalance"])'; }

# Extract a JSON field from stdin (dotted-path-free, top-level key only).
_field() { python3 -c 'import sys,json;d=json.load(sys.stdin);print(d.get(sys.argv[1],"") if isinstance(d,dict) else "")' "$1"; }

# Does a settled outgoing tx with this payment_hash appear in wallet history yet?
_settled() {
  aget /gettxs | python3 -c '
import sys, json
h = sys.argv[1]
try:
    txs = json.load(sys.stdin)
except Exception:
    sys.exit(1)
print("yes" if any(isinstance(t, dict) and t.get("payment_hash") == h for t in txs) else "")
' "$1"
}

# Shared spend path for pay / pay-wait: parse args, enforce the guard, fire payinvoice.
# Sets globals: inv, yes, timeout, resp, phash.
_do_pay() {
  local verb="$1"; shift
  inv=""; yes=0; timeout=120
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes)          yes=1 ;;
      --timeout)      shift; timeout="${1:?--timeout needs SECONDS}" ;;
      --timeout=*)    timeout="${1#--timeout=}" ;;
      -*)             die "unknown option: $1" ;;
      *)              [ -z "$inv" ] && inv="$1" || die "unexpected argument: $1" ;;
    esac
    shift
  done
  if [ -z "$inv" ]; then
    [ "$verb" = "pay-wait" ] \
      && die "usage: pay-wait <bolt11> [--yes] [--timeout SEC]" \
      || die "usage: pay <bolt11> [--yes]"
  fi

  if [ "${LNDHUB_CONFIRM:-}" != "1" ] && [ "$yes" != "1" ]; then
    echo "lndhub $verb: refusing to spend without confirmation" >&2
    echo "  set LNDHUB_CONFIRM=1 or pass --yes to actually pay" >&2
    echo "  invoice: $inv" >&2
    exit 3
  fi

  auth
  # payment_hash from the invoice itself (verified read path) for later settlement check
  phash="$(aget "/decodeinvoice?invoice=$inv" | _field payment_hash)"
  resp="$(apost /payinvoice "{\"invoice\":\"$inv\"}")"
  echo "$resp"
  # LNDHub reports failures as an object with a truthy "error"
  local err
  err="$(printf '%s' "$resp" | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except Exception: print("1"); sys.exit()
print("1" if isinstance(d,dict) and d.get("error") else "")' 2>/dev/null || echo "1")"
  [ -z "$err" ] || die "payment failed (LNDHub returned an error above)"
  [ -n "$phash" ] || phash="$(printf '%s' "$resp" | _field payment_hash)"
}

cmd="${1:-}"; shift || true
case "$cmd" in
  smoke|check)
    auth
    bal="$(_balance)"
    echo "smoke OK — wallet reachable at $base"
    echo "  config: $ENVFILE"
    echo "  auth:    ok"
    echo "  balance: $bal sat"
    ;;
  balance) auth; echo "$(_balance) sat" ;;
  getinfo) auth; aget /getinfo; echo ;;
  txs)     auth; aget /gettxs; echo ;;
  decode)
    inv="${1:?usage: decode <bolt11>}"
    auth; aget "/decodeinvoice?invoice=$inv"; echo ;;
  pay)
    _do_pay pay "$@"
    ;;
  pay-wait)
    _do_pay pay-wait "$@"
    [ -n "$phash" ] || die "cannot poll: no payment_hash (payment was sent — check 'txs' manually)"
    echo "waiting up to ${timeout}s for settlement of $phash …" >&2
    end=$((SECONDS + timeout))
    while [ "$SECONDS" -lt "$end" ]; do
      if [ -n "$(_settled "$phash")" ]; then
        echo "settled — payment $phash confirmed in wallet history"
        exit 0
      fi
      sleep 2
    done
    die "timeout after ${timeout}s — $phash not yet confirmed settled (it may still complete; check 'txs')"
    ;;
  ""|-h|--help|help)
    sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *) die "unknown cmd '$cmd' (verbs: smoke balance getinfo txs decode pay pay-wait)" ;;
esac
