#!/bin/sh
# Builds G2 Remote: downloads the original g2_ring app from its author, applies our changes, runs ufbt.
#   ./build.sh           build only
#   ./build.sh launch    build, install on the Flipper connected by USB, and open
set -eu
cd "$(dirname "$0")"
COMMIT=7540811
command -v ufbt >/dev/null || { echo "ufbt is missing. Install it with: python3 -m pip install ufbt"; exit 1; }
command -v ed >/dev/null || { echo "The 'ed' program is missing."; exit 1; }
[ -d build/g2-controller ] || git clone -q https://github.com/Pseudosance/g2-controller build/g2-controller
git -C build/g2-controller checkout -q "$COMMIT"
mkdir -p build/app
cp build/g2-controller/flipper/apps/g2_ring/g2_ring.c build/app/g2_remote.c
cp build/g2-controller/flipper/apps/g2_ring/icon.png app/application.fam build/app/
{ cat app/g2_remote.ed; echo w; } | ed -s build/app/g2_remote.c
cd build/app && ufbt "$@"
echo "App: build/app/dist/g2_remote.fap"
