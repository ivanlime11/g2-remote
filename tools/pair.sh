#!/bin/sh
# Introduces the Flipper to the glasses. Needs macOS, the Xcode command line tools, and ufbt used once.
cd "$(dirname "$0")"
[ pair_g2_ring -nt pair_g2_ring.swift ] || swiftc -O pair_g2_ring.swift -o pair_g2_ring
for PY in "$HOME"/.ufbt/toolchain/*/bin/python3 python3; do
  "$PY" -c 'import serial' 2>/dev/null && exec "$PY" pair.py "$@"
done
echo "Python's pyserial is missing. Run ../build.sh once, or: python3 -m pip install pyserial"; exit 1
