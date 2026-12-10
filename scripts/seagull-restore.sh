#!/bin/sh
# ============================================================
# seagull-restore.sh — SeaGull 路由器配置恢复脚本
#
# 用途：把 2026-12-09 这次维护的全部改动一键恢复/一键回退
#
# 用法（管理页 192.168.1.1 → Tools → System Commands 粘贴执行）：
#   sh /tmp/restore.sh verify    # 只读检查当前状态
#   sh /tmp/restore.sh rollback  # 回退全部改动
#   sh /tmp/restore.sh apply     # 重新应用全部改动
#
# 注意：rollback 和 apply 都会重启无线，会有 1-2 分钟断网
# ============================================================

ACTION="${1:-verify}"

CH_TARGET=36
CH_SPEC=36/80
CT_MAX=65536
DNS_PRI=1

say(){ echo "$*"; }
sec(){ echo ""; echo "===== $* ====="; }

verify(){
  sec "1. 5G 接入点"
  say "nvram: channel=$(nvram get wl1_channel) chanspec=$(nvram get wl1_chanspec) nbw=$(nvram get wl1_nbw)"
  say "驱动:"
  wl -i eth2 status 2>/dev/null | grep -E "SSID:|Channel:|Chanspec:" | sed 's/^/  /'

  sec "2. 上行"
  say "wan=$(nvram get wan_ipaddr) iface=$(nvram get wan_iface) sta=$(nvram get wan_sta)"
  wl -i eth1 status 2>/dev/null | grep -E "SSID:|Channel:|Chanspec:" | sed 's/^/  /'

  sec "3. conntrack"
  say "max=$(cat /proc/sys/net/netfilter/nf_conntrack_max) count=$(cat /proc/sys/net/netfilter/nf_conntrack_count)"
  say "script_fire=[$(nvram get script_fire)]"

  sec "4. DNS"
  say "stubby_proxy=$(nvram get stubby_proxy) priority=$(nvram get stubby_priority)"
  say "dnsmasq 上游: $(grep -E 'server=|no-resolv' /etc/dnsmasq.conf | tr '\n' ' ')"
  say "stubby 进程: $(ps | grep stubby | grep -v grep | wc -l) 个"
  say "DoT 活连接: $(netstat -an 2>/dev/null | grep -c ':853')"

  sec "5. 校园网认证"
  sh /tmp/drcom.sh status 2>/dev/null | head -3

  sec "6. 定时任务"
  cru l | grep -E "drcom|adblock" | sed 's/^/  /'

  sec "7. 开机钩子"
  say "script_init 长度=$(nvram get script_init | wc -c)"
  nvram get script_init > /tmp/hookcheck.sh
  if sh -n /tmp/hookcheck.sh 2>/dev/null; then
    say "语法: OK"
  else
    say "语法: 有错误！"
  fi
  rm -f /tmp/hookcheck.sh

  sec "8. 最近自检"
  cat /tmp/bootcheck.log 2>/dev/null | head -30 || say "（无自检记录，重启后才有）"
}

rollback(){
  sec "回退 5G 信道到自动"
  nvram set wl1_channel=0
  nvram set wl1_chanspec=0
  say "已写入"

  sec "回退 DNS 兜底"
  bak=$(nvram get stubby_priority_bak)
  if [ -n "$bak" ]; then
    nvram set stubby_priority="$bak"
    say "priority 恢复为 $bak"
  else
    nvram set stubby_priority=2
    say "无备份，恢复为默认 2"
  fi

  sec "回退 conntrack 钩子"
  nvram set script_fire=""
  say "已清空 script_fire"

  nvram commit
  say ""
  say "配置已 commit，重启无线生效..."
  service wireless restart >/dev/null 2>&1
  service dnsmasq restart >/dev/null 2>&1
  say "完成。当前: ch=$(nvram get wl1_channel) chanspec=$(nvram get wl1_chanspec) pri=$(nvram get stubby_priority)"
}

apply(){
  sec "应用 5G 信道 $CH_TARGET"
  nvram set wl1_channel=$CH_TARGET
  nvram set wl1_chanspec=$CH_SPEC
  nvram set wl1_nbw=80
  nvram set wl1_nctrlsb=lower

  sec "应用 DNS 兜底"
  nvram set stubby_priority=$DNS_PRI

  sec "应用 conntrack 钩子"
  cur=$(nvram get script_fire)
  case "$cur" in
    *nf_conntrack_max*) say "已存在，跳过" ;;
    *) nvram set script_fire="${cur}${cur:+
}echo $CT_MAX > /proc/sys/net/netfilter/nf_conntrack_max" ;;
  esac

  nvram commit
  echo $CT_MAX > /proc/sys/net/netfilter/nf_conntrack_max
  say ""
  say "配置已 commit，重启无线生效..."
  service wireless restart >/dev/null 2>&1
  service dnsmasq restart >/dev/null 2>&1
  say "完成。当前: ch=$(nvram get wl1_channel) chanspec=$(nvram get wl1_chanspec) pri=$(nvram get stubby_priority)"
}

case "$ACTION" in
  verify)   verify ;;
  rollback) rollback ;;
  apply)    apply ;;
  *) echo "用法: $0 [verify|rollback|apply]" ;;
esac
