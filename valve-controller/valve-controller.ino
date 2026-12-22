/*
  valve-controller — 8 solenoid-valve outputs on two stacked Motor Shield V2s

  Output naming (as requested):
    Board 1 @ 0x60  (no address jumpers)  M1..M4  ->  outputs M1, M2, M3, M4
    Board 2 @ 0x64  (jumper A2 closed)    M1..M4  ->  outputs M5, M6, M7, M8

  Serial protocol — 115200 baud, 8N1, plain text lines ('\n' or '\r\n'):
    M<n> ON | OFF        n = 1..8   energise / release that output
    M<n> 1 | 0           same as ON / OFF
    TOGGLE M<n>          flip that output
    OFF   | ALL OFF      release every output
    STATUS               print STATE
    PING                 heartbeat (keeps the watchdog quiet)
  Replies:
    READY ValveController 1.0      once after boot
    BOARD1 0x60 OK M1-M4           board check result
    BOARD2 0x64 OK M5-M8
    OK M3 ON / OK M3 OFF           after a valve command
    STATE 01000000                 all 8 outputs, M1 first, 1 = energised
    PONG
    ERR <reason>
    WATCHDOG no heartbeat - all outputs OFF   (see below)

  Safety
    - Every output is released (RELEASE = driver off) at boot and on ALL OFF.
    - Host watchdog: while any output is ON the host must send something
      (the web page sends PING every second). After WATCHDOG_MS without any
      message all outputs are released, e.g. if the browser tab is closed or
      the PC sleeps. Set WATCHDOG_MS to 0 to disable.
    - ON drives the shield channel fully on (speed 255, FORWARD); OFF is
      RELEASE (both H-bridge inputs low, PWM 0).

  Wiring notes
    - Solenoid valves are inductive: fit a flyback diode (e.g. 1N5819/1N4007)
      across each coil (cathode to +12V) if the valve does not already have
      one built in. TB6612FNG channels are rated 1.2 A continuous.
    - Both shields need motor power (VIN terminal); see README "Powering a
      stacked pair".
*/

#include <Wire.h>
#include <Adafruit_MotorShield.h>

// ---- configuration ---------------------------------------------------------
const uint8_t  ADDR_BOARD1   = 0x60;   // board with M1..M4 -> outputs 1..4
const uint8_t  ADDR_BOARD2   = 0x64;   // board with M1..M4 -> outputs 5..8
const uint8_t  NUM_OUTPUTS   = 8;
const uint8_t  VALVE_SPEED   = 255;    // full drive for solenoid valves
const uint32_t WATCHDOG_MS   = 10000;  // 0 = watchdog off
const uint8_t  LINE_MAX      = 40;

// ---- state -----------------------------------------------------------------
Adafruit_MotorShield *boards[2] = { NULL, NULL };
Adafruit_DCMotor     *outs[NUM_OUTPUTS];
bool     boardOk[2] = { false, false };
bool     outOn[NUM_OUTPUTS];
char     lineBuf[LINE_MAX + 1];
uint8_t  lineLen = 0;
uint32_t lastHostMs = 0;

// ---- helpers ----------------------------------------------------------------
bool i2cPresent(uint8_t addr) {
  Wire.beginTransmission(addr);
  return Wire.endTransmission() == 0;
}

bool anyOutputOn() {
  for (uint8_t i = 0; i < NUM_OUTPUTS; i++) if (outOn[i]) return true;
  return false;
}

void printState() {
  Serial.print(F("STATE "));
  for (uint8_t i = 0; i < NUM_OUTPUTS; i++) Serial.print(outOn[i] ? '1' : '0');
  Serial.println();
}

void releaseAll() {
  for (uint8_t i = 0; i < NUM_OUTPUTS; i++) {
    if (outOn[i] && outs[i] != NULL) outs[i]->run(RELEASE);
    outOn[i] = false;
  }
}

// idx is 0-based (output M(idx+1))
void setOutput(uint8_t idx, bool on) {
  if (idx >= NUM_OUTPUTS) { Serial.println(F("ERR output number must be 1..8")); return; }
  uint8_t board = (idx < 4) ? 0 : 1;
  if (!boardOk[board] || outs[idx] == NULL) {
    Serial.print(F("ERR M")); Serial.print(idx + 1);
    Serial.println(F(" unavailable (shield did not answer)"));
    return;
  }
  outs[idx]->setSpeed(VALVE_SPEED);
  outs[idx]->run(on ? FORWARD : RELEASE);
  outOn[idx] = on;
  Serial.print(F("OK M")); Serial.print(idx + 1); Serial.println(on ? F(" ON") : F(" OFF"));
  printState();
}

// ---- board init -------------------------------------------------------------
void initBoards() {
  const uint8_t addrs[2] = { ADDR_BOARD1, ADDR_BOARD2 };
  for (uint8_t b = 0; b < 2; b++) {
    Serial.print(F("BOARD")); Serial.print(b + 1);
    Serial.print(F(" 0x")); if (addrs[b] < 0x10) Serial.print('0'); Serial.print(addrs[b], HEX);
    if (!i2cPresent(addrs[b])) {
      Serial.println(F(" MISSING (no I2C ACK)"));
      continue;
    }
    boards[b] = new Adafruit_MotorShield(addrs[b]);
    if (!boards[b]->begin(1600)) {
      Serial.println(F(" FAILED (begin)"));
      continue;
    }
    boardOk[b] = true;
    Serial.print(F(" OK M")); Serial.print(b * 4 + 1);
    Serial.print('-'); Serial.print(F("M")); Serial.print(b * 4 + 4);
    Serial.println();

    // 4 outputs of this board, in order
    for (uint8_t ch = 1; ch <= 4; ch++) {
      uint8_t idx = b * 4 + (ch - 1);
      outs[idx] = boards[b]->getMotor(ch);
      outs[idx]->setSpeed(VALVE_SPEED);
      outs[idx]->run(RELEASE);
      outOn[idx] = false;
    }
  }
}

// ---- command handling --------------------------------------------------------
void toUpper(char *s) {
  for (; *s; s++) if (*s >= 'a' && *s <= 'z') *s -= 32;
}

// Returns true if s is "M<digit>" and stores 1..8 in *num.
bool parseOutputToken(const char *s, uint8_t *num) {
  if (s[0] != 'M' || s[1] < '1' || s[1] > '8' || s[2] != 0) return false;
  *num = s[1] - '0';
  return true;
}

void handleLine(char *line) {
  toUpper(line);

  // Split into at most 3 tokens (destroying the string is fine, it is a copy)
  char *tok[3] = { NULL, NULL, NULL };
  uint8_t n = 0;
  char *p = line;
  while (*p && n < 3) {
    while (*p == ' ') p++;
    if (!*p) break;
    tok[n++] = p;
    while (*p && *p != ' ') p++;
    if (*p) *p++ = 0;
  }
  if (n == 0) return;

  // (The host is alive: every received line refreshes the watchdog timer.)
  lastHostMs = millis();

  if (strcmp(tok[0], "PING") == 0) { Serial.println(F("PONG")); return; }

  if (strcmp(tok[0], "STATUS") == 0) { printState(); return; }

  if (strcmp(tok[0], "OFF") == 0 ||
      (strcmp(tok[0], "ALL") == 0 && n >= 2 && strcmp(tok[1], "OFF") == 0)) {
    releaseAll();
    Serial.println(F("OK ALL OFF"));
    printState();
    return;
  }

  // TOGGLE M<n>
  if (strcmp(tok[0], "TOGGLE") == 0 && n >= 2) {
    uint8_t num;
    if (!parseOutputToken(tok[1], &num)) { Serial.println(F("ERR expected TOGGLE M1..M8")); return; }
    setOutput(num - 1, !outOn[num - 1]);
    return;
  }

  // M<n> ON | OFF | 1 | 0
  uint8_t num;
  if (parseOutputToken(tok[0], &num)) {
    if (n < 2) { Serial.println(F("ERR expected ON or OFF")); return; }
    if (strcmp(tok[1], "ON") == 0 || strcmp(tok[1], "1") == 0) {
      setOutput(num - 1, true);
    } else if (strcmp(tok[1], "OFF") == 0 || strcmp(tok[1], "0") == 0) {
      setOutput(num - 1, false);
    } else {
      Serial.println(F("ERR expected ON or OFF"));
    }
    return;
  }

  Serial.print(F("ERR unknown command: ")); Serial.println(tok[0]);
}

// ---- setup / loop -----------------------------------------------------------
void setup() {
  Serial.begin(115200);

  // Keep every output OFF from the very start
  for (uint8_t i = 0; i < NUM_OUTPUTS; i++) { outs[i] = NULL; outOn[i] = false; }

  Wire.begin();
  delay(100);                        // let the 5 V rail settle

  Serial.println();
  Serial.println(F("READY ValveController 1.0"));
  initBoards();
  printState();

  lastHostMs = millis();
}

void loop() {
  // --- serial line assembly ------------------------------------------------
  while (Serial.available() > 0) {
    char c = (char)Serial.read();
    if (c == '\r' || c == '\n') {
      if (lineLen > 0) {
        lineBuf[lineLen] = 0;
        lineLen = 0;
        handleLine(lineBuf);
      }
    } else if (lineLen < LINE_MAX) {
      lineBuf[lineLen++] = c;
    }
    // (overlong lines are truncated; the next newline still terminates them)
  }

  // --- host watchdog ---------------------------------------------------------
  if (WATCHDOG_MS > 0 && anyOutputOn() && (millis() - lastHostMs) > WATCHDOG_MS) {
    Serial.println(F("WATCHDOG no heartbeat - all outputs OFF"));
    releaseAll();
    printState();
  }
}
