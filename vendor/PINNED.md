# Pinned sources (vendored snapshot)

Everything the build compiles lives under this project folder. Updating the
Arduino IDE, Board Manager, or a library elsewhere cannot change the firmware.

Snapshot date: 2026-06 (copied from this machine's Arduino15 and GitHub).

| What | Where | Version | Origin |
| --- | --- | --- | --- |
| Arduino AVR core + variants + bundled libraries (Wire, SPI, ...) | `vendor/arduino-avr-1.8.3/` | **1.8.3** | `~/AppData/Local/Arduino15/packages/arduino/hardware/avr/1.8.3` (Arduino package `arduino:avr`) |
| Adafruit Motor Shield V2 Library | `libraries/Adafruit_MotorShield/` | **1.1.4** | https://github.com/adafruit/Adafruit_Motor_Shield_V2_Library commit `2f5e7720ade0cfe4d5afa3c99ff6b01b2c1928c3` (2026-02-26) |
| Adafruit BusIO | `libraries/Adafruit_BusIO/` | **1.17.4** | https://github.com/adafruit/Adafruit_BusIO commit `3b8364267c3ee6e16bad91bc2101aefbd5b5915f` (2025-09-22) |

Details

- `vendor/arduino-avr-1.8.3/` is a byte-identical copy of the installed
  `arduino:avr` 1.8.3 package (`diff -rq` clean). The build uses
  `cores/arduino`, `variants/standard`, `libraries/Wire/src`,
  `libraries/SPI/src` and `platform.txt`.
- The `.git` folders of the cloned libraries were removed; the commit SHA and
  version above are the provenance. `.github`, `.clang-format`,
  `CMakeLists.txt` and `component.mk` were dropped as build-irrelevant.
- `build.sh` compiles only what is listed here (AVR core, Wire, the libraries in
  `libraries/`). Only the `avr-gcc` / `avrdude` executables are still taken from
  the Arduino15 toolchain, and their path is auto-detected (`GCC_BIN=` /
  `AVRDUDE_DIR=` can override it).

Verification performed

- `ARDUINO15=/nonexistent GCC_BIN=... AVRDUDE_DIR=... SKETCH=motor-test bash build.sh`
  compiled and linked successfully, proving no core/library source or header is
  read from Arduino15.
- Both sketches rebuilt from the vendored sources:
  `Arduino-nic` = 3596 bytes text / 42 data / 370 bss;
  `motor-test` = 11906 bytes flashed and verified on COM3, serial output confirmed.

To update a library on purpose: replace the folder under `libraries/`, rebuild,
re-flash, and update this table.

## Files shipped only in the laptop web package (GitHub Release asset)

Not part of the firmware build; included in `valve-controller-web-1.0.0.zip`.

| What | Where in zip | Origin | SHA-256 |
| --- | --- | --- | --- |
| WCH CH340/CH341 Windows driver installer | `drivers/CH341SER.EXE` | https://github.com/WCH-IC/download/releases/tag/CH341 (official WCH release, Authenticode signed: Nanjing Qinheng Microelectronics Co., Ltd.) | `48786874323699bb49061a652a6ceae9b7e16360d4de0046f9e0091738566f82` (849,872 bytes) |
| Same driver, unpacked INF/CAT/setup zip | `drivers/CH341SER.ZIP` | same release | `a7b08baaaf9b0e8548ffbab2a91fab8c75595f8d63a42a490fbf3fd1e747e21c` (764,620 bytes) |
| Web page | `index.html` | copy of `valve-controller/web/index.html` at the release tag | same file as in the repo |
| Launchers | `Start Valve Controller.bat`, `serve.ps1`, `serve.sh` | copies of `valve-controller/serve.*` | — |
