# ZMesh SGOU 安装与运维

本版用于以太网回程的原厂中兴 AP。实机组合是 GL-MT3600BE（ImmortalWrt 25.12 SNAPSHOT，mtwifi 本机射频关闭）与两台问天 BE7200 Pro+，固件 V1.0.0.7B4.8000。运行时使用 `br-lan`。两个 AP 可以接在同一交换机下，交换机须转发 IEEE 1905.1。

## 安装签名包

在主路由执行 `cat /etc/apk/arch`。以下发布物限 `aarch64_cortex-a53` 和 APK v3，不能装到 opkg 系统。请先保存路由配置，并保留能直接管理主路由的有线连接。

从 [Releases](https://github.com/nvidiaowner/zmesh-sgou/releases) 取得压缩包，核对发布来源与随附公钥。将压缩包传至主路由 `/tmp`。在 SSH 中执行：

```sh
cd /tmp
tar -xzf zmesh-sgou-1.1.1-r2-aarch64_cortex-a53.tar.gz
cd zmesh-sgou-1.1.1-r2-aarch64_cortex-a53
mkdir -p keys
cp /etc/apk/keys/*.pem sgou-1.1.1.pem keys/
apk --keys-dir "$PWD/keys" verify ./*.apk &&
apk --keys-dir "$PWD/keys" add --simulate ./*.apk
```

确认四个包都通过签名检查且模拟安装没有非预期删除，再运行：

```sh
apk --keys-dir "$PWD/keys" add ./*.apk
```

这里仅对当前命令使用附加公钥。四个包要同版本安装：`zmeshd-ir`、`zmesh-ctl`、`zmeshd`、`luci-app-zmesh`。依赖由路由器原有软件源提供。

**从散装版迁移**：先备份原文件、`/etc/config/zmesh` 和 `/etc/zmesh` 到本机安全目录。APK 可能将新启动脚本保留为 `/etc/init.d/zmeshd.apk-new`，核对差异并采用新版启动脚本，保留原 UCI 配置，不要用 `/etc/config/zmesh.apk-new` 覆盖。已有 `pair_peer` 和 `band-1`、`band-2` 文件时跳过初始化，启用 `uci set zmesh.global.controller_only=1; uci commit zmesh` 后执行 `/etc/init.d/zmeshd enable`、`/etc/init.d/zmeshd restart`。

## 首次登记 AP

仅在新安装时运行。先确认 AP 的 AL MAC 与有线设备对应，按期望的下发顺序传入。下面是示例地址，必须替换。不要把密码放进命令行。

```sh
zmesh-wired-setup 02:00:00:00:00:01 02:00:00:00:00:02
zmesh-ctl pair start
```

在终端依次输入两套名称与密码。该工具不修改主路由的无线开关，也不会覆盖已登记的配置。配对窗口为 120 秒。中兴管理页选择「网络 → MESH 配置 → 开启 MESH、开启 MESH 兼容 → 副路由」。逐台操作；若超时，重新打开配对窗口。只在可信 LAN 上配对，MAC 名单不是设备身份认证。

```sh
zmesh-ctl pair stop
zmesh-ctl status
zmesh-ctl nodes
zmesh-ctl roam-status
```

当 AP 省略信道报告时，可将已核实的固定信道登记在 `/etc/config/zmesh`。示例：

```uci
config node 'node_02_00_00_00_00_01'
    option node_id '02:00:00:00:00:01'
    option alias 'AP01'
    option band_2g_channel '1'
    option band_2g_htmode 'HT20'
    option band_5g_channel '149'
    option band_5g_htmode 'EHT80'
```

修改后重启 zmeshd。登记值只补充缺失的信道；真实工作信道报告优先。可选 `inventory_fw` 仅作版本登记，需在升级固件后人工更新。无上报的发射功率和 LED 状态为未知，有线回程没有无线 RSSI。

## 改密、核对与恢复

通过可信 HTTPS 或 SSH 隧道访问 LuCI 的「网络 → Mesh Network → Wireless & Mesh」。按频段编辑名称或新密码，留空密码沿用当前值。选择「保存并依次下发」。未全部上线时不会开始。每台需在 45 秒内收到双频 M2 发送记录及新拓扑名称匹配才继续。中断后可能仅部分 AP 更新；检查连接后用「重新下发当前版本」或「恢复并下发上一版」。下发过程中不要重启控制器。

- `zmesh-ctl renew` 依次重发当前双频配置；`zmesh-ctl renew rollback` 恢复上一版并再次下发。旧的 `sync SSID` 不用于此模式。
- `config_revision` 是期望版本。每台的 `delivery` 包含版本、上次发送时间、`m2_mask`（1 为 2.4 GHz、2 为 5 GHz、3 为双频）、`topology_checked` 和实时 `ssid_match`。M2 发送以及名称一致都不能证明密码已生效，请用终端重新连接各 AP 的两个频段。不要用 `encrypted_ready` 判断中兴 WSC 成败。
- `wsc_handshakes` 保留原兼容口径，等于本进程的 `wsc_m2_sent_since_start`。服务重启时清零，节点记录保留。配网目录 `/etc/zmesh/pairing` 仅限 root 访问，含明文密钥和回退配置；不要公开或上传备份。
- `association_roams` 统计无线归属变化，`port_roams` 和 `datapath.roam_events` 统计桥端口迁移。旧 `total` 是两类事件之和，不代表去重的漫游次数。`association_hooks`、`port_hooks` 是分别启动的 Hook 数；`hooks_executed` 是两者之和，不是执行成功数。BTM 接受/拒绝独立统计。
- 链路指标不创建或迁移关联。同一上联端口或端口证据不足时，冲突快照不能抢占已有归属。明确关联事件可跨 AP 迁移，变更后保护 5 秒；`owner_conflicts` 统计被抑制的冲突。关闭强制漫游时，登记模式只发软引导。终端可以拒绝，802.11r 对异构节点保持自动门控。

## 软件版本回退与构建

保留上版四个签名包和公钥。使用上一版独立目录和对应公钥，按上面的方式一次安装旧版四包，先模拟确认降级方案。包降级与无线配置回退是两件事。老版散装程序不识别新版 active 文件，回退散装版本需一并恢复此前备份的匹配配置。

构建需要 Linux、GNU make、OpenWrt 25.12 filogic musl 工具链、带 mkpkg 的 apk-tools v3、可用的用户命名空间及自己的签名密钥。仓库根目录执行：

```sh
CROSS_COMPILE=/path/to/bin/aarch64-openwrt-linux- \
STAGING_DIR=/path/to/staging APK=/path/to/apk SIGN_KEY=/private/key.pem \
bash packaging/build-apk.sh
```

产物在 `build/packages`。只分发对应的版本和公钥。
