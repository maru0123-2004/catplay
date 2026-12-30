#!/bin/sh
set -eu

if [ "$#" -ne 1 ]; then
    echo "Usage: $0 <ARMv6-hard-float-binary>" >&2
    exit 2
fi

binary=$1
if [ ! -f "$binary" ]; then
    echo "Binary not found: $binary" >&2
    exit 1
fi

readelf_bin=${ARM_LINUX_GNUEABIHF_READELF:-arm-linux-gnueabihf-readelf}
objdump_bin=${ARM_LINUX_GNUEABIHF_OBJDUMP:-arm-linux-gnueabihf-objdump}
for tool in "$readelf_bin" "$objdump_bin" file; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "Missing inspection tool: $tool" >&2
        exit 1
    fi
done

header=$("$readelf_bin" -h "$binary")
attributes=$("$readelf_bin" -A "$binary")
program_headers=$("$readelf_bin" -l "$binary")

printf '%s\n' "$header" | grep -q 'ELF32' || {
    echo "Expected ELF32 output." >&2
    exit 1
}
printf '%s\n' "$header" | grep -q 'ARM' || {
    echo "Expected an ARM executable." >&2
    exit 1
}
printf '%s\n' "$header" | grep -q 'Version5 EABI' || {
    echo "Expected ARM EABI5." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -qi 'Tag_CPU_arch: v6' || {
    echo "ELF attributes do not identify ARMv6." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -qi 'Tag_FP_arch: VFPv2' || {
    echo "ELF attributes do not identify VFPv2." >&2
    exit 1
}
printf '%s\n' "$attributes" | grep -qi 'Tag_ABI_VFP_args: VFP registers' || {
    echo "ELF attributes do not identify the hard-float ABI." >&2
    exit 1
}
printf '%s\n' "$program_headers" | grep -q '/lib/ld-linux-armhf.so.3' || {
    echo "Expected the Raspberry Pi OS hard-float ELF interpreter." >&2
    exit 1
}

disassembly=$("$objdump_bin" -d "$binary")
if printf '%s\n' "$disassembly" | grep -Eiq '[[:space:]](vld[1-4]|vst[1-4])([.[:space:]]|$)|[[:space:]]v(add|sub|mul|and|orr|eor|zip|uzp|trn|rev|dup|tbl|tbx)\.(i|u|p)[0-9]'; then
    echo "Detected an ARM NEON instruction pattern in the executable." >&2
    exit 1
fi
if printf '%s\n' "$disassembly" | grep -Eiq '[[:space:]](udiv|sdiv|movw|movt)[[:space:]]'; then
    echo "Detected an instruction outside the ARM1176 ARM-state baseline." >&2
    exit 1
fi

echo '=== file ==='
file "$binary"
echo '=== ELF header ==='
printf '%s\n' "$header"
echo '=== ARM attributes ==='
printf '%s\n' "$attributes"
echo '=== dynamic dependencies ==='
"$readelf_bin" -d "$binary" || true
echo '=== CPU instruction check ==='
echo 'No detected NEON, ARM integer-divide, or ARMv6T2 MOVW/MOVT patterns.'
