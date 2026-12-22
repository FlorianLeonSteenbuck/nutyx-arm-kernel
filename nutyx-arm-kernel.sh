#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (C) 2026 Florian Leon Steenbuck <admin@kil.ls>
# Linux-libre für mehrere ARM-Ziele bauen (NuTyX-ARM-Port)
set -euo pipefail

KVER=${KVER:-7.3.6}
JOBS=${JOBS:-$(nproc)}
WORK=${WORK:-$PWD/work}
OUT=${OUT:-$PWD/out}
DISTRO_CONFIG=${DISTRO_CONFIG:-}   # optional: vorhandene NuTyX-.config (auch x86_64)
EXTRA_CONFIG=${EXTRA_CONFIG:-}     # optional: eigenes Fragment, gewinnt immer
KSRC=${KSRC:-}                     # optional: schon entpackter Quellbaum
SKIP_VERIFY=${SKIP_VERIFY:-0}
CONFIG_ONLY=${CONFIG_ONLY:-0}
MIRROR=${MIRROR:-https://linux-libre.fsfla.org/pub/linux-libre/releases}
KEY=474402C8C582DAFBE389C427BCB7CF877E7D47A7   # Alexandre Oliva

ALL_TARGETS="armv5 armv6 armv7 armv7lpae aarch64"

# Ohne diese Optionen bootet bzw. läuft NuTyX nicht sinnvoll
REQUIRED="DEVTMPFS DEVTMPFS_MOUNT BLK_DEV_INITRD MODULES TMPFS PROC_FS SYSFS
EXT4_FS UNIX INET INOTIFY_USER SIGNALFD TIMERFD EPOLL FHANDLE CGROUPS"

die()  { echo "FEHLER: $*" >&2; exit 1; }
log()  { echo "==> $*"; }
need() { command -v "$1" >/dev/null || die "$1 fehlt"; }

target() {  # setzt ARCH, DEFCONFIG, IMAGE, CROSS
    local t=$1 host; host=$(uname -m)
    case $t in
        armv5)     ARCH=arm   DEFCONFIG=multi_v5_defconfig IMAGE=zImage CROSS=arm-linux-gnueabi- ;;
        armv6)     ARCH=arm   DEFCONFIG=bcm2835_defconfig  IMAGE=zImage CROSS=arm-linux-gnueabi- ;;
        armv7)     ARCH=arm   DEFCONFIG=multi_v7_defconfig IMAGE=zImage CROSS=arm-linux-gnueabihf- ;;
        armv7lpae) ARCH=arm   DEFCONFIG=multi_v7_defconfig IMAGE=zImage CROSS=arm-linux-gnueabihf- ;;
        aarch64)   ARCH=arm64 DEFCONFIG=defconfig          IMAGE=Image  CROSS=aarch64-linux-gnu- ;;
        *) die "Unbekanntes Ziel '$t' (möglich: $ALL_TARGETS)" ;;
    esac
    # nativ bauen, wenn Host und Ziel passen
    case "$host:$ARCH" in aarch64:arm64|armv7*:arm) CROSS= ;; esac
    CROSS=${CROSS_COMPILE-$CROSS}
}

fetch() {
    [[ -n $KSRC ]] && return
    local tar=linux-libre-$KVER-gnu.tar.xz url=$MIRROR/$KVER-gnu
    KSRC=$WORK/linux-$KVER
    [[ -f $KSRC/.unpacked ]] && return
    mkdir -p "$WORK"; need curl; need xz
    [[ -f $WORK/$tar ]] || {
        curl -fL --retry 3 -o "$WORK/$tar.part" "$url/$tar"
        mv "$WORK/$tar.part" "$WORK/$tar"
    }
    if [[ $SKIP_VERIFY != 1 ]]; then
        need gpg
        curl -fL -o "$WORK/$tar.sign" "$url/$tar.sign"
        gpg --list-keys "$KEY" >/dev/null 2>&1 ||
            gpg --keyserver hkps://keyserver.ubuntu.com --recv-keys "$KEY"
        gpg --status-fd 1 --verify "$WORK/$tar.sign" "$WORK/$tar" 2>/dev/null |
            grep "VALIDSIG.*$KEY" >/dev/null || die "Signatur ungültig: $tar"
    fi
    rm -rf "$KSRC"; mkdir -p "$KSRC"
    log "Entpacke $tar"
    tar -xJf "$WORK/$tar" -C "$KSRC" --strip-components=1
    touch "$KSRC/.unpacked"
}

kmake() { make -C "$KSRC" O="$BUILD" ARCH="$ARCH" CROSS_COMPILE="$CROSS" "$@"; }

# Aus der Distro-Config nur Aktivierungen übernehmen. Nie y -> m herabstufen,
# nichts abschalten; Toolchain-, Firmware- und Namensoptionen weglassen.
distro_fragment() {
    awk -F= '
        NR==FNR { if (/^CONFIG_[A-Za-z0-9_]+=y$/) builtin[$1]=1; next }
        !/^CONFIG_/ { next }
        $1 ~ /^CONFIG_(CC_|GCC_|CLANG_|LD_|AS_|RUSTC|PAHOLE|LOCALVERSION|EXTRA_FIRMWARE|CMDLINE|CROSS_COMPILE|INITRAMFS_SOURCE|SYSTEM_TRUSTED|SYSTEM_REVOCATION|MODULE_SIG|BUILD_SALT)/ { next }
        $2=="m" && ($1 in builtin) { next }
        { print }
    ' "$BUILD/.config" "$DISTRO_CONFIG"
}

configure() {
    local t=$1 frag=$BUILD/nutyx.fragment o
    log "[$t] $DEFCONFIG"
    kmake -s "$DEFCONFIG"

    : > "$frag"
    if [[ -n $DISTRO_CONFIG ]]; then
        [[ -f $DISTRO_CONFIG ]] || die "DISTRO_CONFIG nicht gefunden"
        distro_fragment >> "$frag"
    fi
    for o in $REQUIRED; do echo "CONFIG_$o=y"; done >> "$frag"
    {
        echo "CONFIG_LOCALVERSION=\"-nutyx-$t\""
        echo "# CONFIG_LOCALVERSION_AUTO is not set"
        [[ $t == armv7lpae ]] && echo "CONFIG_ARM_LPAE=y"
        [[ -n $EXTRA_CONFIG ]] && cat "$EXTRA_CONFIG"
        true
    } >> "$frag"

    # je Symbol gilt nur der letzte Eintrag
    awk '{ k=$0; sub(/^# /,"",k); sub(/[= ].*/,"",k); v[k]=$0 }
         END { for (k in v) print v[k] }' "$frag" | sort > "$frag.u"
    mv "$frag.u" "$frag"

    ( cd "$BUILD" && ARCH=$ARCH "$KSRC/scripts/kconfig/merge_config.sh" \
        -m -O "$BUILD" .config "$frag" >merge.log )
    kmake -s olddefconfig

    # Abgleich: was wurde von Kconfig verworfen oder geändert?
    grep -E '^CONFIG_[A-Za-z0-9_]+=' "$frag" |
    while IFS= read -r o; do
        grep -qxF -- "$o" "$BUILD/.config" || echo "$o"
    done > "$BUILD/config.dropped"
    log "[$t] $(wc -l < "$BUILD/config.dropped") Optionen nicht übernommen (config.dropped)"

    local missing=
    for o in $REQUIRED; do
        grep -qx "CONFIG_$o=y" "$BUILD/.config" || missing+=" $o"
    done
    [[ $t != armv7lpae ]] || grep -qx CONFIG_ARM_LPAE=y "$BUILD/.config" || missing+=" ARM_LPAE"
    [[ -z $missing ]] || die "[$t] Pflichtoptionen fehlen:$missing"
}

build() {
    local t=$1
    target "$t"
    need "${CROSS}gcc"
    BUILD=$WORK/build-$KVER-$t; mkdir -p "$BUILD"
    configure "$t"
    [[ $CONFIG_ONLY == 1 ]] && return

    log "[$t] Baue Kernel, Module, DTBs"
    kmake -j"$JOBS" "$IMAGE" modules dtbs

    local rel dest=$OUT/$t
    rel=$(kmake -s kernelrelease)
    rm -rf "$dest"; mkdir -p "$dest/boot" "$dest/usr"
    cp "$BUILD/arch/$ARCH/boot/$IMAGE" "$dest/boot/vmlinuz-$rel"
    cp "$BUILD/.config"    "$dest/boot/config-$rel"
    cp "$BUILD/System.map" "$dest/boot/System.map-$rel"
    kmake -s INSTALL_MOD_PATH="$dest/usr" INSTALL_MOD_STRIP=1 modules_install
    kmake -s INSTALL_DTBS_PATH="$dest/boot/dtbs/$rel" dtbs_install
    rm -f "$dest/usr/lib/modules/$rel/build" "$dest/usr/lib/modules/$rel/source"
    tar -C "$dest" --owner=0 --group=0 -cJf "$OUT/linux-libre-$rel.tar.xz" boot usr
    log "[$t] fertig: $OUT/linux-libre-$rel.tar.xz"
}

main() {
    [[ ${1:-} == -h || ${1:-} == --help ]] && {
        echo "Aufruf: $0 [Ziel ...|all]   Ziele: $ALL_TARGETS"; exit 0; }
    local t list=${*:-aarch64}
    [[ $list == all ]] && list=$ALL_TARGETS
    for t in $list; do target "$t"; done     # Tippfehler früh abfangen
    PATH=$PATH:/usr/sbin:/sbin
    for t in make flex bison bc awk; do need "$t"; done
    [[ $CONFIG_ONLY == 1 ]] || need depmod
    mkdir -p "$WORK" "$OUT"
    WORK=$(realpath "$WORK"); OUT=$(realpath "$OUT")
    [[ -z $DISTRO_CONFIG ]] || DISTRO_CONFIG=$(realpath "$DISTRO_CONFIG")
    [[ -z $EXTRA_CONFIG ]] || EXTRA_CONFIG=$(realpath "$EXTRA_CONFIG")
    fetch
    KSRC=$(realpath "$KSRC")
    for t in $list; do build "$t"; done
}

main "$@"
