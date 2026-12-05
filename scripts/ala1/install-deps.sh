#!/usr/bin/env bash
set -euo pipefail
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  build-essential binutils clang flex bison gawk gcc-multilib g++-multilib gettext git \
  libncurses-dev libssl-dev libelf-dev libtool libtool-bin autoconf automake libgmp-dev \
  libmpfr-dev libmpc-dev python3 python3-dev python3-setuptools python3-venv python3-pyelftools \
  python3-pip python3-pycryptodome rsync unzip zlib1g-dev swig ccache ecj fastjar file wget \
  curl xz-utils zstd time bzip2 patch perl subversion ca-certificates pkg-config jq \
  device-tree-compiler u-boot-tools gdisk e2fsprogs squashfs-tools util-linux bc cpio dosfstools
