#!/usr/bin/env bash

# Strict mode from the very first line so failures in the setup section
# (apt, CMake download/install) stop the build instead of being ignored.
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# Variable(s)
NAME="Æ3"
CMAKE_VERSION="4.5.1"
LLVM_REF="${LLVM_REF:-main}"

# Function to show an informational message
function msg() {
    echo -e "\e[1;32m$*\e[0m"
}

# Install dependencies
msg "Installing dependencies..."
sudo env DEBIAN_FRONTEND=noninteractive apt-get update

# Major version of the installed libstdc++ runtime (e.g. 14 on Ubuntu 24.04)
libstdcxx_major="$(dpkg-query -W -f='${Version}' libstdc++6 | sed -E 's/^([0-9]+:)?([0-9]+)\..*/\2/')"

sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y \
    bc \
    binutils-dev \
    bison \
    build-essential \
    ca-certificates \
    ccache \
    clang \
    cmake \
    curl \
    file \
    flex \
    git \
    libelf-dev \
    libssl-dev \
    "libstdc++-${libstdcxx_major}-dev" \
    lld \
    make \
    ninja-build \
    patchelf \
    pkg-config \
    python3-dev \
    texinfo \
    u-boot-tools \
    wget \
    xz-utils \
    zlib1g-dev

# Install a newer CMake non-interactively. (--exclude-subdir already switches the
# installer to non-interactive mode; --skip-license just makes acceptance explicit.)
msg "Installing CMake ${CMAKE_VERSION}..."
cmake_installer="cmake-${CMAKE_VERSION}-linux-x86_64.sh"
wget -q -O "/tmp/${cmake_installer}" \
    "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/${cmake_installer}"
sudo sh "/tmp/${cmake_installer}" --prefix=/usr/local --exclude-subdir --skip-license
rm -f "/tmp/${cmake_installer}"
hash -r
# sed (not head) so cmake is never killed by SIGPIPE under pipefail
cmake --version | sed -n '1p'

# Force kernel-*-slim to pick the first target in --targets (AArch64) instead of X86
python3 - <<'PY'
import pathlib, re

for path in (pathlib.Path("tc_build/llvm.py"), pathlib.Path("build-llvm.py")):
    if not path.is_file():
        continue
    text = path.read_text(encoding="utf-8")
    if "-slim" in text and "host_target in" in text:
        new_text, count = re.subn(r"(\bhost_target\s+in\b)", r"False and \1", text)
        if count:
            path.write_text(new_text, encoding="utf-8")
            print(f"Patched {path} ({count} match) to prioritize first --targets entry for -slim")
PY

# Build LLVM
msg "Building LLVM for $NAME..."
./build-llvm.py \
    --vendor-string "$NAME" \
    --defines "LLVM_PARALLEL_COMPILE_JOBS=$(nproc)" "LLVM_PARALLEL_LINK_JOBS=1" "CMAKE_C_FLAGS=-O3" "CMAKE_CXX_FLAGS=-O3" \
    --ref "$LLVM_REF" \
    --shallow-clone \
    --lto thin \
    --pgo kernel-defconfig-slim \
    --targets AArch64 ARM X86 \
    --build-targets distribution \
    --install-targets distribution \
    --quiet-cmake \
    --install-folder "$PWD/install" 2>&1 | tee build.log
# NOTE: --projects was removed on purpose. "clang;lld;compiler-rt;polly" are
# already the script's defaults, and the option expects space-separated values.

# Build binutils
msg "Building binutils for $NAME..."
./build-binutils.py --targets aarch64 arm --install-folder "$PWD/install"

# Remove unused products
msg "Removing unused products..."
rm -fr install/include
rm -f install/lib/*.a install/lib/*.la

# Strip remaining products
# (file -b output is captured, not piped into grep -q, so pipefail/SIGPIPE
# cannot cause a file to be silently skipped.)
msg "Stripping remaining products..."
while IFS= read -r -d '' f; do
    if [[ "$(file -b "$f")" == *"not stripped"* ]]; then
        strip -s "$f"
    fi
done < <(find install -type f -print0)

# Set executable rpaths so setting LD_LIBRARY_PATH isn't necessary.
# '$ORIGIN' MUST be single-quoted: in double quotes bash expands it to an empty
# variable and the rpath silently becomes "/../lib".
msg "Setting library load paths for portability..."
while IFS= read -r -d '' bin; do
    if [[ "$(file -b "$bin")" =~ ELF.*interpreter ]]; then
        echo "$bin"
        # shellcheck disable=SC2016  # literal $ORIGIN is intended, not a shell expansion
        patchelf --set-rpath '$ORIGIN/../lib' "$bin"
    fi
done < <(find install -mindepth 2 -maxdepth 3 -type f -print0)
