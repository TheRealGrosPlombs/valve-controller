// Unit tests for the pure protocol helpers inside web/index.html.
// Run:  node test-protocol.mjs
import fs from 'node:fs';
import vm from 'node:vm';

const html = fs.readFileSync(new URL('./web/index.html', import.meta.url), 'utf8');
const m = html.match(/<script>([\s\S]*?)<\/script>/);
if (!m) { console.error('no <script> found'); process.exit(1); }

const ctx = vm.createContext({ console });
vm.runInContext(m[1], ctx);
const run = code => vm.runInContext(code, ctx);

let ok = 0, fail = 0;
const eq = (name, got, want) => {
  const g = JSON.stringify(got), w = JSON.stringify(want);
  if (g === w) ok++; else { fail++; console.log('FAIL', name, 'got', g, 'want', w); }
};

eq('state M1 only', run('parseStateLine("STATE 10000000")'), [true, false, false, false, false, false, false, false]);
eq('state all on', run('parseStateLine("STATE 11111111")'), [true, true, true, true, true, true, true, true]);
eq('state all off', run('parseStateLine("STATE 00000000")'), [false, false, false, false, false, false, false, false]);
eq('state M8 only', run('parseStateLine("STATE 00000001")'), [false, false, false, false, false, false, false, true]);
eq('bad length rejected', run('parseStateLine("STATE 101")'), null);
eq('non-state line rejected', run('parseStateLine("OK M1 ON")'), null);
eq('valveCommand on', run('valveCommand(3, true)'), 'M3 ON');
eq('valveCommand off', run('valveCommand(8, false)'), 'M8 OFF');
eq('label CH340', run('describePortInfo({usbVendorId:0x1a86,usbProductId:0x7523}, 0)'), 'Port 1 — WCH CH340 (1a86:7523)');
eq('label Arduino', run('describePortInfo({usbVendorId:0x2341,usbProductId:0x0043}, 2)'), 'Port 3 — Arduino (2341:0043)');
eq('label unknown usb', run('describePortInfo({usbVendorId:0x1234,usbProductId:0x0001}, 1)'), 'Port 2 — USB serial (1234:0001)');
eq('label no usb info', run('describePortInfo({}, 1)'), 'Port 2 — serial device');

console.log(`protocol tests: ${ok} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
