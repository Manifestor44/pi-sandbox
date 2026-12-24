import assert from 'node:assert/strict';
import { test } from 'node:test';
import { findSkills } from '../skills/skill-finder/find.mjs';

test('sends one encoded search and returns an empty result without looking up sources', async () => {
  const urls = [];
  const query = "React & accessibility's hooks";
  const rows = await findSkills(query, async (url, options) => {
    urls.push(url.href);
    assert.equal(options.redirect, 'error');
    assert.equal(options.headers.Authorization, undefined);
    return Response.json({ skills: [] });
  });
  assert.deepEqual(rows, []);
  assert.deepEqual(urls, ['https://skills.sh/api/search?q=React+%26+accessibility%27s+hooks&limit=5']);
});

const repo = 'vercel-labs/agent-skills';
const name = 'vercel-react-best-practices';
const commit = '18e8440f8e9eebe072fe1617bf19af957e942a97';
const tree = 'bc07eab8b73ea5429d7c9892c6dce38fc07d5128';
const blob = 'f5a51b96071cb285913badc2376c2aa56d9124a7';
const path = 'skills/react-best-practices/SKILL.md';
const otherBlob = 'a'.repeat(40);
const hit = { id: `${repo}/${name}`, name, source: repo, skillId: name, installs: 42 };
const file = { path, mode: '100644', type: 'blob', sha: blob };
const gitApi = `https://api.github.com/repos/${repo}`;

function fixture({ hits = [hit], entries = [file], truncated = false, overrides = {} } = {}) {
  const urls = [];
  const responses = {
    'https://skills.sh/api/search?q=react&limit=5': () => Response.json({ skills: hits }),
    [`${gitApi}/commits/HEAD`]: () => Response.json({ sha: commit, commit: { tree: { sha: tree } } }),
    [`${gitApi}/git/trees/${tree}?recursive=1`]: () => Response.json({ sha: tree, truncated, tree: entries }),
    [`${gitApi}/git/blobs/${blob}`]: () => new Response(`---\nname: "${name}"\ndescription: >\n  name: not-a-top-level-key\n---\nBody must not be returned.\n`),
    ...overrides,
  };
  return {
    urls,
    async fetch(url) {
      urls.push(url.href);
      assert.ok(responses[url.href], `unexpected request: ${url.href}`);
      return responses[url.href]();
    },
  };
}

test('pins the exact SKILL.md identified by frontmatter instead of guessing its directory', async () => {
  const { fetch } = fixture();
  assert.deepEqual(await findSkills('react', fetch), [{
    name,
    indexUrl: 'https://skills.sh/vercel-labs/agent-skills/vercel-react-best-practices',
    status: 'verified',
    sourceUrl: 'https://github.com/vercel-labs/agent-skills/blob/18e8440f8e9eebe072fe1617bf19af957e942a97/skills/react-best-practices/SKILL.md',
  }]);
});

test('does not contact hosts from the index and caps output even if the server ignores limit', async () => {
  const hits = Array.from({ length: 6 }, (_, i) => ({
    id: `open.feishu.cn/lark-event-${i}`, name: `lark-event-${i}`, source: 'open.feishu.cn',
  }));
  const { fetch, urls } = fixture({ hits });
  const results = await findSkills('react', fetch);
  assert.equal(results.length, 5);
  assert.deepEqual(results[0], {
    name: 'lark-event-0', indexUrl: 'https://skills.sh/open.feishu.cn/lark-event-0',
    status: 'unverified', reason: 'Not a public GitHub repository reference',
  });
  assert.ok(results.every((row) => row.status === 'unverified' && !row.sourceUrl));
  assert.deepEqual(urls, ['https://skills.sh/api/search?q=react&limit=5']);
});

test('does not verify a stale index entry or a symlink named SKILL.md', async () => {
  const { fetch, urls } = fixture({ entries: [{ ...file, mode: '120000' }] });
  const [result] = await findSkills('react', fetch);
  assert.equal(result.status, 'unverified');
  assert.match(result.reason, /No SKILL\.md declares/);
  assert.ok(!urls.some((url) => url.includes('/git/blobs/')));
});

test('does not verify when two different files declare the same skill name', async () => {
  const { fetch } = fixture({
    entries: [file, { ...file, sha: otherBlob, path: 'other/SKILL.md' }],
    overrides: { [`${gitApi}/git/blobs/${otherBlob}`]: () => new Response(`---\nname: ${name}\n---\n`) },
  });
  const [result] = await findSkills('react', fetch);
  assert.equal(result.status, 'unverified');
  assert.match(result.reason, /Multiple SKILL\.md/);
});

test('rejects duplicate YAML name keys and does not expose parser input', async () => {
  const { fetch } = fixture({ overrides: {
    [`${gitApi}/git/blobs/${blob}`]: () => new Response(`---\nname: unrelated\n"name": ${name}\n---\n`),
  } });
  const [result] = await findSkills('react', fetch);
  assert.equal(result.status, 'unverified');
  assert.match(result.reason, /no single valid frontmatter name/);
  assert.doesNotMatch(JSON.stringify(result), /unrelated/);
});

test('leaves a truncated GitHub tree unverified even if it lists the expected file', async () => {
  const { fetch, urls } = fixture({ truncated: true });
  const [result] = await findSkills('react', fetch);
  assert.equal(result.status, 'unverified');
  assert.match(result.reason, /tree is incomplete/);
  assert.ok(!urls.some((url) => url.includes('/git/blobs/')));
});

test('stops GitHub lookups after a rate limit without losing index results', async () => {
  const { fetch, urls } = fixture({
    hits: [hit, { id: 'another/repo/demo', name: 'demo' }],
    overrides: { [`${gitApi}/commits/HEAD`]: () => new Response('private response body', {
      status: 403, headers: { 'x-ratelimit-remaining': '0' },
    }) },
  });
  const results = await findSkills('react', fetch);
  assert.equal(results.length, 2);
  assert.ok(results.every((row) => row.status === 'unverified' && /rate limit/i.test(row.reason)));
  assert.doesNotMatch(JSON.stringify(results), /private response body/);
  assert.deepEqual(urls.filter((url) => url.startsWith('https://api.github.com/')), [`${gitApi}/commits/HEAD`]);
});

test('does not exceed the GitHub request budget or verify from a partially read repository', async () => {
  const secondApi = 'https://api.github.com/repos/another/repo';
  const entries = Array.from({ length: 12 }, (_, i) => ({
    ...file, path: `skill-${i}/SKILL.md`, sha: i.toString(16).padStart(40, '1'),
  }));
  const secondEntries = entries.map((entry) => ({ ...entry, sha: `2${entry.sha.slice(1)}` }));
  const { fetch, urls } = fixture({
    hits: [hit, { id: 'another/repo/demo', name: 'demo' }],
    entries,
    overrides: {
      ...Object.fromEntries(entries.map(({ sha }, i) => [
        `${gitApi}/git/blobs/${sha}`, () => new Response(`---\nname: ${i ? `skill-${i}` : name}\n---\n`),
      ])),
      [`${secondApi}/commits/HEAD`]: () => Response.json({ sha: commit, commit: { tree: { sha: tree } } }),
      [`${secondApi}/git/trees/${tree}?recursive=1`]: () => Response.json({ sha: tree, truncated: false, tree: secondEntries }),
      ...Object.fromEntries(secondEntries.map(({ sha }, i) => [
        `${secondApi}/git/blobs/${sha}`, () => new Response(`---\nname: ${i ? `demo-${i}` : 'demo'}\n---\n`),
      ])),
    },
  });
  const results = await findSkills('react', fetch);
  assert.equal(results[0].status, 'verified');
  assert.equal(results[1].status, 'unverified');
  assert.match(results[1].reason, /request budget exhausted/);
  assert.ok(urls.filter((url) => url.startsWith('https://api.github.com/')).length <= 20);
});

test('rejects missing and malformed search results, HTTP errors and oversized bodies', async () => {
  await assert.rejects(findSkills('react', async () => Response.json({})), /expected skills array/);
  await assert.rejects(findSkills('react', async () => new Response('not JSON')), /Invalid JSON/);
  await assert.rejects(findSkills('react', async () => new Response('private response body', { status: 503 })), {
    message: 'HTTP 503',
  });
  await assert.rejects(findSkills('react', async () => new Response('x'.repeat(256 * 1024 + 1))), /size limit/);
  await assert.rejects(findSkills('react', async () => { throw new TypeError('private network detail'); }), {
    message: 'Request or response decoding failed',
  });
});

test('does not send an empty query or turn malformed index data into URLs', async () => {
  let requests = 0;
  const failIfCalled = async () => { requests++; return Response.json({ skills: [] }); };
  await assert.rejects(findSkills('   ', failIfCalled), /plain search text/);
  assert.equal(requests, 0);
  const { fetch, urls } = fixture({ hits: [
    { ...hit, id: 'owner/../escape' },
    { ...hit, source: 'other/repository' },
  ] });
  const results = await findSkills('react', fetch);
  assert.equal(results.length, 1);
  assert.equal(results[0].status, 'unverified');
  assert.match(results[0].reason, /Inconsistent source/);
  assert.equal(urls.length, 1);
});
