#!/bin/sh
# ============================================================
# seagull-uplink-diag.sh  —  SeaGull 掉速诊断采集器
#
# 目的：一次运行，拿到判断「瓶颈在校园网上行段，还是在 SeaGull 客户端段」
#       所需的全部原始数据，避免反复来回试。
#
# 硬约束：本脚本绝不调用 wl 或 wlconf。
#         这台 R7000 在 FreshTomato 下执行无线驱动底层命令会当场死机，
#         已记录在案。所有数据来源只有三个：
#           1. nvram 读取
#           2. /proc 读取
#           3. HTTP 读取管理页状态数据
#
# 用法：管理页 192.168.1.1，root 配 admin
#       Tools -> System Commands，把本文件整段粘进去执行；
#       或先存成 /tmp/sd.sh 再 sh /tmp/sd.sh
#
# 输出：屏幕打印 + 落盘 /tmp/seagull-diag.txt
# ============================================================

HID=$(nvram get http_id)
OUT=/tmp/seagull-diag.txt
: > $OUT

say(){ printf '%s\n' "$*" | tee -a "$OUT"; }
sec(){ say ""; say "===== $* ====="; }

# ------------------------------------------------------------
sec "0. 基本身份"
say "时间      : $(date '+%F %T')"
say "固件      : $(nvram get tomato_version) / $(nvram get buildno)"
say "型号      : $(nvram get t_model_name)"
say "运行时长  : $(uptime)"
say "http_id   : $HID"

# ------------------------------------------------------------
sec "1. 两个射频各自扮演什么角色"
say "判断依据：SSID 里出现 SeaGull 的那个射频是 AP，WAN 绑定的那个射频是 STA 上行。"
say ""
for R in 0 1; do
  say "-- wl$R --"
  say "  mode        = $(nvram get wl${R}_mode)"
  say "  ssid        = $(nvram get wl${R}_ssid)"
  say "  ifname      = $(nvram get wl${R}_ifname)"
  say "  hwaddr      = $(nvram get wl${R}_hwaddr)"
  say "  channel     = $(nvram get wl${R}_channel)"
  say "  nband       = $(nvram get wl${R}_nband)"
  say "  nbw         = $(nvram get wl${R}_nbw)"
  say "  nmode       = $(nvram get wl${R}_nmode)"
  say "  country     = $(nvram get wl${R}_country)"
  say "  bss_enabled = $(nvram get wl${R}_bss_enabled)"
done

# ------------------------------------------------------------
sec "2. WAN 段绑定在哪个接口"
say "wan_iface   = $(nvram get wan_iface)"
say "wan_proto   = $(nvram get wan_proto)"
say "wan_ipaddr  = $(nvram get wan_ipaddr)"
say "wan_gateway = $(nvram get wan_gateway)"
say "wan_hwaddr  = $(nvram get wan_hwaddr)"
say "lan_ifname  = $(nvram get lan_ifname)"
say "lan_ipaddr  = $(nvram get lan_ipaddr)"
say ""
say "附：以 wl0_ 或 wl1_ 开头且与速率相关的 nvram 项，用来确认真实协商档位"
nvram show 2>&1 | grep -E '^wl[01]_(nmode|nbw|nbw_cap|nband|channel|rate|txpwr|country|mode|clap_hwaddr|bss_enabled|ssid|ifname|hwaddr|_wpa|auth|radio|phytype|vhtmode|bw)' | sort

# ------------------------------------------------------------
sec "3. 上行无线关联的驱动侧原始数据"
say "从管理页状态数据里抽取，含驱动实际信道、带宽、速率、信号。"
say "注意：这里读的是驱动真实值，不是 nvram 里那个会被忽略的设定值。"
say ""
curl -s -m 10 -u root:admin "http://192.168.1.1/status-data.jsx?_http_id=$HID" > /tmp/sd.jsx 2>/dev/null
say "status-data.jsx 取到 $(wc -c < /tmp/sd.jsx) 字节"
say "--- 与无线关联有关的片段 ---"
tr ',;' '\n\n' < /tmp/sd.jsx | grep -iE 'client|channel|rate|rssi|noise|bssid|ssid|bandwidth|mbss' | head -60
say ""
say "--- 设备列表里以 eth1 或 eth2 开头的行，用来确认上行接口的 MAC ---"
tr '<>' '\n\n' < /tmp/sd.jsx | grep -iE "eth1|eth2|wl0|wl1" | head -30

# ------------------------------------------------------------
sec "4. 上行段容量实测。这段是路由器自己下载，不经过任何客户端"
say "方法沿用 2026-09-26 那次已验证的做法："
say "  三个国内镜像源并发，跑 8 秒，取 6 轮里的最大值。"
say "  取最大值而不是平均值，是因为链路被同宿舍共享，最大值最接近真实容量。"
say ""

sp1(){
  D=/tmp/_sd; rm -rf $D; mkdir -p $D
  ( curl -s -m 8 -o /dev/null -w "%{speed_download}\n" http://mirrors.aliyun.com/ubuntu/ls-lR.gz      > $D/1 2>/dev/null ) &
  ( curl -s -m 8 -o /dev/null -w "%{speed_download}\n" http://mirrors.huaweicloud.com/ubuntu/ls-lR.gz > $D/2 2>/dev/null ) &
  ( curl -s -m 8 -o /dev/null -w "%{speed_download}\n" http://mirrors.cloud.tencent.com/ubuntu/ls-lR.gz > $D/3 2>/dev/null ) &
  wait
  cat $D/1 $D/2 $D/3 2>/dev/null | awk '{s+=$1} END {printf "%d", (s*8)/1000000}'
}

say "单流基线，一个源，取 3 轮最大"
S1=0
for i in 1 2 3; do
  V=$(curl -s -m 8 -o /dev/null -w "%{speed_download}" http://mirrors.aliyun.com/ubuntu/ls-lR.gz 2>/dev/null)
  V=$(echo "$V" | awk '{printf "%d", ($1*8)/1000000}')
  [ -z "$V" ] && V=0
  say "  第 $i 轮单流 : ${V} Mbps"
  [ "$V" -gt "$S1" ] && S1=$V
  sleep 1
done

say ""
say "三流聚合，三个源并发，取 6 轮最大"
AGG=0
for i in 1 2 3 4 5 6; do
  V=$(sp1); [ -z "$V" ] && V=0
  say "  第 $i 轮聚合 : ${V} Mbps"
  [ "$V" -gt "$AGG" ] && AGG=$V
  sleep 1
done

say ""
say "上行段单流峰值 = ${S1} Mbps"
say "上行段聚合峰值 = ${AGG} Mbps"
say ""
say "判读口径："
say "  聚合峰值远高于单流，说明单流被 TCP 窗口与 RTT 限制，聚合值才是链路真实容量。"
say "  聚合峰值与单流接近，说明链路已经很空，单流就跑满了容量。"
say "  把这里的聚合峰值，与笔记本过路由器测得的数、直连校园网测得的数三者对比，"
say "  就能定位瓶颈到底卡在哪一段。"

# ------------------------------------------------------------
sec "5. 排除项"
say "负载      : $(cat /proc/loadavg)"
say "温度      : $(cat /proc/dmu/temperature 2>/dev/null || echo 读不到，看管理页温度)"
say "在线时长  : $(cat /proc/uptime | awk '{printf "%.0f 秒", $1}')"
say ""
say "接口计数器"
grep -E 'eth0|eth1|eth2|br0|vlan1' /proc/net/dev
say ""
say "连接跟踪条目数 : $(wc -l < /proc/net/nf_conntrack 2>/dev/null || echo 不支持)"
say ""
say "NAT 加速开关 CTF 相关"
nvram show 2>&1 | grep -iE '^(ctf|ctf_disable|hw_nat|bcm_nat|flow_accel|fa_)' || say "  没读到 CTF 相关项，说明当前走的是软件 NAT"
say ""
say "drcom 守护状态"
if [ -x /tmp/drcom.sh ]; then sh /tmp/drcom.sh status 2>&1 | tail -8; else say "  /tmp/drcom.sh 不存在"; fi
say "cron drcom 条目数 : $(crontab -l 2>/dev/null | grep -c drcom)"

# ------------------------------------------------------------
sec "6. 收尾"
say "完整输出已存到 $OUT"
say ""
say "要发回来的东西：本屏全部内容，或者 $OUT 全文。"
say ""
say "配合在笔记本上跑的两条命令一起分析："
say "  1. 过路由器测速时跑 netsh wlan show interfaces，看连的是哪一段、协商速率多少"
say "  2. 直连校园网测速时跑同一条命令，对比两次的频段与速率"
say "  两次的频段差异，就是本次掉速的全部答案。"
say ""
say "===== DONE ====="
