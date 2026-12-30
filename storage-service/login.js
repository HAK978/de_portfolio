// Signs the service in to Steam with a QR code. Needed once, and again if the
// Steam password changes. No password is typed anywhere. See DEPLOY.md.

const { LoginSession, EAuthTokenPlatformType } = require('steam-session');
const qrcode = require('qrcode-terminal');
const { TOKEN_FILE } = require('./paths');
const { readToken, writeToken, tokenExpiryMs, tokenOwner } = require('./token');

const TIMEOUT_MS = 170 * 1000;

function show(url) {
  qrcode.generate(url, (code) => {
    // Bright white instead of gray, which some phones can't read.
    console.log(code.replaceAll('\x1b[47m', '\x1b[107m'));
    console.log('In the Steam app: Steam Guard > Scan a QR code. Use the newest code here; you have about 2 minutes.');
    console.log('If Steam asks where you are signing in, choose "Steam client".');
  });
}

function fail(message) {
  console.error(message);
  process.exit(1);
}

async function main() {
  const session = new LoginSession(EAuthTokenPlatformType.SteamClient);
  session.loginTimeout = TIMEOUT_MS;
  session.on('timeout', () => fail('Timed out. Run this again for a new code.'));
  session.on('error', (err) => fail(`Sign-in failed: ${err.message}`));
  session.on('remoteInteraction', () => console.log('Scanned. Now approve it in the Steam app...'));
  // Steam replaces the code every so often. The library doesn't say so itself.
  session.on('debug', (what, data) => {
    if (what === 'poll response' && data?.newChallengeUrl) show(data.newChallengeUrl);
  });
  session.on('authenticated', () => {
    const before = tokenOwner(readToken(TOKEN_FILE) ?? '');
    if (before && tokenOwner(session.refreshToken) !== before && !process.argv.includes('--switch-account')) {
      fail('That is a different Steam account from the one the service uses. Nothing was changed.\n'
        + 'Add --switch-account if you meant to.');
    }
    writeToken(TOKEN_FILE, session.refreshToken);
    console.log(`Signed in until ${new Date(tokenExpiryMs(session.refreshToken)).toDateString()}.`);
    process.exit(0);
  });
  show((await session.startWithQR()).qrChallengeUrl);
}

main().catch((err) => fail(`Could not start: ${err.message}`));
