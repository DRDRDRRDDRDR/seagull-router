#!/bin/sh
# ============================================================
# DNS 混合分流 — 轻量持久版
#
# 设计要点：
#   1. 不依赖任何外部大文件，配置全部在 nvram，重启不丢
#   2. 用 server=/cn/ 泛规则覆盖所有 .cn 域名
#   3. 再加一份精炼的主流国内域名清单（约 60 条，压缩后 < 2KB）
#   4. 其余全部走 DoT
#
# 体积：nvram 占用约 2KB，完全可行
# ============================================================

apply(){
  CN=123.150.150.150

  # 精炼清单：只保留真正高频的国内站点
  LIST='cn
baidu.com
bdstatic.com
baidupcs.com
qq.com
gtimg.com
qpic.cn
qlogo.cn
tencent.com
weixin.qq.com
wechat.com
taobao.com
tmall.com
alicdn.com
aliyun.com
alipay.com
alibaba.com
jd.com
360buyimg.com
bilibili.com
hdslb.com
biliapi.net
zhihu.com
zhimg.com
weibo.com
sina.com.cn
weibo.cn
163.com
126.com
netease.com
sohu.com
iqiyi.com
youku.com
douyin.com
toutiao.com
bytedance.com
pstatp.com
snssdk.com
meituan.com
dianping.com
ctrip.com
qunar.com
12306.cn
xiaomi.com
mi.com
huawei.com
honor.com
pinduoduo.com
yangkeduo.com
kuaishou.com
douban.com
ximalaya.com
csdn.net
gitee.com
aliyuncs.com
myqcloud.com
qcloud.com
jdcloud.com
cnblogs.com
oschina.net'

  # 生成配置：每行一条 server=/域名/上游
  CONF=""
  for d in $LIST; do
    CONF="${CONF}server=/$d/$CN
"
  done

  # 存进 nvram（纯文本，约 1.5KB）
  nvram set dnsmix_conf="$CONF"
  nvram set dnsmix_cn_dns="$CN"
  nvram commit

  echo "规则条数: $(echo "$CONF" | grep -c '^server=')"
  echo "nvram 占用: $(echo -n "$CONF" | wc -c) 字节"
}

writefile(){
  # 把 nvram 里的配置写到 /etc，供 dnsmasq 加载
  CONF=$(nvram get dnsmix_conf)
  if [ -z "$CONF" ]; then
    echo "nvram 里没有配置，先跑 apply"
    return 1
  fi
  echo "$CONF" > /etc/dnsmasq.china
  echo "已写入 /etc/dnsmasq.china ($(wc -c < /etc/dnsmasq.china) 字节, $(grep -c '^server=' /etc/dnsmasq.china) 条)"
  nvram set dnsmasq_custom="conf-file=/etc/dnsmasq.china"
  nvram commit
  service dnsmasq restart >/dev/null 2>&1
  sleep 8
  echo "dnsmasq 已重启"
}

status(){
  echo "--- nvram 配置 ---"
  echo "  dnsmix_conf 长度: $(nvram get dnsmix_conf | wc -c)"
  echo "  dnsmix_cn_dns: $(nvram get dnsmix_cn_dns)"
  echo "  dnsmasq_custom: $(nvram get dnsmasq_custom)"
  echo "--- 生效文件 ---"
  if [ -f /etc/dnsmasq.china ]; then
    echo "  /etc/dnsmasq.china: $(wc -c < /etc/dnsmasq.china) 字节 / $(grep -c '^server=' /etc/dnsmasq.china) 条"
  else
    echo "  /etc/dnsmasq.china 不存在"
  fi
  echo "--- dnsmasq 上游 ---"
  grep -E "conf-file|server=" /etc/dnsmasq.conf | sed 's/^/  /'
  echo "--- 实测 ---"
  for d in www.baidu.com www.taobao.com github.com; do
    T1=$(cut -d' ' -f1 /proc/uptime)
    R=$(nslookup $d 127.0.0.1 2>/dev/null | sed -n 's/^Address[ 0-9]*: //p' | grep -v '^127\.' | grep -v localhost | head -1)
    T2=$(cut -d' ' -f1 /proc/uptime)
    echo "  $d -> ${R:-FAIL} ($(awk "BEGIN{printf \"%.0f\", ($T2-$T1)*1000}")ms)"
  done
}

off(){
  nvram set dnsmasq_custom=""
  nvram set dnsmix_conf=""
  nvram commit
  rm -f /etc/dnsmasq.china
  service dnsmasq restart >/dev/null 2>&1
  echo "已关闭分流，全部走 DoT"
}

case "${1:-status}" in
  apply)     apply ;;
  writefile) writefile ;;
  status)    status ;;
  off)       off ;;
  *) echo "用法: $0 [apply|writefile|status|off]" ;;
esac
