# G2 Remote

Control [Even Realities G2](https://www.evenrealities.com/) glasses with a **Flipper Zero** in place of the R1 ring.
Stock Flipper firmware, one hand, and the usual Even app stays connected.

![Main screen and lock screen](screens.png)

Hold the Flipper upright with its **right key on top**:

| Key | Press | Hold |
|---|---|---|
| Top / bottom | Scroll | Keep scrolling |
| Left | Back | Lock the keys |
| Right | Select | Ring long press (opened Conversate in our tests) |
| Middle | Menu | Menu |
| Flipper's Back key | Details page | Exit |

It vibrates when a key is sent, when the glasses connect (three taps) and when they drop (one long buzz).
Keys lock after 60 seconds; press Back three times to unlock. To turn that off, open the details page and hold OK.
The glasses get the Flipper's real battery level.

## Build and install
You need [ufbt](https://pypi.org/project/ufbt/), git, and a Flipper on stock firmware 1.5.1 or close to it.
Connect the Flipper by USB, unlock it and close qFlipper:

    python3 -m pip install ufbt
    ./build.sh launch

The build downloads the original app from its author (see Credits) and applies the changes in `app/g2_remote.ed`.

## Pair with the glasses, once (macOS)
1. Turn **off** Bluetooth on your phone and wake the glasses.
2. Leave G2 Remote open on the Flipper, connected by USB.
3. Run `./tools/pair.sh` and wait for `DONE`.
4. Turn the phone's Bluetooth back on. The glasses reconnect by themselves, usually within a minute.

Do not pair it from the Even app. If it stays on "Searching" for a long time, the glasses may have forgotten it:
do these steps again. (The "Fix ring" hint on the screen refers to a phone app that is not included here.)

## Limits
- Tested only on G2 firmware 2.5.1.12, Even app 2.5.1 and Flipper firmware 1.5.1. An update could break it.
- The phone's Bluetooth must be on for the keys to do anything on the glasses.
- No health tracking and no direct Even AI key; saying "Hey Even" still works.

Unofficial. Not affiliated with Even Realities or Flipper Devices. Use it with your own glasses, at your own risk.

## Credits and licence
- The Flipper app is based on **g2_ring** from [Pseudosance/g2-controller](https://github.com/Pseudosance/g2-controller),
  which does the hard part: acting as an R1 ring on stock firmware. That project has no licence, so its code is
  **not** copied here. This repository holds only our changes, and the build fetches the original from its author.
- `tools/pair_g2_ring.swift` comes from [KennethAshley/even-g2-ring](https://github.com/KennethAshley/even-g2-ring) (GPL-3.0),
  with changes listed at its top. The swipe values and long-press sequence also come from that project.
- Everything in this repository is under the [GNU GPL v3](LICENSE). That does not cover the downloaded g2_ring code.
