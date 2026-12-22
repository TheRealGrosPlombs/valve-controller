# valve-controller

Control **8 solenoid valve outputs (M1–M8)** from a local web page in Chrome or Edge.
Firmware for an Arduino Uno with two stacked **Adafruit Motor Shield V2** boards
(PCA9685 PWM drivers at I²C `0x60` and `0x64`), plus a single-file page that
talks to it over USB serial with the Web Serial API.

![page preview](docs/preview.png)

## Output map

| Output | Board | I²C | Shield terminal |
| --- | --- | --- | --- |
| M1–M4 | Board 1 (no address jumpers) | `0x60` | M1, M2, M3, M4 |
| M5–M8 | Board 2 (jumper A2 closed) | `0x64` | M1, M2, M3, M4 |

ON = channel driven fully (`setSpeed(255)` + `FORWARD`), OFF = `RELEASE`
(both H-bridge inputs low, PWM 0). Every output is OFF at boot.

## Repository layout

```
build.sh                       project-local build / upload (AVR toolchain from Arduino15)
libraries/                     pinned Adafruit_MotorShield 1.1.4 + Adafruit_BusIO 1.17.4
vendor/arduino-avr-1.8.3/      pinned Arduino AVR core 1.8.3 (Wire/SPI included)
vendor/PINNED.md               versions, origins, commit SHAs
valve-controller/
  valve-controller.ino         firmware: 8 outputs, serial protocol, host watchdog
  web/index.html               the web page (single self-contained file)
  serve.sh                     Linux/macOS launcher (python http.server + default browser)
  serve.bat                    Windows launcher (Chrome/Edge; Python or PowerShell server)
  serve.ps1                    dependency-free PowerShell static server
  test-protocol.mjs            node unit tests for the page's protocol helpers
  test-e2e.mjs                 headless browser test with a fake Web Serial port
docs/preview.png               screenshot of the page
```

## Quick start — use the page on a laptop (no toolchain)

1. Download **`valve-controller-web-1.0.1.zip`** from
   [Releases](../../releases/latest). It contains the page, the launcher, and the
   official **WCH CH340/CH341 Windows driver** (`drivers/CH341SER.EXE`).
2. Install the CH340 driver once if Windows does not show a COM port for the
   Arduino (run `drivers\CH341SER.EXE`, click INSTALL, replug USB).
3. Double-click **`Start Valve Controller.bat`** — starts a local server on
   `http://127.0.0.1:8765/` (Python if installed, else the built-in PowerShell
   server) and opens the page in Chrome/Edge.
4. In the page, choose **＋ Add new port…** in the COM port drop-down, pick the
   Arduino (`USB-SERIAL CH340 (COM3)`), click **Connect**.
5. Click the **M1…M8** tiles to open/close each valve. **All OFF** releases all.
   Keys `1`–`8` toggle, `0` = all off.

Needs **Chrome or Edge** (Web Serial API); Firefox/Safari show a red
"Web Serial is not available" banner. The page must run in a secure context:
`http://127.0.0.1:8765/` (served by the launcher) or `file://…/index.html`.

### Fresh Windows 10 — nothing to enable for the .bat

`Start Valve Controller.bat` / `serve.bat` call PowerShell with
`-ExecutionPolicy Bypass`, so they work with the default `Restricted` policy.
It also tests that Python actually runs (`python -c "import sys"`) before using
it, because a fresh Windows 10/11 ships a Microsoft Store *python.exe stub* that
`where python` finds but that cannot start a server — v1.0.0 fell into that trap
and started nothing; fixed in v1.0.1 (falls back to `serve.ps1`).

Only these optional items may need enabling on a fresh PC:

- **Running `.ps1` directly in PowerShell** (`running scripts is disabled on this
  system`, default policy `Restricted`):
  `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` (no admin needed); check
  with `Get-ExecutionPolicy -List`; or run once with
  `powershell -ExecutionPolicy Bypass -File .\serve.ps1`.
- **Mark of the Web / SmartScreen** on downloaded files: right-click the `.zip`
  > Properties > tick *Unblock* before extracting, or after extraction
  `Get-ChildItem -Recurse | Unblock-File` in PowerShell; SmartScreen: *More info*
  > *Run anyway*.
- **Browser:** a fresh Windows 10 before updates only has Edge Legacy, which has
  no Web Serial — run Windows Update (Chromium Edge) or install Chrome.
- If `Get-ExecutionPolicy -List` shows `MachinePolicy`, a domain/company policy
  overrides `-ExecutionPolicy Bypass`; only an administrator can change that.

Tested on this machine by simulating both cases in a stripped `PATH`: Python as
an always-failing Store stub and no Python at all — the .bat fell back to the
PowerShell server and served the page in both.

The browser never reveals `COM3` to a page; the drop-down lists ports you have
already granted, labelled by USB ID (`Port 1 — WCH CH340 (1a86:7523)`). The
picker dialog shows the real COM port name. Grants are per origin, so keep using
the same address.

## Running from the repo

```bash
cd valve-controller
./serve.sh                 # serves web/ on http://127.0.0.1:8765 and opens the default browser
PORT=9000 ./serve.sh       # other port
NO_BROWSER=1 ./serve.sh    # serve only, print the URL
```
Windows: double-click `valve-controller\serve.bat` (same launcher as the laptop package).

## Serial protocol (115200 8N1, text lines)

| Host sends | Sketch replies |
| --- | --- |
| `M<n> ON` / `M<n> OFF` (n = 1..8; also `1`/`0`) | `OK M3 ON` then `STATE 00100000` |
| `TOGGLE M<n>` | `OK M3 OFF` then `STATE ...` |
| `OFF` or `ALL OFF` | `OK ALL OFF` then `STATE 00000000` |
| `STATUS` | `STATE 01000000` (8 bits, M1 first, 1 = energised) |
| `PING` | `PONG` |
| anything else | `ERR unknown command: ...` (page re-syncs with `STATUS`) |

Boot banner: `READY ValveController 1.0`, `BOARD1 0x60 OK M1-M4`,
`BOARD2 0x64 OK M5-M8`, `STATE 00000000`. A board that does not answer is
reported `MISSING`; its outputs reply `ERR M5 unavailable`.

### Watchdog (safety)

While any output is ON, the host must send something at least every 10 s
(`WATCHDOG_MS` in the sketch). The page sends `PING` every second and holds a
Web Lock so hidden-tab timer throttling does not starve the heartbeat. If the
page is closed, the PC sleeps, or the cable is pulled, the Arduino releases
every output and prints `WATCHDOG no heartbeat - all outputs OFF`. Set
`WATCHDOG_MS` to `0` to disable.

## Build / flash the firmware

Uses the AVR toolchain from the Arduino IDE install (`avr-gcc`, `avrdude` under
`ARDUINO15`); every source and header is vendored in this repo.

```bash
./build.sh                      # -> build/valve-controller/valve-controller.ino.hex
./build.sh upload               # compile + flash on COM3 @ 115200
PORT=COM4 BAUD=57600 ./build.sh upload   # other port / old bootloader
```

Prebuilt hex: attached to [Releases](../../releases/latest)
(`valve-controller.ino.hex`, flash with the Arduino IDE or avrdude/AVRDUDE).

## Tests

```bash
cd valve-controller
node test-protocol.mjs            # 12 unit checks (STATE parsing, commands, port labels)
node test-e2e.mjs 9333 out.png    # headless Chrome/Edge E2E, fake Web Serial: 35 checks
```

`test-e2e.mjs` drives the real page in a Chromium browser started with
`--headless=new --remote-debugging-port=9333 --user-data-dir=<tmp>` while the
page is served on `http://127.0.0.1:8765/`, with an injected fake
`navigator.serial` that speaks the Arduino protocol.

## Hardware notes

- **Power:** the motor rail is per shield — the stacking headers do not carry
  it. Power each shield's `VIN`/`GND` terminal block, or link the two terminal
  blocks' `VIN` screws with a jumper wire and feed 12 V to one of them (both
  shields share GND through the stack). Leave the shields' VIN jumpers removed
  when feeding the terminal blocks. See the Motor Shield V2 guide.
- **Current:** TB6612FNG channels are 1.2 A continuous (3 A brief peak). Do not
  exceed the strip rating of your solenoid valves.
- **Flyback:** solenoids are inductive — fit a flyback diode across each coil
  (cathode to +12 V) unless the valve has one built in.
- **Address check:** the bus scan also sees `0x70` — that is the PCA9685
  ALL_CALL broadcast address, not a third board. See `vendor/PINNED.md` and the
  sketch comments for details.

## Vendored dependencies

- `libraries/Adafruit_MotorShield` — Adafruit Motor Shield V2 Library 1.1.4 (commit `2f5e772`), BSD-3-Clause (see `license.txt`); only `Adafruit_I2CDevice.cpp` from BusIO is compiled.
- `libraries/Adafruit_BusIO` — 1.17.4 (commit `3b83642`), BSD-3-Clause (see `LICENSE`).
- `vendor/arduino-avr-1.8.3` — Arduino AVR core 1.8.3 (LGPL-2.1/GPL, see `extras/` and library folders).
- CH340 driver in the laptop package: official WCH `CH341SER` release, <https://github.com/WCH-IC/download/releases/tag/CH341>.

Exact provenance and SHA-256 values are in `vendor/PINNED.md`.
