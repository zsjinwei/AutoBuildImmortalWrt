#!/usr/bin/env bash
# Run as root inside a Linux container; no network or QEMU installation needed.
set -euo pipefail
[[ $(id -u) == 0 ]] || { echo 'Run this test as root in a Linux container.' >&2; exit 1; }
repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
runner_uid=$(id -u nobody)
runner_gid=$(id -g nobody)
work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT
chmod 755 "$work_dir"

for version in 24.10 25.12; do
    workflow="$repo_dir/.github/workflows/build-x86-64-$version.x.yml"
    # Extract the actual repair command, requiring it before conversion.
    repair=$(awk '
        /name: Create and verify ESXi and PVE disks/ { active=1; next }
        active && /bash shell\/convert-vm-images/ { exit }
        active && /sudo chown/ { sub(/^[[:space:]]+/, ""); print }
    ' "$workflow")
    [[ -n "$repair" ]] || { echo "FAIL: $version does not restore ownership before conversion" >&2; exit 1; }
    mkdir -p "$work_dir/$version/bin/targets/x86/64"
    cd -- "$work_dir/$version"
    image_dir=bin/targets/x86/64
    touch "$image_dir/firmware.img.gz"
    if runuser -u nobody -- touch "$image_dir/pve.qcow2" 2>/dev/null; then
        echo 'FAIL: root-owned output did not reproduce the permission failure' >&2
        exit 1
    fi

    # Substitute the simulated runner IDs; this test process already has root.
    repair=${repair/'$(id -u)'/$runner_uid}
    repair=${repair/'$(id -g)'/$runner_gid}
    repair=${repair/sudo /}
    bash -c "$repair"
    [[ $(stat -c %u "$image_dir/firmware.img.gz") == "$runner_uid" ]]
    runuser -u nobody -- bash -c '
        set -e
        tmp=$(mktemp -d)
        trap '\''rm -rf -- "$tmp"'\'' EXIT
        touch "$tmp/pve.qcow2" "$tmp/esxi.vmdk"
        mv "$tmp/pve.qcow2" "$tmp/esxi.vmdk" bin/targets/x86/64/
        cd bin/targets/x86/64
        sha256sum firmware.img.gz pve.qcow2 esxi.vmdk > vm-images.sha256
        sha256sum -c vm-images.sha256
    '
    echo "PASS: $version runner can publish VM disks and checksums after root build"
done
