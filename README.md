# nutyx-arm-kernel

Build script for [Linux-libre](https://linux-libre.fsfla.org/) kernels on several ARM targets, intended for an unofficial NuTyX ARM port.

## Targets

| Target | Base config |
|---|---|
| `armv5` | `multi_v5_defconfig` |
| `armv6` | `bcm2835_defconfig` |
| `armv7` | `multi_v7_defconfig` |
| `armv7lpae` | `multi_v7_defconfig` + LPAE |
| `aarch64` | `defconfig` |

## Requirements

bash, make, gcc (native or cross), flex, bison, bc, awk, kmod, curl, xz, gpg, OpenSSL and libelf headers.

Default cross prefixes: `arm-linux-gnueabi-`, `arm-linux-gnueabihf-`, `aarch64-linux-gnu-`. Override with `CROSS_COMPILE`.

## Usage

    ./nutyx-arm-kernel.sh                 # aarch64
    ./nutyx-arm-kernel.sh armv6 armv7
    ./nutyx-arm-kernel.sh all
    DISTRO_CONFIG=/path/to/.config ./nutyx-arm-kernel.sh all
    CONFIG_ONLY=1 ./nutyx-arm-kernel.sh all

| Variable | Meaning |
|---|---|
| `KVER` | Linux-libre version (default 7.3.6) |
| `JOBS` | parallel jobs |
| `WORK`, `OUT` | build and output directories |
| `DISTRO_CONFIG` | existing config whose enabled options are carried over |
| `EXTRA_CONFIG` | own config fragment, applied last |
| `KSRC` | use an unpacked source tree |
| `SKIP_VERIFY=1` | skip the signature check |

Output: `out/linux-libre-<release>.tar.xz` with kernel, modules and DTBs. Options that Kconfig did not take over are listed in `work/build-*/config.dropped`. Bootloader and initramfs setup are not included.

## Status

- Config stage checked for all five targets (vanilla Linux 7.3).
- Full build checked for `armv6` only (vanilla Linux 7.3, before the `depmod` check was added).
- Untested: Linux-libre download and signature check, booting, the NuTyX `Pkgfile` in `nutyx/linux-libre-arm/`.

## License

GPL-2.0-only, see `LICENSE`.
