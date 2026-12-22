#!/bin/sh
# Writes lens/mac/lens_abi.h from the Blood structs. Run it after changing one of them.
set -eu
cd "$(dirname "$0")/.."
PATH="$PWD/.toolchain/blood:$PATH"
mkdir -p build
blood build tools.abi.main -o build/abi --dev >/dev/null
build/abi > build/lens_abi.h
cmp -s build/lens_abi.h lens/mac/lens_abi.h || cp build/lens_abi.h lens/mac/lens_abi.h
