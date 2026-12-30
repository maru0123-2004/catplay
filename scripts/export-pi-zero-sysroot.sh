#!/bin/sh
set -eu

# Run on Raspberry Pi OS 32-bit on the Raspberry Pi Zero itself.
# libc6-dev supplies the linker scripts and startup objects needed by a
# cross-linker. libgcc-12-dev supplies Raspbian's ARMv6 GCC runtime objects.

if [ "$(getconf LONG_BIT)" != 32 ]; then
    echo "This sysroot export must run in a 32-bit Raspberry Pi OS userspace." >&2
    exit 1
fi

machine=$(uname -m)
case "$machine" in
    armv6l|armv7l) ;;
    *) echo "Unexpected ARM machine: $machine" >&2; exit 1 ;;
esac

for package in libc6-dev libgcc-12-dev; do
    if ! dpkg-query -W -f='${Status}' "$package" 2>/dev/null | grep -q 'install ok installed'; then
        echo "Install the target C development files first: sudo apt-get install libc6-dev libgcc-12-dev" >&2
        exit 1
    fi
done

if [ ! -f /usr/lib/gcc/arm-linux-gnueabihf/12/libgcc.a ]; then
    echo "Missing Raspbian GCC 12 ARM runtime. This script expects Raspberry Pi OS Bookworm 32-bit." >&2
    exit 1
fi

output=${1:-pi-zero-armv6hf-sysroot.tar.gz}
output_dir=$(CDPATH= cd -- "$(dirname -- "$output")" && pwd)
output_path="$output_dir/$(basename -- "$output")"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT HUP INT TERM

sudo tar --numeric-owner --xattrs --acls -czf "$tmp" -C / \
    lib \
    usr/include \
    usr/lib/arm-linux-gnueabihf \
    usr/lib/gcc/arm-linux-gnueabihf/12

mv "$tmp" "$output_path"
sha256sum "$output_path"
echo "Created $output_path"
