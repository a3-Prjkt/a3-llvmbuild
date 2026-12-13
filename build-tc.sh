#!/usr/bin/env bash


# Install or Update Dependencies. Added no installs recommends to eliminate not necessary things
sudo apt update && sudo apt upgrade -y
sudo apt install -y bc \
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
            libstdc++-$(apt list libstdc++6 2>/dev/null | grep -Eos '[0-9]+\.[0-9]+\.[0-9]+' | head -1 | cut -d . -f 1)-dev \
            lld \
            make \
            ninja-build \
            pkg-config \
            python3-dev \
            texinfo \
            u-boot-tools \
            xz-utils \
            zlib1g-dev

pushd ~ || exit
wget https://github.com/Kitware/CMake/releases/download/v4.5.1/cmake-4.5.1-linux-x86_64.sh
sudo sh cmake-4.5.1-linux-x86_64.sh --prefix=/usr/local --exclude-subdir
rm -rf cmake-4.5.1-linux-x86_64.sh
popd || exit

set -eo pipefail

# Variable(s)
NAME="Æ3"

# Function to show an informational message
function msg() {
    echo -e "\e[1;32m$*\e[0m"
}

# Build LLVM
msg "Building LLVM for $NAME..."
./build-llvm.py \
	--vendor-string "$NAME" \
        --defines LLVM_PARALLEL_COMPILE_JOBS=$(nproc) LLVM_PARALLEL_LINK_JOBS=$(nproc) CMAKE_C_FLAGS=-O3 CMAKE_CXX_FLAGS=-O3 \
        --ref release/23.x \
	--projects "clang;lld;compiler-rt;polly" \
        --shallow-clone \
        --lto thin \
        --pgo kernel-defconfig-slim \
	--targets AArch64 ARM X86 \
        --install-folder $PWD/install 2>&1 | tee build.log

# Build binutils
msg "Building binutils for $NAME..."
./build-binutils.py --targets aarch64 arm x86_64 --install-folder "$PWD/install"

# Remove unused products
msg "Removing unused products..."
rm -fr install/include
rm -f install/lib/*.a install/lib/*.la

# Strip remaining products
msg "Stripping remaining products..."
for f in $(find install -type f -exec file {} \; | grep 'not stripped' | awk '{print $1}'); do
	strip -s "${f: : -1}"
done

# Set executable rpaths so setting LD_LIBRARY_PATH isn't necessary
msg "Setting library load paths for portability..."
for bin in $(find install -mindepth 2 -maxdepth 3 -type f -exec file {} \; | grep 'ELF .* interpreter' | awk '{print $1}'); do
	# Remove last character from file output (':')
	bin="${bin: : -1}"

	echo "$bin"
	patchelf --set-rpath "$ORIGIN/../lib" "$bin"
done
