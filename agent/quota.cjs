'use strict';

const { isDeepStrictEqual } = require('node:util');
const { shared } = require('./vendor.cjs');
const { sharedDataDir } = shared('config');
const { CredentialStore } = shared('credentialStore');
const store = new CredentialStore(sharedDataDir());

function withAccountSlots(options) {
  const settings = store.settingsCredentials();
  return {
    ...options,
    ...Object.fromEntries(Object.entries(settings).filter(([key, value]) =>
      key.endsWith('AccountSlots') && Array.isArray(value))),
    antigravityLocalLimitsEnabled: !settings.antigravityAccountSlots?.some(slot => slot.enabled !== false),
  };
}

function preserveRenewal({ account, credentials, previous }) {
  const document = store.readDocument();
  const settings = store.settingsCredentials(document);
  const slot = settings.antigravityAccountSlots?.find(item => item.id === account?.id);
  if (!slot?.owner || slot.enabled === false || !credentials ||
      !isDeepStrictEqual(slot.owner.credential, previous)) return false;

  slot.owner.credential = credentials;
  store.replaceSettingsCredentials(settings, document);
  return true;
}

function quotaDependencies(base) {
  return {
    resolveConfigSnapshot: () => withAccountSlots(base),
    onAntigravityCredentialsRenewed: preserveRenewal,
  };
}

module.exports = { withAccountSlots, quotaDependencies };
