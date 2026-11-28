'use strict';

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const app = process.env.TM_VENDOR_APP;
if (!app || !path.isAbsolute(app)) throw new Error('Token Monitor installation path is missing.');
const archive = path.join(app, 'Contents', 'Resources', 'app.asar');
const support = process.env.TM_DESKTOP_HOME || path.join(os.homedir(), 'Library', 'Application Support', 'Token Monitor Desktop Companion');
if (!path.isAbsolute(support)) throw new Error('Expected an absolute support directory.');

function read(pathname) {
  return JSON.parse(fs.readFileSync(pathname, 'utf8'));
}

function config() {
  const value = read(path.join(support, 'feed-config.json'));
  if (value.host !== '127.0.0.1' || !Number.isInteger(value.port) ||
      value.port < 1024 || value.port > 65535 || !/^[a-f0-9]{64}$/.test(value.secret)) {
    throw new Error('Expected an authenticated loopback feed.');
  }
  return value;
}

function settings() { return read(path.join(shared('config').sharedDataDir(), 'settings.json')); }
function vendor(name) { return require(path.join(archive, 'src', name)); }
function shared(name) { return vendor('shared/' + name); }

module.exports = { config, settings, shared, support, vendor };
