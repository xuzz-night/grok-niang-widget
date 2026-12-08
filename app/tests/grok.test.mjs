import test from 'node:test';
import assert from 'node:assert/strict';
import {fetchGrok, parseGrokCredits} from '../runtime/grok.mjs';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

function field(number, wire, value) {
  const key = (number << 3) | wire;
  if (wire === 5) {
    const out = Buffer.alloc(5);
    out[0] = key;
    out.writeFloatLE(value, 1);
    return out;
  }
  if (wire === 0) {
    const bytes = [];
    let rest = BigInt(value);
    do {
      let byte = Number(rest & 0x7fn);
      rest >>= 7n;
      if (rest) byte |= 0x80;
      bytes.push(byte);
    } while (rest);
    return Buffer.from([key, ...bytes]);
  }
  if (wire === 2) {
    const body = Buffer.isBuffer(value) ? value : Buffer.from(value);
    return Buffer.concat([Buffer.from([key]), Buffer.from([body.length]), body]);
  }
  throw new Error('unsupported wire');
}

function timestamp(seconds, nanos) {
  return Buffer.concat([field(1, 0, seconds), field(2, 0, nanos)]);
}

function creditsFrame({used = 2, start = 1796015715, end = 1796620515, nanos = 968000000} = {}) {
  const config = Buffer.concat([
    field(1, 5, used),
    field(4, 2, timestamp(start, nanos)),
    field(5, 2, timestamp(end, nanos)),
  ]);
  const payload = field(1, 2, config);
  const frame = Buffer.alloc(5 + payload.length);
  frame.writeUInt32BE(payload.length, 1);
  payload.copy(frame, 5);
  return frame;
}

test('Grok credits frame reports weekly remaining percent and reset time', () => {
  const parsed = parseGrokCredits(creditsFrame());
  assert.equal(parsed.usedPercent, 2);
  assert.equal(parsed.remainingPercent, 98);
  assert.equal(parsed.resetsAt, 1796620516);
  assert.equal(parsed.periodStart, 1796015716);
});

test('Grok fetch uses the signed-in session without persisting the token', async () => {
  const grokHome = fs.mkdtempSync(path.join(os.tmpdir(), 'grok-niang-'));
  fs.writeFileSync(path.join(grokHome, 'auth.json'), JSON.stringify({acct: {key: 'secret-token', email: 'user@example.com', user_id: 'user-1'}}));
  fs.writeFileSync(path.join(grokHome, '.metadata_version'), '1.0.92\n');
  const calls = [];
  try {
    const result = await fetchGrok({
      now: 1771000000000,
      env: {GROK_HOME: grokHome, GROK_DISABLE_HTTP_PROXY: '1'},
      requestImpl: async (url, options) => {
        calls.push({url, method: options.method || 'GET', authorization: options.headers.authorization});
        if (url.endsWith('GetGrokCreditsConfig')) return {status: 200, buffer: creditsFrame({used: 12.5})};
        return {status: 200, text: JSON.stringify({dominantPlan: {plan: 'supergrok'}}), buffer: Buffer.alloc(0)};
      },
    });
    assert.equal(result.ok, true);
    assert.equal(result.remainingPercent, 87.5);
    assert.equal(result.plan, 'SuperGrok');
    assert.equal(result.email, 'user@example.com');
    assert.equal(calls[0].authorization, 'Bearer secret-token');
    assert.equal(fs.readFileSync(path.join(grokHome, 'auth.json'), 'utf8').includes('secret-token'), true);
  } finally {
    fs.rmSync(grokHome, {recursive: true, force: true});
  }
});
