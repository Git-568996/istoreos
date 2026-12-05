"""Exercise ALA1 OTA version and partition guards in a temporary Linux directory."""
from pathlib import Path
import tempfile, subprocess, sys, os

src = Path(__file__).with_name("build-ala1.sh").read_text()
with tempfile.TemporaryDirectory() as tmp:
    os.chdir(tmp)
    for dest, label in [("ala1-check.sh","OTA_CHECK"), ("ala1-guard.sh","OTA_GUARD"), ("patch-ota.py","OTA_PATCH")]:
        Path(dest).write_text(src.split("<<'" + label + "'\n")[1].split("\n" + label + "\n")[0] + "\n")
    for name in ["package/diy/luci-app-ota/root/bin/ota", "package/diy/luci-app-ota/luasrc/controller/admin/ota.lua",
                 "package/diy/luci-app-ota/luasrc/view/admin_system/ota.htm",
                 "target/linux/rockchip/armv8/base-files/lib/upgrade/platform.sh",
                 "target/linux/rockchip/armv8/base-files/lib/upgrade/ota.sh"]:
        path = Path(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes((Path(sys.argv[1]) / name).read_bytes())
    subprocess.run([sys.executable, "patch-ota.py"], check=True)
    platform = Path("target/linux/rockchip/armv8/base-files/lib/upgrade/platform.sh").read_text()
    client = Path("package/diy/luci-app-ota/root/bin/ota").read_text()
    for script in [platform, client]:
        subprocess.run(["sh","-n"], input=script, text=True, check=True)
    script = (platform + Path("ala1-check.sh").read_text()).replace("/tmp/", "./tmp/").replace("/sys/block/", "./sys/")
    script = script.replace("/usr/share/ala1/build-id", "./current").replace("/var/run/ota/", "./state/")
    script = script.replace("/dev/$partdev", "./disk/$partdev").replace("[ -b ", "[ -f ")
    assert 'of="/dev/' not in script
    Path("test.sh").write_text(script + r'''
set -e
mkdir -p tmp/sysinfo sys/mmcblk1/{device,queue,mmcblk1p{1,2,3}} disk state
touch disk/mmcblk1p{1,2,3}
echo linkfog,ala1 > tmp/sysinfo/board_name
echo MMC > sys/mmcblk1/device/type
echo 512 > sys/mmcblk1/queue/logical_block_size
echo '1 65536 262144
2 327680 1048576
3 1376256 718848' > layout
while read -r n start size; do
  echo "$start" > sys/mmcblk1/mmcblk1p$n/start
  echo "$size" > sys/mmcblk1/mmcblk1p$n/size
done < layout
echo 59693056 > sys/mmcblk1/mmcblk1p3/size
export_bootdevice() { return 0; }
export_partdevice() { if [ "$2" = 0 ]; then printf -v "$1" mmcblk1; else printf -v "$1" 'mmcblk1p%s' "$2"; fi; }
fwtool() { echo '{"ala1_layout":"gpt-v1","supported_devices":["linkfog,ala1"]}' > tmp/ala1.meta; }
get_image() { echo test; }
part_magic_efi() { return 0; }
get_partitions() { cp layout tmp/partmap.ala1check; }
v() { :; }
sync() { :; }
dd() { cat >/dev/null; case "$1" in of=./disk/*) echo "$*" >> writes ;; esac; }
reject() { if "$@"; then echo "unexpected success: $*"; exit 1; fi; }
SAVE_CONFIG=1 SAVE_PARTITIONS=1
platform_check_image image
SAVE_CONFIG=0 reject platform_check_image image
SAVE_PARTITIONS=0 reject platform_check_image image
echo linkfog,ala2 > tmp/sysinfo/board_name
reject platform_check_image image
echo linkfog,ala1 > tmp/sysinfo/board_name
reject platform_do_upgrade image
UPGRADE_BACKUP=backup.tgz
echo 327681 > sys/mmcblk1/mmcblk1p2/start
reject platform_do_upgrade image
echo 327680 > sys/mmcblk1/mmcblk1p2/start
cp layout good
echo '4 2000000 200' >> layout
reject platform_do_upgrade image
cp good layout
test ! -e writes
platform_do_upgrade image
test "$(wc -l < writes)" = 2
grep -Fx 'of=./disk/mmcblk1p1 ibs=512 obs=1M skip=65536 count=262144 conv=fsync' writes
grep -Fx 'of=./disk/mmcblk1p2 ibs=512 obs=1M skip=327680 count=1048576 conv=fsync' writes
echo 'PASS: wrong board, missing backup and invalid layouts rejected. Only p1/p2 selected.'
fcurl() { cp index state/ala1.index; }
id=20261205000102
hash=$(printf test | sha256sum | cut -d' ' -f1)
printf '[ALA1-%s](ala1-%s-sysupgrade.img.gz)\nSHA256: %s\n' "$id" "$id" "$hash" > index
echo 20261205000101 > current
prepare_check
cmp index state/ota.latest
echo "$id" > current
reject prepare_check
test ! -e state/ota.latest
echo 20261206000000 > current
reject prepare_check
echo 20261205000101 > current
sed -i 's/ala1-/other-/' index
reject prepare_check
sed -i 's/other-/ala1-/;s/SHA256: .*/SHA256: bogus/' index
reject prepare_check
test ! -e state/ota.latest
echo 'PASS: newer version accepted. Equal, older, wrong filename and malformed checksum rejected.'
''')
    subprocess.run(["bash","test.sh"], check=True)

