#!/usr/bin/env bash
# Linkfog ALA1 eMMC, iStoreOS 25.12. Run as an ordinary Linux user.
set -Eeuo pipefail
export LC_ALL=C TZ=UTC
umask 022
# Local builds use a pinned board source. Actions builds the triggering or candidate revision.
base=${ALA1_BASE_SHA:-256cbe428877238b4f4e1c26d8509b7bd9887fb0}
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
src-git third_party https://github.com/linkease/istore-packages.git^dc60ee0b25f01dbc0a072f4a5ed1a944f7c3c053
src-git diskman https://github.com/jjm2473/luci-app-diskman.git^8c2ef7015f6475f36e819338b20ae2a8856e4876
src-git oaf https://github.com/jjm2473/OpenAppFilter.git^e3d8326398f20d459870a7fd035a452d6ff4346b
src-git linkease_nas https://github.com/linkease/nas-packages.git^fc1560b939c09dd80789278614bb497b4f04f68d
src-git linkease_nas_luci https://github.com/linkease/nas-packages-luci.git^91e2a8ed7ae1845bc41730ceb3e8d458f39a8405
src-git jjm2473_apps https://github.com/jjm2473/openwrt-apps.git^e2e8e742f5ce3265445d0540dae2fa4c60976db5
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
# Only retry missing drivers, in dependency order. Leave DVFS to the kernel.
START=13

# Registering the RK809 RTC late can reset CLOCK_REALTIME to its factory date
# after sysfixtime has already run. Preserve the pre-probe lower bound.
ala1_keep_time() {
    local floor="$1" now
    case "$floor" in ''|*[!0-9]*) return 1;; esac
    now=$(date +%s) || return 1
    [ "$now" -lt "$floor" ] || return 0
    date -u -s "@$floor" >/dev/null || return 1
    logger -t ala1-power 'Restored system time after RK809 RTC moved it backwards'
}

# Both supplies share I2C0. ALA1 cold probes and early DVFS transfers
# failed during the first 15 s on this board. Wait only for missing drivers.
ala1_wait_bus() {
    local up rest
    read -r up rest < /proc/uptime || return 1
    up=${up%%.*}
    case "$up" in ''|*[!0-9]*) return 1;; esac
    if [ "$up" -lt 22 ]; then
        logger -t ala1-power "Missing power driver at ${up}s, waiting for I2C0 until 22s uptime"
        sleep "$((22 - up))"
    fi
}

ala1_bound() {
    [ -L "$1/driver" ] && [ "$(readlink -f "$1/driver")" = "$(readlink -f "$2")" ]
}

ala1_probe() {
    local node="$1" drv="$2" n
    [ -d "$node" ] && [ -d "$drv" ] || return 1
    for n in 1 2 3; do
        if [ -L "$node/driver" ]; then
            ala1_bound "$node" "$drv"
            return $?
        fi
        [ -w "$drv/bind" ] || return 1
        logger -t ala1-power "Retry $n: binding ${node##*/} to ${drv##*/}"
        if printf '%s' "${node##*/}" > "$drv/bind"; then
            ala1_bound "$node" "$drv" && return 0
        fi
        [ "$n" = 3 ] || sleep "$n"
    done
    ala1_bound "$node" "$drv"
}

boot() {
    local bus=/sys/bus/i2c pmic cpu child policy n before
    [ "$(cat /tmp/sysinfo/board_name 2>/dev/null)" = 'linkfog,ala1' ] || return 0
    pmic=$bus/devices/0-0020
    cpu=$bus/devices/0-001c
    policy=/sys/devices/system/cpu/cpufreq/policy0
    if [ "$(cat "$pmic/name" 2>/dev/null)" != rk809 ] ||
       [ "$(cat "$cpu/name" 2>/dev/null)" != tcs4525 ]; then
        logger -p daemon.err -t ala1-power 'Unexpected I2C devices. Skipping regulator retry.'
        return 1
    fi

    if [ ! -L "$pmic/driver" ] || [ ! -L "$cpu/driver" ] ||
       [ ! -d "$policy" ]; then
        ala1_wait_bus || return 1
    fi

    # A failed irq_chip setup leaves the I2C parent unbound and NO children.
    before=
    if [ ! -L "$pmic/driver" ]; then
        before=$(date +%s)
    fi
    if ! ala1_probe "$pmic" "$bus/drivers/rk8xx-i2c"; then
        logger -p daemon.err -t ala1-power 'RK809 I2C parent unavailable. Check dmesg.'
        return 1
    fi
    if [ -n "$before" ] && [ -r /sys/class/rtc/rtc0/hctosys ] &&
       [ "$(cat /sys/class/rtc/rtc0/hctosys)" = 1 ]; then
        ala1_keep_time "$before" || logger -p daemon.err -t ala1-power 'Failed to restore system time after RTC probe'
    fi
    # Discover the MFD child only after the parent has completed probing.
    for n in 1 2 3; do
        set -- "$pmic"/rk808-regulator.*.auto
        [ "$#" = 1 ] && [ -d "$1" ] && break
        [ "$n" = 3 ] || sleep 1
    done
    child=$1
    if [ "$#" != 1 ] || [ ! -d "$child" ] ||
       ! ala1_probe "$child" /sys/bus/platform/drivers/rk808-regulator; then
        logger -p daemon.err -t ala1-power 'RK809 regulator child unavailable. Check dmesg.'
        return 1
    fi
    if ! ala1_probe "$cpu" "$bus/drivers/fan53555-regulator"; then
        logger -p daemon.err -t ala1-power 'TCS4525 unavailable. Check dmesg.'
        return 1
    fi
    # The kernel wakes deferred consumers when their suppliers bind.
    for n in 1 2 3 4 5; do
        if [ "$(cat "$policy/scaling_driver" 2>/dev/null)" = cpufreq-dt ] &&
           [ -n "$(cat "$policy/scaling_governor" 2>/dev/null)" ] &&
           [ -r "$policy/scaling_cur_freq" ]; then
            logger -t ala1-power "RK809 and TCS4525 bound, CPU cpufreq-dt / $(cat "$policy/scaling_governor")"
            return 0
        fi
        [ "$n" = 5 ] || sleep 1
    done
    logger -p daemon.err -t ala1-power 'CPU frequency policy unavailable. Check devices_deferred.'
    return 1
}
POWER
sh -n files/etc/init.d/ala1-power
chmod 0755 files/etc/init.d/ala1-power
ln -s ../init.d/ala1-power files/etc/rc.d/S13ala1-power
cp files/etc/init.d/ala1-power "$diag/"
# ALA1 aliases follow the reference board. Choose the actual boot MMC for MACs.
net=target/linux/rockchip/armv8/base-files/etc/board.d/02_network
sed -i '/^[[:space:]]*linkfog,ala1|\\$/d' "$net"
grep -Fq 'linkfog,ala1)' "$net"
test "$(grep -Fc 'linkfog,ala1' "$net")" = 1
git diff -- "$dts" "$net" > "$diag/board.patch"
# Bind the factory GPT identity to the executable in this particular image.
# All host tests below operate on disposable regular files, without root.
grow=package/ala1-grow
mkdir -p "$grow/src" files/lib/preinit
cat > build-gpt.py <<'GPT_PY'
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
# Compact factory disk, with a full backup GPT in its last MiB.
sectors = 1024*2048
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

def templates(disk):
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
    return mbr, table, header

def seed(dst):
    disk=uuid.UUID(int=uuid.uuid4().int & ~255)
    Path("factory.uuid").write_text(str(disk))
    mbr, table, header=templates(disk)
    with dst.open("w") as f:
        for name, data in [("mbr",mbr),("hdr",header(1,last,2)),("entries",table[:384])]:
            print("static const unsigned char seed_"+name+"[] = {",file=f)
            for i in range(0,len(data),16):
                print("    "+",".join(map(str,data[i:i+16]))+",",file=f)
            print("};",file=f)

def build(dst, loader, boot, root):
    check(total == 1024 * M and last == 2097151 and parts[2][1] == 351, "unexpected eMMC geometry")
    print("ALA1 factory image sectors", sectors, "bytes", total, "alternate GPT", last)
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
    disk = uuid.UUID(Path("factory.uuid").read_text().strip())
    mbr, table, header = templates(disk)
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
    if sys.argv[1]=="--seed": seed(Path(sys.argv[2]))
    else: build(*map(Path, sys.argv[1:]))
GPT_PY
cat > "$grow/Makefile" <<'GROW_MK'
include $(TOPDIR)/rules.mk

PKG_NAME:=ala1-grow
PKG_VERSION:=1
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0-only

include $(INCLUDE_DIR)/package.mk

define Package/ala1-grow
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=Linkfog ALA1 factory eMMC first boot expansion
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./src/*.c ./src/*.h $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(TARGET_CC) $(TARGET_CPPFLAGS) $(TARGET_CFLAGS) -std=gnu11 -Wall -Wextra -o $(PKG_BUILD_DIR)/ala1-grow $(PKG_BUILD_DIR)/ala1-grow.c $(TARGET_LDFLAGS)
endef

define Package/ala1-grow/install
	$(INSTALL_DIR) $(1)/sbin
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/ala1-grow $(1)/sbin/
endef

$(eval $(call BuildPackage,ala1-grow))
GROW_MK
cat > "$grow/src/ala1-grow.c" <<'GROW_C'
// SPDX-License-Identifier: GPL-2.0-only
// This executable knows the exact GPT of the image containing it.
// Run once from SquashFS before fstools opens the dedicated data partition.
#define _GNU_SOURCE
#define _FILE_OFFSET_BITS 64
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include "seed.h"
#ifndef FILE_TEST
#include <linux/blkpg.h>
#include <linux/fs.h>
#include <sys/ioctl.h>
#include <sys/vfs.h>
#endif

enum { S = 512, M = 2048, FIRST = 672*M, SEED = 1024*M, TABLE = 32*S };
typedef unsigned char byte;
struct gpt { byte mbr[S], hdr[S], entries[TABLE], alt[S]; };
static struct gpt old, next;
static byte buf[TABLE];
static const byte reset[S] = "RESET000\n";
static FILE *disk;
static int fd;
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "ala1-grow: check failed at %d: %s\n", __LINE__, #x); return 1; } } while (0)

static void le(byte *p, uint64_t x, int len)
{
    while (len--) { *p++ = x & 255; x >>= 8; }
}
static uint32_t crc(const byte *p, size_t n)
{
    uint32_t r = ~0U;
    while (n--) {
        r ^= *p++;
        for (int i=0; i<8; i++) r = (r>>1) ^ ((0U-(r&1)) & 0xedb88320U);
    }
    return ~r;
}
// The GPT spans the entire eMMC. Only the 1 GiB seed has a short p3.
// On physical eMMC reserve exactly 2 GiB for overlay; do not allocate p4.
enum { OVERLAY_SECTORS = 2048*M, OVERLAY_END = FIRST+OVERLAY_SECTORS };
static uint64_t data_end(uint64_t n) { return n==SEED ? SEED-M : OVERLAY_END; }
static void geometry(struct gpt *g, uint64_t n)
{
    memcpy(g->mbr, seed_mbr, S);
    memcpy(g->hdr, seed_hdr, S);
    memcpy(g->entries, seed_entries, sizeof(seed_entries));
    le(g->mbr+458, n-1, 4);
    le(g->entries+2*128+40, data_end(n)-1, 8);
    le(g->hdr+32, n-1, 8);
    le(g->hdr+48, n-34, 8);
    le(g->hdr+88, crc(g->entries,TABLE), 4);
    le(g->hdr+16, 0, 4);
    memcpy(g->alt,g->hdr,S);
    le(g->alt+24,n-1,8);
    le(g->alt+32,1,8);
    le(g->alt+72,n-33,8);
    le(g->hdr+16,crc(g->hdr,92),4);
    le(g->alt+16,crc(g->alt,92),4);
}
#ifdef _WIN32
#define seek64 _fseeki64
#define tell64 _ftelli64
#else
#define seek64 fseeko
#define tell64 ftello
#endif
static int same(uint64_t lba, const byte *data, size_t len)
{
    return len<=sizeof(buf) && !seek64(disk,lba*S,SEEK_SET) &&
           fread(buf,1,len,disk)==len && !memcmp(buf,data,len);
}
static int put(uint64_t lba, const byte *data, size_t len)
{
    return !seek64(disk,lba*S,SEEK_SET) && fwrite(data,1,len,disk)==len;
}
static int flush_disk(void)
{
#ifdef _WIN32
    return !fflush(disk);
#else
    return !fflush(disk) && !fsync(fd);
#endif
}
static int primary(const struct gpt *g)
{
    return same(0,g->mbr,S) && same(1,g->hdr,S) && same(2,g->entries,TABLE);
}
static int backup(const struct gpt *g, uint64_t n)
{
    return same(n-33,g->entries,TABLE) && same(n-1,g->alt,S);
}

#ifndef FILE_TEST
#define DEV "/dev/mmcblk1"
#define SYS "/sys/block/mmcblk1/"
static int partfd;
static int prefix(const char *path, const char *s, size_t n)
{
    int f = open(path,O_RDONLY);
    if (f < 0) return 0;
    int ok = read(f,buf,n)==(ssize_t)n && !memcmp(buf,s,n);
    close(f);
    return ok;
}
static int board_disk(uint64_t *n)
{
    struct stat root, p2, p3, st;
    struct statfs fs;
    uint64_t bytes;
    int ss;
    CHECK(prefix("/sys/firmware/devicetree/base/compatible","linkfog,ala1",sizeof("linkfog,ala1")));
    CHECK(prefix(SYS "device/type","MMC\n",4));
    CHECK(!stat("/",&root) && !statfs("/",&fs) && fs.f_type==0x73717368);
    CHECK(!stat(DEV "p2",&p2) && S_ISBLK(p2.st_mode) && root.st_dev==p2.st_rdev);
    CHECK(prefix(SYS "mmcblk1p2/start","327680\n",7));
    CHECK(prefix(SYS "mmcblk1p3/start","1376256\n",8));
    CHECK(!stat(DEV "p3",&p3) && S_ISBLK(p3.st_mode));
    fd=open(DEV,O_RDONLY|O_CLOEXEC);
    CHECK(fd>=0 && !fstat(fd,&st) && S_ISBLK(st.st_mode));
    CHECK(!ioctl(fd,BLKSSZGET,&ss) && ss==S);
    CHECK(!ioctl(fd,BLKGETSIZE64,&bytes) && bytes%S==0);
    *n=bytes/S;
    disk=fdopen(fd,"rb");
    CHECK(disk);
    return 0;
}
static int prepare(uint64_t n)
{
    uint64_t size;
    // Keep an exclusive claim until all disk writes and readbacks finish.
    partfd=open(DEV "p3",O_RDONLY|O_EXCL|O_CLOEXEC);
    CHECK(partfd>=0 && !ioctl(partfd,BLKGETSIZE64,&size));
    CHECK(size==(data_end(SEED)-FIRST)*S);
    CHECK(!fclose(disk));
    fd=open(DEV,O_RDWR|O_CLOEXEC);
    CHECK(fd>=0);
    disk=fdopen(fd,"r+b");
    CHECK(disk && primary(&old) && backup(&old,SEED) && same(FIRST,reset,S));
    // BLKRRPART would fail with root mounted. Resize just p3 in the kernel.
    // If the kernel rejects this operation the factory GPT remains untouched.
    struct blkpg_partition p={.pno=3,.start=(int64_t)FIRST*S,.length=(int64_t)(data_end(n)-FIRST)*S};
    struct blkpg_ioctl_arg a={.op=BLKPG_RESIZE_PARTITION,.datalen=sizeof(p),.data=&p};
    CHECK(!ioctl(fd,BLKPG,&a));
    CHECK(!ioctl(partfd,BLKGETSIZE64,&size) && size==(uint64_t)p.length);
    return 0;
}
#endif

int main(int argc, char **argv)
{
    uint64_t n;
#ifdef FILE_TEST
    struct stat st;
    CHECK(argc==2 && !stat(argv[1],&st) && S_ISREG(st.st_mode));
    disk=fopen(argv[1],"r+b");
    CHECK(disk && !seek64(disk,0,SEEK_END));
    fd=fileno(disk);
    int64_t bytes=tell64(disk);
    CHECK(bytes>0 && bytes%S==0);
    n=(uint64_t)bytes/S;
#else
    (void)argv;
    CHECK(argc==1 && !board_disk(&n));
#endif
    CHECK(n>=SEED && n<=UINT32_MAX);
    CHECK(n==SEED || n>=OVERLAY_END+33);
    geometry(&old,SEED);
    geometry(&next,n);
    if (primary(&next) && backup(&next,n)) {
        puts("ala1-grow: GPT already matches device, no changes");
        return 0;
    }
    // An OTA keeps the old GPT, PARTUUIDs and filesystem. Never shrink it.
    // Skip only a formatted partition on a different image's disk UUID.
    if (!seek64(disk,S,SEEK_SET) && fread(buf,1,S,disk)==S &&
        !memcmp(buf,"EFI PART",8) && memcmp(buf+56,old.hdr+56,16) && !same(FIRST,reset,S) &&
        (same(FIRST+2,(const byte *)"\x10\x20\xf5\xf2",4) ||
         (!seek64(disk,FIRST*(uint64_t)S+1080,SEEK_SET) &&
          fread(buf,1,2,disk)==2 && buf[0]==0x53 && buf[1]==0xef))) {
        puts("ala1-grow: existing overlay, no changes");
        return 0;
    }
    CHECK(n>=OVERLAY_END+33 && primary(&old) && backup(&old,SEED));
    CHECK(same(FIRST,reset,S));
#ifndef FILE_TEST
    CHECK(!prepare(n));
#endif
    // Persist and verify the new mirror before changing the primary.
    CHECK(put(n-33,next.entries,TABLE) && put(n-1,next.alt,S) && flush_disk());
    CHECK(backup(&next,n));
    // All three live entries fit in sector 2. Never rewrite the loader or rootfs.
    CHECK(put(2,next.entries,S) && put(1,next.hdr,S) && put(0,next.mbr,S) && flush_disk());
    CHECK(primary(&next) && backup(&next,n) && same(FIRST,reset,S));
    // The old mirror is now inside the empty data partition.
    static const byte zeros[TABLE]={0};
    CHECK(put(SEED-33,zeros,TABLE) && put(SEED-1,zeros,S) && flush_disk());
    CHECK(!fclose(disk));
    printf("ala1-grow: GPT verified, rootfs_data now %llu MiB, ready for fstools\n",
           (unsigned long long)((data_end(n)-FIRST)/M));
    return 0;
}
GROW_C
cat > files/lib/preinit/78_ala1_grow <<'GROW_SH'
# The driver checks board, root mount, MMC, factory GPT and reset marker.
# Never run in initramfs or failsafe, or on a mounted data partition.
ala1_grow() {
    [ -z "$FAILSAFE" ] || return 0
    /sbin/ala1-grow >/dev/kmsg 2>&1 || echo "ala1-grow: expansion failed, inspect GPT and overlay" >/dev/kmsg
    return 0
}
[ "$INITRAMFS" = "1" ] || boot_hook_add preinit_main ala1_grow
GROW_SH
cat > test-grow.py <<'TEST_PY'
"""Exercise the same GPT writer on regular sparse files, never on a device."""
import runpy, uuid, struct, tempfile, subprocess, sys, hashlib, shutil, os, zlib
from pathlib import Path
g = runpy.run_path("build-gpt.py")
exe = str(Path(sys.argv[1]).resolve())
disk = uuid.UUID(Path("factory.uuid").read_text().strip())
mbr, table, header = g["templates"](disk)
S, seed, start = 512, 2097152, 1376256
def put(f,lba,data):
    f.seek(lba*S)
    f.write(data)
def at(f,lba,length=512):
    f.seek(lba*S)
    return f.read(length)
def setup(file,n):
    with file.open("x+b") as f:
        if os.name=="nt":
            import ctypes, msvcrt
            result=ctypes.c_ulong()
            h=ctypes.c_void_p(msvcrt.get_osfhandle(f.fileno()))
            assert ctypes.WinDLL("kernel32").DeviceIoControl(h,0x900c4,None,0,None,0,ctypes.byref(result),None)
        f.truncate(n*S)
        put(f,0,mbr)
        put(f,1,header(1,seed-1,2))
        put(f,2,table)
        put(f,seed-33,table)
        put(f,seed-1,header(seed-1,1,seed-33))
        put(f,start,b"RESET000\n")
        for lba in (64,16384,65536,327680,start-1):
            put(f,lba,b"preserved payload")
        if n>seed: put(f,n-1,b"unrelated stale GPT")
        if n>5570560+33:
            put(f,5570560,b"unallocated sentinel")
            put(f,n-34,b"unallocated sentinel")
def snapshot(file,n):
    with file.open("rb") as f:
        return hashlib.sha256(b"".join(at(f,lba,size*S) for lba,size in
            [(0,34),(start,1),(seed-33,33),(n-33,33)])).digest()
def run(file,ok):
    r=subprocess.run([exe,str(file)],capture_output=True,text=True)
    assert (r.returncode==0)==ok, (r.returncode,r.stdout,r.stderr)
    return r.stdout
def verify(file,n):
    last=n-1
    end=seed-2048-1 if n==seed else start+4194304-1
    if n!=seed:
        assert end==5570559 and n-34>=end and not any(table[3*128:])
    expected=bytearray(table)
    struct.pack_into("<Q",expected,2*128+40,end)
    pm=bytearray(mbr)
    struct.pack_into("<I",pm,458,last)
    with file.open("rb") as f:
        assert at(f,0)==pm and at(f,2,len(table))==at(f,n-33,len(table))==expected
        assert at(f,start)==b"RESET000\n".ljust(512,b"\0")
        for lba in (64,16384,65536,327680,start-1):
            assert at(f,lba,17)==b"preserved payload"
        if n!=seed: assert not any(at(f,seed-33,33*S))
        if n>5570560+33:
            assert at(f,5570560,20)==at(f,n-34,20)==b"unallocated sentinel"
        for addr,peer,offset in [(1,last,2),(last,1,n-33)]:
            h=bytearray(at(f,addr))
            assert h[:8]==b"EFI PART" and h[56:72]==disk.bytes_le
            assert struct.unpack_from("<4Q",h,24)==(addr,peer,34,last-33)
            assert struct.unpack_from("<QIII",h,72)==(offset,128,128,zlib.crc32(expected))
            value=struct.unpack_from("<I",h,16)[0]
            h[16:20]=bytes(4)
            assert zlib.crc32(h[:92])==value
    if os.name!="nt":
        result=subprocess.run(["sgdisk","-v",str(file)],capture_output=True,text=True,check=True)
        assert "No problems found" in result.stdout,result
    print("Verified",n,"sectors, data",(end+1-start)//2048,"MiB")
with tempfile.TemporaryDirectory(dir=".") as temp:
    for n in (2097152,5570593,15269888,61071360,122142723):
        file=Path(temp)/str(n)
        setup(file,n)
        print(run(file,True).strip())
        verify(file,n)
        saved=snapshot(file,n)
        assert "no changes" in run(file,True) and saved==snapshot(file,n)
    for n in (4194304,5570592):
        file=Path(temp)/str(n)
        setup(file,n)
        saved=snapshot(file,n)
        run(file,False)
        assert saved==snapshot(file,n)
        print("Undersized disk refused",n)
    # Model an existing v8 layout. The filesystem is already in use.
    n=61071360
    file=Path(temp)/"old-overlay"
    setup(file,n)
    with file.open("r+b") as f:
        put(f,start,b"formatted data")
        put(f,start+2,b"\x10\x20\xf5\xf2")
        f.seek(512+56); f.write(b"other GPT uuid!!")
    saved=snapshot(file,n)
    assert "existing overlay" in run(file,True) and saved==snapshot(file,n)
    print("Existing formatted overlay left untouched")
    for label,lba in [("non-factory data",start),("damaged mirror",seed-1),("extra partition",3),
                      ("wrong primary",1),("foreign MBR",0),("modified table",2)]:
        n=61071360
        file=Path(temp)/label
        setup(file,n)
        with file.open("r+b") as f: put(f,lba,b"EXISTING")
        saved=snapshot(file,n)
        run(file,False)
        assert saved==snapshot(file,n)
        print("Rejected without changes:",label)
print("GROW TEST PASS")
TEST_PY
python3 build-gpt.py --seed "$grow/src/seed.h"
cc -O2 -Wall -Wextra -Werror -DFILE_TEST "$grow/src/ala1-grow.c" -o test-grow
python3 test-grow.py ./test-grow | tee "$diag/grow-tests.txt"
grep -Fxq "GROW TEST PASS" "$diag/grow-tests.txt"
cp files/lib/preinit/78_ala1_grow factory.uuid "$diag/"
cat > ala1-check.sh <<'OTA_CHECK'
prepare_check() {
    local current version sum img
    current=$(cat /usr/share/ala1/build-id) || return 255
    echo "$current" | grep -Eq '^[0-9]{14}$' || return 255
    rm -f /var/run/ota/ota.latest
    fcurl --proto '=https' --proto-redir '=https' --max-time 30 --max-filesize 2048 \
        -o /var/run/ota/ala1.index "$OTA_URL_BASE/version.latest.v2" || return 255
    version=$(sed -n '1s/^\[ALA1-\([0-9]\{14\}\)\](.*)$/\1/p' /var/run/ota/ala1.index)
    echo "$version" | grep -Eq '^[0-9]{14}$' || return 255
    img="ala1-$version-sysupgrade.img.gz"
    [ "$(head -n 1 /var/run/ota/ala1.index)" = "[ALA1-$version]($img)" ] || return 255
    sum=$(sed -n '2s/^SHA256: //p' /var/run/ota/ala1.index)
    echo "$sum" | grep -Eq '^[a-f0-9]{64}$' || return 255
    printf 'Linkfog ALA1 / iStoreOS 25.12 — %s\n' "$version" > /var/run/ota/ota.log
    [ "$version" -gt "$current" ] || return 1
    printf '[ALA1-%s](%s)\nSHA256: %s\n' "$version" "$img" "$sum" > /var/run/ota/ota.latest
    return 0
}
OTA_CHECK
cat > ala1-guard.sh <<'OTA_GUARD'
# This target has a fixed boot and root partition and a variable overlay.
# Reject a layout mismatch instead of falling back to a whole-disk write.
ala1_disk_ok() {
    local diskdev d=/sys/block/mmcblk1
    export_bootdevice && export_partdevice diskdev 0 || return 1
    [ "$diskdev" = mmcblk1 ] && [ "$(cat "$d/device/type")" = MMC ] &&
        [ "$(cat "$d/queue/logical_block_size")" = 512 ] &&
        [ "$(cat "$d/mmcblk1p1/start")" = 65536 ] &&
        [ "$(cat "$d/mmcblk1p1/size")" = 262144 ] &&
        [ "$(cat "$d/mmcblk1p2/start")" = 327680 ] &&
        [ "$(cat "$d/mmcblk1p2/size")" = 1048576 ] &&
        [ "$(cat "$d/mmcblk1p3/start")" = 1376256 ] &&
        [ "$(cat "$d/mmcblk1p3/size")" -ge 718848 ] &&
        [ ! -e "$d/mmcblk1p4" ]
}

ala1_image_ok() {
    local img="$1"
    get_image "$img" | dd of=/tmp/ala1-header bs=512 count=512 2>/dev/null
    part_magic_efi /tmp/ala1-header || return 1
    get_partitions /tmp/ala1-header ala1check
    rm -f /tmp/ala1-header
    awk 'NR==1 && $1==1 && $2==65536 && $3==262144 {good++}
         NR==2 && $1==2 && $2==327680 && $3==1048576 {good++}
         NR==3 && $1==3 && $2==1376256 && $3==718848 {good++}
         END { exit !(good==3 && NR==3) }' /tmp/partmap.ala1check
}

platform_check_image() {
    [ "$(cat /tmp/sysinfo/board_name)" = 'linkfog,ala1' ] &&
        [ "$SAVE_CONFIG" != 0 ] && [ "$SAVE_PARTITIONS" != 0 ] &&
        fwtool -q -i /tmp/ala1.meta "$1" &&
        grep -Fq '"ala1_layout":"gpt-v1"' /tmp/ala1.meta &&
        grep -Fq '"supported_devices":["linkfog,ala1"]' /tmp/ala1.meta &&
        ala1_disk_ok && ala1_image_ok "$1" || {
        echo 'ALA1 requires a matching sysupgrade image, eMMC layout and Keep settings.' >&2
        return 74
    }
    return 0
}

platform_do_upgrade() {
    [ -n "$UPGRADE_BACKUP" ] && ala1_disk_ok && ala1_image_ok "$1" || {
        echo 'ALA1 upgrade aborted before any block writes' >&2
        return 1
    }
    ala1_write_partitions "$1"
}
OTA_GUARD
cat > patch-ota.py <<'OTA_PATCH'
from pathlib import Path
from sys import argv
root=Path('package/diy/luci-app-ota')
upgrade=Path('target/linux/rockchip/armv8/base-files/lib/upgrade')
def change(path,old,new):
    s=path.read_text()
    if s.count(old)!=1: raise SystemExit("Review upstream OTA change: "+str(path))
    path.write_text(s.replace(old,new))
change(upgrade/'ota.sh','case "$board" in','''case "$board" in
    linkfog,ala1)
        export -n OTA_URL_BASE="https://github.com/Git-568996/istoreos/releases/latest/download"
        ;;''')
bin=root/'root/bin/ota'
change(bin,'\nshift\n','\n[ "$#" -eq 0 ] || shift\n')
s=bin.read_text()
a=s.index('prepare_check() {')
b=s.index('\ndo_check() {',a)
bin.write_text(s[:a]+Path('ala1-check.sh').read_text()+'\n'+s[b:])
change(bin,'fcurl --connect-timeout 5 --progress-bar','fcurl --proto "=https" --proto-redir "=https" --connect-timeout 10 --progress-bar')
controller=root/'luasrc/controller/admin/ota.lua'
change(controller,'local keep = (http.formvalue("keep") == "1") and "" or "-n"','local keep = "" -- ALA1: retain GPT, data and settings')
change(controller,'if not image_supported(image_tmp) then','''if os.execute("ota progress >/dev/null 2>&1 && cd /tmp && test -s firmware.img.sha256sum && test \\"$(sha256sum firmware.img | cut -d' ' -f1)\\" = \\"$(cat firmware.img.sha256sum)\\"") ~= 0 or not image_supported(image_tmp) then''')
change(root/'luasrc/view/admin_system/ota.htm','id="keep" checked="checked"','id="keep" checked="checked" disabled="disabled"')
platform=upgrade/'platform.sh'
s=platform.read_text()
assert 'REQUIRE_IMAGE_METADATA=1' in s and 'platform_do_upgrade()' in s
# Restrict the upstream per-partition upgrade loop to BOOT and SquashFS.
# Retain the on-disk U-Boot, both GPT headers, all PARTUUIDs and overlay.
a=s.index('platform_check_image()')
b=s.index('platform_do_upgrade()')
assert 'Skip partition' in s[b:] and 'get_image "$@" | dd of="/dev/$partdev"' in s[b:]
platform.write_text(s[:a]+Path('ala1-guard.sh').read_text()+'''
ala1_write_partitions() {
    local part start size partdev
    sync
    while read -r part start size; do
        case "$part" in
            1|2) ;;
            3) continue ;;
            *) return 1 ;;
        esac
        export_partdevice partdev "$part" && [ "$partdev" = "mmcblk1p$part" ] &&
            [ -b "/dev/$partdev" ] || return 1
        v "ALA1: upgrading $partdev"
        get_image "$@" | dd of="/dev/$partdev" ibs=512 obs=1M skip="$start" count="$size" conv=fsync || return 1
    done < /tmp/partmap.ala1check
    sync
}
''')
assert 'of="/dev/$diskdev"' not in platform.read_text()
assert 'RESET000' not in platform.read_text()
OTA_PATCH
python3 patch-ota.py
ota_root=package/diy/luci-app-ota
upgrade_root=target/linux/rockchip/armv8/base-files/lib/upgrade
sh -n "$ota_root/root/bin/ota"
sh -n "$upgrade_root/platform.sh"
sh -n "$upgrade_root/ota.sh"
build_id=$(date -u +%Y%m%d%H%M%S)
marker=$(curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 30 https://fw.koolcenter.com/iStoreOS/easepi-r1/ |
    sed -nE 's/.*href="istoreos-25[.]12[.][0-9]+-([0-9]{10})-easepi-r1-squashfs[.]img[.]gz".*/\1/p' | sort -r | sed -n '1p') || marker=
[[ "$marker" =~ ^[0-9]{10}$ ]] || marker=2026112721
printf '%s\n' "$marker" > "$diag/upstream-release.txt"
mkdir -p files/usr/share/ala1
printf '%s\n' "$build_id" > files/usr/share/ala1/build-id
cp files/usr/share/ala1/build-id "$diag/"
cp "$upgrade_root/platform.sh" "$upgrade_root/ota.sh" "$ota_root/root/bin/ota" "$diag/"
# Keep the optional remote access agent off until the administrator enables it.
mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/98-ala1-services <<'SERVICE_DEFAULTS'
#!/bin/sh
[ "$(cat /tmp/sysinfo/board_name)" = 'linkfog,ala1' ] || exit 0
if [ ! -e /etc/ala1-services-initialized ]; then
    if [ "$(uci -q get linkease.@linkease[0].enabled)" = 1 ] && ! uci -q get linkease.@linkease[0].token >/dev/null; then
        uci -q set linkease.@linkease[0].enabled=0 && uci -q commit linkease
    fi
    # Serve the terminal on LAN only. The login gate remains closed until a
    # real password exists, even if root is reset after the first boot.
    if [ "$(uci -q get ttyd.@ttyd[0].command)" = /bin/login ]; then
        uci -q set ttyd.@ttyd[0].interface='@lan'
        uci -q set ttyd.@ttyd[0].check_origin=1
        uci -q set ttyd.@ttyd[0].command='/usr/libexec/ala1-ttyd-login'
        uci -q commit ttyd
    fi
    touch /etc/ala1-services-initialized
fi
exit 0
SERVICE_DEFAULTS
chmod 0755 files/etc/uci-defaults/98-ala1-services
mkdir -p files/usr/libexec
cat > files/usr/libexec/ala1-ttyd-login <<'TTY_LOGIN'
#!/bin/sh
if ! awk -F: '$1=="root" && $2 ~ /^\$/ && length($2)>12 {ok=1} END{exit !ok}' /etc/shadow; then
    echo "Set the root password in LuCI before using Terminal."
    sleep 4
    exit 1
fi
exec /bin/login
TTY_LOGIN
chmod 0755 files/usr/libexec/ala1-ttyd-login
sh -n files/usr/libexec/ala1-ttyd-login
cat > files/etc/uci-defaults/99-ala1-kmods <<'ALA1_KMODS'
#!/bin/sh
# This ALA1 build's ABI was never published by the 25.12.6 mirrors.
# Keep the URL as a comment. Never substitute another kernel's ABI.
(
    [ "$(cat /tmp/sysinfo/board_name)" = linkfog,ala1 ] || exit 0
    file=/etc/apk/repositories.d/distfeeds.list
    [ -f "$file" ] && [ ! -L "$file" ] || exit 0
    suffix='/releases/25.12.6/targets/rockchip/armv8/kmods/6.12.112-1-e98e8a1d74cd119504da9e7630a7ceb4/packages.adb'
    upstream="https://downloads.openwrt.org$suffix"
    mirror="https://mirrors.cloud.tencent.com/openwrt$suffix"
    grep -Fxq -e "$upstream" -e "$mirror" "$file" || exit 0
    tmp=$(mktemp "$file.XXXXXX") || exit 1
    trap 'rm -f "$tmp"' EXIT
    awk -v a="$upstream" -v b="$mirror" '
        $0==a || $0==b { print "# disabled-ala1-v8-404 " $0; next }
        { print }
    ' "$file" > "$tmp" && [ -s "$tmp" ] && chmod 0644 "$tmp" &&
        mv "$tmp" "$file" || exit 1
    trap - EXIT
)
exit $?
ALA1_KMODS
sh -n files/etc/uci-defaults/99-ala1-kmods
chmod 0755 files/etc/uci-defaults/99-ala1-kmods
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
CONFIG_PACKAGE_ala1-grow=y
CONFIG_PACKAGE_luci=y
CONFIG_PACKAGE_luci-mod-admin-full=y
CONFIG_PACKAGE_xz-utils=y
CONFIG_PACKAGE_xz=y
CONFIG_PACKAGE_tar=y
CONFIG_PACKAGE_luci-lib-taskd=y
CONFIG_PACKAGE_luci-theme-argon=y
CONFIG_PACKAGE_uhttpd=y
CONFIG_PACKAGE_uhttpd-mod-ubus=y
CONFIG_LUCI_LANG_zh_Hans=y
# Official EasePi R1 25.12.6, 2026112721. Keep the ALA1 device profile.
# CONFIG_PACKAGE_dnsmasq is not set
# CONFIG_PACKAGE_ip-tiny is not set
# CONFIG_PACKAGE_luci-app-oled is not set
# CONFIG_PACKAGE_lcdsimple is not set
CONFIG_DOCKER_NET_ENCRYPT=y
CONFIG_DOCKER_NET_MACVLAN=y
CONFIG_DOCKER_NET_OVERLAY=y
CONFIG_DOCKER_NET_TFTP=y
CONFIG_DOCKER_OPTIONAL_FEATURES=y
CONFIG_DOCKER_STO_BTRFS=y
CONFIG_DOCKER_STO_EXT4=y
CONFIG_KERNEL_CGROUP_DEVICE=y
CONFIG_KERNEL_CGROUP_FREEZER=y
CONFIG_KERNEL_CGROUP_HUGETLB=y
CONFIG_KERNEL_CGROUP_PERF=y
CONFIG_PACKAGE_dnsmasq_full_auth=y
CONFIG_PACKAGE_dnsmasq_full_conntrack=y
CONFIG_PACKAGE_dnsmasq_full_dhcp=y
CONFIG_PACKAGE_dnsmasq_full_dhcpv6=y
CONFIG_PACKAGE_dnsmasq_full_dnssec=y
CONFIG_PACKAGE_dnsmasq_full_ipset=y
CONFIG_PACKAGE_dnsmasq_full_nftset=y
CONFIG_PACKAGE_dnsmasq_full_noid=y
CONFIG_PACKAGE_dnsmasq_full_tftp=y
CONFIG_SAMBA4_SERVER_AVAHI=y
CONFIG_SAMBA4_SERVER_NETBIOS=y
CONFIG_SAMBA4_SERVER_VFS=y
CONFIG_SAMBA4_SERVER_WSDD2=y
CONFIG_PACKAGE_luci-app-argon-config=y
CONFIG_PACKAGE_luci-app-cifs-mount=y
CONFIG_PACKAGE_luci-app-cpufreq=y
CONFIG_PACKAGE_luci-app-ddns=y
CONFIG_PACKAGE_luci-app-ddnsto=y
CONFIG_PACKAGE_luci-app-diskman=y
CONFIG_PACKAGE_luci-app-dockerman=y
CONFIG_PACKAGE_luci-app-fan=y
CONFIG_PACKAGE_luci-app-filetransfer=y
CONFIG_PACKAGE_luci-app-firewall=y
CONFIG_PACKAGE_luci-app-linkease=y
CONFIG_PACKAGE_luci-app-mergerfs=y
CONFIG_PACKAGE_luci-app-nfs=y
CONFIG_PACKAGE_luci-app-oaf=y
CONFIG_PACKAGE_luci-app-ota=y
CONFIG_PACKAGE_luci-app-package-manager=y
CONFIG_PACKAGE_luci-app-quickstart=y
CONFIG_PACKAGE_luci-app-samba4=y
CONFIG_PACKAGE_luci-app-store=y
CONFIG_PACKAGE_luci-app-ttyd=y
CONFIG_PACKAGE_luci-app-unishare=y
CONFIG_PACKAGE_luci-app-upnp=y
CONFIG_PACKAGE_luci-app-wol=y
CONFIG_PACKAGE_quickstart=y
CONFIG_PACKAGE_luci-compat=y
CONFIG_PACKAGE_luci-lib-fs=y
CONFIG_PACKAGE_luci-lib-ipkg=y
CONFIG_PACKAGE_luci-lib-mac-vendor=y
CONFIG_PACKAGE_luci-lib-linkeasefile=y
CONFIG_PACKAGE_docker=y
CONFIG_PACKAGE_dockerd=y
CONFIG_PACKAGE_docker-compose=y
CONFIG_PACKAGE_containerd=y
CONFIG_PACKAGE_runc=y
CONFIG_PACKAGE_kmod-veth=y
CONFIG_PACKAGE_kmod-br-netfilter=y
CONFIG_PACKAGE_iptables-nft=y
CONFIG_PACKAGE_samba4-server=y
CONFIG_PACKAGE_nfs-kernel-server=y
CONFIG_PACKAGE_nfs-utils=y
CONFIG_PACKAGE_webdav2=y
CONFIG_PACKAGE_unishare=y
CONFIG_PACKAGE_linkease=y
CONFIG_PACKAGE_ddnsto=y
CONFIG_PACKAGE_coreutils-stat=y
CONFIG_PACKAGE_htop=y
CONFIG_PACKAGE_lsblk=y
CONFIG_PACKAGE_parted=y
CONFIG_PACKAGE_smartmontools=y
CONFIG_PACKAGE_smartd=y
CONFIG_PACKAGE_smartmontools-drivedb=y
CONFIG_PACKAGE_btrfs-progs=y
CONFIG_PACKAGE_kmod-usb-storage=y
CONFIG_PACKAGE_kmod-usb-storage-uas=y
CONFIG_PACKAGE_kmod-usb-storage-extras=y
CONFIG_PACKAGE_usbutils=y
CONFIG_PACKAGE_kmod-fs-btrfs=y
CONFIG_PACKAGE_kmod-fs-cifs=y
CONFIG_PACKAGE_kmod-fs-exfat=y
CONFIG_PACKAGE_kmod-fs-ntfs3=y
CONFIG_PACKAGE_kmod-fs-vfat=y
CONFIG_PACKAGE_kmod-nls-cp936=y
CONFIG_PACKAGE_ntfs3-mount=y
CONFIG_PACKAGE_kmod-fs-nfs=y
CONFIG_PACKAGE_kmod-fs-nfs-v3=y
CONFIG_PACKAGE_kmod-fs-nfs-v4=y
CONFIG_PACKAGE_kmod-fs-nfsd=y
CONFIG_PACKAGE_ddns-scripts=y
CONFIG_PACKAGE_ddns-scripts-services=y
CONFIG_PACKAGE_ddns-scripts-cloudflare=y
CONFIG_PACKAGE_ddns-scripts-dnspod=y
CONFIG_PACKAGE_ddns-scripts_aliyun=y
CONFIG_PACKAGE_miniupnpd-nftables=y
CONFIG_PACKAGE_appfilter=y
CONFIG_PACKAGE_kmod-oaf=y
CONFIG_PACKAGE_ttyd=y
CONFIG_PACKAGE_ip-full=y
CONFIG_PACKAGE_ethtool=y
CONFIG_PACKAGE_curl=y
CONFIG_PACKAGE_ca-certificates=y
CONFIG_PACKAGE_wget-ssl=y
CONFIG_PACKAGE_fwtool=y
CONFIG_PACKAGE_partx-utils=y
CONFIG_PACKAGE_luci-proto-wireguard=y
CONFIG_PACKAGE_kmod-wireguard=y
CONFIG_PACKAGE_wireguard-tools=y
CONFIG_PACKAGE_dnsmasq-full=y
CONFIG_PACKAGE_luci-app-diskman_INCLUDE_btrfs_progs=y
CONFIG_PACKAGE_luci-app-diskman_INCLUDE_lsblk=y
CONFIG_PACKAGE_luci-i18n-argon-config-zh-cn=y
CONFIG_PACKAGE_luci-i18n-cifs-mount-zh-cn=y
CONFIG_PACKAGE_luci-i18n-cpufreq-zh-cn=y
CONFIG_PACKAGE_luci-i18n-ddns-zh-cn=y
CONFIG_PACKAGE_luci-i18n-ddnsto-zh-cn=y
CONFIG_PACKAGE_luci-i18n-diskman-zh-cn=y
CONFIG_PACKAGE_luci-i18n-dockerman-zh-cn=y
CONFIG_PACKAGE_luci-i18n-fan-zh-cn=y
CONFIG_PACKAGE_luci-i18n-filetransfer-zh-cn=y
CONFIG_PACKAGE_luci-i18n-firewall-zh-cn=y
CONFIG_PACKAGE_luci-i18n-linkease-zh-cn=y
CONFIG_PACKAGE_luci-i18n-mergerfs-zh-cn=y
CONFIG_PACKAGE_luci-i18n-nfs-zh-cn=y
CONFIG_PACKAGE_luci-i18n-oaf-zh-cn=y
CONFIG_PACKAGE_luci-i18n-ota-zh-cn=y
CONFIG_PACKAGE_luci-i18n-package-manager-zh-cn=y
CONFIG_PACKAGE_luci-i18n-quickstart-zh-cn=y
CONFIG_PACKAGE_luci-i18n-samba4-zh-cn=y
CONFIG_PACKAGE_luci-i18n-ttyd-zh-cn=y
CONFIG_PACKAGE_luci-i18n-unishare-zh-cn=y
CONFIG_PACKAGE_luci-i18n-upnp-zh-cn=y
CONFIG_PACKAGE_luci-i18n-wol-zh-cn=y
CONFIG
make defconfig
grep -A24 -E '^[[:space:]]*(menu)?config PACKAGE_(luci-app-store|tar|xz|luci-lib-taskd)$' tmp/.config-package.in > "$diag/store-depends.txt" || true
cp .config "$diag/dot-config.txt"
# Verify the actual selection after dependency resolution and after packaging.
apps=(luci-app-argon-config luci-app-cifs-mount luci-app-cpufreq luci-app-ddns luci-app-ddnsto luci-app-diskman luci-app-dockerman luci-app-fan luci-app-filetransfer luci-app-firewall luci-app-linkease luci-app-mergerfs luci-app-nfs luci-app-oaf luci-app-ota luci-app-package-manager luci-app-quickstart luci-app-samba4 luci-app-store luci-app-ttyd luci-app-unishare luci-app-upnp luci-app-wol)
required=("${apps[@]}" quickstart luci-i18n-quickstart-zh-cn luci-i18n-ota-zh-cn docker dockerd docker-compose samba4-server ttyd luci-compat luci-lib-taskd curl ca-certificates)
printf '%s\n' "${apps[@]}" > "$diag/ala1-apps.txt"
for pkg in "${required[@]}"; do
    grep -Fxq "CONFIG_PACKAGE_$pkg=y" .config || { echo "::error::Missing after defconfig: $pkg"; exit 1; }
done
! grep -Eq '^CONFIG_PACKAGE_(luci-app-oled|lcdsimple)=y' .config || exit 1

./scripts/diffconfig.sh > "$diag/diffconfig.txt"
for item in TARGET_rockchip_armv8_DEVICE_linkfog_ala1=y TARGET_KERNEL_PARTSIZE=128 \
            TARGET_ROOTFS_PARTSIZE=512 TARGET_ROOTFS_SQUASHFS=y PACKAGE_kmod-r8169=y \
            PACKAGE_xz-utils=y PACKAGE_xz=y PACKAGE_tar=y PACKAGE_ala1-grow=y \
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
for pkg in "${required[@]}" ala1-grow istoreos-files kmod-r8169 kmod-nvme uhttpd uhttpd-mod-ubus luci-app-store luci-mod-network luci-mod-system; do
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
unsquashfs -cat "$root" lib/preinit/78_ala1_grow | cmp - files/lib/preinit/78_ala1_grow
unsquashfs -cat "$root" lib/preinit/80_mount_root | grep 'boot_hook_add preinit_main do_mount_root' >/dev/null
unsquashfs -cat "$root" sbin/ala1-grow > "$diag/ala1-grow.elf"
python3 - "$diag/ala1-grow.elf" <<'CHECK_GROW'
import sys,uuid,pathlib
elf=pathlib.Path(sys.argv[1]).read_bytes()
assert elf[:6]==b"\x7fELF\x02\x01" and elf[18:20]==b"\xb7\x00"
assert uuid.UUID(pathlib.Path("factory.uuid").read_text().strip()).bytes_le in elf
assert b"/dev/mmcblk1p3" in elf and b"linkfog,ala1" in elf
CHECK_GROW
for f in usr/sbin/quickstart etc/config/quickstart etc/init.d/quickstart \
         usr/lib/lua/luci/controller/quickstart.lua usr/lib/lua/luci/view/quickstart/home.htm \
         usr/lib/lua/luci/controller/store.lua usr/share/luci/menu.d/luci-app-quickstart.json \
         www/luci-static/quickstart/app.js www/luci-static/istore/index.js \
         usr/bin/docker usr/bin/dockerd usr/lib/lua/luci/controller/admin/luci-fan.lua \
         usr/lib/lua/luci/controller/admin/ota.lua bin/ota usr/bin/fwtool; do
    grep -Fxq "squashfs-root/$f" "$diag/root-files.txt" || { echo "::error::Missing $f"; exit 1; }
done
grep -Eq '^squashfs-root/etc/rc.d/S[0-9]+quickstart$' "$diag/root-files.txt"
if grep -Eq '^luci-app-oled |^lcdsimple ' "$diag/packages.manifest"; then exit 1; fi
unsquashfs -cat "$root" usr/share/ala1/build-id | cmp - "$diag/build-id"
unsquashfs -cat "$root" usr/libexec/ala1-ttyd-login | cmp - files/usr/libexec/ala1-ttyd-login
unsquashfs -cat "$root" etc/uci-defaults/99-ala1-kmods | cmp - files/etc/uci-defaults/99-ala1-kmods
unsquashfs -cat "$root" lib/upgrade/platform.sh | cmp - "$diag/platform.sh"
unsquashfs -cat "$root" lib/upgrade/ota.sh | cmp - "$diag/ota.sh"
unsquashfs -cat "$root" bin/ota | cmp - "$diag/ota"
unsquashfs -cat "$root" usr/sbin/quickstart > "$top/quickstart-check"
python3 - "$top/quickstart-check" <<'CHECK_QS'
import sys
with open(sys.argv[1],'rb') as f: h=f.read(20)
assert h[:6]==b"\x7fELF\x02\x01" and h[18:20]==b"\xb7\x00", "QuickStart must be AArch64"
CHECK_QS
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
name=istoreos-25.12-linkfog-ala1-emmc-gpt-squashfs-v9-overlay2g
img="$name.img"
python3 build-gpt.py "$img" "$ub" ala-boot-v3.ext4 "$root" | tee "$diag/layout.txt"
test "$(stat -c %s "$img")" -eq 1073741824
sgdisk -p "$img" | tee -a "$diag/layout.txt"
sgdisk -v "$img" | tee "$diag/gpt-check.txt"
grep -q 'No problems found' "$diag/gpt-check.txt"
mkdir "$top/firmware"
gzip -n -6 -c "$img" > "$top/firmware/$img.gz"
cd "$top/firmware"
gzip -t "$img.gz"
sha256sum "$img.gz" > SHA256SUMS
sha256sum "$top/ala1-src/$img" | sed "s|  .*/|  |" > SHA256SUMS-raw.txt
sha256sum -c SHA256SUMS
cp "$diag/layout.txt" "$diag/packages.manifest" "$diag/source.txt" "$diag/feeds.conf" .
printf '%s\n' 'Linkfog ALA1 eMMC only. 1 GiB factory image. Back up before whole-disk flashing.' \
    'Write the decompressed .img at offset zero. Do not interrupt first boot.' \
    'Before mounting overlay, ala1-grow relocates GPT and sets empty p3 to 2 GiB. Remaining space stays unallocated. OTA preserves the existing partition size.' > READ-ME-FIRST.txt
# Remember the upstream publication visible when this build was started.
cp "$diag/upstream-release.txt" .
# The separate OTA file carries OpenWrt's fwtool board metadata AFTER gzip.
# The plain factory gzip stays suitable for the Rockchip whole-disk writer.
fwtool="$top/ala1-src/staging_dir/host/bin/fwtool"
test -x "$fwtool"
mkdir ota
update="ala1-$build_id-sysupgrade.img.gz"
cp "$img.gz" "ota/$update"
release=$(unsquashfs -cat "$top/ala1-src/$root" etc/openwrt_release | sed -n "s/^DISTRIB_RELEASE='\([^']*\)'/\1/p")
[[ "$release" =~ ^25\.12([.][0-9]+)?([_-][a-zA-Z0-9.-]+)?$ ]] || { echo "Unexpected release: $release"; exit 1; }
jq -cn --arg rev "$candidate" --arg id "$build_id" --arg version "$release" \
    '{metadata_version:"1.1",compat_version:"1.0",supported_devices:["linkfog,ala1"],ala1_layout:"gpt-v1",ala1_build:$id,version:{dist:"iStoreOS",version:$version,revision:$rev,target:"rockchip/armv8",board:"linkfog_ala1"}}' > "$diag/metadata.json"
"$fwtool" -I "$diag/metadata.json" "ota/$update"
"$fwtool" -i "$diag/readback.json" "ota/$update"
cmp "$diag/metadata.json" "$diag/readback.json"
"$fwtool" -T -i /dev/null "ota/$update" | cmp - "$img.gz"
ota_sha=$(sha256sum "ota/$update" | cut -d' ' -f1)
printf '[ALA1-%s](%s)\nSHA256: %s\n' "$build_id" "$update" "$ota_sha" > ota/version.latest.v2
printf '%s\n' "$build_id" > ota/version.index.v2
cp "$diag/metadata.json" ota/
cp "$diag/ala1-apps.txt" .
printf '%s\n' 'The ota/ file is for linkfog,ala1 sysupgrade only. Keep settings and back up first. Never force an upgrade.' >> READ-ME-FIRST.txt
(cd ota && sha256sum "$update" metadata.json version.latest.v2 version.index.v2 > SHA256SUMS-ota && sha256sum -c SHA256SUMS-ota)
if [[ -n ${GITHUB_OUTPUT:-} ]]; then
    echo "candidate=$candidate" >> "$GITHUB_OUTPUT"
fi
echo "Verified image files: $top/firmware"
