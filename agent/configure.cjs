'use strict';

const path = require('node:path');
const { config, settings, shared, support } = require('./vendor.cjs');
const { sharedDataDir } = shared('config');
const { CredentialStore, persistSettingsAndCredentials, writePrivateJsonAtomic } = shared('credentialStore');
const fs = require('node:fs');

const store = new CredentialStore(sharedDataDir());
const settingsPath = path.join(sharedDataDir(), 'settings.json');
const statePath = path.join(support, 'previous-settings.json');
const feed = config();
const url = 'http://127.0.0.1:' + feed.port;
const previous = { ...settings(), ...store.settingsCredentials() };
const next = { ...previous };

switch (process.argv[2]) {
  case 'connect': {
    if (fs.existsSync(statePath)) throw new Error('An existing installer backup is present.');
    if ((previous.hubMode && previous.hubMode !== 'local') || (previous.hubUrl && previous.hubUrl !== url)) {
      throw new Error('Token Monitor already uses a different sync destination.');
    }
    const installed = {
      hubMode: 'client', hubUrl: url, secret: feed.secret, activeHubProfileId: '', hubSyncSessionTitles: false,
    };
    const before = Object.fromEntries(Object.keys(installed).filter(key => Object.hasOwn(previous, key))
      .map(key => [key, previous[key]]));
    writePrivateJsonAtomic(statePath, { before, keys: Object.keys(installed) });
    Object.assign(next, installed);
    break;
  }
  case 'restore': {
    if (!fs.existsSync(statePath) || previous.hubMode !== 'client' || previous.hubUrl !== url ||
        previous.secret !== feed.secret) process.exit(0);
    const state = JSON.parse(fs.readFileSync(statePath, 'utf8'));
    for (const key of state.keys) {
      if (Object.hasOwn(state.before, key)) next[key] = state.before[key];
      else delete next[key];
    }
    break;
  }
  default: throw new Error('Expected connect or restore.');
}

persistSettingsAndCredentials({ store, settingsPath, settings: next, previousSettings: previous });
