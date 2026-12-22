// Tests for the Steam login and Game Coordinator session (steamConnection.js).
//
// These run the real steam-user and globaloffensive libraries with only their
// network calls replaced. The bugs covered here came from how those two
// behave, so a hand-written fake would have hidden them.

const { test, beforeEach, afterEach, mock } = require('node:test');
const assert = require('node:assert/strict');
const SteamUser = require('steam-user');
const GlobalOffensive = require('globaloffensive');
const Language = require('globaloffensive/language.js');
const Protos = require('globaloffensive/protobufs/generated/_load.js');
const { createSteamConnection } = require('../steamConnection');

const quiet = { log() {}, error() {} };
const gauge = () => ({ value: null, set(v) { this.value = v; } });
const counter = () => ({ inc() {} });

/** A token steam-user accepts as well-formed. It isn't a real one. */
const TOKEN = ['{}', JSON.stringify({ iss: 'steam', aud: ['client'], sub: '76561198000000001' }), 'x']
  .map((part) => Buffer.from(part).toString('base64url')).join('.');

const flush = () => new Promise((resolve) => setImmediate(resolve));

const { timers } = mock;
beforeEach(() => timers.enable({ apis: ['setTimeout', 'setInterval', 'Date'] }));
afterEach(() => timers.reset());

/**
 * A connection whose Steam login and GC are simulated.
 * `games` records what we told Steam we're playing, e.g. [[730], []].
 */
function connect({ gcAnswers = true } = {}) {
  const user = new SteamUser({ dataDirectory: null });
  const games = [];
  let attempts = 0;
  user._send = (emsg, body) => { if (body.games_played) games.push(body.games_played.map((g) => g.game_id)); };
  user._doConnection = async () => { attempts++; }; // connects, then never answers

  const csgo = new GlobalOffensive(user);
  const gc = { answers: gcAnswers, inventory: [{ id: '1' }] };
  user.sendToGC = (app, type) => {
    if (type !== Language.ClientHello || !gc.answers) return;
    // Answer a moment later, as over a real connection.
    process.nextTick(() => {
      csgo.inventory = gc.inventory;
      csgo._handlers[Language.ClientWelcome].call(csgo, Buffer.from(Protos.CMsgClientWelcome.encode({}).finish()));
    });
  };

  const metrics = { steamLoggedIn: gauge(), gcConnected: gauge(), gcConnectionsTotal: counter(), gcDisconnectionsTotal: counter() };
  const saved = [];
  const steam = createSteamConnection({ user, csgo, metrics, log: quiet, onRefreshToken: (t) => saved.push(t) });

  return {
    steam, user, csgo, metrics, games, gc, saved,
    get attempts() { return attempts; },
    timesJoined: () => games.filter((g) => g.includes(730)).length,
    acceptLogin() {
      user._connecting = false;
      user.steamID = { getSteamID64: () => '76561198000000001' };
      user.emit('loggedOn', {}, null);
    },
    drop() {
      user.emit('disconnected', 3, 'NoConnection');
      user.steamID = null;
    },
  };
}

/** Runs ensureConnected() while the library's half-second hello timer passes. */
async function join(c, options) {
  const done = c.steam.ensureConnected(options);
  timers.tick(500);
  await flush();
  timers.tick(200);
  return done;
}

test('joins the game only when a request needs it, and leaves after 30s', async () => {
  const c = connect();
  c.acceptLogin();
  assert.equal(c.timesJoined(), 0);

  await join(c);
  assert.equal(c.steam.status().gc, true);

  timers.tick(30_000);
  assert.deepEqual(c.games.at(-1), []);
  assert.equal(c.steam.status().gc, false);
  assert.equal(c.metrics.gcConnected.value, 0);
});

test('joins again after leaving, so later storage units still load', async () => {
  const c = connect();
  c.acceptLogin();
  await join(c);
  timers.tick(30_000);

  // Used to resolve at once without rejoining: every later request timed out.
  await join(c);
  assert.equal(c.timesJoined(), 2);
  assert.equal(c.csgo.haveGCSession, true);
});

test('joins again after Steam drops the connection mid-game', async () => {
  const c = connect();
  c.acceptLogin();
  await join(c);
  c.drop();
  c.acceptLogin();

  await join(c);
  assert.equal(c.csgo.haveGCSession, true);
});

test('stays in the game while a slow request is running', async () => {
  const c = connect();
  c.acceptLogin();
  await join(c);
  c.steam.beginWork();
  timers.tick(90_000);
  assert.equal(c.csgo.haveGCSession, true);

  c.steam.endWork();
  timers.tick(30_000);
  assert.equal(c.csgo.haveGCSession, false);
});

test("gets out of the way while the owner is in a game, then works again", async () => {
  const c = connect();
  c.acceptLogin();
  await join(c);

  c.user.emit('playingState', true, 570);
  assert.deepEqual(c.games.at(-1), []);
  assert.equal(c.steam.status().ready, false);
  await assert.rejects(c.steam.ensureConnected(), /in a game/);

  c.user.emit('playingState', false, 0);
  assert.equal(c.steam.status().ready, true);
  await join(c);
  assert.equal(c.csgo.haveGCSession, true);
});

test('leaves the game when the GC never answers, instead of idling in it', async () => {
  const c = connect({ gcAnswers: false });
  c.acceptLogin();
  const attempt = c.steam.ensureConnected();
  const failed = assert.rejects(attempt, /took too long to connect/);
  timers.tick(15_000);
  await failed;
  assert.deepEqual(c.games.at(-1), []);
});

test('leaves the game when the inventory never arrives', async () => {
  const c = connect();
  c.gc.inventory = [];
  c.acceptLogin();
  const attempt = c.steam.ensureConnected({ needInventory: true });
  const failed = assert.rejects(attempt, /took too long to send the inventory/);
  for (let i = 0; i < 160; i++) {
    timers.tick(200);
    await flush();
  }
  await failed;
  timers.tick(30_000);
  assert.deepEqual(c.games.at(-1), []);
});

test('"ready" means a request would work, not that the game is running', () => {
  const c = connect();
  assert.equal(c.steam.status().ready, false);
  c.acceptLogin();
  assert.deepEqual(
    { ready: c.steam.status().ready, gc: c.steam.status().gc },
    { ready: true, gc: false },
  );
});

test('a stalled login is started over every minute without crashing', async () => {
  const c = connect();
  const login = c.steam.logOn(TOKEN);
  await flush();
  assert.equal(c.attempts, 1);

  // logOn() during a running attempt throws inside steam-user, outside any
  // try/catch. Node's test runner fails this test if that ever happens again.
  for (const expected of [2, 3, 4]) {
    timers.tick(60_000);
    await flush();
    assert.equal(c.attempts, expected);
  }

  c.acceptLogin();
  await login;
  timers.tick(10 * 60_000);
  await flush();
  assert.equal(c.attempts, 4, 'no more attempts once logged in');
});

test('recovers after a drop that steam-user stalls on', async () => {
  const c = connect();
  const login = c.steam.logOn(TOKEN);
  await flush();
  c.acceptLogin();
  await login;

  c.drop();
  assert.equal(c.steam.status().ready, false);
  assert.equal(c.metrics.steamLoggedIn.value, 0);
  await assert.rejects(c.steam.ensureConnected(), /Not logged in/);

  timers.tick(60_000);
  await flush();
  assert.equal(c.attempts, 2);
});

test('logs back in 30s after another session takes over', async () => {
  const c = connect();
  const login = c.steam.logOn(TOKEN);
  await flush();
  c.acceptLogin();
  await login;

  c.user.emit('error', Object.assign(new Error('LoggedInElsewhere'), { eresult: 6 }));
  c.user.steamID = null;
  timers.tick(29_000);
  await flush();
  assert.equal(c.attempts, 1);
  timers.tick(1_000);
  await flush();
  assert.equal(c.attempts, 2);
});

test('the first login rejects when Steam refuses the token, and leaves retrying to the caller', async () => {
  const c = connect();
  const login = c.steam.logOn(TOKEN);
  await flush();
  const refused = assert.rejects(login, /InvalidPassword/);
  c.user._connecting = false;
  c.user.emit('error', Object.assign(new Error('InvalidPassword'), { eresult: 5 }));
  await refused;
  timers.tick(5 * 60_000);
  await flush();
  assert.equal(c.attempts, 1);
});

test('a renewed token is saved and used for the next login', async () => {
  const c = connect();
  const login = c.steam.logOn(TOKEN);
  await flush();
  c.acceptLogin();
  await login;

  const renewed = TOKEN.replace(/x$/, 'renewed');
  c.user.emit('refreshToken', renewed);
  assert.deepEqual(c.saved, [renewed]);

  c.drop();
  timers.tick(60_000);
  await flush();
  assert.equal(c.user._logOnDetails.access_token, renewed);
});

test('renewing the login waits for running requests', async () => {
  const c = connect();
  assert.equal(c.steam.renewLogin(), false, 'offline');
  c.acceptLogin();
  c.steam.beginWork();
  assert.equal(c.steam.renewLogin(), false, 'busy');
  c.steam.endWork();
  assert.equal(c.steam.renewLogin(), true);
});
