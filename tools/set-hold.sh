#!/bin/sh
# Asks the glasses to change what a long press of the ring (holding Select) opens.
# Numbers: 0 nothing, 1 Even AI, 2 menu, 6 Conversate. Phone Bluetooth off, glasses awake.
# On firmware 2.5.1.12 the glasses still opened Conversate after we asked for 1.
[ $# -eq 1 ] || { echo "Usage: ./set-hold.sh NUMBER"; exit 1; }
cd "$(dirname "$0")"
[ pair_g2_ring -nt pair_g2_ring.swift ] || swiftc -O pair_g2_ring.swift -o pair_g2_ring
./pair_g2_ring --ring-hold "$1"
