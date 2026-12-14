#!/bin/sh
# wlpin.sh — 校园网 AP 自动锁优（FreshTomato / Netgear R7000）
# 每天扫描 TPSPC-student，把信号最强的 BSSID 写进 wl1_clap_hwaddr（FreshTomato 真正用于
# STA 锁定的 nvram 键，radio_join 会用它执行 wl join ... -b BSSID）。
# 只考虑 149/80 信道组（149/153/157/161/165），避开 K2T 的 ch36 与 DFS ch52。
# 用法: wlpin.sh [scan|apply BSSID|daily|watch|verify|status|install-cron]

IFACE=eth2
SSID="TPSPC-student"
KEY=wl1_clap_hwaddr
LOG=/tmp/wlpin.log
MARGIN=3

log() {
  echo "$(date '+%F %T') $*" >> "$LOG"
  sz=$(wc -c < "$LOG" 2>/dev/null)
  if [ -n "$sz" ] && [ "$sz" -gt 32768 ]; then
    tail -c 16384 "$LOG" > "$LOG.t" && mv "$LOG.t" "$LOG"
  fi
}

cur_bssid() { wl -i $IFACE bssid 2>/dev/null | tr -d '\r'; }

cur_rssi() {
  wl -i $IFACE status 2>/dev/null | sed -n 's/.*RSSI: \(-*[0-9]*\) dBm.*/\1/p' | head -1
}

scan_best() {
  wl -i $IFACE scan -s "$SSID" >/dev/null 2>&1
  i=0
  out=""
  while [ $i -lt 4 ]; do
    sleep 3
    out=$(wl -i $IFACE scanresults 2>/dev/null)
    case "$out" in *"BSSID:"*) break ;; esac
    i=$((i+1))
  done
  echo "$out" | awk -v ssid="$SSID" '
    BEGIN { RS=""; best=""; bestr=0; n=0 }
    {
      ok=0; b=""; r=""; ch="";
      for (j=1; j<=NF; j++) {
        if ($j=="BSSID:") b=$(j+1);
        else if ($j=="RSSI:") r=$(j+1);
        else if ($j=="Channel:") ch=$(j+1);
        else if ($j=="SSID:") { s=$(j+1); gsub(/"/, "", s); if (s==ssid) ok=1; }
      }
      split(ch, a, "/"); p=a[1]+0;
      if (ok && b!="" && (p==149 || p==153 || p==157 || p==161 || p==165)) {
        if (n==0 || r+0 > bestr) { bestr=r+0; best=b; n++ }
      }
    }
    END { if (n>0) print best, bestr }
  '
}

in_scan() {
  wl -i $IFACE scanresults 2>/dev/null | grep -q "$1"
}

apply_bssid() {
  target="$1"
  if [ -z "$target" ]; then log "apply: empty target"; return 1; fi
  old=$(nvram get $KEY)
  nvram set $KEY="$target"
  nvram commit
  log "lock -> $target (was ${old:-none})"
  wl -i $IFACE disassoc 2>/dev/null
  return 0
}

verify_lock() {
  want=$(nvram get $KEY)
  b=$(cur_bssid)
  if [ -n "$want" ] && [ "$b" = "$want" ]; then
    log "verify ok: $b"
    return 0
  fi
  log "verify FAIL: want=${want:-none} got=${b:-none}; clearing pin"
  nvram set $KEY=""
  nvram commit
  wl -i $IFACE disassoc 2>/dev/null
  return 1
}

daily() {
  log "daily: scan start"
  best=$(scan_best)
  if [ -z "$best" ]; then log "daily: no candidate"; return 0; fi
  nb=$(echo "$best" | awk '{print $1}')
  nr=$(echo "$best" | awk '{print $2}')
  cb=$(cur_bssid)
  cr=$(cur_rssi)
  log "daily: best=$nb ($nr dBm) current=${cb:-none} (${cr:-?} dBm)"
  if [ -z "$cb" ] || [ "$nb" = "$cb" ]; then
    nvram set $KEY="$nb"
    nvram commit
    if [ -z "$cb" ]; then
      apply_bssid "$nb"
      sleep 40
      verify_lock
    fi
    return 0
  fi
  if in_scan "$cb" && [ -n "$cr" ] && [ "$nr" -lt $((cr + MARGIN)) ]; then
    log "daily: keep current (hysteresis)"
    return 0
  fi
  apply_bssid "$nb"
  sleep 40
  verify_lock
}

watch() {
  b=$(cur_bssid)
  if [ -z "$b" ]; then
    log "watch: not associated, rescan"
    best=$(scan_best)
    if [ -n "$best" ]; then
      nb=$(echo "$best" | awk '{print $1}')
      apply_bssid "$nb"
    fi
    return 0
  fi
  if ! ip -4 addr show $IFACE 2>/dev/null | grep -q "inet "; then
    log "watch: no WAN ip, kick reassoc"
    wl -i $IFACE disassoc 2>/dev/null
  fi
}

status() {
  echo "pin=$(nvram get $KEY)"
  echo "bssid=$(cur_bssid) rssi=$(cur_rssi)"
  wl -i $IFACE status 2>/dev/null | sed -n '1,4p'
  cru l 2>/dev/null | grep wlpin
  echo "--- log ---"
  tail -8 "$LOG" 2>/dev/null
}

install_cron() {
  cru d wlpin_daily 2>/dev/null
  cru d wlpin_watch 2>/dev/null
  cru a wlpin_daily "30 4 * * * /tmp/wlpin.sh daily"
  cru a wlpin_watch "*/10 * * * * /tmp/wlpin.sh watch"
  log "cron installed"
}

case "$1" in
  scan) scan_best ;;
  apply) apply_bssid "$2"; sleep 40; verify_lock ;;
  daily) daily ;;
  watch) watch ;;
  verify) verify_lock ;;
  status) status ;;
  install-cron) install_cron ;;
  *) echo "usage: $0 [scan|apply BSSID|daily|watch|verify|status|install-cron]" ;;
esac
