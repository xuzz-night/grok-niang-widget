import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {fetchGrok} from './grok.mjs';

const appDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const configPath = path.join(appDir, 'installation.json');
if (!fs.existsSync(configPath)) {
  console.error('Please run Install.ps1 first.');
  process.exit(1);
}
const config = JSON.parse(fs.readFileSync(configPath, 'utf8').replace(/^\uFEFF/, ''));
const dataDir = config.dataDir;
fs.mkdirSync(dataDir, {recursive: true});
const statusFile = path.join(dataDir, 'status.json');
const healthFile = path.join(dataDir, 'worker-status.json');
const refreshFlag = path.join(dataDir, 'refresh.flag');

function writeJson(file, value) {
  const temp = file + '.' + process.pid + '.tmp';
  fs.writeFileSync(temp, JSON.stringify(value, null, 2));
  fs.renameSync(temp, file);
}

function readStatus() {
  try {
    return JSON.parse(fs.readFileSync(statusFile, 'utf8').replace(/^\uFEFF/, ''));
  } catch {
    return null;
  }
}

async function refresh(force = false) {
  const previous = readStatus();
  writeJson(healthFile, {ok: true, busy: true, at: Date.now(), pid: process.pid});
  if (!force && previous?.ok && previous?.checkedAt && Date.now() - previous.checkedAt < 15000) {
    writeJson(healthFile, {ok: true, busy: false, at: Date.now(), pid: process.pid, cached: true});
    return previous;
  }
  const grok = await fetchGrok().catch(error => ({
    ok: false,
    providerActive: true,
    error: 'Grok 额度读取失败：' + (error?.message || '未知错误'),
  }));
  const status = {
    ok: !!grok.ok,
    queryOk: !!grok.ok,
    source: 'grok-build',
    checkedAt: Date.now(),
    activeProvider: 'grok',
    activeModel: grok.model || 'grok',
    grok,
    error: grok.ok ? null : (grok.error || '暂无法读取 Grok 周额度'),
  };
  writeJson(statusFile, status);
  writeJson(healthFile, {ok: true, busy: false, at: Date.now(), pid: process.pid});
  return status;
}

writeJson(healthFile, {ok: true, busy: false, at: Date.now(), pid: process.pid, started: true});
await refresh(true);

setInterval(() => {
  refresh(false).catch(() => {});
}, 30000);

setInterval(() => {
  try {
    if (fs.existsSync(refreshFlag)) {
      fs.unlinkSync(refreshFlag);
      refresh(true).catch(() => {});
    }
  } catch {}
}, 800);

process.on('SIGINT', () => process.exit(0));
process.on('SIGTERM', () => process.exit(0));
