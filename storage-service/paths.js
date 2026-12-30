const path = require('path');

// systemd sets this to /var/lib/cs2-storage, the only folder the service may
// write to. During development it's this folder.
const STATE_DIR = process.env.STATE_DIRECTORY || __dirname;

module.exports = {
  TOKEN_FILE: path.join(STATE_DIR, '.refresh_token'),
  CATALOG_FILE: path.join(STATE_DIR, '.item_catalog.json'),
};
