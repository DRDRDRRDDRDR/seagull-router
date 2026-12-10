#!/bin/sh
# ============================================================
# 桥重建工具 — 解决 FreshTomato 运行时改 lan_ifnames 不重建桥的问题
#
# 背景：这台 R7000 上，改 lan_ifnames 只改变量值，br0 的实际成员
#       不会跟着变。service lan restart 也修不好。必须用 brctl 手动操作。
#
# 用法：
#   sh bridge-fix.sh show        查看当前状态
#   sh bridge-fix.sh fix         按 lan_ifnames 重建桥（自动摘除多余成员）
#   sh bridge-fix.sh wan         仅修复 WAN 拿不到地址的情况
# ============================================================

ACTION="${1:-show}"

show(){
  echo "=== nvram 配置 ==="
  echo "  lan_ifnames = [$(nvram get lan_ifnames)]"
  echo "  wan_iface   = [$(nvram get wan_iface)]"
  echo "  wan_sta     = [$(nvram get wan_sta)]"
  echo "  wan_ipaddr  = [$(nvram get wan_ipaddr)]"
  echo ""
  echo "=== 实际桥成员 ==="
  echo "  br0: $(ls /sys/class/net/br0/brif/ 2>/dev/null | tr '\n' ' ')"
  echo ""
  echo "=== 无线接口 ==="
  echo "  eth1 (wl0): $(nvram get wl0_mode)/$(nvram get wl0_ssid)"
  echo "  eth2 (wl1): $(nvram get wl1_mode)/$(nvram get wl1_ssid)"
  echo ""
  echo "=== 一致性检查 ==="
  EXPECT=$(nvram get lan_ifnames)
  ACTUAL=$(ls /sys/class/net/br0/brif/ 2>/dev/null | tr '\n' ' ' | sed 's/ $//')
  if [ "$(echo $EXPECT | tr ' ' '\n' | sort | tr '\n' ' ')" = "$(echo $ACTUAL | tr ' ' '\n' | sort | tr '\n' ' ')" ]; then
    echo "  OK 一致"
  else
    echo "  不一致！"
    echo "    期望: $EXPECT"
    echo "    实际: $ACTUAL"
    echo "    多余: $(comm -13 <(echo $EXPECT | tr ' ' '\n' | sort) <(echo $ACTUAL | tr ' ' '\n' | sort) 2>/dev/null | tr '\n' ' ')"
    echo "    缺失: $(comm -23 <(echo $EXPECT | tr ' ' '\n' | sort) <(echo $ACTUAL | tr ' ' '\n' | sort) 2>/dev/null | tr '\n' ' ')"
  fi
}

fix(){
  EXPECT=$(nvram get lan_ifnames)
  echo "按 lan_ifnames=[$EXPECT] 重建桥"
  echo "--- 摘除多余成员 ---"
  for IF in $(ls /sys/class/net/br0/brif/ 2>/dev/null); do
    if ! echo " $EXPECT " | grep -q " $IF "; then
      echo "  摘除 $IF"
      brctl delif br0 "$IF" 2>/dev/null
    fi
  done
  echo "--- 补齐缺失成员 ---"
  for IF in $EXPECT; do
    if [ ! -d "/sys/class/net/br0/brif/$IF" ]; then
      echo "  加入 $IF"
      brctl addif br0 "$IF" 2>/dev/null
    fi
  done
  echo "--- 结果 ---"
  echo "  br0: $(ls /sys/class/net/br0/brif/ 2>/dev/null | tr '\n' ' ')"
}

wan(){
  echo "=== 修复 WAN 无法获取地址 ==="
  WAN_IF=$(nvram get wan_iface)
  echo "当前 WAN 接口: $WAN_IF"
  echo "当前 WAN IP: $(nvram get wan_ipaddr)"
  echo ""
  echo "--- 检查 WAN 接口是否被错误桥进 LAN ---"
  if [ -d "/sys/class/net/br0/brif/$WAN_IF" ]; then
    echo "  发现 $WAN_IF 在 br0 里，这是错的（它是 WAN 接口）"
    brctl delif br0 "$WAN_IF" 2>/dev/null
    echo "  已摘除"
  else
    echo "  $WAN_IF 不在桥里，正常"
  fi
  echo ""
  echo "--- 检查是否有其他无线接口被错误桥入 ---"
  for IF in eth1 eth2; do
    if [ -d "/sys/class/net/br0/brif/$IF" ]; then
      MODE=$(nvram get wl${IF#eth}_mode 2>/dev/null)
      case "$IF" in
        eth1) MODE=$(nvram get wl0_mode) ;;
        eth2) MODE=$(nvram get wl1_mode) ;;
      esac
      if [ "$MODE" = "sta" ]; then
        echo "  $IF 是 STA 模式却在桥里，摘除"
        brctl delif br0 "$IF" 2>/dev/null
      fi
    fi
  done
  echo ""
  echo "--- 重启 WAN ---"
  service wan restart >/dev/null 2>&1
  sleep 12
  echo "  新 WAN IP: $(nvram get wan_ipaddr)"
  echo "  网关: $(nvram get wan_gateway)"
  echo ""
  echo "--- 出网测试 ---"
  ping -c 3 -W 3 223.5.5.5 2>&1 | tail -2
}

case "$ACTION" in
  show) show ;;
  fix)  fix ;;
  wan)  wan ;;
  *) echo "用法: $0 [show|fix|wan]" ;;
esac
