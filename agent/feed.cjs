'use strict';

const fs = require('node:fs');
const path = require('node:path');
const { config: readConfig, settings, shared, support, vendor } = require('./vendor.cjs');
const { createHub } = vendor('hub/server.js');
const { buildMacWidgetSnapshot } = shared('macWidgetSnapshot.js');
const { projectModelAliasStats } = vendor('electron/modelAliasPresentation.js');

const expectedHost = '127.0.0.1';
const config = readConfig();
const hub = createHub({
  host: expectedHost,
  port: config.port,
  secret: config.secret,
  deployment: 'desktop-local',
  syncSessionTitles: false,
  dataFile: path.join(support, 'local-hub-data.json'),
});

function publish(stats) {
  if (!stats?.periods?.today || !Array.isArray(stats.devices) || stats.devices.length === 0) return;

  const selection = settings();
  const presented = projectModelAliasStats(stats, selection.modelAliases, { grouping: selection.modelAliasGrouping });
  const historyPayload = hub.getHistory();
  const history = historyPayload?.history ?? historyPayload;
  const snapshot = buildMacWidgetSnapshot(presented, { presentation: config.presentation, history });
  const quota = snapshot.quota.filter(row => row.status === 'ok' && (row.balance || row.windows.length));
  const payload = {
    schemaVersion: snapshot.schemaVersion,
    generatedAt: snapshot.generatedAt,
    status: snapshot.status,
    periods: { day: snapshot.periods.day },
    quota: quota.map(({ instanceId, provider, displayName, accountLabel, status, updatedAt, isCurrentAccount, balance, windows }) => ({
      instanceId, provider, displayName, accountLabel, status, updatedAt, isCurrentAccount, balance, windows,
    })),
    presentation: snapshot.presentation,
    vendors: snapshot.vendors,
  };
  const file = path.join(support, 'snapshot.json');
  const temp = file + '.new';
  try {
    fs.writeFileSync(temp, JSON.stringify(payload) + '\n', { mode: 0o600 });
    fs.renameSync(temp, file);
  } finally {
    fs.rmSync(temp, { force: true });
  }
}

hub.onStats(stats => {
  try {
    publish(stats);
  } catch (error) {
    console.error('Desktop snapshot export failed:', error.code || error.name);
  }
});

hub.start().then(() => {
  const address = hub.server.address();
  if (address.address !== expectedHost) throw new Error('Unexpected data feed address');
  publish(hub.getStats());
}).catch(error => {
  console.error('Desktop data feed failed:', error.code || error.name);
  process.exitCode = 1;
  return hub.stop();
});

for (const signal of ['SIGTERM', 'SIGINT']) {
  process.once(signal, () => { void hub.stop().finally(() => process.exit()); });
}
