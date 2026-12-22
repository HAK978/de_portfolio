// The Steam login, and the CS2 Game Coordinator (GC) session behind it.
//
// The GC is only joined while a request needs it. Staying "in CS2" around the
// clock would add fake playtime to the owner's profile.

const CS2 = 730;
const LOGGED_IN_ELSEWHERE = 6; // Steam's EResult for a session taken over

/**
 * @param {object} options
 * @param {import('steam-user')} options.user
 * @param {import('globaloffensive')} options.csgo Built on the same `user`.
 * @param {object} options.metrics prom-client metrics (metrics.js).
 * @param {(token: string) => void} options.onRefreshToken Saves a renewed token.
 * @param {number} [options.idleMs] Leave the game after this long unused.
 * @param {number} [options.retryMs] How often to start a stalled login over.
 */
function createSteamConnection({
  user,
  csgo,
  metrics,
  onRefreshToken,
  log = console,
  idleMs = 30 * 1000,
  retryMs = 60 * 1000,
  gcTimeoutMs = 15 * 1000,
  inventoryTimeoutMs = 25 * 1000,
}) {
  let refreshToken = '';
  let loggedIn = false;
  let displayName = '';
  let retryTimer = null;

  let ownerInGame = false; // on their own computer, so we must stay out
  let playing = false; // whether we've told Steam we're in CS2
  let busy = 0; // requests that need the GC to stay connected
  let idleTimer = null;

  // ── Steam login ───────────────────────────────────────────

  function logOnAgain() {
    // Close whatever attempt is running first. Calling logOn() during one
    // throws where it can't be caught, which used to crash the service.
    user.logOff();
    user.logOn({ refreshToken });
  }

  // steam-user reconnects by itself after a drop, but it can stall for good,
  // without an error, if the new connection closes halfway through the login.
  // That's common during Steam's weekly maintenance. It also gives up after
  // an error. So for as long as we're offline, start the login over.
  function scheduleRetry(delayMs = retryMs) {
    clearTimeout(retryTimer);
    retryTimer = setTimeout(() => {
      // steamID is set the moment Steam accepts a login.
      if (!user.steamID) {
        log.log('[Steam] Still offline, starting the login over');
        logOnAgain();
      }
      scheduleRetry();
    }, delayMs);
  }

  function wentOffline() {
    loggedIn = false;
    playing = false;
    clearTimeout(idleTimer);
    metrics.steamLoggedIn.set(0);
    metrics.gcConnected.set(0);
  }

  user.on('loggedOn', () => {
    log.log('[Steam] Logged in successfully');
    clearTimeout(retryTimer);
    loggedIn = true;
    metrics.steamLoggedIn.set(1);
  });

  user.on('disconnected', (eresult, msg) => {
    log.log(`[Steam] Disconnected: ${msg} (${eresult})`);
    wentOffline();
    scheduleRetry();
  });

  user.on('error', (err) => {
    log.error('[Steam] Error:', err.message);
    wentOffline();
    scheduleRetry(err.eresult === LOGGED_IN_ELSEWHERE ? 30 * 1000 : retryMs);
  });

  user.on('refreshToken', (token) => {
    refreshToken = token;
    onRefreshToken(token);
  });

  user.on('accountInfo', (name) => {
    displayName = name;
    log.log(`[Steam] Account: ${name}`);
  });

  /** Logs in for the first time. Rejects if Steam refuses the token. */
  function logOn(token) {
    refreshToken = token;
    return new Promise((resolve, reject) => {
      const onLoggedOn = () => {
        user.off('error', onError);
        resolve();
      };
      const onError = (err) => {
        user.off('loggedOn', onLoggedOn);
        clearTimeout(retryTimer); // the caller decides what happens next
        reject(err);
      };
      user.once('loggedOn', onLoggedOn);
      user.once('error', onError);
      user.logOn({ refreshToken });
      scheduleRetry();
    });
  }

  /**
   * Logs off and back on so Steam can issue a new refresh token. Returns
   * false, doing nothing, if we're offline or serving a request.
   */
  function renewLogin() {
    if (!loggedIn || busy > 0) return false;
    user.once('disconnected', () => scheduleRetry(2000));
    user.logOff();
    return true;
  }

  // ── Game Coordinator session ──────────────────────────────

  function joinGame() {
    if (playing) return;
    playing = true;
    // steam-user only announces a launch if it thinks we aren't in the game
    // yet, and it doesn't forget that when the connection drops.
    user.gamesPlayed([]);
    user.gamesPlayed([CS2], true);
  }

  function leaveGame() {
    clearTimeout(idleTimer);
    if (!playing) return;
    playing = false;
    user.gamesPlayed([]);
    metrics.gcConnected.set(0);
  }

  function restartIdleTimer() {
    clearTimeout(idleTimer);
    idleTimer = setTimeout(() => {
      if (busy > 0) return; // endWork() starts the timer again
      log.log(`[GC] Idle for ${idleMs / 1000}s, leaving the game`);
      leaveGame();
    }, idleMs);
  }

  user.on('playingState', (blocked, app) => {
    if (blocked !== ownerInGame) {
      log.log(blocked ? `[Steam] The owner started playing ${app}, staying out of the way` : '[Steam] The owner stopped playing');
    }
    ownerInGame = blocked;
    if (blocked) leaveGame();
  });

  csgo.on('connectedToGC', () => {
    log.log('[GC] Connected');
    metrics.gcConnected.set(1);
    metrics.gcConnectionsTotal.inc();
  });

  csgo.on('disconnectedFromGC', (reason) => {
    log.log(`[GC] Disconnected: ${reason}`);
    metrics.gcConnected.set(0);
    metrics.gcDisconnectionsTotal.inc({ reason: String(reason ?? 'unknown') });
  });

  csgo.on('error', (err) => {
    log.error('[GC] Error:', err.message);
    leaveGame();
  });

  function waitForGC() {
    return new Promise((resolve, reject) => {
      const onConnected = () => {
        clearTimeout(timeout);
        resolve();
      };
      const timeout = setTimeout(() => {
        csgo.off('connectedToGC', onConnected);
        reject(new Error('Steam took too long to connect to CS2. Try again in a minute.'));
      }, gcTimeoutMs);
      csgo.once('connectedToGC', onConnected);
    });
  }

  // The inventory can arrive a while after the GC connects, up to 10 seconds
  // on the first connection of the day.
  async function waitForInventory() {
    const deadline = Date.now() + inventoryTimeoutMs;
    while (!csgo.inventory?.length) {
      if (Date.now() > deadline) throw new Error('Steam took too long to send the inventory. Try again in a minute.');
      await new Promise((resolve) => setTimeout(resolve, 200));
    }
  }

  /** Joins the game if needed. Call before using the GC. */
  async function ensureConnected({ needInventory = false } = {}) {
    if (!loggedIn) throw new Error('Not logged in to Steam. Try again in a minute.');
    if (ownerInGame) throw new Error("You're in a game on Steam. Storage units load again once you close it.");

    // Ask the library rather than tracking this ourselves: it doesn't say
    // when leaving the game ends the session.
    if (!csgo.haveGCSession) {
      joinGame();
      try {
        await waitForGC();
      } catch (err) {
        leaveGame();
        throw err;
      }
    }
    restartIdleTimer();
    if (needInventory) {
      await waitForInventory();
      restartIdleTimer();
    }
  }

  /** Keeps the GC connected until endWork(), for requests that take a while. */
  function beginWork() {
    busy++;
    clearTimeout(idleTimer);
  }

  function endWork() {
    busy = Math.max(0, busy - 1);
    if (busy === 0) restartIdleTimer();
  }

  return {
    logOn,
    renewLogin,
    ensureConnected,
    beginWork,
    endWork,
    status: () => ({
      steam: loggedIn,
      gc: csgo.haveGCSession,
      // The GC is joined on demand, so being out of the game is normal. This
      // says whether a request would work right now.
      ready: loggedIn && !ownerInGame,
      ownerInGame,
      displayName,
      steamId: user.steamID ? user.steamID.getSteamID64() : null,
    }),
    inventory: () => csgo.inventory || [],
    getCasketContents: (casketId) => new Promise((resolve, reject) => {
      csgo.getCasketContents(casketId, (err, items) => (err ? reject(err) : resolve(items)));
    }),
    inspectItem: (link) => new Promise((resolve) => {
      csgo.inspectItem(link, resolve);
    }),
  };
}

module.exports = { createSteamConnection };
