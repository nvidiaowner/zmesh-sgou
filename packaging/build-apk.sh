#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
: "${CROSS_COMPILE:?OpenWrt target toolchain prefix}" "${APK:?apk-tools v3}" "${SIGN_KEY:?private signing key}"
cd "$(dirname "$0")/.."
out=$PWD/build/packages
arch=aarch64_cortex-a53
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$out" "$work"/{zmeshd,zmeshd-ir,zmesh-ctl,luci-app-zmesh}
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
mkdir -p "$ir"/usr/{lib/zmesh/modules,share/zmesh/profiles} "$daemon"/usr/sbin "$cli"/usr/bin
cd zmesh
version=$(sed -n 's/^PKG_VERSION:=//p' Makefile)-r$(sed -n 's/^PKG_RELEASE:=//p' Makefile)
# Reuse the full upstream module registry. No runtime plugins required.
make -s -f Makefile.standalone -f - CC="$cc" IR="$ir" DAEMON="$daemon" CLI="$cli" package-bins <<'MAKE'
package-bins: CFLAGS = -std=gnu11 -Os -Wall -Wextra -Iinclude -mcpu=cortex-a53 -DZMESH_STATIC_ONLY -fstack-protector-strong -Wl,-z,relro,-z,now
package-bins:
	$(CC) $(CFLAGS) $(BUILTIN_FLAGS) -fPIC -shared -Wl,-soname,libzmeshd_ir.so $(COMMON_SRCS) $(TRANS_SRCS) $(BUILTIN_SRCS) -o $(IR)/usr/lib/libzmeshd_ir.so
	$(CC) $(CFLAGS) $(BUILTIN_FLAGS) $(DAEMON_SRCS) -L$(IR)/usr/lib -lzmeshd_ir -o $(DAEMON)/usr/sbin/zmeshd
	$(CC) $(CFLAGS) src/common/zmesh_common.c src/cli/zmesh_ctl_main.c -o $(CLI)/usr/bin/zmesh-ctl
	$(CC) $(CFLAGS) src/cli/zmesh_upgrade_main.c -o $(DAEMON)/usr/sbin/zmesh-upgrade
MAKE
"$strip" "$ir"/usr/lib/*.so "$daemon"/usr/sbin/* "$cli"/usr/bin/*
install -m644 src/profiles/*.json "$ir/usr/share/zmesh/profiles/"
install -Dm600 files/zmesh.config "$daemon/etc/config/zmesh"
install -Dm755 files/zmeshd.init "$daemon/etc/init.d/zmeshd"
install -Dm755 files/zmesh-wired-setup "$daemon/usr/sbin/zmesh-wired-setup"
install -Dm755 files/50-zmesh-wps "$daemon/etc/hotplug.d/button/50-zmesh-wps"
install -Dm755 files/90-zmesh-migrate "$daemon/etc/uci-defaults/90-zmesh-migrate"
install -Dm755 files/sync-local-wifi.uc "$daemon/usr/libexec/zmesh/sync-local-wifi"
install -Dm755 files/10-bridge-fdb.sh "$daemon/usr/libexec/zmesh/hooks.d/roam.d/10-bridge-fdb.sh"
cd ../luci-app-zmesh
cp -R root/usr "$ui/"
cp -R htdocs "$ui/www"
find "$ui" -type f -exec chmod 644 {} +
find "$work"/{zmeshd,zmeshd-ir,zmesh-ctl,luci-app-zmesh} -type d -exec chmod 755 {} +
pack() {
    local name=$1 target=$2 depends=$3 desc=$4
    shift 4
    unshare -Ur "$APK" mkpkg --no-rootnode --sign-key "$SIGN_KEY" -F "$work/$name" \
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
