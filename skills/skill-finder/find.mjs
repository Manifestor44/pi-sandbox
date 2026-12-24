import { spawnSync } from 'node:child_process';
import { pathToFileURL } from 'node:url';

const MAX_RESULTS = 5;
const MAX_GITHUB_REQUESTS = 20;
const MAX_FILES_PER_REPO = 12;
const SEARCH_URL = 'https://skills.sh/api/search';
const SKILL_NAME = /^[a-z0-9]+(?:-[a-z0-9]+)*$/;
const GITHUB_REPO = /^[a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?\/[a-z0-9_.-]{1,100}$/i;
const isSha = (value) => typeof value === 'string' && /^[a-f0-9]{40}$/.test(value);
const safeSegment = (part) => /^[a-z0-9_.-]{1,100}$/i.test(part) && part !== '.' && part !== '..';

class FinderError extends Error {
  constructor(message, rateLimited = false) {
    super(message);
    this.rateLimited = rateLimited;
  }
}

async function get(fetch, url, signal, maxBytes, accept = 'application/json') {
  const deadline = AbortSignal.any([signal, AbortSignal.timeout(5_000)]);
  try {
    const response = await fetch(url, {
      headers: { Accept: accept, 'User-Agent': 'pi-skill-finder' },
      redirect: 'error',
      signal: deadline,
    });
    if (!response.ok) {
      await response.body?.cancel();
      const rateLimited = response.status === 429 || (response.status === 403 &&
        (response.headers.get('x-ratelimit-remaining') === '0' || response.headers.has('retry-after')));
      throw new FinderError(rateLimited ? `Rate limit reached (HTTP ${response.status})` : `HTTP ${response.status}`, rateLimited);
    }
    if (!response.body) throw new FinderError('Empty HTTP response');

    const chunks = [];
    let size = 0;
    for await (const chunk of response.body) {
      size += chunk.length;
      if (size > maxBytes) throw new FinderError('Response size limit exceeded');
      chunks.push(chunk);
    }
    return new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks, size));
  } catch (error) {
    if (error instanceof FinderError) throw error;
    throw new FinderError(deadline.aborted ? 'Request timed out' : 'Request or response decoding failed');
  }
}

async function getJson(fetch, url, signal, maxBytes) {
  const text = await get(fetch, url, signal, maxBytes);
  try {
    return JSON.parse(text);
  } catch {
    throw new FinderError('Invalid JSON response');
  }
}

function isSkillName(name) {
  return typeof name === 'string' && name.length <= 64 && SKILL_NAME.test(name);
}

function indexHit(skill) {
  if (!isSkillName(skill?.name) || typeof skill.id !== 'string' || skill.id.length > 300) return null;
  const parts = skill.id.split('/');
  if (parts.length < 2 || !parts.every(safeSegment)) return null;
  const claimed = parts.slice(0, -1).join('/');
  const result = { name: skill.name, indexUrl: `https://skills.sh/${skill.id}` };
  if (skill.source != null && (typeof skill.source !== 'string' || skill.source.toLowerCase() !== claimed.toLowerCase())) {
    return { result, reason: 'Inconsistent source in the skills.sh index' };
  }
  if (!GITHUB_REPO.test(claimed)) return { result, reason: 'Not a public GitHub repository reference' };
  return { result, repo: claimed.toLowerCase() };
}

function frontmatterName(text) {
  const frontmatter = text.slice(0, 8_192).match(/^---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/)?.[1];
  if (!frontmatter) throw new FinderError('Missing or oversized SKILL.md frontmatter');

  // Use the YAML parser already in the sandbox image. Pass only frontmatter on stdin,
  // and accept only one top-level string name. Never include parser diagnostics or skill text in results.
  const expression = 'select(tag == "!!map") | to_entries | map(select(.key == "name")) | select(length == 1) | .[0].value | select(tag == "!!str")';
  const parsed = spawnSync('yq', ['--no-colors', '--no-doc', '-o=json', '-I=0', '--unwrapScalar=false', expression, '-'], {
    input: frontmatter, encoding: 'utf8', timeout: 1_000, maxBuffer: 8_192,
  });
  if (parsed.error?.code === 'ENOENT') throw new FinderError('The sandbox yq YAML parser is unavailable');
  if (parsed.status === 0 && parsed.stdout) {
    let name;
    try { name = JSON.parse(parsed.stdout); } catch { /* Invalid parser output. */ }
    if (isSkillName(name)) return name;
  }
  throw new FinderError('SKILL.md has no single valid frontmatter name');
}

async function readRepository(repo, request) {
  const root = `https://api.github.com/repos/${repo}`;
  const head = await request(new URL(`${root}/commits/HEAD`), 512 * 1024);
  const commit = head?.sha;
  const tree = head?.commit?.tree?.sha;
  if (!isSha(commit) || !isSha(tree)) throw new FinderError('GitHub did not return a commit and tree');

  const data = await request(new URL(`${root}/git/trees/${tree}?recursive=1`), 2 * 1024 * 1024);
  if (data?.sha !== tree || data.truncated !== false || !Array.isArray(data.tree)) {
    throw new FinderError('GitHub tree is incomplete or invalid');
  }
  const candidates = data.tree.filter((entry) => entry?.type === 'blob' &&
    ['100644', '100755'].includes(entry.mode) && typeof entry.path === 'string' &&
    (entry.path === 'SKILL.md' || entry.path.endsWith('/SKILL.md')));
  if (candidates.length > MAX_FILES_PER_REPO) throw new FinderError('Too many SKILL.md files to verify this repository');

  const files = [];
  for (const file of candidates) {
    if (!isSha(file.sha) || !file.path.split('/').every(safeSegment)) {
      throw new FinderError('Unsupported GitHub SKILL.md path or blob reference');
    }
    const text = await request(new URL(`${root}/git/blobs/${file.sha}`), 128 * 1024, true);
    files.push({ name: frontmatterName(text), path: file.path });
  }
  return { commit, files };
}

export async function findSkills(query, fetch = globalThis.fetch) {
  query = query.trim();
  const queryLength = [...query].length;
  if (queryLength < 2 || queryLength > 200 || /\p{Cc}/u.test(query)) {
    throw new FinderError('Enter 2–200 characters of plain search text');
  }
  const url = new URL(SEARCH_URL);
  url.search = new URLSearchParams({ q: query, limit: MAX_RESULTS });
  const signal = AbortSignal.timeout(20_000);
  const data = await getJson(fetch, url, signal, 256 * 1024);
  if (!Array.isArray(data?.skills)) throw new FinderError('Invalid skills.sh response: expected skills array');
  const hits = data.skills.slice(0, MAX_RESULTS).map(indexHit).filter(Boolean);
  if (data.skills.length && !hits.length) throw new FinderError('Invalid skills.sh response: no usable entries');

  const repos = new Map();
  let requestsLeft = MAX_GITHUB_REQUESTS;
  let rateLimited = false;
  async function github(url, maxBytes, raw = false) {
    if (rateLimited) throw new FinderError('GitHub rate limit reached');
    if (requestsLeft <= 0) throw new FinderError('GitHub request budget exhausted');
    requestsLeft--;
    try {
      return raw ? await get(fetch, url, signal, maxBytes, 'application/vnd.github.raw+json') :
        await getJson(fetch, url, signal, maxBytes);
    } catch (error) {
      rateLimited = error.rateLimited === true;
      throw error;
    }
  }

  const results = [];
  for (const { result, repo, reason } of hits) {
    try {
      if (reason) throw new FinderError(reason);
      if (!repos.has(repo)) repos.set(repo, readRepository(repo, github));
      const { commit, files } = await repos.get(repo);
      const matches = files.filter((file) => file.name === result.name);
      if (matches.length !== 1) {
        throw new FinderError(matches.length ? 'Multiple SKILL.md files declare this name' : 'No SKILL.md declares this name');
      }
      results.push({ ...result, status: 'verified', sourceUrl: `https://github.com/${repo}/blob/${commit}/${matches[0].path}` });
    } catch (error) {
      if (!(error instanceof FinderError)) throw error;
      results.push({ ...result, status: 'unverified', reason: error.message });
    }
  }
  return results;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    if (process.argv.length !== 3) throw new FinderError('Usage: node find.mjs \'search terms\'');
    console.log(JSON.stringify(await findSkills(process.argv[2]), null, 2));
  } catch (error) {
    console.error(`Skill Finder: ${error instanceof FinderError ? error.message : 'Unexpected error'}`);
    process.exitCode = 1;
  }
}
