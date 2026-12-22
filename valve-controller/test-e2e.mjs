// Browser end-to-end test for valve-controller/web/index.html
// Uses headless Edge/Chrome via CDP with a fake Web Serial port that speaks the
// same protocol as valve-controller.ino.    Run:  node test-e2e.mjs [cdpPort]
// Requires: Edge/Chrome listening on --remote-debugging-port (default 9333) and
// the page served at http://127.0.0.1:8765/.
import fs from 'node:fs';

const CDP = Number(process.argv[2] || 9333);
const PAGE_URL = 'http://127.0.0.1:8765/';
const list = await (await fetch(`http://127.0.0.1:${CDP}/json`)).json();
const target = list.find(t => t.type === 'page' && t.url.startsWith(PAGE_URL));
if (!target) { console.error('page target not found'); process.exit(2); }

const ws = new WebSocket(target.webSocketDebuggerUrl);
await new Promise((res, rej) => { ws.onopen = res; ws.onerror = rej; });
let nextId = 1;
const pending = new Map();
const exceptions = [];
ws.onmessage = ev => {
  const msg = JSON.parse(ev.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  if (msg.method === 'Runtime.exceptionThrown') exceptions.push(msg.params.exceptionDetails.text + ' ' + (msg.params.exceptionDetails.exception?.description || ''));
  if (msg.method === 'Runtime.consoleAPICalled' && msg.params.type === 'error') exceptions.push('console.error: ' + msg.params.args.map(a => a.value ?? a.description).join(' '));
};
const send = (method, params = {}) => new Promise(res => { const id = nextId++; pending.set(id, res); ws.send(JSON.stringify({ id, method, params })); });
const evaluate = async (expression) => {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (r.result?.exceptionDetails) throw new Error('eval error: ' + JSON.stringify(r.result.exceptionDetails));
  return r.result?.result?.value;
};
const sleep = ms => new Promise(r => setTimeout(r, ms));

const MOCK = `(() => {
  const encoder = new TextEncoder(), decoder = new TextDecoder();
  const valves = new Array(8).fill(false);
  let ctrl = null, pending = '';
  const stateLine = () => 'STATE ' + valves.map(v => v ? '1' : '0').join('');
  const emit = s => { if (!ctrl) return; try { ctrl.enqueue(encoder.encode(s)); } catch (e) { /* stream closed by the app */ } };
  function handleLine(line) {
    line = line.trim().toUpperCase();
    if (!line) return;
    if (line === 'PING') { emit('PONG\\r\\n'); return; }
    if (line === 'STATUS') { emit(stateLine() + '\\r\\n'); return; }
    if (line === 'OFF' || line === 'ALL OFF') { valves.fill(false); emit('OK ALL OFF\\r\\n' + stateLine() + '\\r\\n'); return; }
    let m = /^M([1-8]) (ON|OFF|1|0)$/.exec(line);
    if (m) { const n = +m[1] - 1, on = (m[2] === 'ON' || m[2] === '1'); valves[n] = on; emit('OK M' + (n + 1) + (on ? ' ON' : ' OFF') + '\\r\\n' + stateLine() + '\\r\\n'); return; }
    m = /^TOGGLE M([1-8])$/.exec(line);
    if (m) { const n = +m[1] - 1; valves[n] = !valves[n]; emit('OK M' + (n + 1) + (valves[n] ? ' ON' : ' OFF') + '\\r\\n' + stateLine() + '\\r\\n'); return; }
    emit('ERR unknown command: ' + line + '\\r\\n');
  }
  const port = {
    _readable: null, _writable: null, _open: false,
    get readable() { return this._readable; },
    get writable() { return this._writable; },
    getInfo() { return { usbVendorId: 0x1a86, usbProductId: 0x7523 }; },
    async open(opts) {
      if (this._open) throw new Error('InvalidStateError: already open');
      this._open = true; window.__baud = opts.baudRate;
      this._readable = new ReadableStream({ start(c) { ctrl = c; setTimeout(() => emit('READY ValveController 1.0\\r\\nBOARD1 0x60 OK M1-M4\\r\\nBOARD2 0x64 OK M5-M8\\r\\n' + stateLine() + '\\r\\n'), 60); } });
      this._writable = new WritableStream({ write(chunk) {
        const s = decoder.decode(chunk);
        window.__tx = (window.__tx || '') + s;
        pending += s; let i;
        while ((i = pending.indexOf('\\n')) >= 0) { const line = pending.slice(0, i); pending = pending.slice(i + 1); setTimeout(() => handleLine(line), 5); }
      } });
    },
    async close() { this._open = false; try { if (ctrl) ctrl.close(); } catch {} ctrl = null; this._readable = null; this._writable = null; window.__closed = true; },
    addEventListener() {}, removeEventListener() {}
  };
  Object.defineProperty(navigator, 'serial', { value: {
    async getPorts() { return [port]; },
    async requestPort() { return port; },
    addEventListener() {}, removeEventListener() {}
  }, configurable: true });
  window.__mockValves = valves;
})();`;

let pass = 0, fail = 0;
const check = (name, cond, extra = '') => { if (cond) { pass++; console.log('  ok  ' + name); } else { fail++; console.log('  FAIL ' + name + (extra ? '  -> ' + extra : '')); } };

await send('Runtime.enable');
await send('Page.enable');
await send('Page.addScriptToEvaluateOnNewDocument', { source: MOCK });
await send('Page.reload', { ignoreCache: true });
await sleep(900);

console.log('-- initial state');
check('dropdown has port option + add option', await evaluate(`document.querySelector('#portSelect').options.length`) === 2);
check('port label names the CH340', (await evaluate(`document.querySelector('#portSelect').options[0].textContent`)).includes('WCH CH340 (1a86:7523)'));
check('add option present', (await evaluate(`document.querySelector('#portSelect').options[1].textContent`)).includes('Add new port'));
check('Connect enabled', await evaluate(`!document.querySelector('#btnConnect').disabled`));
check('Disconnect disabled', await evaluate(`document.querySelector('#btnDisconnect').disabled`));
check('8 valve tiles exist', await evaluate(`document.querySelectorAll('.valve').length`) === 8);
check('tiles disabled before connect', await evaluate(`[...document.querySelectorAll('.valve')].every(b => b.disabled)`));
check('M5 tile says board 2 (0x64) · M1', (await evaluate(`document.querySelector('[data-n="5"] .vsub').textContent`)) === 'board 2 (0x64) · M1');
check('M8 tile says board 2 (0x64) · M4', (await evaluate(`document.querySelector('[data-n="8"] .vsub').textContent`)) === 'board 2 (0x64) · M4');
check('M1 tile says board 1 (0x60) · M1', (await evaluate(`document.querySelector('[data-n="1"] .vsub').textContent`)) === 'board 1 (0x60) · M1');
check('Web Serial banner hidden', await evaluate(`document.querySelector('#unsupported').classList.contains('hidden')`));

console.log('-- connect');
await evaluate(`document.querySelector('#btnConnect').click()`);
await sleep(700);
check('baud rate is 115200', await evaluate(`window.__baud`) === 115200);
check('status shows connected', (await evaluate(`document.querySelector('#statusText').textContent`)).startsWith('Connected'), await evaluate(`document.querySelector('#statusText').textContent`));
check('status pill is ok', (await evaluate(`document.querySelector('#status').className`)).includes('ok'));
check('tiles enabled after STATE', await evaluate(`[...document.querySelectorAll('.valve')].every(b => !b.disabled)`));
check('Select disabled while connected', await evaluate(`document.querySelector('#portSelect').disabled`));
check('Disconnect enabled', await evaluate(`!document.querySelector('#btnDisconnect').disabled`));
check('log has READY + STATE', (await evaluate(`document.querySelector('#log').textContent`)).includes('READY ValveController 1.0'));

console.log('-- toggles');
await evaluate(`document.querySelector('[data-n="3"]').click()`);
await sleep(150);
check('M3 ON sent', await evaluate(`window.__mockValves[2] === true`));
check('M3 tile pressed', await evaluate(`document.querySelector('[data-n="3"]').getAttribute('aria-pressed')`) === 'true');
check('M3 tile badge ON', await evaluate(`document.querySelector('[data-n="3"] .vstate').textContent`) === 'ON');
check('log shows TX M3 ON + RX STATE 00100000', /TX M3 ON/.test(await evaluate(`document.querySelector('#log').textContent`)) && /RX STATE 00100000/.test(await evaluate(`document.querySelector('#log').textContent`)));

await evaluate(`document.querySelector('[data-n="5"]').click()`);
await sleep(150);
check('M5 ON reaches board-2 channel (mock index 4)', await evaluate(`window.__mockValves[4] === true`));
check('M5 tile pressed, M3 still pressed', await evaluate(`document.querySelector('[data-n="5"]').getAttribute('aria-pressed') === 'true' && document.querySelector('[data-n="3"]').getAttribute('aria-pressed') === 'true'`));

await evaluate(`document.dispatchEvent(new KeyboardEvent('keydown', { key: '8' }))`);
await sleep(150);
check('key 8 toggles M8', await evaluate(`window.__mockValves[7] === true`));
await evaluate(`document.querySelector('[data-n="3"]').click()`);
await sleep(150);
check('M3 OFF works', await evaluate(`window.__mockValves[2] === false && document.querySelector('[data-n="3"] .vstate').textContent === 'OFF'`));

console.log('-- all off + heartbeat');
await evaluate(`document.querySelector('#btnAllOff').click()`);
await sleep(150);
check('All OFF releases every mock valve', await evaluate(`window.__mockValves.every(v => v === false)`));
check('all tiles show OFF', await evaluate(`[...document.querySelectorAll('.valve')].every(b => b.getAttribute('aria-pressed') === 'false')`));
await sleep(1300);
check('heartbeat sends PING', (await evaluate(`window.__tx`)).includes('PING\n'));

console.log('-- disconnect');
await evaluate(`document.querySelector('#btnDisconnect').click()`);
await sleep(600);
check('status Disconnected', await evaluate(`document.querySelector('#statusText').textContent`) === 'Disconnected');
check('tiles disabled again', await evaluate(`[...document.querySelectorAll('.valve')].every(b => b.disabled)`));
check('Connect enabled again', await evaluate(`!document.querySelector('#btnConnect').disabled`));
check('port closed', await evaluate(`window.__closed === true`));
check('ALL OFF was sent before closing', /ALL OFF/.test(await evaluate(`window.__tx || ''`)));

console.log('-- screenshot in ON state');
await evaluate(`document.querySelector('#btnConnect').click()`);
await sleep(700);
await evaluate(`document.querySelector('[data-n="2"]').click(); document.querySelector('[data-n="5"]').click(); document.querySelector('[data-n="8"]').click();`);
await sleep(250);
const shot = await send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
fs.writeFileSync(process.argv[3] || 'preview.png', Buffer.from(shot.result.data, 'base64'));
check('no JS exceptions', exceptions.length === 0, exceptions.join(' | '));

console.log(`\n${pass} passed, ${fail} failed`);
ws.close();
process.exit(fail ? 1 : 0);
