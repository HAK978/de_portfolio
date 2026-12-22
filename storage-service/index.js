// Storage service entry point: logs in to Steam, loads the item catalog and
// serves the HTTP API from app.js.

const SteamUser = require('steam-user');
const GlobalOffensive = require('globaloffensive');
const { LoginSession, EAuthTokenPlatformType } = require('steam-session');
const path = require('path');
const readline = require('readline');
const { createApp } = require('./app');
const { ItemCatalog } = require('./itemCatalog');
const { ItemResolver } = require('./itemResolver');
const metrics = require('./metrics');
const { createSteamConnection } = require('./steamConnection');
const { readToken, writeToken, tokenExpiryMs, shouldRenew } = require('./token');

// ── Config (env vars; see DEPLOY.md) ──────────────────────
const PORT = Number(process.env.PORT) || 3456;
// Loopback by default: Caddy terminates TLS on the same machine and
// proxies to localhost. Set HOST=0.0.0.0 only for LAN development.
const HOST = process.env.HOST || '127.0.0.1';
const API_KEY = process.env.API_KEY || '';
const ALLOW_NO_AUTH = process.env.ALLOW_NO_AUTH === '1';
const REFRESH_TOKEN_ENV = process.env.REFRESH_TOKEN || '';
const TOKEN_FILE = path.join(__dirname, '.refresh_token');
const CATALOG_FILE = path.join(__dirname, '.item_catalog.json');

// ── Steam ─────────────────────────────────────────────────
// renewRefreshTokens: on each logOn Steam may issue a fresh refresh token
// (it does when the current one nears expiry). The old token stops working
// at that point, so the new one has to be saved.
const user = new SteamUser({ renewRefreshTokens: true });
const steam = createSteamConnection({
  user,
  csgo: new GlobalOffensive(user),
  metrics,
  onRefreshToken: (token) => {
    trackToken(token);
    try {
      writeToken(TOKEN_FILE, token);
      console.log('[Auth] Steam renewed the refresh token — saved');
    } catch (err) {
      // The renewed token is still used in memory until the next restart.
      console.error('[Auth] Could not save the renewed refresh token:', err.message);
    }
  },
});

let currentToken = '';

function trackToken(token) {
  currentToken = token;
  const expiry = tokenExpiryMs(token);
  if (expiry !== null) metrics.refreshTokenExpiry.set(expiry / 1000);
}

// Steam client refresh tokens last ~200 days. Every logOn asks Steam for a
// renewal, but the session can stay up for months, so once a day check the
// expiry and, inside the renewal window, log off and back on to give Steam
// the chance to issue a new token. If it's busy, tomorrow is soon enough.
setInterval(() => {
  if (shouldRenew(currentToken) && steam.renewLogin()) {
    console.log('[Auth] Refresh token expires soon — logging in again so Steam can renew it');
  }
}, 24 * 60 * 60 * 1000);

/// Creates a refresh token from Steam credentials. Needs a terminal,
/// so it only runs when the service is started by hand (local dev, or
/// over SSH to recover from an expired token). The password lives only
/// in this process's memory.
async function interactiveLogin() {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  const ask = (q) => new Promise((resolve) => rl.question(q, resolve));

  try {
    console.log('\n=== Steam Login ===');
    console.log('This generates a refresh token. You only need to do this once.\n');

    const accountName = await ask('Steam username: ');
    const password = await ask('Steam password: ');

    let session = new LoginSession(EAuthTokenPlatformType.SteamClient);
    const result = await session.startWithCredentials({ accountName, password });

    // Steam Guard: cancel the polling session and start fresh with the
    // code passed directly, avoiding the 30s poll timeout.
    if (result.actionRequired) {
      const guard = result.validActions[0];
      console.log(`\nSteam Guard required (type: ${guard.type})`);
      const code = (await ask('Enter Steam Guard code: ')).toUpperCase().trim();
      session.cancelLoginAttempt();
      session = new LoginSession(EAuthTokenPlatformType.SteamClient);
      await session.startWithCredentials({ accountName, password, steamGuardCode: code });
    }

    const refreshToken = session.refreshToken || await new Promise((resolve, reject) => {
      session.once('authenticated', () => resolve(session.refreshToken));
      session.once('error', reject);
    });

    writeToken(TOKEN_FILE, refreshToken);
    console.log('\n[Auth] Refresh token saved. You won\'t need to log in again.\n');
    return refreshToken;
  } finally {
    rl.close();
  }
}

// ── Startup ───────────────────────────────────────────────

async function start() {
  const catalog = new ItemCatalog({ cacheFile: CATALOG_FILE });
  // Build the app first so a missing API_KEY fails fast, before any
  // Steam login happens.
  const app = createApp({
    apiKey: API_KEY,
    allowNoAuth: ALLOW_NO_AUTH,
    steam,
    itemResolver: new ItemResolver(catalog),
    metrics,
  });

  // The saved file wins over the env var: renewals are written to the
  // file, and once Steam renews a token the old one stops working.
  let refreshToken = readToken(TOKEN_FILE) || REFRESH_TOKEN_ENV || null;
  if (!refreshToken) {
    if (!process.stdin.isTTY) {
      console.error('[Auth] No refresh token. Run `node index.js` once in a terminal to log in.');
      process.exit(1);
    }
    refreshToken = await interactiveLogin();
  }
  trackToken(refreshToken);

  catalog.start();

  console.log('[Steam] Logging in...');
  try {
    await steam.logOn(refreshToken);
  } catch (err) {
    console.error(`[Steam] Login failed: ${err.message} (eresult ${err.eresult})`);
    // Never delete the saved token here: most failures (Steam
    // maintenance, network blips, rate limits) are transient, and the
    // token is the one thing that can't be recreated without a Steam
    // Guard code. Exit so systemd retries; log in by hand if it expired.
    if (!process.stdin.isTTY) {
      console.error('[Auth] If the token has expired, stop the service and run `node index.js` over SSH to log in again.');
      process.exit(1);
    }
    refreshToken = await interactiveLogin();
    trackToken(refreshToken);
    await steam.logOn(refreshToken);
  }

  app.listen(PORT, HOST, () => {
    console.log(`[Server] Storage service running on ${HOST}:${PORT}`);
    console.log(`[Server] Auth: ${API_KEY ? 'API key required' : 'OPEN (ALLOW_NO_AUTH=1)'}`);
  });
}

start().catch((err) => {
  console.error('Fatal error:', err.message);
  process.exit(1);
});
