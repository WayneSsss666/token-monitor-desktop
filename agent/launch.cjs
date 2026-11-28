'use strict';

const path = require('node:path');
const { config, settings: readSettings, shared } = require('./vendor.cjs');
const { parseLimitProviders } = shared('limits/collector');
const { defaultDeviceId } = shared('config');
const feed = config();
const settings = readSettings();
const hubUrl = 'http://127.0.0.1:' + feed.port;

if (feed.host !== '127.0.0.1' || !Number.isInteger(feed.port) ||
    !/^[a-f0-9]{64}$/.test(feed.secret) || settings.hubUrl !== hubUrl) {
  throw new Error('The background collector requires the existing authenticated local feed.');
}

const scanRoots = Object.entries(settings.customScanPaths || {}).flatMap(([client, paths]) => {
  if (!/^[a-z0-9-]+$/.test(client) || !Array.isArray(paths)) return [];
  return paths.filter(dir => typeof dir === 'string' && path.isAbsolute(dir) && !/[,\r\n]/.test(dir))
    .map(dir => client + ':' + dir);
});

Object.assign(process.env, {
  TOKEN_MONITOR_HUB_URL: hubUrl,
  TOKEN_MONITOR_SECRET: feed.secret,
  TOKEN_MONITOR_DEVICE_ID: settings.deviceId || defaultDeviceId(),
  TOKEN_MONITOR_INTERVAL_MS: '60000',
  TOKEN_MONITOR_WATCH: '1',
  TOKEN_MONITOR_LIMITS_REFRESH_MODE: 'fixed',
  TOKEN_MONITOR_LIMITS_REFRESH_MS: '60000',
  TOKEN_MONITOR_LIMIT_PROVIDERS: parseLimitProviders(settings.limitProviders ?? 'codex,claude,antigravity,deepseek').join(','),
  TOKEN_MONITOR_SYNC_SESSION_TITLES: '0',
  ...(settings.clients == null ? {} : { TOKEN_MONITOR_CLIENTS: settings.clients }),
  TOKEN_MONITOR_ALL_TIME_SINCE: settings.allTimeSince || '2024-01-01',
  TOKEN_MONITOR_HISTORY_ENABLED: settings.historyEnabled === false ? '0' : '1',
  TOKEN_MONITOR_PROJECTS_ENABLED: settings.projectsEnabled === false ? '0' : '1',
  TOKEN_MONITOR_SESSION_USAGE_ARCHIVE_ENABLED: settings.sessionUsageArchiveEnabled === false ? '0' : '1',
  TOKSCALE_EXTRA_DIRS: scanRoots.join(','),
});

require('./agent.js');
