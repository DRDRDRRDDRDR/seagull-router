# 贡献与复现说明

## 双机版复现

按 [双机接线](docs/双机方案-K2T做5G-AP-2026-12-15.md) 和 [上行选点](docs/AP自动锁优-wlpin-2026-12-15.md) 复现。仓库根目录运行 `python tests/smoke.py`。提交时请用示例地址替代真实设备信息，保留信道、信号、测试字节数、总耗时和路径。诊断原文、认证配置和备份只在本机保管。

## 早期单机实验的硬件与固件

| 项目 | 型号 |
|---|---|
| 路由器 | Netgear R7000 |
| SoC | BCM4709A0 双核 1GHz |
| 无线 | 2x BCM4360（2.4G + 5G，各 3x3） |
| 内存 | 256 MB |
| 存储 | 128 MB NAND |
| 固件 | FreshTomato（ARM 版，2026 构建） |

## 校园网环境

| 项目 | 值 |
|---|---|
| 认证方式 | Dr.COM 网页认证 |
| Portal | `http://10.10.10.10/` |
| 登录接口 | `/drcom/login` |
| 账号字段 | `DDDDD` |
| 密码字段 | `upass` |
| SSID | `Example-Uplink`（开放网络，连上后网页认证） |

**注意**：不同学校的 Dr.COM 部署参数不同，登录接口和字段名要自己抓。这里记录的是本环境的实测值。

## 复现步骤

### 1. 刷机

R7000 刷 FreshTomato 走 tftp 恢复模式：

1. 电脑设固定 IP `192.168.1.2`
2. 路由器断电，按住 reset 键不插电，然后插电，等电源灯琥珀色闪烁时松手
3. `tftp -i 192.168.1.1 put freshtomato-R7000-ARM-<版本>-VPN-64K.trx`
4. 传完自动重启，浏览器开 `192.168.1.1`

### 2. 配 WISP

```
Basic → Network
  wl0 (2.4G): Wireless Mode = Wireless Client, SSID = <校园网 SSID>
  wl1 (5G):   Wireless Mode = Access Point, SSID = SeaGull
Save → 重启

Basic → Network → WAN
  Wireless Client Mode = wl0
  WAN Type = DHCP
```

### 3. 验证 WAN

重启后在状态页确认 WAN 拿到 `192.0.2.x`。如果没有，检查：

```sh
nvram get wan_sta      # 应该是 wl0
nvram get wan_iface    # 应该是 eth1
brctl show br0         # eth1 不应该在桥里
```

### 4. 配 Dr.COM 自动重登

见 `docs/维护记录-2026-12-09.md` 的部署章节。核心是：

- 脚本存进 nvram（base64 分块）
- `script_init` 开机解包
- `cru` 每 2 分钟自检

### 5. 优化 5G 信道

```sh
nvram set wl1_channel=36
nvram set wl1_chanspec=36/80
nvram set wl1_nbw=80
nvram set wl1_nctrlsb=lower
nvram commit
service wireless restart
```

**别用 `wl` 命令，用 nvram。**

### 6. 提高 conntrack

```sh
nvram set script_fire="echo 65536 > /proc/sys/net/netfilter/nf_conntrack_max"
nvram commit
```

放在 `script_fire` 而不是 `script_init`，因为后者执行时模块可能还没加载。

## 已知不适用的场景

- **不支持 WISP 的固件**：原版 Asuswrt-Merlin 没有无线客户端+AP 的模式
- **Broadcom 芯片刷 OpenWrt**：驱动支持很差，不建议
- **需要 5G 上行**：R7000 两个射频，5G 上行就只能 2.4G 广播，反之亦然

## 提交 PR 请附

- 路由器型号与固件版本
- `nvram get tomato_version` 和 `buildno` 的输出
- 实测数据（用 `scripts/seagull-uplink-diag.sh` 采集）
- 遇到的问题和解决过程

## 特别欢迎

- 在其他型号上跑通的配置
- 更好的 DNS 分流方案（尤其是不依赖大文件的）
- 5G WISP 设备的实测选型