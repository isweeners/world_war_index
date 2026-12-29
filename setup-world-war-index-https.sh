#!/usr/bin/env bash
# Install or run the public World War Risk Index data synchronizer.
# Run as the unprivileged account that owns the existing Docker appdata.
set -Eeuo pipefail
umask 077
APP="$HOME/.config/appdata/world-war-risk-dashboard"
LIVE="$APP/site/data/index.json"
SCRIPT="$APP/sync-index.sh"
URL="https://raw.githubusercontent.com/isweeners/world_war_index/main/index.json"
TAG='# world-war-risk-dashboard-sync'
die() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null || die "Missing prerequisite: $1"; }
check_app() { [[ -f "$LIVE" ]] || die "Existing dashboard dataset not found: $LIVE"; }

validate() {
  python3 - "$1" "${2:-}" <<'PY'
import json, sys
from decimal import Decimal as D, ROUND_HALF_UP
from datetime import date
from urllib.parse import urlparse
from pathlib import Path
def require(ok, msg):
    if not ok: raise ValueError(msg)
def load(path):
    def duplicate_guard(pairs):
        result = {}
        for k, v in pairs:
            require(k not in result, "Duplicate JSON key: "+k)
            result[k] = v
        return result
    def reject_constant(v): raise ValueError("Invalid numeric constant: "+v)
    return json.loads(Path(path).read_text(encoding="utf-8"),
                      parse_float=D, parse_constant=reject_constant,
                      object_pairs_hook=duplicate_guard)
def strings(obj, names):
    require(all(isinstance(obj.get(k),str) and obj[k].strip() for k in names),"Missing required text")
def links(items):
    require(isinstance(items,list),"Invalid sources")
    for item in items:
        strings(item,("label","url"))
        url=urlparse(item["url"])
        require(url.scheme=="https" and bool(url.hostname) and not url.username and
                url.hostname not in ("chatgpt.com","www.chatgpt.com","chat.openai.com"),
                "Invalid or private source URL")
def number(value):
    require(type(value) in (int,D),"Non-numeric value")
    return D(value)
def score(value):
    v=number(value)
    require(v.is_finite() and 0<=v<=10 and v==v.quantize(D(".01")),"Invalid score")
    return v
def verify(d):
    require(d["schemaVersion"]==1,"Incompatible schema")
    strings(d,("asOf","timezone","horizon"))
    require(d["timezone"]=="America/Los_Angeles","Unexpected timezone")
    obs=d["observations"]
    require(isinstance(obs,list) and len(obs)>=2,"Insufficient history")
    dates=[date.fromisoformat(o["date"]) for o in obs]
    require(dates==sorted(set(dates)) and all(x.isoformat()==o["date"] for x,o in zip(dates,obs)),
            "Duplicate, unsorted or malformed dates")
    require(obs[0]["date"]=="2026-11-21" and score(obs[0]["score"])==5 and obs[0]["change"] is None,
            "Baseline changed")
    for i,o in enumerate(obs):
        strings(o,("confidence","status","summary","details"))
        score(o["score"]); links(o["sources"])
        if i: require(score(o["score"])-score(obs[i-1]["score"])==number(o["change"]),
                      "Historical change mismatch")
    a=d["assessment"]
    strings(a,("date","status","summary","confidence"))
    require(a["date"]==d["asOf"]==obs[-1]["date"],"Current date mismatch")
    expected={"Direct major-power confrontation":25,"Alliances and spillover":20,
              "Military posture and nuclear risk":20,"Diplomacy and crisis management":15,
              "Economic and domestic pressures":10,"Structural escalation dynamics":10}
    dims=a["dimensions"]
    require(len(dims)==6 and {x["name"]:x["weight"] for x in dims}==expected,"Changed weights/dimensions")
    raw=D(0)
    for x in dims:
        strings(x,("name","rationale"))
        rating=x["rating"]
        require(type(rating) is int and -2<=rating<=2,"Invalid dimension rating")
        contribution=number(x["weight"])/100*rating*D(".25")
        require(contribution==number(x["contribution"]),"Contribution mismatch")
        raw+=contribution
    require(raw==number(a["rawDelta"]),"Raw delta mismatch")
    prior=score(a["priorScore"])
    require(prior==score(obs[-2]["score"]),"Prior score mismatch")
    result=max(D(0),min(D(10),prior+raw)).quantize(D(".01"),rounding=ROUND_HALF_UP)
    require(result==score(obs[-1]["score"]),"Current score mismatch")
    require(isinstance(a["developments"],list),"Invalid developments")
    for item in a["developments"]:
        strings(item,("name","direction","summary")); links(item["sources"])
    require(isinstance(a["watch"],list) and all(isinstance(s,str) for s in a["watch"]),"Invalid watchlist")
    strings(d["methodology"],("overview","definition","formula","confidence","provenance"))
    return obs
try:
    d=load(sys.argv[1]); obs=verify(d)
    if sys.argv[2]:
        old=load(sys.argv[2])
        old_history={o["date"]:score(o["score"]) for o in old["observations"]}
        new_history={o["date"]:score(o["score"]) for o in obs}
        require(all(new_history.get(k)==v for k,v in old_history.items()),
                "History removed or changed; manually review before publication")
        require(d["asOf"]>=old["asOf"],"Dataset rollback")
    print(f"Validated {len(obs)} observations through {d['asOf']}: {score(obs[-1]['score']):.2f}")
except Exception as e:
    print(f"Dataset rejected: {e}",file=sys.stderr); sys.exit(1)
PY
}

sync() (
  check_app
  for x in curl python3 flock; do need "$x"; done
  exec 9>"$APP/.sync-index.lock"
  flock -n 9 || { echo "Sync already running; skipping."; exit 0; }
  tmp=$(mktemp "$APP/site/data/.index.XXXXXXXX")
  trap 'rm -f -- "$tmp"' EXIT
  printf '[%s] Fetching public dataset\n' "$(date -Is)"
  # HTTPS only; no authentication, downloads limited to 5 MB.
  curl --fail --silent --show-error --proto '=https' --tlsv1.2 \
    --connect-timeout 10 --max-time 45 --retry 2 --max-filesize 5000000 \
    -H 'Cache-Control: no-cache' "$URL" -o "$tmp"
  validate "$tmp" "$LIVE"
  if cmp -s "$tmp" "$LIVE"; then
    echo "Already current."
  else
    chmod 644 "$tmp"
    mv -f -- "$tmp" "$LIVE"
    echo "Published updated dataset atomically."
  fi
)

cron_install() (
  old=$(mktemp); err=$(mktemp); next=$(mktemp)
  trap 'rm -f -- "$old" "$err" "$next"' EXIT
  if ! crontab -l >"$old" 2>"$err"; then
    grep -qi 'no crontab' "$err" || { cat "$err" >&2; exit 1; }
  fi
  grep -Fv "$TAG" "$old" >"$next" || [[ $? -eq 1 ]]
  printf '*/15 * * * * /bin/bash "%s" sync >> "%s/sync-index.log" 2>&1 %s\n' "$SCRIPT" "$APP" "$TAG" >>"$next"
  crontab "$next"
)

case "${1:-install}" in
  install)
    check_app; need crontab; need realpath
    sync
    if [[ "$(realpath "$0")" != "$SCRIPT" ]]; then
      install -m 700 "$0" "$SCRIPT"
    fi
    cron_install
    echo "Installed: every 15 minutes. Nginx need not restart."
    ;;
  sync) sync ;;
  status)
    check_app; need python3
    validate "$LIVE"
    crontab -l | grep -F "$TAG" || echo 'Sync cron entry not found.'
    if [[ -f "$APP/sync-index.log" ]]; then tail -n 15 "$APP/sync-index.log"; fi
    ;;
  validate) [[ $# -ge 2 ]] || die "Usage: $0 validate candidate.json [previous.json]"; need python3; validate "$2" "${3:-}" ;;
  *) die "Usage: $0 {install|sync|status|validate}" ;;
esac
