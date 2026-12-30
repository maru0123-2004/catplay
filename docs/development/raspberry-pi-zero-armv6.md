# Raspberry Pi Zero (first generation) ARMv6 build

This guide targets the first-generation Raspberry Pi Zero with an ARM1176JZF-S
CPU, 512 MiB RAM, VFPv2 and the 32-bit Linux hard-float ABI.

The supported Rust target is `arm-unknown-linux-gnueabihf`. Rust's target
specification identifies it as ARMv6 Linux, `eabihf`, hard-float, with
`+strict-align,+v6,+vfp2`. Do not substitute
`armv7-unknown-linux-gnueabihf` or the existing ARMv7 musl Docker build. Debian's
generic `armhf` userland is also commonly built for ARMv7 and is not a suitable
Pi Zero sysroot.

## Build host requirements

Install the Rust toolchain and target, the GNU ARM hard-float cross compiler,
binutils, `pkg-config`, `file`, and the normal C build tools. The Rust target
can be added with:

```sh
rustup target add arm-unknown-linux-gnueabihf
```

The GNU compiler is invoked through `scripts/armv6-gcc` and
`scripts/armv6-g++`. Both wrappers force `-mcpu=arm1176jzf-s -mfpu=vfp
-mfloat-abi=hard -marm` and use the selected sysroot. This keeps C dependencies
on the same CPU and ABI baseline as the Rust target.

The host GCC driver may be newer than GCC 12, but its bundled `libgcc.a` must
not be used blindly. Some generic `arm-linux-gnueabihf` cross packages ship an
ARMv7 libgcc even when `-mcpu=arm1176jzf-s` is passed. The wrappers explicitly
select the Raspbian GCC 12 runtime from
`/usr/lib/gcc/arm-linux-gnueabihf/12` in the sysroot. The build script checks
the archive's ARMv6, VFPv2 and hard-float attributes before compiling.

Rust is compiled for `arm1176jzf-s` in ARM state. The target CPU supports
Thumb-1, but Thumb mode and Thumb-2 are not enabled for the CatPlay build.
The object-level probe used during validation emitted ARM-state instructions
and recorded ARMv6, VFPv2, and hard-float attributes.

## Create a target sysroot

Use a 32-bit Raspberry Pi OS image that supports the first-generation Pi Zero.
The root filesystem must be the ARMv6 hard-float variant. Install C development
headers on the Pi if needed:

```sh
sudo apt-get update
sudo apt-get install libc6-dev libgcc-12-dev
```

Copy `scripts/export-pi-zero-sysroot.sh` to the Pi and run it there:

```sh
chmod +x export-pi-zero-sysroot.sh
./export-pi-zero-sysroot.sh pi-zero-armv6hf-sysroot.tar.gz
```

Transfer the archive to the build host and extract it to a dedicated directory:

```sh
mkdir -p .cache/pi-zero-sysroot
tar -xzf pi-zero-armv6hf-sysroot.tar.gz -C .cache/pi-zero-sysroot
```

Keep the sysroot associated with the Pi OS release deployed to the board. Do
not mix it with a generic ARMv7 `armhf` sysroot.

## Cross-compile

Install the cross compiler and binutils for the `arm-linux-gnueabihf` GNU
triple. Then build from the repository root:

```sh
PI_ZERO_SYSROOT="$PWD/.cache/pi-zero-sysroot" ./scripts/build-pi-zero.sh
```

The script validates the sysroot libc and GCC runtime as ELF32 ARM EABI5 with
ARMv6, VFPv2 and VFP-register argument passing. It runs a target `cargo check` and a locked
release build of the existing `catplay_c2a` binary, keeping the package's
default features including its allocator and UI configuration.

The executable is written to:

```text
build/catplay-c2a-pi-zero
```

The current workspace package is `catplay_c2a`, so the Cargo binary name is
`catplay_c2a`. The historical `build/catplay-c2a-host` path is not present in
this source tree.

## Native dependencies

The active C2A dependency graph uses D-Bus (`dbus`, `dbus-tokio`, and
`dbus-crossroads`), libusb (`rusb` and `libusb1-sys`), and the default
`tikv-jemallocator` implementation. D-Bus and libusb are configured to compile
their bundled C sources. The jemalloc and vendored-library build scripts use
the `cc` crate, which receives the ARM1176 compiler and CPU flags from the
build script. pkg-config is restricted to the target sysroot so a host x86_64
library can never be selected accidentally.

OpenSSL is an optional `catplay_hap` feature and is not enabled by the C2A
binary's default dependency graph. The default AAC/Opus backends are the
project's Rust crates. `opus2` and `fdk-aac` are optional C backends and are not
enabled by the default C2A feature set. Do not install or link these optional
libraries unless the feature selection is deliberately changed and retested.

At runtime the software still expects the Linux facilities it uses, including
BlueZ over the system D-Bus, Bluetooth HCI sockets, USB device access, network
sockets, and the configured MFi I2C device. A statically built native support
library does not provide the corresponding system daemon or kernel interface.
The generated C2A executable's dynamic dependencies are limited to
`libgcc_s.so.1`, `libc.so.6`, and the ELF interpreter `ld-linux-armhf.so.3`.
The D-Bus, libusb and jemalloc components are linked into the executable.

## Deploy and run

Copy the binary and its configuration to the Pi Zero. The target must have a
matching 32-bit Raspberry Pi OS userspace and the required runtime services
and device permissions. Check the dynamic loader and shared-library
requirements before starting it:

```sh
file ./catplay-c2a-pi-zero
readelf -h ./catplay-c2a-pi-zero
readelf -A ./catplay-c2a-pi-zero
readelf -d ./catplay-c2a-pi-zero
ldd ./catplay-c2a-pi-zero
```

The application reads `./c2a.toml` from the current working directory, or
falls back to `/etc/catplay/catplay.conf`. Place the existing deployment
configuration at one of those paths, then start it from the directory that
contains `c2a.toml`:

```sh
./catplay-c2a-pi-zero
```

The MFi configuration remains part of the application. Set the I2C bus and
device address in the existing `[mfi.i2c]` configuration and grant the
running user access to the corresponding `/dev/i2c-N` node.

The build script also runs `scripts/verify-pi-zero-binary.sh`. It checks the
ELF class, ARM EABI5, ARMv6/VFPv2/hard-float attributes, dynamic interpreter,
and scans disassembly for NEON and selected ARMv7/ARMv6T2-only instruction
patterns. Review the ELF metadata and disassembly when changing compiler
versions or native build dependencies.

For MFi I2C operation, keep the existing `MfiManager` configuration and ensure
the configured `/dev/i2c-N` device is accessible. The current source contains
the I2C `MfiDeviceI2C` backend. No separate authentication daemon is introduced
by this build work.

## Verification still required on hardware

Cross-compilation and ELF inspection do not prove that the executable starts
or that peripherals work on the board. On the Pi Zero, verify:

- the executable starts and loads all required shared libraries
- CPU is reported as ARM1176JZF-S and the userspace is 32-bit hard-float
- memory use is acceptable with 512 MiB RAM
- Wi-Fi interface discovery and Bluetooth controller discovery
- Bluetooth HCI and BlueZ system-D-Bus operations
- USB host/device-controller visibility and permissions
- I2C bus 1 and MFi coprocessor at address `0x10`
- MFi certificate read and challenge-response signature verification
- USB UDC and ConfigFS prerequisites reported by the application

The MFi 3.0 hardware observations recorded by the project owner are not
repeated by a cross-build. Confirm those observations again with the resulting
binary on the target board.

## Current implementation boundaries

This build target does not add a new `catplay-pi-zero` diagnostic program,
split `MfiManager` into a daemon, configure Wi-Fi AP services, create systemd
units, or change the CarPlay session state machines. The existing project has
no `catplay-pi-zero` path in the checked-out upstream revision. Additions in
those areas require a separate implementation task after ARMv6 execution is
verified.
