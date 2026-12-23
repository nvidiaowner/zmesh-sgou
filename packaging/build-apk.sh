#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
: "${SDK:?OpenWrt 25.12 SDK root}" "${SIGN_KEY:?private signing key}"
SDK=$(realpath "$SDK")
SIGN_KEY=$(realpath "$SIGN_KEY")
export STAGING_DIR="$SDK/staging_dir"
APK="$STAGING_DIR/host/bin/apk"
openssl="$STAGING_DIR/host/bin/openssl"
export OPENSSL_CONF=/dev/null
toolchains=("$STAGING_DIR"/toolchain-aarch64_cortex-a53_*/bin/aarch64-openwrt-linux-gcc)
[[ ${#toolchains[@]} == 1 && -x ${toolchains[0]} ]]
CROSS_COMPILE=${toolchains[0]%gcc}
cd "$(dirname "$0")/.."
root=$PWD
arch=aarch64_cortex-a53
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work"/{zmeshd,zmeshd-ir,zmesh-ctl,luci-app-zmesh}
mkdir "$work/source"
cp -R zmesh luci-app-zmesh "$work/source/"
cd "$work/source"
find . -type f -exec sed -i 's/\r$//' {} +
cc=${CROSS_COMPILE}gcc
strip=${CROSS_COMPILE}strip
ir=$work/zmeshd-ir
daemon=$work/zmeshd
cli=$work/zmesh-ctl
ui=$work/luci-app-zmesh
zh=$work/luci-i18n-zmesh-zh-cn
mkdir -p "$ir"/usr/{lib/zmesh/modules,share/zmesh/profiles} "$daemon"/usr/sbin "$cli"/usr/bin
cd zmesh
version=$(sed -n 's/^PKG_VERSION:=//p' version.mk)-r$(sed -n 's/^PKG_RELEASE:=//p' version.mk)
out="$root/build/packages/$version"
mkdir -p "$out"
mkdir "$work/public"
"$openssl" ec -in "$SIGN_KEY" -pubout -out "$work/public/zmesh-sgou-release.pem"
tr -d '\r' < "$root/packaging/zmesh-sgou-release.pem" | cmp "$work/public/zmesh-sgou-release.pem" -
install -m644 "$work/public/zmesh-sgou-release.pem" "$out/"
# Reuse the full upstream module registry. No runtime plugins required.
make -s -f Makefile.standalone -f - CC="$cc" IR="$ir" DAEMON="$daemon" CLI="$cli" \
    CFLAGS='-std=gnu11 -Os -Wall -Wextra -Iinclude -mcpu=cortex-a53 -DZMESH_STATIC_ONLY -fstack-protector-strong -Wl,-z,relro,-z,now' package-bins <<'MAKE'
package-bins:
	$(CC) $(CFLAGS) $(BUILTIN_FLAGS) -fPIC -shared -Wl,-soname,libzmeshd_ir.so $(COMMON_SRCS) $(TRANS_SRCS) $(BUILTIN_SRCS) -o $(IR)/usr/lib/libzmeshd_ir.so
	$(CC) $(CFLAGS) $(BUILTIN_FLAGS) $(DAEMON_SRCS) -L$(IR)/usr/lib -lzmeshd_ir -o $(DAEMON)/usr/sbin/zmeshd
	$(CC) $(CFLAGS) src/common/zmesh_common.c src/cli/zmesh_ctl_main.c -o $(CLI)/usr/bin/zmesh-ctl
	$(CC) $(CFLAGS) src/cli/zmesh_upgrade_main.c -o $(DAEMON)/usr/sbin/zmesh-upgrade
MAKE
"$strip" "$ir"/usr/lib/*.so "$daemon"/usr/sbin/* "$cli"/usr/bin/*
install -m644 src/profiles/*.json "$ir/usr/share/zmesh/profiles/"
install -Dm600 files/zmesh.config "$daemon/etc/config/zmesh"
install -Dm644 files/zmeshd.keep "$daemon/lib/upgrade/keep.d/zmeshd"
install -Dm755 files/zmeshd.init "$daemon/etc/init.d/zmeshd"
install -Dm755 files/zmesh-wired-setup "$daemon/usr/sbin/zmesh-wired-setup"
install -Dm755 files/50-zmesh-wps "$daemon/etc/hotplug.d/button/50-zmesh-wps"
install -Dm755 files/90-zmesh-migrate "$daemon/etc/uci-defaults/90-zmesh-migrate"
install -Dm755 files/sync-local-wifi.uc "$daemon/usr/libexec/zmesh/sync-local-wifi"
install -Dm755 files/10-bridge-fdb.sh "$daemon/usr/libexec/zmesh/hooks.d/roam.d/10-bridge-fdb.sh"
cd ../luci-app-zmesh
mkdir -p "$zh/usr/lib/lua/luci/i18n"
"${PO2LMO:-po2lmo}" po/zh_Hans/zmesh.po "$zh/usr/lib/lua/luci/i18n/zmesh.zh-cn.lmo"
cp -R root/usr "$ui/"
cp -R htdocs "$ui/www"
find "$ui" -type f -exec chmod 644 {} +
find "$zh" "$work"/{zmeshd,zmeshd-ir,zmesh-ctl,luci-app-zmesh} -type d -exec chmod 755 {} +
pack() {
    local name=$1 target=$2 depends=$3 desc=$4
    shift 4
    unshare -Ur "$APK" mkpkg --no-rootnode --sign "$SIGN_KEY" -F "$work/$name" \
        -I "name:$name" -I "version:$version" -I "arch:$target" -I "depends:$depends" \
        -I "description:$desc" -I license:GPL-2.0-only -I url:https://github.com/nvidiaowner/zmesh-sgou \
        "$@" -o "$out/$name-$version.apk"
}
pack zmeshd-ir "$arch" libc 'ZMesh SGOU protocol library and device profiles'
pack zmesh-ctl "$arch" libc 'ZMesh controller CLI'
printf '%s\n' '#!/bin/sh' 'if /etc/init.d/zmeshd running; then /etc/init.d/zmeshd restart; fi' > "$work/restart"
printf '%s\n' '#!/bin/sh' '/etc/init.d/zmeshd stop; /etc/init.d/zmeshd disable' > "$work/stop"
printf '%s\n' '#!/bin/sh' 'rm -f /tmp/luci-indexcache.*; /etc/init.d/rpcd reload' > "$work/reload"
pack zmeshd "$arch" "libc ip-bridge zmeshd-ir=$version ucode ucode-mod-uci ucode-mod-fs" 'ZMesh SGOU controller' \
    --script "post-upgrade:$work/restart" --script "pre-deinstall:$work/stop"
pack luci-app-zmesh noarch "luci-base rpcd-mod-ucode zmeshd=$version zmesh-ctl=$version" 'LuCI management for ZMesh SGOU' \
    --script "post-install:$work/reload" --script "post-upgrade:$work/reload" --script "post-deinstall:$work/reload"
pack luci-i18n-zmesh-zh-cn noarch "luci-app-zmesh=$version" 'Simplified Chinese translation for ZMesh' \
    --script "post-install:$work/reload" --script "post-upgrade:$work/reload" --script "post-deinstall:$work/reload"
cd "$out"
packages=(zmeshd-ir-"$version".apk zmeshd-"$version".apk zmesh-ctl-"$version".apk luci-app-zmesh-"$version".apk luci-i18n-zmesh-zh-cn-"$version".apk)
"$APK" --keys-dir "$work/public" verify "${packages[@]}"
"$APK" mkndx --keys-dir "$work/public" --sign "$SIGN_KEY" --output packages.adb "${packages[@]}"
"$APK" --keys-dir "$work/public" verify packages.adb
"$APK" adbdump --format json packages.adb | "$SDK/scripts/make-index-json.py" -f apk -a "$arch" - > index.json
