#!/usr/bin/env bash
# Build (and optionally upload) a .ino with the AVR toolchain that ships with
# the Arduino IDE (Arduino15), no arduino-cli required.
#
#   ./build.sh                 build valve-controller -> build/valve-controller/*.hex
#   ./build.sh upload          build, then flash over the bootloader on $PORT (COM3)
#   SKETCH=motor-test ./build.sh upload
#
# ALL SOURCES COME FROM THIS PROJECT FOLDER (pinned, see vendor/PINNED.md):
#   vendor/arduino-avr-1.8.3/  Arduino AVR core 1.8.3 + bundled Wire/SPI libraries
#   libraries/<name>/          Adafruit_MotorShield 1.1.4, Adafruit_BusIO 1.17.4
# Nothing under Arduino15 is used for source/headers - only the avr-gcc and
# avrdude executables (override with GCC_BIN= / AVRDUDE_DIR= if needed).
#
set -euo pipefail

SKETCH_DIR="$(cd "$(dirname "$0")" && pwd)"
SKETCH="${SKETCH:-valve-controller}"           # .ino base name (must match file name)
PORT="${PORT:-COM3}"
BAUD="${BAUD:-115200}"                    # 115200 = optiboot (Uno), 57600 = old bootloader

# --- sources: everything vendored in this project ---------------------------
CORE="$SKETCH_DIR/vendor/arduino-avr-1.8.3"          # pinned core 1.8.3
[ -f "$CORE/platform.txt" ] || { echo "missing vendored core: $CORE"; exit 1; }

# --- toolchain: only the compiler binaries come from the Arduino IDE install -
# (auto-detects the installed version dir, so an IDE update does not break it)
ARDUINO15="${ARDUINO15:-$HOME/AppData/Local/Arduino15}"
if [ -z "${GCC_BIN:-}" ]; then
  GCC_BIN="$(ls -d "$ARDUINO15"/packages/arduino/tools/avr-gcc/*/bin 2>/dev/null | sort -V | tail -1 || true)"
fi
if [ -z "${AVRDUDE_DIR:-}" ]; then
  AVRDUDE_DIR="$(ls -d "$ARDUINO15"/packages/arduino/tools/avrdude/* 2>/dev/null | sort -V | tail -1 || true)"
fi
[ -n "$GCC_BIN" ] && [ -x "$GCC_BIN/avr-gcc.exe" ] || { echo "avr-gcc.exe not found (set GCC_BIN=)"; exit 1; }
[ -n "$AVRDUDE_DIR" ] || { echo "avrdude not found under $ARDUINO15"; exit 1; }

# Windows-style paths (C:/...) for the native Windows .exe tools
w() { cygpath -m "$1"; }

AVR_GCC="$(w "$GCC_BIN/avr-gcc.exe")"
AVR_GPP="$(w "$GCC_BIN/avr-g++.exe")"
AVR_OBJCOPY="$(w "$GCC_BIN/avr-objcopy.exe")"
AVR_SIZE="$(w "$GCC_BIN/avr-size.exe")"
AVRDUDE="$(w "$AVRDUDE_DIR/bin/avrdude.exe")"
AVRDUDE_CONF="$(w "$AVRDUDE_DIR/etc/avrdude.conf")"

BUILD="$SKETCH_DIR/build/$SKETCH"
rm -rf "$BUILD"
mkdir -p "$BUILD/core" "$BUILD/sketch" "$BUILD/lib"

# --- flags (Uno = ATmega328P @ 16 MHz) --------------------------------------
MCU="atmega328p"
F_CPU="16000000L"
DEFS=(-DF_CPU="$F_CPU" -DARDUINO=10819 -DARDUINO_AVR_UNO -DARDUINO_ARCH_AVR)
INCS=("-I$(w "$CORE/cores/arduino")" "-I$(w "$CORE/variants/standard")" "-I$(w "$BUILD/sketch")")
CFLAGS=(-mmcu="$MCU" -Os -g -w -ffunction-sections -fdata-sections -MMD)
CXXFLAGS=(-mmcu="$MCU" -Os -g -w -std=gnu++11 -fpermissive -fno-exceptions
          -ffunction-sections -fdata-sections -fno-threadsafe-statics -MMD)
LDFLAGS=(-mmcu="$MCU" -Os -Wl,--gc-sections)

echo ">> sources: $CORE (project-local)"
echo ">> toolchain: $GCC_BIN"
echo ">> compiling core"
CORE_DIR="$CORE/cores/arduino"
OBJS=()
for src in "$CORE_DIR"/*.c "$CORE_DIR"/*.cpp; do
  [ -f "$src" ] || continue
  name="$(basename "$src")"
  obj="$BUILD/core/${name%.*}.o"
  case "$src" in
    *.c)   "$AVR_GCC" "${CFLAGS[@]}"   "${DEFS[@]}" "${INCS[@]}" -c "$(w "$src")" -o "$(w "$obj")" ;;
    *.cpp) "$AVR_GPP" "${CXXFLAGS[@]}" "${DEFS[@]}" "${INCS[@]}" -c "$(w "$src")" -o "$(w "$obj")" ;;
    *.S)   "$AVR_GCC" "${CFLAGS[@]}"   "${DEFS[@]}" "${INCS[@]}" -c "$(w "$src")" -o "$(w "$obj")" ;;
  esac
  OBJS+=("$obj")
done

# --- bundled core libraries: Wire (needed by the I2C shields) ---------------
CORELIB="$CORE/libraries"
INCS+=("-I$(w "$CORELIB/Wire/src")" "-I$(w "$CORELIB/SPI/src")")
echo ">> compiling Wire"
for src in "$CORELIB/Wire/src/Wire.cpp" "$CORELIB/Wire/src/utility/twi.c"; do
  obj="$BUILD/lib/$(basename "${src%.*}").o"
  case "$src" in
    *.cpp) "$AVR_GPP" "${CXXFLAGS[@]}" "${DEFS[@]}" "${INCS[@]}" -c "$(w "$src")" -o "$(w "$obj")" ;;
    *.c)   "$AVR_GCC" "${CFLAGS[@]}"  "${DEFS[@]}" "${INCS[@]}" -c "$(w "$src")" -o "$(w "$obj")" ;;
  esac
  OBJS+=("$obj")
done

# --- project libraries (libraries/<name>/) ----------------------------------
# Only what the I2C shields need: root *.cpp / *.c plus a utility/ folder, minus
# Adafruit_BusIO's SPI-only sources (they would pull in SPI.h/SPI.cpp).
SPI_SRC="-I$(w "$CORELIB/SPI/src")"
for lib in "$SKETCH_DIR"/libraries/*/; do
  [ -d "$lib" ] || continue
  lib="$(cd "$lib" && pwd)"
  echo ">> compiling library $(basename "$lib")"
  INCS+=("-I$(w "$lib")")
  [ -d "$lib/utility" ] && INCS+=("-I$(w "$lib/utility")")
  for src in "$lib"/*.cpp "$lib"/utility/*.cpp "$lib"/*.c "$lib"/utility/*.c; do
    [ -f "$src" ] || continue
    case "$(basename "$src")" in
      Adafruit_SPIDevice.cpp|Adafruit_GenericDevice.cpp|Adafruit_BusIO_Register.cpp) continue ;;
    esac
    obj="$BUILD/lib/$(basename "$lib")-$(basename "${src%.*}").o"
    case "$src" in
      *.cpp) "$AVR_GPP" "${CXXFLAGS[@]}" "${DEFS[@]}" "${INCS[@]}" "$SPI_SRC" -c "$(w "$src")" -o "$(w "$obj")" ;;
      *.c)   "$AVR_GCC" "${CFLAGS[@]}"  "${DEFS[@]}" "${INCS[@]}" "$SPI_SRC" -c "$(w "$src")" -o "$(w "$obj")" ;;
    esac
    OBJS+=("$obj")
  done
done

# --- compile the sketch (Arduino IDE normally auto-generates prototypes) -----
# Prototypes are not auto-generated here: define helpers before use.
echo ">> compiling sketch $SKETCH.ino"
SKETCH_CPP="$BUILD/sketch/$SKETCH.ino.cpp"
# Sketch may be flat (Arduino-nic.ino) or in a matching folder (motor-test/motor-test.ino)
if [ -f "$SKETCH_DIR/$SKETCH/$SKETCH.ino" ]; then
  SKETCH_SRC="$SKETCH_DIR/$SKETCH/$SKETCH.ino"
else
  SKETCH_SRC="$SKETCH_DIR/$SKETCH.ino"
fi
[ -f "$SKETCH_SRC" ] || { echo "sketch not found: $SKETCH"; exit 1; }
cp "$SKETCH_SRC" "$SKETCH_CPP"
"$AVR_GPP" "${CXXFLAGS[@]}" "${DEFS[@]}" "${INCS[@]}" \
  -include "$(w "$CORE/cores/arduino/Arduino.h")" \
  -c "$(w "$SKETCH_CPP")" -o "$(w "$BUILD/sketch/$SKETCH.ino.o")"
OBJS+=("$BUILD/sketch/$SKETCH.ino.o")

# --- link -------------------------------------------------------------------
echo ">> linking"
ELF="$BUILD/$SKETCH.ino.elf"
HEX="$BUILD/$SKETCH.ino.hex"
WOBJS=()
for o in "${OBJS[@]}"; do WOBJS+=("$(w "$o")"); done
"$AVR_GCC" "${LDFLAGS[@]}" "${WOBJS[@]}" -lm -o "$(w "$ELF")"
"$AVR_OBJCOPY" -O ihex -R .eeprom "$(w "$ELF")" "$(w "$HEX")"
"$AVR_SIZE" "$(w "$ELF")"
echo "OK: $HEX"

# --- optional upload --------------------------------------------------------
if [ "${1:-}" = "upload" ]; then
  echo ">> flashing $PORT @ $BAUD baud (bootloader)"
  "$AVRDUDE" -C "$(w "$AVRDUDE_CONF")" -v -p "$MCU" -c arduino -P "$PORT" -b "$BAUD" -D \
    -U "flash:w:$(w "$HEX"):i"
  echo ">> uploaded"
fi
