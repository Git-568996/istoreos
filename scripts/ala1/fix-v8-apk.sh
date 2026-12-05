#!/bin/sh
# Linkfog ALA1 25.12.6 v8 only. Keep all other repositories and signature checks.
set -eu
test "$(cat /tmp/sysinfo/board_name)" = linkfog,ala1
test "$(cat /usr/share/ala1/build-id)" = 20261205135416
test "$(awk '/^P:kernel$/ {getline; print}' /lib/apk/db/installed)" = 'V:6.12.112~e98e8a1d74cd119504da9e7630a7ceb4-r1'
f=/etc/apk/repositories.d/distfeeds.list
test -f "$f" && test ! -L "$f" || exit 1
suffix='/releases/25.12.6/targets/rockchip/armv8/kmods/6.12.112-1-e98e8a1d74cd119504da9e7630a7ceb4/packages.adb'
url="https://mirrors.cloud.tencent.com/openwrt$suffix"
if ! grep -Fxq "$url" "$f"; then
    url="https://downloads.openwrt.org$suffix"
fi
if grep -Fxq "$url" "$f"; then
    test "$(grep -Fxc "$url" "$f")" = 1
    backup=$(mktemp -d /etc/ala1-apk-backup.XXXXXX)
    cp -p "$f" "$backup/distfeeds.list"
    cmp "$f" "$backup/distfeeds.list"
    echo "Backup: $backup/distfeeds.list"
    tmp=$(mktemp "$f.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    awk -v bad="$url" '$0==bad {print "# disabled-ala1-v8-404 " $0; next} {print}' "$f" > "$tmp"
    test "$(grep -c '^https://' "$tmp")" -ge 1
    sed 's/^# disabled-ala1-v8-404 //' "$tmp" | cmp - "$backup/distfeeds.list"
    chmod 0644 "$tmp"
    cmp "$f" "$backup/distfeeds.list"
    mv "$tmp" "$f"
    trap - EXIT
    echo 'Disabled one missing v8 kmod index.'
else
    grep -Fq "# disabled-ala1-v8-404 " "$f" || { echo 'No known v8 feed found. No files changed.'; exit 1; }
    echo 'Already disabled. No files changed.'
fi
sha256sum "$f"
apk update 2>&1

