#!/bin/sh
# SeaGull wlpin v2. FreshTomato ARM, wl1 STA only.
umask 077
set -f
# Edit these values in a local copy. Use an SSID without whitespace.
S=Example-Uplink
FAST=02:00:00:00:00:01
SLOW=02:00:00:00:00:02
K=wl1_clap_hwaddr
D=/tmp/wlpin2
mkdir -p "$D" || exit 1
now() { cut -d. -f1 /proc/uptime; }
pin() { nvram get "$K"; }
radio() { wl -i eth2 "$@"; }
log() {
  echo "$(date '+%F %T') $*" >> "$D/log"
  if [ "$(wc -c < "$D/log")" -gt 32768 ]; then
    tail -100 "$D/log" > "$D/t" && mv "$D/t" "$D/log"
  fi
}
valid() {
  case "$1" in 00:00:00:00:00:00|FF:FF:FF:FF:FF:FF) return 1;; esac
  echo "$1" | grep -Eq '^[0-9A-F][02468ACE](:[0-9A-F]{2}){5}$'
}
context() {
  [ "$(nvram get wan_iface) $(nvram get wan_sta) $(nvram get wl1_mode) $(nvram get wl1_ssid)" = "eth2 wl1 sta $S" ]
}
# One record per SSID, even when scanresults omits blank lines.
parse() {
  awk -v ssid="\"$S\"" '
  function emit() {
    if (ok && length(b)==17 && b~/^[0-9A-F][02468ACE]:/ && b!="00:00:00:00:00:00" &&
        split(b,v,":")==6 && r~/^-[0-9]+$/ && r>=-100 && r<0 && c~/^[0-9]+(\/[0-9]+)?$/) {
      for(k=1;k<=6;k++) if(v[k]!~/^[0-9A-F][0-9A-F]$/) return
      print b,r,c
    }
  }
  {sub(/\r$/,"")}
  $1=="SSID:" {emit(); ok=($2==ssid && NF==2); b=r=c=""; next}
  $1=="BSSID:" {b=toupper($2); next}
  $1=="Mode:" {for(i=1;i<NF;i++){if($i=="RSSI:")r=$(i+1); if($i=="Channel:")c=$(i+1)}}
  END {emit()}'
}
state() {
  ap=; db=; ch=
  st=$(radio status 2>/dev/null); code=$?
  case "$st" in 'Not associated'*|'Not Associated'*) return 1;; esac
  [ "$code" = 0 ] || return 2
  set -- $(printf '%s\n' "$st" | parse | head -1)
  ap=$1; db=$2; ch=$3
  [ -n "$ap" ] && return 0
  return 2
}
wan() {
  ip -4 addr show dev eth2 | awk '$1=="inet" && $2!~/^(0\.|127\.|169\.254\.)/{ok=1} END{exit !ok}' &&
    ip -4 route show default | grep -Eq ' dev eth2( |$)'
}
probe() {
  for site in www.baidu.com www.taobao.com; do
    res=$(curl -4 -s --interface eth2 --noproxy '*' --max-time 4 --max-filesize 65536 -o /dev/null -w '%{http_code} %{time_connect}' "https://$site/robots.txt") || continue
    case "$res" in '200 '*)
      ms=$(echo "$res" | awk '{print int($2*1000)}')
      log "up $ap $ch $db $site connect_ms=$ms"
      echo "$(now) $ap $ch $ms" >> "$D/history"
      tail -60 "$D/history" > "$D/h" && mv "$D/h" "$D/history"
      return 0;;
    esac
  done
  log "https unavailable $ap $ch"
  return 1
}
rank() {
  touch "$D/history" || return 1
  awk -v t="$(now)" -v bad="$(cat "$D/bad" 2>/dev/null)" -v fav="$FAST" -v avoid="$SLOW" '
    BEGIN {split(bad,f," ")}
    FILENAME!="-" {if(t-$1<7200 && $4>0){j=$2 FS $3; n[j]++; if($4>450) slow[j]++} next}
    $3~/^(149|153|157|161|52|56|60|64)\/80$/ && $2>=-78 {
      if($1==f[2] && t-f[1]<3600)next
      p=$2; key=$1 FS $3
      if($3~/^1/)p+=4
      if($1==fav && $3=="149/80" && $2>=-68)p+=8
      if($1==avoid && $3=="52/80")p-=4
      if(slow[key]>=3 && slow[key]*2>=n[key])p-=6
      print $1,$2,$3,p
    }' "$D/history" - | sort -k4,4nr -k2,2nr
}
survey() {
  radio scan -s "$S" >/dev/null 2>&1 || return 1
  for attempt in 1 2 3; do
    sleep 3
    raw=$(radio scanresults 2>/dev/null) || continue
    rows=$(printf '%s\n' "$raw" | parse)
    [ -n "$rows" ] || continue
    list=$(echo "$rows" | rank)
    [ -n "$list" ] || return 1
    echo "$list"; return 0
  done
  return 1
}
match_link() {
  state && [ "$ap $ch" = "$1 $2" ] && [ "$(pin)" = "$1" ] && wan
}
restore() {
  [ -s "$D/pending" ] || return 0
  read -r prev next < "$D/pending" || return 1
  valid "$prev" && valid "$next" && context || return 1
  if [ "$(pin)" = "$next" ]; then
    nvram set "$K=$prev" && [ "$(pin)" = "$prev" ] || return 1
    log "rollback $next -> $prev"
    echo "$(now) $next" > "$D/bad"
    radio disassoc || return 1
  fi
  rm -f "$D/pending"
}
trial() {
  valid "$1" && valid "$old" && context && [ "$(pin)" = "$old" ] || return 1
  now > "$D/last" || return 1
  if [ "$1" = "$old" ]; then
    log "retry $old"; radio disassoc || return 1
    for round in 1 2 3 4 5 6; do
      sleep 7
      state && [ "$ap" = "$old" ] && wan && probe && return 0
    done
    log "retry failed $old"; echo "$(now) $old" > "$D/bad"; return 1
  fi
  log "trial $old -> $1 $2"
  echo "$old $1" > "$D/tmp" && mv "$D/tmp" "$D/pending" || return 1
  trap 'restore' EXIT
  trap 'exit 1' HUP INT TERM
  nvram set "$K=$1" && [ "$(pin)" = "$1" ] && radio disassoc || return 1
  for round in 1 2 3 4 5 6; do
    sleep 7
    match_link "$1" "$2" && probe || continue
    sleep 3
    match_link "$1" "$2" && probe && match_link "$1" "$2" && context || continue
    # The trial is now good. Never undo a verified commit on a later watch.
    mv "$D/pending" "$D/verified" || return 1
    if nvram commit; then log "saved $1 $2"; return 0; fi
    mv "$D/verified" "$D/pending"
    log 'commit error'; return 1
  done
  log "trial failed $1"; return 1
}
watch() {
  state; rc=$?
  [ "$rc" = 2 ] && { log 'unknown radio status'; return 1; }
  if [ "$rc" = 0 ] && wan; then probe; return $?; fi
  sleep 15
  state; rc=$?
  [ "$rc" = 2 ] && return 1
  if [ "$rc" = 0 ] && wan; then probe; return $?; fi
  if [ -s "$D/last" ]; then
    last=$(cat "$D/last")
    [ $(( $(now) - last )) -ge 1200 ] || { log cooldown; return 0; }
  fi
  if [ "$rc" = 0 ]; then
    [ "$ap" = "$old" ] && trial "$old" "$ch"; return $?
  fi
  choices=$(survey) || { log 'no candidate'; return 0; }
  set -- $(echo "$choices" | head -1)
  state; rc=$?
  [ "$rc" = 1 ] || return 0
  trial "$1" "$3"
}
exec 9>"$D/lock"
flock -n 9 || exit 75
case "$1" in
  install-cron)
    cru a wlpin_daily '35 4 * * * /tmp/wlpin.sh daily' &&
    cru a wlpin_watch '*/10 * * * * /tmp/wlpin.sh watch'; exit $?;;
  status)
    echo "v2 pin=$(pin)"; radio status | head -3
    cru l | grep wlpin; tail -8 "$D/log" 2>/dev/null; exit 0;;
esac
context || exit 2
old=$(pin)
case "$1" in
  scan) survey;;
  verify) valid "$old" && state && [ "$ap" = "$old" ] && wan && probe && match_link "$old" "$ch";;
  daily|watch|apply)
    if [ -s "$D/pending" ]; then restore; exit $?; fi
    valid "$old" && [ "$(now)" -ge 180 ] || exit 2
    case "$1" in
      daily)
        state && wan || exit 0
        best=$(survey | head -1)
        log "keep $ap $db $ch candidate=${best:-none}";;
      watch) watch;;
      apply)
        valid "$2" && [ "$2" != "$old" ] || exit 2
        row=$(survey | awk -v b="$2" '$1==b{print $3;exit}')
        [ -n "$row" ] && trial "$2" "$row";;
    esac;;
  *) echo 'usage: wlpin.sh status|verify|scan|daily|watch|apply BSSID|install-cron'; exit 2;;
esac
