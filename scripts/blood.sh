#!/bin/sh
# Fetches the one version of Blood that Bloodshot is written for into .toolchain/blood, and the packages that Bloodshot uses.
# Blood keeps a cache of its own in ~/.cache/blood. Run it again if a build asks for `blood pkg fetch`.
set -eu
cd "$(dirname "$0")/.."
version=0.0.19
sum=7cbb55dae59d7224e2d1fb1c6a204a4d360105c258f7a8a0e463637ced922128
if [ ! -x .toolchain/blood/blood ]; then
	mkdir -p .toolchain
	work=$(mktemp -d .toolchain/new.XXXXXX)
	trap 'rm -rf "$work"' EXIT
	echo "Fetching Blood $version, 122 MB"
	curl -fL --progress-bar -o "$work/blood.tar.gz" \
		"https://github.com/anomalyco/blood/releases/download/v$version/blood-$version-macos-arm64.tar.gz"
	echo "$sum  $work/blood.tar.gz" | shasum -a 256 -c - >/dev/null
	mkdir "$work/blood"
	tar xzf "$work/blood.tar.gz" -C "$work/blood"
	mv "$work/blood" .toolchain/blood
fi
.toolchain/blood/blood pkg fetch >/dev/null
echo "Blood $version is ready"
