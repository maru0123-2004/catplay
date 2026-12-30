#!/bin/sh
set -eu

script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
repo_root=$(CDPATH= cd -- "$script_dir/.." && pwd)
target=arm-unknown-linux-gnueabihf

: "${PI_ZERO_SYSROOT:?Set PI_ZERO_SYSROOT to the extracted Raspberry Pi OS ARMv6 hard-float sysroot}"
sysroot=$(CDPATH= cd -- "$PI_ZERO_SYSROOT" && pwd)

if [ ! -f "$sysroot/lib/ld-linux-armhf.so.3" ] && [ ! -f "$sysroot/lib/arm-linux-gnueabihf/ld-linux-armhf.so.3" ]; then
    echo "Missing ARM hard-float dynamic loader in sysroot: $sysroot" >&2
    exit 1
fi

libc=$(find "$sysroot/lib" "$sysroot/usr/lib" -name 'libc.so.6' -type f -o -name 'libc.so.6' -type l 2>/dev/null | head -n 1)
if [ -z "$libc" ]; then
    echo "Could not find libc.so.6 under $sysroot" >&2
    exit 1
fi

readelf_bin=${ARM_LINUX_GNUEABIHF_READELF:-arm-linux-gnueabihf-readelf}
if ! command -v "$readelf_bin" >/dev/null 2>&1; then
    echo "Missing $readelf_bin. Install the ARM cross-binutils package." >&2
    exit 1
fi

header=$($readelf_bin -h "$libc")
attributes=$($readelf_bin -A "$libc" || true)
printf '%s\n' "$header" | grep -q 'ELF32' || {
    echo "Sysroot libc is not ELF32." >&2
    exit 1
}
printf '%s\n' "$header" | grep -q 'ARM' || {
    echo "Sysroot libc is not ARM." >&2
    exit 1
}
printf '%s\n' "$header" | grep -q 'Version5 EABI' || {
    echo "Sysroot libc does not report ARM EABI5." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -i 'Tag_CPU_arch: v6' >/dev/null || {
    echo "Sysroot libc does not advertise ARMv6. Do not use an ARMv7 Debian armhf sysroot." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -i 'Tag_FP_arch: VFPv2' >/dev/null || {
    echo "Sysroot libc does not advertise VFPv2." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -i 'Tag_ABI_VFP_args: VFP registers' >/dev/null || {
    echo "Sysroot libc does not advertise the hard-float VFP argument ABI." >&2
    exit 1
}

runtime_root="$sysroot/usr/lib/gcc/arm-linux-gnueabihf"
runtime_dir=${PI_ZERO_GCC_RUNTIME_DIR:-}
if [ -z "$runtime_dir" ]; then
    runtime_archive=$(find "$runtime_root" -mindepth 2 -maxdepth 2 -type f -name libgcc.a 2>/dev/null | sort -V | tail -n 1)
    runtime_dir=$(dirname "$runtime_archive")
fi
if [ ! -f "$runtime_dir/libgcc.a" ] || [ ! -f "$runtime_dir/crtbegin.o" ]; then
    echo "Missing Raspbian ARMv6 GCC runtime. Install libgcc-12-dev on the Pi before exporting the sysroot." >&2
    exit 1
fi
runtime_attributes=$($readelf_bin -A "$runtime_dir/libgcc.a")
printf '%s\n' "$runtime_attributes" | grep -i 'Tag_CPU_arch: v6' >/dev/null || {
    echo "Sysroot libgcc is not ARMv6. Refusing to use an ARMv7 GCC runtime." >&2
    exit 1
}
printf '%s\n' "$runtime_attributes" | grep -i 'Tag_FP_arch: VFPv2' >/dev/null || {
    echo "Sysroot libgcc is not built for VFPv2." >&2
    exit 1
}
printf '%s\n' "$runtime_attributes" | grep -i 'Tag_ABI_VFP_args: VFP registers' >/dev/null || {
    echo "Sysroot libgcc does not use the hard-float ABI." >&2
    exit 1
}

cc="$script_dir/armv6-gcc"
cxx="$script_dir/armv6-g++"
export PI_ZERO_SYSROOT="$sysroot"
export PI_ZERO_GCC_RUNTIME_DIR="$runtime_dir"
export PI_ZERO_GCC_EXEC_PREFIX="${PI_ZERO_GCC_EXEC_PREFIX:-${GCC_EXEC_PREFIX:-}}"
export CARGO_TARGET_ARM_UNKNOWN_LINUX_GNUEABIHF_LINKER="$cc"
export CARGO_TARGET_ARM_UNKNOWN_LINUX_GNUEABIHF_AR="${ARM_LINUX_GNUEABIHF_AR:-arm-linux-gnueabihf-ar}"
export CARGO_TARGET_ARM_UNKNOWN_LINUX_GNUEABIHF_RANLIB="${ARM_LINUX_GNUEABIHF_RANLIB:-arm-linux-gnueabihf-ranlib}"
export CC_arm_unknown_linux_gnueabihf="$cc"
export CXX_arm_unknown_linux_gnueabihf="$cxx"
export AR_arm_unknown_linux_gnueabihf="$CARGO_TARGET_ARM_UNKNOWN_LINUX_GNUEABIHF_AR"
export RANLIB_arm_unknown_linux_gnueabihf="$CARGO_TARGET_ARM_UNKNOWN_LINUX_GNUEABIHF_RANLIB"
target_cflags="-O2 -fPIC -mcpu=arm1176jzf-s -mfpu=vfp -mfloat-abi=hard -marm"
export CFLAGS_arm_unknown_linux_gnueabihf="$target_cflags"
export CXXFLAGS_arm_unknown_linux_gnueabihf="$target_cflags"

# Only search target sysroot metadata. This prevents host x86_64 .pc files
# from accidentally feeding linker/include flags into an ARM build.
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_SYSROOT_DIR="$sysroot"
export PKG_CONFIG_LIBDIR="$sysroot/usr/lib/arm-linux-gnueabihf/pkgconfig:$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig"
export PKG_CONFIG_PATH=

cd "$repo_root"
echo "Building CatPlay for $target with sysroot $sysroot"
echo "ARMv6 GCC runtime: $runtime_dir"
echo "C compiler flags: $target_cflags"

cargo check --locked --target "$target" -p catplay_c2a
cargo build --locked --release --target "$target" -p catplay_c2a --bin catplay_c2a

mkdir -p "$repo_root/build"
install -m 0755 "$repo_root/target/$target/release/catplay_c2a" "$repo_root/build/catplay-c2a-pi-zero"
sha256sum "$repo_root/build/catplay-c2a-pi-zero" > "$repo_root/build/catplay-c2a-pi-zero.sha256"

file "$repo_root/build/catplay-c2a-pi-zero"
"$script_dir/verify-pi-zero-binary.sh" "$repo_root/build/catplay-c2a-pi-zero"
echo "Built $repo_root/build/catplay-c2a-pi-zero"
