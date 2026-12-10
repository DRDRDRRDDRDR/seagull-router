#!/bin/sh
# ============================================================
# virtual-ap.sh — 在同一射频上建立虚拟 AP
#
# 用途：主接口做 STA/AP 的同时，在同一射频上再开一个 SSID。
#       实测在 R7000 + FreshTomato 上可以正常工作。
#
# 已知限制：如果主接口是 STA（连上游），虚拟 AP 的发送方向
#           会被严重压制，不适合做双角色网关。但纯 AP 模式
#           下开多个 SSID（主网络 + 访客网络）完全没问题。
#
# 用法：
#   sh virtual-ap.sh create <unit> <vif> <ssid> <password>
#     例：sh virtual-ap.sh create 1 wl1.1 GuestNet MyPassword123
#
#   sh virtual-ap.sh remove <vif>
#     例：sh virtual-ap.sh remove wl1.1
#
#   sh virtual-ap.sh list
#     查看当前所有虚拟接口
# ============================================================

ACTION="${1:-list}"

create(){
  UNIT="$1"
  VIF="$2"
  SSID="$3"
  PSK="$4"
  [ -z "$PSK" ] && PSK="Bright7355608"

  if [ -z "$UNIT" ] || [ -z "$VIF" ] || [ -z "$SSID" ]; then
    echo "用法: $0 create <unit> <vif> <ssid> [password]"
    exit 1
  fi

  echo "=== 创建虚拟 AP ==="
  echo "  射频单元: wl$UNIT"
  echo "  接口名:   $VIF"
  echo "  SSID:     $SSID"

  # 把 VIF 追加到现有的 vifs 列表
  CUR=$(nvram get "wl${UNIT}_vifs")
  case "$CUR" in
    *"$VIF"*) echo "  已存在，跳过" ;;
    "")
      nvram set "wl${UNIT}_vifs=$VIF" ;;
    *)
      nvram set "wl${UNIT}_vifs=$CUR $VIF" ;;
  esac

  nvram set "${VIF}_bss_enabled=1"
  nvram set "${VIF}_ssid=$SSID"
  nvram set "${VIF}_closed=0"
  nvram set "${VIF}_ap_isolate=0"

  # 安全配置：继承主接口
  SEC=$(nvram get "wl${UNIT}_security_mode")
  CRYPTO=$(nvram get "wl${UNIT}_crypto")
  AKM=$(nvram get "wl${UNIT}_akm")

  nvram set "${VIF}_security_mode=${SEC:-wpa2_personal}"
  nvram set "${VIF}_crypto=${CRYPTO:-aes}"
  nvram set "${VIF}_akm=${AKM:-psk2}"
  nvram set "${VIF}_auth_mode=none"
  nvram set "${VIF}_wpa_psk=$PSK"

  echo ""
  echo "配置已写入，重启无线生效..."
  service wireless restart >/dev/null 2>&1

  echo "等待接口出现..."
  i=0
  while [ $i -lt 20 ]; do
    sleep 5
    i=$((i+1))
    if [ -d "/sys/class/net/$VIF" ]; then
      echo "  $VIF 已就绪（等待 $((i*5)) 秒）"
      break
    fi
  done

  if [ -d "/sys/class/net/$VIF" ]; then
    echo ""
    echo "=== 结果 ==="
    ifconfig "$VIF" 2>/dev/null | head -3
    echo ""
    echo "驱动状态:"
    wl -i "$VIF" status 2>/dev/null | head -5
    echo ""
    echo "MAC: $(nvram get ${VIF}_hwaddr)"
    echo ""
    echo "注意：要让它进入 LAN，需要执行："
    echo "  brctl addif br0 $VIF"
  else
    echo "  失败：$VIF 没有出现"
    exit 1
  fi
}

remove(){
  VIF="$1"
  [ -z "$VIF" ] && { echo "用法: $0 remove <vif>"; exit 1; }

  echo "=== 移除虚拟 AP $VIF ==="
  UNIT=$(echo "$VIF" | sed 's/^wl\([0-9]\).*/\1/')

  # 从桥里摘除
  brctl delif br0 "$VIF" 2>/dev/null && echo "  已从 br0 摘除"

  # 从 vifs 列表移除
  CUR=$(nvram get "wl${UNIT}_vifs")
  NEW=$(echo "$CUR" | tr ' ' '\n' | grep -v "^${VIF}$" | tr '\n' ' ' | sed 's/ *$//')
  nvram set "wl${UNIT}_vifs=$NEW"
  nvram set "${VIF}_bss_enabled=0"
  echo "  wl${UNIT}_vifs=[$NEW]"

  service wireless restart >/dev/null 2>&1
  echo "  已重启无线"
}

list(){
  echo "=== 当前虚拟接口 ==="
  for unit in 0 1; do
    VIFS=$(nvram get "wl${unit}_vifs")
    echo "  wl${unit}_vifs = [$VIFS]"
    for vif in $VIFS; do
      ENABLED=$(nvram get "${vif}_bss_enabled")
      SSID=$(nvram get "${vif}_ssid")
      EXISTS=no
      [ -d "/sys/class/net/$vif" ] && EXISTS=yes
      INBR=$(no)
      [ -d "/sys/class/net/br0/brif/$vif" ] && INBR=yes
      echo "    $vif: enabled=$ENABLED ssid=$SSID 接口存在=$EXISTS 在桥里=$INBR"
    done
  done
  echo ""
  echo "=== 实际无线接口 ==="
  ifconfig -a 2>/dev/null | grep -oE '^(eth[0-9]|wl[0-9]\.[0-9]+)' | tr '\n' ' '
  echo ""
}

case "$ACTION" in
  create) shift; create "$@" ;;
  remove) shift; remove "$@" ;;
  list)   list ;;
  *) echo "用法: $0 {create|remove|list}" ;;
esac