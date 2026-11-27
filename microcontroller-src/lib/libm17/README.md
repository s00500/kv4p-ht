# libm17 (vendored)

Source files copied unchanged from <https://github.com/M17-Project/libm17> at commit
`49c3010ab180108286178051be882947ecc14e74` (2026-11-16, LIBM17_VERSION 1.4.3). License: GPL-2.0-or-later
(see `LICENSE`), compatible with the firmware's GPL-3.0.

Only the library sources are kept (no unit tests, docs or build files); `library.json` tells PlatformIO
which files to compile. To update, copy `m17.h`, `m17.c` and the `decode/ encode/ math/ payload/ phy/`
directories from a newer commit and update the hash above.

Used by `m17_tx.h` (frame generation: LSF, stream frames, LICH, FEC, interleaving, randomizing).
