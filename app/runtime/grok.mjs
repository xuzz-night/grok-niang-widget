// Grok Build weekly credit reader for the Grok 娘 widget.
// Session stays in ~/.grok/auth.json and is never written into status.json.
import fs from 'node:fs';
import https from 'node:https';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import tls from 'node:tls';

const CREDITS_URL = 'https://grok.com/grok_api_v2.GrokBuildBilling/GetGrokCreditsConfig';
const PLAN_URL = 'https://grok.com/rest/subscriptions';
const CACHE_MS = 20000;
const REQUEST_TIMEOUT_MS = 20000;
const FALLBACK_PROXY = 'http://127.0.0.1:10808';

let cache = {at: 0, account: '', value: null};
let cachedAgent = null;
let cachedAgentKey = '';

function grokHome(env) {
  return env.GROK_HOME || path.join(os.homedir(), '.grok');
}

function clientVersion(env) {
  try {
    const raw = fs.readFileSync(path.join(grokHome(env), '.metadata_version'), 'utf8').trim();
    if (/^\d+\.\d+\.\d+/.test(raw)) return raw;
  } catch {}
  return '1.0.92';
}

function readSession(env) {
  let raw;
  try {
    raw = JSON.parse(fs.readFileSync(path.join(grokHome(env), 'auth.json'), 'utf8').replace(/^\uFEFF/, ''));
  } catch {
    return null;
  }
  const preferred = env.GROK_ACCOUNT_EMAIL || '';
  const entries = Object.values(raw || {}).filter(value => value && typeof value === 'object' && value.key);
  const entry = (preferred && entries.find(value => value.email === preferred)) || entries[0];
  if (!entry) return null;
  return {key: String(entry.key), email: entry.email || null, account: entry.user_id || entry.email || 'grok'};
}

function proxyReachable(host, port) {
  return new Promise(resolve => {
    const socket = net.connect({host, port});
    const done = ok => {
      socket.destroy();
      resolve(ok);
    };
    socket.setTimeout(400, () => done(false));
    socket.once('connect', () => done(true));
    socket.once('error', () => done(false));
  });
}

async function proxySettings(env) {
  if (env.GROK_DISABLE_HTTP_PROXY === '1') return null;
  const candidates = [
    env.GROK_HTTP_PROXY,
    env.HTTPS_PROXY,
    env.https_proxy,
    env.HTTP_PROXY,
    env.http_proxy,
    FALLBACK_PROXY,
  ].filter(Boolean);
  for (const raw of candidates) {
    try {
      const url = new URL(raw);
      const host = url.hostname;
      const port = Number(url.port || (url.protocol === 'https:' ? 443 : 80));
      if (!host || !Number.isFinite(port)) continue;
      if (await proxyReachable(host, port)) return {host, port};
    } catch {}
  }
  return null;
}

function tunnelAgent(proxy) {
  const key = proxy.host + ':' + proxy.port;
  if (cachedAgent && cachedAgentKey === key) return cachedAgent;
  const agent = new https.Agent({keepAlive: true, maxSockets: 4});
  agent.createConnection = (options, callback) => {
    const targetHost = options.host || options.hostname;
    const targetPort = Number(options.port || 443);
    const socket = net.connect(proxy.port, proxy.host);
    socket.setNoDelay(true);
    const fail = error => {
      socket.destroy();
      callback(error);
    };
    socket.once('error', fail);
    socket.once('connect', () => {
      socket.write([
        'CONNECT ' + targetHost + ':' + targetPort + ' HTTP/1.1',
        'Host: ' + targetHost + ':' + targetPort,
        '',
        '',
      ].join('\r\n'));
      let buffer = '';
      const onData = chunk => {
        buffer += chunk.toString('latin1');
        const end = buffer.indexOf('\r\n\r\n');
        if (end === -1) {
          if (buffer.length > 16384) fail(new Error('proxy CONNECT header too large'));
          return;
        }
        socket.removeListener('data', onData);
        socket.removeListener('error', fail);
        const statusLine = buffer.slice(0, buffer.indexOf('\r\n'));
        if (!/^HTTP\/1\.[01] 200/.test(statusLine)) {
          fail(new Error('proxy CONNECT failed: ' + statusLine));
          return;
        }
        const secure = tls.connect({socket, servername: targetHost, ALPNProtocols: ['http/1.1']}, () => callback(null, secure));
        secure.once('error', error => callback(error));
      };
      socket.on('data', onData);
    });
    return undefined;
  };
  cachedAgent = agent;
  cachedAgentKey = key;
  return agent;
}

async function requestRaw(urlString, {method = 'GET', headers = {}, body, timeoutMs = REQUEST_TIMEOUT_MS, env = process.env} = {}) {
  const url = new URL(urlString);
  const payload = body == null ? undefined : Buffer.from(body);
  const proxy = await proxySettings(env);
  return new Promise((resolve, reject) => {
    const request = https.request({
      protocol: url.protocol,
      hostname: url.hostname,
      port: url.port || 443,
      path: url.pathname + url.search,
      method,
      headers: {
        ...headers,
        ...(payload ? {'content-length': payload.length} : {}),
        'accept-encoding': 'identity',
      },
      agent: proxy ? tunnelAgent(proxy) : undefined,
    }, response => {
      const chunks = [];
      response.on('data', chunk => chunks.push(chunk));
      response.on('end', () => {
        const buffer = Buffer.concat(chunks);
        resolve({
          status: response.statusCode ?? 0,
          headers: response.headers || {},
          buffer,
          text: buffer.toString('utf8'),
        });
      });
      response.on('error', reject);
    });
    request.setTimeout(timeoutMs, () => request.destroy(Object.assign(new Error('request timed out'), {name: 'AbortError'})));
    request.on('error', reject);
    request.end(payload);
  });
}

function readVarint(buffer, offset) {
  let value = 0n;
  let shift = 0n;
  let cursor = offset;
  while (cursor < buffer.length && shift <= 70n) {
    const byte = buffer[cursor];
    value += BigInt(byte & 0x7f) << shift;
    cursor += 1;
    if ((byte & 0x80) === 0) return {value, next: cursor};
    shift += 7n;
  }
  return null;
}

function grpcMessage(buffer) {
  if (!buffer || buffer.length < 5 || buffer[0] !== 0) return null;
  const length = buffer.readUInt32BE(1);
  if (length < 0 || 5 + length > buffer.length) return null;
  return buffer.subarray(5, 5 + length);
}

function decodeMessage(buffer) {
  const fields = new Map();
  let offset = 0;
  while (offset < buffer.length) {
    const key = readVarint(buffer, offset);
    if (!key || key.value > 0xffffffffn) return null;
    const field = Number(key.value >> 3n);
    const wire = Number(key.value & 7n);
    offset = key.next;
    let value;
    if (wire === 0) {
      const decoded = readVarint(buffer, offset);
      if (!decoded || decoded.value > Number.MAX_SAFE_INTEGER) return null;
      value = {wire, value: Number(decoded.value)};
      offset = decoded.next;
    } else if (wire === 5) {
      if (offset + 4 > buffer.length) return null;
      value = {wire, value: buffer.readFloatLE(offset)};
      offset += 4;
    } else if (wire === 1) {
      if (offset + 8 > buffer.length) return null;
      value = {wire, value: buffer.readDoubleLE(offset)};
      offset += 8;
    } else if (wire === 2) {
      const length = readVarint(buffer, offset);
      if (!length || length.value > 1024n * 1024n) return null;
      const start = length.next;
      const end = start + Number(length.value);
      if (end > buffer.length) return null;
      value = {wire, value: buffer.subarray(start, end)};
      offset = end;
    } else {
      return null;
    }
    const existing = fields.get(field);
    if (existing) existing.push(value);
    else fields.set(field, [value]);
  }
  return fields;
}

function first(fields, field, wire) {
  return fields?.get(field)?.find(value => value.wire === wire)?.value ?? null;
}

function messageField(fields, field) {
  const value = first(fields, field, 2);
  return value ? decodeMessage(value) : null;
}

function timestampSeconds(fields) {
  const seconds = first(fields, 1, 0);
  const nanos = first(fields, 2, 0) ?? 0;
  if (!Number.isSafeInteger(seconds) || seconds <= 0) return null;
  if (!Number.isSafeInteger(nanos) || nanos < 0 || nanos >= 1e9) return null;
  return seconds + nanos / 1e9;
}

function finitePercent(value) {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0 && value <= 100 ? value : null;
}

export function parseGrokCredits(buffer) {
  const payload = grpcMessage(buffer);
  const root = payload && decodeMessage(payload);
  const config = messageField(root, 1);
  if (!config) throw new Error('Grok 额度接口未返回周额度');
  const usedPercent = finitePercent(first(config, 1, 5));
  const resetsAt = timestampSeconds(messageField(config, 5));
  const periodStart = timestampSeconds(messageField(config, 4));
  if (usedPercent === null || resetsAt === null) throw new Error('Grok 周额度数值无效');
  return {
    usedPercent: Math.round(usedPercent * 10) / 10,
    remainingPercent: Math.round((100 - usedPercent) * 10) / 10,
    periodStart: periodStart === null ? null : Math.round(periodStart),
    resetsAt: Math.round(resetsAt),
  };
}

function planLabel(payload) {
  const plan = payload?.dominantPlan?.plan || payload?.subscriptions?.[0]?.plan || payload?.subscriptions?.[0]?.tier || null;
  // Oct 2026: the $30 SuperGrok tier is sold as Premium. The API slug is still "supergrok".
  const labels = {
    supergrok: 'Premium',
    grokpro: 'Premium',
    subscriptiontiergrokpro: 'Premium',
    premium: 'Premium',
    plus: 'Plus',
    super: 'Super',
    ultra: 'Ultra',
    premiumplus: 'Premium+',
    subscriptiontierxpremiumplus: 'Premium+',
    supergrokpro: 'Super',
    supergrokheavy: 'Super',
  };
  const normalized = String(plan || '').replace(/[^a-z]/gi, '').toLowerCase();
  return labels[normalized] || (plan ? String(plan) : null);
}

function authHeaders(session, env) {
  const version = clientVersion(env);
  return {
    authorization: 'Bearer ' + session.key,
    'x-xai-token-auth': 'xai-grok-cli',
    'x-grok-client-version': version,
    'user-agent': 'grok-cli/' + version,
  };
}

export async function fetchGrok({now = Date.now(), requestImpl = requestRaw, env = process.env} = {}) {
  const base = {
    providerActive: true,
    modelProvider: 'grok',
    model: 'grok',
    windowMinutes: 10080,
    observedAt: now,
  };
  const session = readSession(env);
  if (!session) return {...base, ok: false, error: '未登录 Grok（先运行 grok login）'};
  if (cache.value && cache.account === session.account && now - cache.at < CACHE_MS) {
    return {...cache.value, ...base, cached: true};
  }
  try {
    const credits = await requestImpl(CREDITS_URL, {
      method: 'POST',
      headers: {...authHeaders(session, env), 'content-type': 'application/grpc-web+proto', 'x-grpc-web': '1'},
      body: Buffer.from([0, 0, 0, 0, 0]),
      env,
    });
    const grpcStatus = Number(credits.headers?.['grpc-status'] ?? credits.headers?.['Grpc-Status'] ?? NaN);
    const grpcMessage = decodeURIComponent(String(credits.headers?.['grpc-message'] || credits.headers?.['Grpc-Message'] || ''));
    if (credits.status === 401 || credits.status === 403 || grpcStatus === 7 || grpcStatus === 16 || /unauthenticated|bad-credentials|expired/i.test(grpcMessage)) {
      throw new Error('Grok 登录已过期，请运行 grok login');
    }
    if (credits.status !== 200) throw new Error('Grok 额度接口返回 HTTP ' + credits.status);
    if (!credits.buffer || credits.buffer.length === 0) {
      throw new Error(grpcMessage || 'Grok 额度接口返回空数据');
    }
    const parsed = parseGrokCredits(credits.buffer);
    let plan = null;
    try {
      const subscriptions = await requestImpl(PLAN_URL, {headers: authHeaders(session, env), env});
      if (subscriptions.status === 200) plan = planLabel(JSON.parse(subscriptions.text));
    } catch {}
    const value = {...base, ok: true, plan, email: session.email, ...parsed, error: null};
    cache = {at: now, account: session.account, value};
    return value;
  } catch (error) {
    const stale = cache.value && cache.account === session.account ? cache.value : null;
    const aborted = error?.name === 'AbortError';
    return {
      ...base,
      ...(stale ? {
        plan: stale.plan,
        email: stale.email,
        usedPercent: stale.usedPercent,
        remainingPercent: stale.remainingPercent,
        periodStart: stale.periodStart,
        resetsAt: stale.resetsAt,
      } : {}),
      ok: false,
      stale: !!stale,
      error: aborted ? 'Grok 额度请求超时' : (error?.message || 'Grok 额度读取失败'),
    };
  }
}
