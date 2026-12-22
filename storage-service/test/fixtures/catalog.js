// A handful of real catalog entries (catalog.json), served the way GitHub
// serves the full files.

const { ItemCatalog, SOURCES } = require('../../itemCatalog');

const quiet = { log() {}, error() {} };

/** A fetch() for the catalog's files. Change `files` to simulate updates. */
function fakeGitHub() {
  const files = structuredClone(require('./catalog.json'));
  const requests = [];
  const fetch = async (url, { headers }) => {
    const file = url.match(/\/(\w+)\.json$/)[1];
    if (!files[file]) return new Response('', { status: 404 });
    const body = JSON.stringify(files[file]);
    const etag = `"${body.length}"`;
    const unchanged = headers['If-None-Match'] === etag;
    requests.push({ file, unchanged });
    return unchanged ? new Response(null, { status: 304 }) : new Response(body, { headers: { etag } });
  };
  return { files, requests, fetch };
}

/** A catalog that accepts the short fixture files. */
function smallCatalog(github = fakeGitHub(), options = {}) {
  return new ItemCatalog({
    fetch: github.fetch,
    sources: SOURCES.map((source) => ({ ...source, min: 1 })),
    log: quiet,
    ...options,
  });
}

module.exports = { fakeGitHub, smallCatalog, quiet };
