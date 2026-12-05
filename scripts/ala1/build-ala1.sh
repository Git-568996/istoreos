#!/usr/bin/env bash
# Linkfog ALA1 eMMC, iStoreOS 25.12. Run as an ordinary Linux user.
set -Eeuo pipefail
export LC_ALL=C TZ=UTC
umask 022
# Local builds use a pinned board source. Actions builds the triggering or candidate revision.
base=${ALA1_BASE_SHA:-1b603854e6da6064ddf3104f78ff17ce938a8706}
upstream=${ALA1_UPSTREAM_SHA:-}
[[ $base =~ ^[0-9a-f]{40}$ ]] || exit 2
ubsha=82ff36c1d31f3ee46191ef20e4a13221aa1b6cf0ad02b19ea2f4103a7966ab6f
top=$(pwd -P)
[[ $EUID != 0 && $top != *" "* ]] || { echo "Use a non-root account and a path without spaces"; exit 1; }
mkdir -p "$top/diagnostics"
diag="$top/diagnostics"
exec > >(tee "$diag/run.log") 2>&1
trap 'echo "FAILED at line $LINENO: $BASH_COMMAND" >&2; df -h . >&2' ERR
jobs=${JOBS:-$(nproc)}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || exit 2
[[ ! -e ala1-src && ! -e firmware ]] || { echo "Use a new empty build directory"; exit 2; }
mkdir ala1-src
cd ala1-src
git init -q
git remote add origin https://github.com/Git-568996/istoreos.git
if [[ -n "$upstream" ]]; then
    # Fetch the two reviewed commits, without executing anything from the upstream tree.
    [[ $base =~ ^[0-9a-f]{40}$ && $upstream =~ ^[0-9a-f]{40}$ ]] || exit 2
    git remote add upstream https://github.com/istoreos/istoreos.git
    git fetch --no-tags --filter=blob:none origin "$base"
    git fetch --no-tags --filter=blob:none upstream "$upstream"
    git merge-base "$base" "$upstream" >/dev/null
    if ! merged_tree=$(git merge-tree --write-tree "$base" "$upstream"); then
        echo "::error::Merge conflict. The fork was not changed."
        printf '%s\n' "$merged_tree"
        exit 1
    fi
    [[ $merged_tree =~ ^[0-9a-f]{40}$ ]] || exit 1
    # Changes to Actions or the validated bootloader require a separate review.
    git diff --quiet "$base" "$merged_tree" -- .github/workflows .github/actions package/boot/uboot-rockchip/files/linkfog-ala1-u-boot-rockchip.bin || {
        echo "::error::Workflow or ALA1 bootloader changed upstream. Review before merging."
        exit 1
    }
    export GIT_AUTHOR_NAME='github-actions[bot]' GIT_COMMITTER_NAME='github-actions[bot]'
    export GIT_AUTHOR_EMAIL='41898282+github-actions[bot]@users.noreply.github.com'
    export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
    stamp=$(git show -s --format=%cI "$upstream")
    export GIT_AUTHOR_DATE="$stamp" GIT_COMMITTER_DATE="$stamp"
    candidate=$(git commit-tree "$merged_tree" -p "$base" -p "$upstream" -m "Merge tested iStoreOS 25.12 $upstream into Linkfog ALA1")
    unset GIT_AUTHOR_NAME GIT_COMMITTER_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_EMAIL GIT_AUTHOR_DATE GIT_COMMITTER_DATE
    echo "Base $base, upstream $upstream, candidate $candidate, tree $merged_tree"
else
    git fetch --depth=1 --no-tags origin "$base"
    candidate=$base
fi
git checkout -q --detach "$candidate"
test "$(git rev-parse HEAD)" = "$candidate"
printf 'base=%s\nupstream=%s\ncandidate=%s\n' "$base" "$upstream" "$candidate" > "$diag/source.txt"
git show -s --format='%H %s' >> "$diag/source.txt"
ub=package/boot/uboot-rockchip/files/linkfog-ala1-u-boot-rockchip.bin
echo "$ubsha  $ub" | sha256sum -c -
if [[ ${ALA1_CHECK_ONLY:-0} == 1 ]]; then
    echo "Verified candidate checkout and complete ALA1 loader. No compilation or push."
    exit 0
fi
# Keep the tested feed revisions independent of upstream source changes.
cat > feeds.conf <<'FEEDS'
src-git packages https://github.com/jjm2473/packages.git^a1a559939bf798d0cf09a837fc7a2df9f38f8b89
src-git luci https://github.com/jjm2473/luci.git^6750c32e6ed601fc1f88a4e02c5e894248b5e6be
src-git routing https://github.com/openwrt/routing.git^bfe1c696846e6c5bf69df97d155f639879cf9729
src-git telephony https://github.com/openwrt/telephony.git^c58ec5a6703966dcccb53d0919698c8aba3a9ef5
src-git video https://github.com/openwrt/video.git^094bf58da6682f895255a35a84349a79dab4bf95
src-git store https://github.com/linkease/istore.git^a97ace34f2da358a015b094d326bba2697697f2e
src-git third https://github.com/jjm2473/openwrt-third.git^335fa421e0fcd673a78986117981d4dfa3bf57d7
FEEDS
cp feeds.conf "$diag/"
dts=target/linux/rockchip/dts/rk3568/rk3568-linkfog-ala1.dts
cat > "$dts" <<'DTS'
// SPDX-License-Identifier: (GPL-2.0+ OR MIT)
/dts-v1/;
#include "rk3568-easepi-r1.dts"

/ {
    model = "Linkfog ALA1";
    compatible = "linkfog,ala1", "rockchip,rk3568";
    aliases {
        mmc0 = &sdmmc0;
        mmc1 = &sdhci;
        ethernet0 = &gmac1;
        ethernet1 = &gmac0;
        ethernet2 = &pcie_eth2;
        ethernet3 = &pcie_eth3;
        led-boot = &red_led;
        led-failsafe = &red_led;
        led-running = &status_led;
        led-upgrade = &status_led;
    };
    chosen {
        /delete-property/ bootargs;
        /delete-property/ power-key-factory-reset;
        /delete-property/ power-key-dbclick;
        stdout-path = "serial2:1500000n8";
    };
    /delete-node/ regulator-vdd0v95-25glan;
    /delete-node/ regulator-vcc3v3-nvme;
    adc-keys {
        /delete-node/ button-recovery;
        key-vol-up {
            label = "volume up";
            linux,code = <KEY_VOLUMEUP>;
            press-threshold-microvolt = <1750>;
        };

        key-vol-down {
            label = "volume down";
            linux,code = <KEY_VOLUMEDOWN>;
            press-threshold-microvolt = <296700>;
        };

        key-menu {
            label = "menu";
            linux,code = <KEY_MENU>;
            press-threshold-microvolt = <983100>;
        };

        key-back {
            label = "back";
            linux,code = <KEY_BACK>;
            press-threshold-microvolt = <1301500>;
        };
    };
    vcc3v3_25g: regulator-vcc3v3-25g {
        compatible = "regulator-fixed";
        regulator-name = "vcc3v3_25g";
        regulator-always-on;
        regulator-boot-on;
        regulator-min-microvolt = <3300000>;
        regulator-max-microvolt = <3300000>;
        vin-supply = <&vcc3v3_sys>;
    };
    gpio-leds {
        pinctrl-0 = <&status_led_pin &red_led_pin>;
        led-status {
            label = "green:status";
            gpios = <&gpio0 RK_PB7 GPIO_ACTIVE_HIGH>;
        };
        red_led: led-red {
            label = "red:status";
            gpios = <&gpio2 RK_PD7 GPIO_ACTIVE_HIGH>;
        };
    };
};

/* The ALA1 board supplies TCS4525 from the 3.3 V rail. Keep its existing OPP limits. */
&vdd_cpu {
    vin-supply = <&vcc3v3_sys>;
};

/* Do not program the EasePi-specific long-press setting during RK809 discovery. */
&rk809 {
    /delete-property/ long-press-off-time-sec;
};

&sdhci {
    bus-width = <8>;
    non-removable;
    max-frequency = <200000000>;
    pinctrl-0 = <&emmc_bus8 &emmc_clk &emmc_cmd>;
    status = "okay";
};

&sdmmc0 {
    bus-width = <4>;
    cap-mmc-highspeed;
    cap-sd-highspeed;
    disable-wp;
    no-sdio;
    no-mmc;
    pinctrl-names = "default";
    pinctrl-0 = <&sdmmc0_bus4 &sdmmc0_clk &sdmmc0_cmd &sdmmc0_det>;
    vmmc-supply = <&vcc3v3_sd>;
    vqmmc-supply = <&vccio_sd>;
    status = "okay";
};

&gmac0 {
    clock_in_out = "output";
    snps,reset-gpio = <&gpio2 RK_PD3 GPIO_ACTIVE_LOW>;
    phy-handle = <&ala_phy0>;
};
&gmac1 {
    clock_in_out = "output";
    snps,reset-gpio = <&gpio2 RK_PD5 GPIO_ACTIVE_LOW>;
    phy-handle = <&ala_phy1>;
};
&mdio0 {
    /delete-node/ ethernet-phy@1;
    ala_phy0: ethernet-phy@0 {
        compatible = "ethernet-phy-id001c.c916", "ethernet-phy-ieee802.3-c22";
        reg = <0>;
        pinctrl-names = "default";
        pinctrl-0 = <&eth_phy0_reset_pin>;
        realtek,led-data = <0x6c0b>;
    };
};
&mdio1 {
    /delete-node/ ethernet-phy@1;
    ala_phy1: ethernet-phy@0 {
        compatible = "ethernet-phy-id001c.c916", "ethernet-phy-ieee802.3-c22";
        reg = <0>;
        pinctrl-names = "default";
        pinctrl-0 = <&eth_phy1_reset_pin>;
        realtek,led-data = <0x6c0b>;
    };
};
&eth_phy0_reset_pin { rockchip,pins = <2 RK_PD3 RK_FUNC_GPIO &pcfg_pull_up>; };
&eth_phy1_reset_pin { rockchip,pins = <2 RK_PD5 RK_FUNC_GPIO &pcfg_pull_up>; };
&status_led_pin { rockchip,pins = <0 RK_PB7 RK_FUNC_GPIO &pcfg_pull_none>; };
&pinctrl {
    gpio-leds {
        red_led_pin: red-led-pin { rockchip,pins = <2 RK_PD7 RK_FUNC_GPIO &pcfg_pull_none>; };
    };
    pcie20 {
        ala_pcie20_reset: ala-pcie20-reset { rockchip,pins = <3 RK_PC1 RK_FUNC_GPIO &pcfg_pull_up>; };
    };
};
&pcie2x1 {
    reset-gpios = <&gpio3 RK_PC1 GPIO_ACTIVE_HIGH>;
    pinctrl-names = "default";
    pinctrl-0 = <&ala_pcie20_reset>;
    vpcie3v3-supply = <&vcc3v3_sys>;
    /delete-node/ pcie@00;
};
&pcie3x1 {
    bus-range = <0x10 0x1f>;
    reset-gpios = <&gpio3 RK_PA3 GPIO_ACTIVE_HIGH>;
    vpcie3v3-supply = <&vcc3v3_25g>;
    /delete-node/ pcie@10;
    pcie@0,0 {
        reg = <0x00100000 0 0 0 0>;
        #address-cells = <3>;
        #size-cells = <2>;
        pcie_eth2: pcie-eth@10,0 {
            compatible = "pci10ec,8125";
            reg = <0 0 0 0 0>;
            realtek,led-data = <0 0 0x200 0x02b>;
            realtek,led-feature = /bits/ 8 <0xc0>;
        };
    };
};
&pcie3x2 {
    bus-range = <0x20 0x2f>;
    reset-gpios = <&gpio3 RK_PA4 GPIO_ACTIVE_HIGH>;
    vpcie3v3-supply = <&vcc3v3_25g>;
    status = "okay";
    pcie@0,0 {
        reg = <0x00200000 0 0 0 0>;
        #address-cells = <3>;
        #size-cells = <2>;
        pcie_eth3: pcie-eth@20,0 {
            compatible = "pci10ec,8125";
            reg = <0 0 0 0 0>;
            realtek,led-data = <0 0 0x200 0x02b>;
            realtek,led-feature = /bits/ 8 <0xc0>;
        };
    };
};
&combphy0 { status = "okay"; };
&usb_host0_xhci {
    dr_mode = "host";
    /delete-property/ maximum-speed;
    phys = <&usb2phy0_otg>, <&combphy0 PHY_TYPE_USB3>;
    phy-names = "usb2-phy", "usb3-phy";
};
&usb2phy0_otg { phy-supply = <&vcc5v0_sys>; };
DTS
cp "$dts" "$diag/"
# In this single-board build, keep Linux's normal driver registration order.
# The downstream early initcalls were followed by I2C NACK and a timed-out CPU regulator.
mkdir -p "$diag/removed-early-init"
early=target/linux/rockchip/patches-6.12
for patch in 313-1-i2c-rk3x-early.patch 313-2-rk8xx-i2c-early.patch 313-3-rk808-regulator-early.patch; do
    if [[ -f "$early/$patch" ]]; then
        grep -q '^+subsys_initcall(' "$early/$patch"
        mv "$early/$patch" "$diag/removed-early-init/"
    fi
done
kc=target/linux/rockchip/armv8/config-6.12
sed -i -e '/^CONFIG_CPU_FREQ_THERMAL=/d' -e '/^# CONFIG_CPU_FREQ_THERMAL is not set$/d' "$kc"
printf '\nCONFIG_CPU_FREQ_THERMAL=y\n' >> "$kc"
mkdir -p files/etc/init.d files/etc/rc.d
cat > files/etc/init.d/ala1-power <<'POWER'
#!/bin/sh /etc/rc.common
# ALA1 only. Let the normal kernel drivers own all voltage and frequency choices.
START=13

ala1_probe() {
    local node="$1" drv="$2" n
    [ -d "$node" ] && [ -e "$drv/bind" ] || return 1
    for n in 1 2; do
        [ ! -L "$node/driver" ] || return 0
        logger -t ala1-power "Retrying missing driver for ${node##*/} (attempt $n)"
        if printf '%s' "${node##*/}" > "$drv/bind"; then
            [ ! -L "$node/driver" ] || return 0
        fi
        sleep 1
    done
    [ -L "$node/driver" ]
}

boot() {
    local i2c=/sys/bus/i2c/devices pmic child cpu policy n
    [ "$(cat /tmp/sysinfo/board_name 2>/dev/null)" = 'linkfog,ala1' ] || return 0
    pmic=$i2c/0-0020
    cpu=$i2c/0-001c
    policy=/sys/devices/system/cpu/cpufreq/policy0
    if [ "$(cat "$pmic/name" 2>/dev/null)" != rk809 ] ||
       [ "$(cat "$cpu/name" 2>/dev/null)" != tcs4525 ]; then
        logger -p daemon.err -t ala1-power 'Unexpected I2C devices. Skipping regulator retry.'
        return 1
    fi
    # The MFD instance number depends on driver ordering. Only use the child of this RK809.
    set -- "$pmic"/rk808-regulator.*.auto
    child=$1
    if [ "$#" -ne 1 ] || [ ! -L "$pmic/driver" ] ||
       ! ala1_probe "$child" /sys/bus/platform/drivers/rk808-regulator; then
        logger -p daemon.err -t ala1-power 'RK809 regulator unavailable. Check dmesg.'
        return 1
    fi
    if ! ala1_probe "$cpu" /sys/bus/i2c/drivers/fan53555-regulator; then
        logger -p daemon.err -t ala1-power 'TCS4525 unavailable. Check dmesg.'
        return 1
    fi
    for n in 1 2 3; do
        if [ -s "$policy/scaling_driver" ] && [ -r "$policy/scaling_governor" ]; then
            logger -t ala1-power "RK809 and TCS4525 bound, CPU $(cat "$policy/scaling_driver") / $(cat "$policy/scaling_governor")"
            return 0
        fi
        sleep 1
    done
    logger -p daemon.err -t ala1-power 'No CPU frequency policy after probe. Check devices_deferred.'
    return 1
}
POWER
chmod 0755 files/etc/init.d/ala1-power
ln -s ../init.d/ala1-power files/etc/rc.d/S13ala1-power
cp files/etc/init.d/ala1-power "$diag/"
# ALA1 aliases follow the reference board. Choose the actual boot MMC for MACs.
net=target/linux/rockchip/armv8/base-files/etc/board.d/02_network
sed -i '/^[[:space:]]*linkfog,ala1|\\$/d' "$net"
grep -Fq 'linkfog,ala1)' "$net"
test "$(grep -Fc 'linkfog,ala1' "$net")" = 1
git diff -- "$dts" "$net" > "$diag/board.patch"
./scripts/feeds update -a
while read -r _ name spec; do
    test "$(git -C "feeds/$name" rev-parse HEAD)" = "${spec##*^}"
done < feeds.conf
./scripts/feeds install -a
# This optional LuCI frontend selects a virtual WeeChat provider recursively.
# Unlink only the unused frontend in this disposable source checkout.
wee=package/feeds/luci/luci-app-weechat
if [[ -L $wee ]]; then unlink "$wee"; fi
cat > .config <<'CONFIG'
CONFIG_TARGET_rockchip=y
CONFIG_TARGET_rockchip_armv8=y
CONFIG_TARGET_rockchip_armv8_DEVICE_linkfog_ala1=y
# CONFIG_TARGET_MULTI_PROFILE is not set
# CONFIG_TARGET_PER_DEVICE_ROOTFS is not set
# CONFIG_TARGET_ROOTFS_EXT4FS is not set
CONFIG_TARGET_ROOTFS_SQUASHFS=y
CONFIG_TARGET_KERNEL_PARTSIZE=128
CONFIG_TARGET_ROOTFS_PARTSIZE=512
CONFIG_PACKAGE_kmod-r8169=y
CONFIG_PACKAGE_r8169-firmware=y
CONFIG_PACKAGE_kmod-nvme=y
CONFIG_PACKAGE_block-mount=y
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-mod-admin-full=y
CONFIG_PACKAGE_xz-utils=y
CONFIG_PACKAGE_xz=y
CONFIG_PACKAGE_tar=y
CONFIG_PACKAGE_luci-lib-taskd=y
CONFIG_PACKAGE_luci-app-store=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_uhttpd=y
CONFIG_PACKAGE_uhttpd-mod-ubus=y
CONFIG_LUCI_LANG_zh_Hans=y
CONFIG
make defconfig
grep -A24 -E '^[[:space:]]*(menu)?config PACKAGE_(luci-app-store|tar|xz|luci-lib-taskd)$' tmp/.config-package.in > "$diag/store-depends.txt" || true
cp .config "$diag/dot-config.txt"
./scripts/diffconfig.sh > "$diag/diffconfig.txt"
for item in TARGET_rockchip_armv8_DEVICE_linkfog_ala1=y TARGET_KERNEL_PARTSIZE=128 \
            TARGET_ROOTFS_PARTSIZE=512 TARGET_ROOTFS_SQUASHFS=y PACKAGE_kmod-r8169=y \
            PACKAGE_xz-utils=y PACKAGE_xz=y PACKAGE_tar=y \
            PACKAGE_kmod-nvme=y PACKAGE_uhttpd=y PACKAGE_luci-app-store=y PACKAGE_luci-mod-admin-full=y; do
    grep -Fxq "CONFIG_$item" .config || { echo "defconfig lost $item"; exit 1; }
done
test "$(grep -Ec '^CONFIG_TARGET_rockchip_armv8_DEVICE_.*=y$' .config)" = 1
df -h .
make -j"$jobs" download || make -j1 download V=s
if ! make -j"$jobs" 2>&1 | tee "$diag/parallel.log"; then
    echo "Retrying the failed build serially with full commands"
    make -j1 V=s 2>&1 | tee "$diag/serial.log"
fi
shopt -s nullglob
kdirs=(build_dir/target-*/linux-rockchip_armv8)
test "${#kdirs[@]}" = 1
k=${kdirs[0]}
kernels=("$k"/linux-6.12.*/)
test "${#kernels[@]}" = 1
linux=${kernels[0]}
cp "$linux/.config" "$diag/kernel-config.txt"
for opt in CPUFREQ_DT CPU_FREQ_THERMAL CPU_FREQ_GOV_SCHEDUTIL I2C_RK3X MFD_RK8XX_I2C REGULATOR_RK808 REGULATOR_FAN53555 MMC_BLOCK MMC_SDHCI_OF_DWCMSHC MMC_DW_ROCKCHIP EFI_PARTITION SQUASHFS DWMAC_ROCKCHIP; do
    grep -Fxq "CONFIG_$opt=y" "$linux/.config" || { echo "Not built into kernel: $opt"; exit 1; }
done
manifest=(bin/targets/rockchip/armv8/*linkfog_ala1*.manifest)
test "${#manifest[@]}" = 1
cp "${manifest[0]}" "$diag/packages.manifest"
for pkg in istoreos-files kmod-r8169 kmod-nvme uhttpd uhttpd-mod-ubus luci-app-store luci-mod-network luci-mod-system; do
    grep -q "^$pkg " "$diag/packages.manifest" || { echo "Missing from manifest: $pkg"; exit 1; }
done
# Only the new raw disk below is published. The native FIT is an intermediate.
roots=("$k"/root.squashfs "$k"/root.squashfs+*)
root=${roots[0]}
if [[ ! -s $root && ${#roots[@]} == 2 ]]; then root=${roots[1]}; fi
test -s "$root"
unsquashfs -s "$root"
unsquashfs -l "$root" > "$diag/root-files.txt"
for file in '/sbin/init$' '/usr/sbin/uhttpd$' '/r8169\.ko(\.[a-z0-9]+)?$' '/etc/board.d/02_network$'; do
    grep -Eq "$file" "$diag/root-files.txt" || { echo "Missing from SquashFS: $file"; exit 1; }
done
grep -Fxq 'squashfs-root/etc/rc.d/S13ala1-power' "$diag/root-files.txt"
unsquashfs -cat "$root" etc/init.d/ala1-power | cmp - files/etc/init.d/ala1-power
mkdir -p ala-boot/dtb/rockchip
dtb=dtb/rockchip/rk3568-linkfog-ala1.dtb
cp "$k/image-rk3568-linkfog-ala1.dtb" "ala-boot/$dtb"
cp "$linux/arch/arm64/boot/Image" ala-boot/Image
python3 - <<'KERNEL'
from pathlib import Path
b = Path("ala-boot/Image").read_bytes()
if b[56:60] != b"ARM\x64" or not 1024*1024 < len(b) < 120*1024*1024:
    raise SystemExit("Expected an uncompressed arm64 Image")
print("ARM64 Image:", len(b))
KERNEL
fdt="ala-boot/$dtb"
test "$(fdtget -t s "$fdt" / compatible)" = 'linkfog,ala1 rockchip,rk3568'
for node in mmc@fe310000 mmc@fe2b0000 serial@fe660000 ethernet@fe010000 ethernet@fe2a0000 pcie@fe270000 pcie@fe280000; do
    test "$(fdtget "$fdt" "/$node" status)" = okay
done
test "$(fdtget "$fdt" /aliases mmc1)" = /mmc@fe310000
test "$(fdtget -t u "$fdt" /mmc@fe310000 bus-width)" = 8
if fdtget "$fdt" /chosen bootargs 2>/dev/null | grep -q 'root='; then echo "Fixed root in DTB"; exit 1; fi
# Check the actual binary DTB, including the CPU regulator input and RK809 supplies.
pmic=/i2c@fdd40000/pmic@20
vcpu=/i2c@fdd40000/regulator@1c
test "$(fdtget -t s "$fdt" "$pmic" compatible)" = rockchip,rk809
test "$(fdtget -t s "$fdt" "$vcpu" compatible)" = tcs,tcs4525
test "$(fdtget -t x "$fdt" "$vcpu" vin-supply)" = "$(fdtget -t x "$fdt" "$pmic" vcc1-supply)"
test "$(fdtget -t x "$fdt" /cpus/cpu@0 cpu-supply)" = "$(fdtget -t x "$fdt" "$vcpu" phandle)"
if fdtget "$fdt" "$pmic" long-press-off-time-sec >/dev/null 2>&1; then exit 1; fi
dtc -q -I dtb -O dts -o "$diag/compiled.dts" "$fdt"
cat > ala-boot/boot.cmd <<'UBOOT'
# Linkfog ALA1, RK3568. No saved environment or fixed mmc device number.
test -n "${distro_bootpart}" || setenv distro_bootpart 1
echo "ALA1: boot from ${devtype} ${devnum}:${distro_bootpart}"
setenv kernel_addr_r 0x02000000
setenv fdt_addr_r 0x12000000
setenv rootuuid
if part uuid ${devtype} ${devnum}:2 rootuuid; then
    setenv bootargs "root=PARTUUID=${rootuuid} rootwait ro rootfstype=squashfs console=tty1 console=ttyS2,1500000n8 earlycon=uart8250,mmio32,0xfe660000 loglevel=7"
    echo "ALA1: ${bootargs}"
    if load ${devtype} ${devnum}:${distro_bootpart} ${kernel_addr_r} /Image; then
        if load ${devtype} ${devnum}:${distro_bootpart} ${fdt_addr_r} /dtb/rockchip/rk3568-linkfog-ala1.dtb; then
            echo "ALA1: starting Linux"
            booti ${kernel_addr_r} - ${fdt_addr_r}
            echo "ALA1: booti returned"
        else
            echo "ALA1: DTB load failed"
        fi
    else
        echo "ALA1: Image load failed"
    fi
else
    echo "ALA1: no PARTUUID for partition 2"
fi
false
UBOOT
cp ala-boot/boot.cmd "$diag/"
mkimage -A arm -O linux -T script -C none -a 0 -e 0 -n 'Linkfog ALA1' -d ala-boot/boot.cmd ala-boot/boot.scr
dumpimage -l ala-boot/boot.scr
# Build a fresh 128 MiB, non-journaled ext4 with e2fsprogs. The previous
# make_ext4fs left inode-bitmap padding unset on a single block group.
test ! -e ala-boot-v3.ext4 && test ! -L ala-boot-v3.ext4 || exit 1
mke2fs -q -t ext4 -b 4096 -m 0 -L BOOT -O ^has_journal,^64bit,^metadata_csum,^metadata_csum_seed,^orphan_file -d ala-boot ala-boot-v3.ext4 32768
test "$(stat -c %s ala-boot-v3.ext4)" = 134217728
e2fsck -fn ala-boot-v3.ext4 2>&1 | tee "$diag/boot-fsck.txt"
mkdir -p check
for file in Image boot.scr boot.cmd "$dtb"; do
    copy="check/${file##*/}"
    debugfs -R "dump /$file $copy" ala-boot-v3.ext4
    cmp "ala-boot/$file" "$copy"
done
cat > build-gpt.py <<'PYTHON'
#!/usr/bin/env python3
"""Write a raw disk file. No block devices, mount, loopback or sudo required."""
import binascii, hashlib, os, struct, sys, uuid
from pathlib import Path

M = 1024 * 1024
S = 512
UBOOT = "82ff36c1d31f3ee46191ef20e4a13221aa1b6cf0ad02b19ea2f4103a7966ab6f"
BOOT = "bc13c2ff-59e6-4262-a352-b275fd6f7172"
LINUX = "0fc63daf-8483-4772-8e79-3d69d8477de4"
# iStoreOS export_bootdevice expects the GPT disk ID to end in 00 and root in 02.
# Geometry read from the ALA1 DF4032 eMMC. The last MiB contains the backup GPT.
sectors = 61071360
total = sectors * S
parts = [(32, 128, "BOOT", BOOT), (160, 512, "rootfs", LINUX),
         (672, total // M - 672 - 1, "rootfs_data", LINUX)]
last = total // S - 1

def check(ok, msg):
    if not ok:
        raise SystemExit("ALA1: " + msg)

def crc(data):
    return binascii.crc32(data) & 0xffffffff

LOADER_SIZE=9563064

def check_fit(loader):
    def need(ok, msg):
        if not ok:
            raise ValueError("ALA1 FIT: "+msg)
    def word(blob, pos):
        return struct.unpack_from(">I",blob,pos)[0]
    start=0x800000-0x8000
    f=loader[start:]
    need(loader[:4]==b"RKNS" and f[:4]==bytes.fromhex("d00dfeed"),"bad RKNS/FIT header")
    size,cur,strings=struct.unpack_from(">III",f,4)
    need(cur<strings<size<=len(f) and size%4==0,"metadata bounds")
    nodes={}
    stack=[]
    while cur<strings:
        tag=word(f,cur)
        cur+=4
        if tag==1:
            end=f.index(b'\x00',cur,strings)
            stack.append(f[cur:end].decode("ascii"))
            nodes["/".join(stack)]={}
            cur=(end+4)&~3
        elif tag==2:
            need(bool(stack),"unbalanced FIT nodes")
            stack.pop()
        elif tag==3:
            n,key=struct.unpack_from(">II",f,cur)
            cur+=8
            need(cur+n<=strings and strings+key<size and stack,"property bounds")
            k=strings+key
            name=f[k:f.index(b'\x00',k,size)].decode("ascii")
            nodes["/".join(stack)][name]=f[cur:cur+n]
            cur=(cur+n+3)&~3
        elif tag==4:
            continue
        elif tag==9:
            break
        else:
            raise ValueError("Bad FIT tag")
    need(tag==9 and not stack,"incomplete FIT")
    expected={"u-boot","fdt-1"}|{"atf-"+str(i) for i in range(1,7)}
    need({p[8:] for p in nodes if p.startswith('/images/') and p.count('/')==2}==expected,"unexpected image list")
    last=size
    for name in sorted(expected,key=lambda name:word(nodes['/images/'+name]['data-offset'],0)):
        path="/images/"+name
        node=nodes[path]
        off=size+word(node["data-offset"],0)
        n=word(node["data-size"],0)
        need(n>0 and last<=off and off+n<=len(f),name+" truncated or overlapping, expected end at disk offset "+hex(0x800000+off+n))
        data=f[off:off+n]
        h=nodes[path+"/hash"]
        need(h["algo"]==b"sha256\x00" and hashlib.sha256(data).digest()==h["value"],name+" SHA-256 mismatch")
        if name=="fdt-1":
            need(data[:4]==bytes.fromhex("d00dfeed") and word(data,4)==n and b'linkfog,ala1\x00' in data,"wrong board DTB")
        print("FIT OK",name,n,hashlib.sha256(data).hexdigest())
        last=off+n
    need(last==len(f) and len(loader)==LOADER_SIZE and hashlib.sha256(loader).hexdigest()==UBOOT,"full loader length or digest")

def build(dst, loader, boot, root):
    check(total == 29820 * M and last == 61071359 and parts[2][1] == 29147, "unexpected eMMC geometry")
    print("ALA1 eMMC sectors", sectors, "bytes", total, "alternate GPT", last)
    u = loader.read_bytes()
    check_fit(u)
    check(u[:4] == b"RKNS" and u[8*M-32768:8*M-32764] == bytes.fromhex("d00dfeed"), "loader layout")
    check(boot.stat().st_size == 128*M, "boot size")
    with boot.open("rb") as f:
        f.seek(1080)
        check(f.read(2) == b"\x53\xef", "boot ext4 magic")
    with root.open("rb") as f:
        h = f.read(96)
    check(h[:4] == b"hsqs" and 96 < struct.unpack_from("<Q", h, 40)[0] <= root.stat().st_size <= 512*M, "bad SquashFS")
    disk = uuid.UUID(int=uuid.uuid4().int & ~255)
    table = bytearray(128*128)
    for i, (start, size, name, typ) in enumerate(parts, 1):
        ident = uuid.UUID(int=disk.int + i)
        struct.pack_into("<16s16sQQQ72s", table, 128*(i-1), uuid.UUID(typ).bytes_le,
                         ident.bytes_le, start*M//S, (start+size)*M//S-1, 0, name.encode("utf-16le"))
        print(i, name, start, size, ident)
    def header(at, peer, entries):
        b = bytearray(S)
        struct.pack_into("<8sIIIIQQQQ16sQIII", b, 0, b"EFI PART", 65536, 92, 0, 0,
                         at, peer, 34, last-33, disk.bytes_le, entries, 128, 128, crc(table))
        struct.pack_into("<I", b, 16, crc(b[:92]))
        return b
    mbr = bytearray(S)
    struct.pack_into("<B3sB3sII", mbr, 446, 0, b"\0\x02\0", 238, b"\xff"*3, 1, last)
    mbr[510:] = b"\x55\xaa"
    # Exclusive creation is intentional. Never write to an existing path.
    with dst.open("x+b") as img:
        img.truncate(total)
        def write(off, data):
            img.seek(off)
            img.write(data)
        write(0, mbr)
        write(S, header(1, last, 2))
        write(2*S, table)
        write((last-32)*S, table)
        write(last*S, header(last, 1, last-32))
        write(64*S, u)
        write(672*M, b"RESET000\n")
        for src, offset in [(boot,32*M), (root,160*M)]:
            with src.open("rb") as f:
                while chunk := f.read(M):
                    write(offset, chunk)
                    offset += len(chunk)
        img.flush()
        os.fsync(img.fileno())
    with dst.open("rb") as img:
        def same(off, data):
            img.seek(off)
            check(img.read(len(data)) == data, f"readback failed at {off}")
        same(0, mbr)
        same(S, header(1, last, 2))
        same(last*S, header(last, 1, last-32))
        same(2*S, table)
        same((last-32)*S, table)
        same(64*S, u)
        same(672*M, b"RESET000\n")
        for src, offset in [(boot,32*M), (root,160*M)]:
            with src.open("rb") as f:
                while chunk := f.read(M):
                    same(offset, chunk)
                    offset += len(chunk)
    print("GPT, loader and partition payloads verified", disk)

if __name__ == "__main__":
    build(*map(Path, sys.argv[1:]))
PYTHON
name=istoreos-25.12-linkfog-ala1-emmc-gpt-squashfs-v5-61071360s
img="$name.img"
python3 build-gpt.py "$img" "$ub" ala-boot-v3.ext4 "$root" | tee "$diag/layout.txt"
test "$(stat -c %s "$img")" -eq 31268536320
sgdisk -p "$img" | tee -a "$diag/layout.txt"
sgdisk -v "$img" | tee "$diag/gpt-check.txt"
grep -q 'No problems found' "$diag/gpt-check.txt"
mkdir "$top/firmware"
gzip -n -1 -c "$img" > "$top/firmware/$img.gz"
cd "$top/firmware"
gzip -t "$img.gz"
sha256sum "$img.gz" > SHA256SUMS
sha256sum "$top/ala1-src/$img" | sed "s|  .*/|  |" > SHA256SUMS-raw.txt
sha256sum -c SHA256SUMS
cp "$diag/layout.txt" "$diag/packages.manifest" "$diag/source.txt" "$diag/feeds.conf" .
printf '%s\n' 'Linkfog ALA1 only. Requires exactly 61071360 logical sectors of 512 bytes.' \
    'Verify size on the target before writing. Write the decompressed .img only after backup.' \
    'Whole-disk image. All previous eMMC data will be overwritten.' > READ-ME-FIRST.txt
if [[ -n ${GITHUB_OUTPUT:-} ]]; then
    echo "candidate=$candidate" >> "$GITHUB_OUTPUT"
fi
echo "Verified image files: $top/firmware"
