# ZMesh SGOU 安装与运维

本版用于以太网回程的原厂中兴 AP。实机组合是 GL-MT3600BE（ImmortalWrt 25.12 SNAPSHOT，mtwifi 本机射频关闭）与两台问天 BE7200 Pro+，固件 V1.0.0.7B4.8000。运行时使用 `br-lan`。两个 AP 可以接在同一交换机下，交换机须转发 IEEE 1905.1。

## 安装签名包

在主路由执行 `cat /etc/apk/arch`。以下发布物限 `aarch64_cortex-a53` 和 APK v3，不能装到 opkg 系统。请先保存路由配置，并保留能直接管理主路由的有线连接。

从 [Releases](https://github.com/nvidiaowner/zmesh-sgou/releases) 取得合辑，放到主路由 `/tmp`。r3 起使用独立的 SGOU 项目发布公钥。它等同于为本机新增一个可信软件发布者，**不是 OpenWrt 官方项目的签名**。请先通过可信渠道确认下方公钥文件指纹。若系统已有同名密钥但内容不同，停止安装，先核查密钥轮换。

```sh
cd /tmp
tar -xzf zmesh-sgou-1.1.1-r4-aarch64_cortex-a53.tar.gz
cd zmesh-sgou-1.1.1-r4-aarch64_cortex-a53
(
    set -e
    key=zmesh-sgou-release.pem
    echo '341e0fc9723627f340c2de0f5975b1ee77acbb7291712cf34040390c59e188e6  zmesh-sgou-release.pem' | sha256sum -c -
    if [ -e "/etc/apk/keys/$key" ]; then
        cmp "$key" "/etc/apk/keys/$key"
    else
        cp "$key" "/etc/apk/keys/$key"
        chmod 644 "/etc/apk/keys/$key"
    fi
    apk verify packages.adb ./*.apk
    apk add --simulate ./*.apk
)
```

确认一个索引、五个 APK 均返回 OK，模拟安装没有非预期操作，再执行 `apk add ./*.apk`。需要按包名安装时，也可用 `apk --repository "$PWD/packages.adb" add --upgrade zmeshd-ir zmeshd zmesh-ctl luci-app-zmesh`。按包名安装默认使用英文；需要简体中文时同时指定 `luci-i18n-zmesh-zh-cn`。合辑包含此语言包。语言随 LuCI 选择，高级选项在中文下保留英文对照。两种方式均使用系统默认密钥目录，不修改已有 feed。索引与 APK 均有签名；`index.json` 是可读摘要，不是信任依据。

升级后比对包管理器、单独执行的程序和正在运行的进程：

```sh
apk list -I | grep zmesh
zmesh-ctl --version
zmesh-upgrade --version
zmeshd --version
zmesh-ctl status | jsonfilter -e '@.result.version' -e '@.result.components'
```

安装的包、CLI、升级工具、守护进程和它加载的 IR 库均应为 `1.1.1-r4`。如磁盘已升级但运行态不符，检查启动脚本和服务日志，再重启 zmeshd。`config_revision` 是无线配置版本，不是软件版本。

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

修改后重启 zmeshd。登记值只补充缺失的信道；真实工作信道报告优先。固件版本只取设备上报值，不再读取 `inventory_fw`；若未上报，两端的 `fw_ver` 均为空。无上报的发射功率和 LED 状态为未知，有线回程没有无线 RSSI。

## 改密、核对与恢复

通过可信 HTTPS 或 SSH 隧道访问 LuCI 的「网络 → Mesh Network → Wireless & Mesh」。按频段编辑名称或新密码，留空密码沿用当前值。选择「保存并依次下发」。未全部上线时不会开始。每台需在 45 秒内收到双频 M2 发送记录及新拓扑名称匹配才继续。中断后可能仅部分 AP 更新；检查连接后用「重新下发当前版本」或「恢复并下发上一版」。下发过程中不要重启控制器。

- `zmesh-ctl renew` 依次重发当前双频配置；`zmesh-ctl renew rollback` 恢复上一版并再次下发。旧的 `sync SSID` 不用于此模式。
- `config_revision` 是期望版本。每台的 `delivery` 包含版本、本进程上次发送时间、`m2_mask`（1 为 2.4 GHz、2 为 5 GHz、3 为双频）、`topology_checked` 和实时 `ssid_match`。M2 发送以及名称一致都不能证明密码已生效，请用终端重新连接各 AP 的两个频段。不要用 `encrypted_ready` 判断中兴 WSC 成败。
- r4 用 `delivery[].last_wsc_mono_ms`、`roam_stats.last_mono_ms` 替代 `last_wsc`、`last_ts_ms`，与 `status` 的 `now_mono_ms` 和近期事件的 `ts_ms` 均为单调毫秒。0 表示本进程暂无记录。仅在同一次运行内计算差值，不用旧的 Unix 秒恢复计时。重启后仍保留版本、频段掩码和拓扑核对结果。
- `wsc_handshakes` 保留原兼容口径，等于本进程的 `wsc_m2_sent_since_start`。服务重启时清零，节点记录保留。配网目录 `/etc/zmesh/pairing` 仅限 root 访问，含明文密钥和回退配置；不要公开或上传备份。
- `zmesh-ctl status` 与 `zmesh-ctl roam-status` 统一从 `@.result.roam_stats` 取数，例如 `zmesh-ctl roam-status | jsonfilter -e '@.result.roam_stats'`。旧接口的顶层字段与 `datapath.roam_events` 仍保留。
- `association_roams` 统计无线归属变化，`port_roams` 和 `datapath.roam_events` 统计桥端口迁移。旧 `total` 是两类事件之和，不代表去重的漫游次数。`association_hooks`、`port_hooks` 是分别启动的 Hook 数；`hooks_executed` 是两者之和，不是执行成功数。BTM 接受/拒绝独立统计。
- 链路指标不创建或迁移关联。同一上联端口或端口证据不足时，冲突快照不能抢占已有归属。明确关联事件可跨 AP 迁移，变更后保护 5 秒；`owner_conflicts` 统计被抑制的冲突。关闭强制漫游时，登记模式只发软引导。终端可以拒绝，802.11r 对异构节点保持自动门控。

## 重叠覆盖区的漫游

在高级设置中调整双频阈值、评分差和漫游冷却时间。`roam_cooldown` 为每个终端独立计时（5–3600 秒，默认 45）。确认切换或收到 BTM 接受响应后暂停自动引导，不拦截终端自主切换。5 秒归属保护是另一项机制。

两台 AP 覆盖相近时，先保留 11k/v、关闭强制引导，观察 `recent_events` 中同一终端是否在 `soft_btm` 后快速折返。`roam_hysteresis` 是综合评分差；缺少目标端实测 RSSI 时，跨节点用 −60 dBm 估算，再计入负载、回程及邻接加分。不要把它当作实测信号优势。强制引导发送带断开预告的 BTM，不保证换到目标 AP。

## 软件版本回退与构建

回退到不提供语言包的 r3 前，若已安装 `luci-i18n-zmesh-zh-cn`，先用 `apk del luci-i18n-zmesh-zh-cn` 移除它。把上一版签名包放进独立目录。核对它们的公钥，执行 `apk verify ./*.apk`、`apk add --simulate ./*.apk`，确认降级方案后执行 `apk add ./*.apk`。r2 使用旧公钥 `sgou-1.1.1.pem`，回退时需单独核实并临时信任，回到 r3 后可移除本次临时添加的旧公钥。r2 的运行时只显示 1.1.1，修订号以包记录为准。包回退与无线配置回退是两件事。

### 发布者构建

使用 Linux、GNU make、OpenWrt 25.12 filogic SDK、可用的用户命名空间。版本来自 `zmesh/version.mk`。签名按 [OpenWrt 的 APK 索引规则](https://github.com/openwrt/openwrt/blob/openwrt-25.12/package/Makefile) 使用 prime256v1。使用 SDK 的 apk 工具逐包签名并生成签名索引，脚本会校验公钥和全部产物。

```sh
make -C /path/to/luci/modules/luci-base/src po2lmo
PO2LMO=/path/to/luci/modules/luci-base/src/po2lmo SDK=/path/to/openwrt-sdk SIGN_KEY=/private/private-key.pem bash packaging/build-apk.sh
```

私钥应保存在仓库和临时目录之外，限定为发布者可读并安全备份，不要每次构建都重新生成。独立 Fork 应生成自己的密钥，替换 `packaging/zmesh-sgou-release.pem`，并独立公布可信指纹。产物位于 `build/packages/1.1.1-r4/`。
