import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { MongoMemoryReplSet } from 'mongodb-memory-server';
import { MongoClient } from 'mongodb';
import type { TokenPayload } from 'google-auth-library';
import { buildApp } from '../src/application.js';
import { readConfig } from '../src/config.js';
import { Repository } from '../src/repository.js';
import type { Workspace } from '../src/domain.js';
import { upgradeWorkspace } from '../src/customization-migration.js';
import { upgradeWeekly, upgradeDailyCompletion, upgradeOptionalPriority } from '../src/weekly-plan.js';
import { createRuntime } from '../src/runtime.js';

let mongo: MongoMemoryReplSet;
let client: MongoClient;
let repo: Repository;
let app: Awaited<ReturnType<typeof buildApp>>;
let currentNonce = '';
const config = readConfig({ MONGODB_URI: 'mongodb://127.0.0.1/test', MONGODB_DB: 'test', ACCOUNT_DELETION_KEY: 'f'.repeat(64) });
const fixture = (sub: string, audience = config.GOOGLE_WEB_CLIENT_ID): TokenPayload => ({
  sub, email: `${sub}@example.com`, name: sub, email_verified: true,
  aud: audience, iss: 'https://accounts.google.com', iat: Math.floor(Date.now() / 1000),
  exp: Math.floor(Date.now() / 1000) + 3600,
});
before(async () => {
  mongo = await MongoMemoryReplSet.create({ replSet: { count: 1, storageEngine: 'wiredTiger' } });
  client = new MongoClient(mongo.getUri()); await client.connect();
  repo = new Repository(client, 'microplanner_test'); await repo.initialize();
  app = await buildApp(repo, config, {
    verifyGoogle: async (token, audience) => {
      if (token === 'forged') throw new Error('bad signature');
      if (token === 'wrong-audience') return fixture('intruder', 'another-client');
      if (token.startsWith('stale:')) return { ...fixture(token.slice(6)), iat: 1 };
      if (token === 'expired') return { ...fixture('expired'), exp: 1 };
      if (token === 'wrong-issuer') return { ...fixture('intruder'), iss: 'https://evil.example' };
      if (token === 'unverified') return { ...fixture('unverified'), email_verified: false };
      if (token === 'windows') return { ...fixture('desktop-user', audience), nonce: currentNonce } as TokenPayload;
      return fixture(token);
    },
    exchangeCode: async () => 'windows',
  });
});
after(async () => { await app?.close(); await client?.close(); await mongo?.stop(); });

test('calendar view settings survive legacy writes and exact receipt replay', async () => {
  const account = await repo.login({ sub: randomUUID(), email: 'views@example.com' });
  const headers = { authorization: `Bearer ${account.token}`, 'x-workspace-schema': '5' };
  const initial = await repo.workspace(account.user.id);
  let current: Workspace = { ...upgradeOptionalPriority(initial), revision: initial.revision };
  const save = async (data: Workspace, operationId = randomUUID()) => {
    const { revision, ...content } = data;
    const body = { revision, operationId, data: content };
    return { body, response: await app.inject({ method: 'PUT', url: '/workspace', headers, payload: body }) };
  };
  current.weeklyPreferences = { ...current.weeklyPreferences!,
    showCompletedDeadlines: false, rememberLastView: true, rememberFlippedDays: true };
  let result = await save(current);
  assert.equal(result.response.statusCode, 200, result.response.body);
  current = result.response.json<Workspace>();
  delete current.weeklyPreferences!.showCompletedDeadlines;
  delete current.weeklyPreferences!.rememberLastView;
  delete current.weeklyPreferences!.rememberFlippedDays;
  current.boards[0]!.name = 'Legacy edit preserves calendar settings';
  result = await save(current);
  assert.equal(result.response.statusCode, 200);
  current = result.response.json<Workspace>();
  assert.equal(current.weeklyPreferences!.showCompletedDeadlines, false);
  assert.equal(current.weeklyPreferences!.rememberLastView, true);
  assert.equal(current.weeklyPreferences!.rememberFlippedDays, true);
  const replay = await app.inject({ method: 'PUT', url: '/workspace', headers, payload: result.body });
  assert.equal(replay.statusCode, 200);
  assert.equal(replay.json<Workspace>().revision, current.revision);
  current.weeklyPreferences!.rememberLastView = false;
  current.weeklyPreferences!.rememberFlippedDays = true;
  result = await save(current);
  assert.equal(result.response.statusCode, 200);
  current = result.response.json<Workspace>();
  assert.equal(current.weeklyPreferences!.rememberFlippedDays, false);
  const invalid = structuredClone(current);
  (invalid.weeklyPreferences as unknown as Record<string, unknown>).showCompletedDeadlines = 'yes';
  const rejected = await save(invalid);
  assert.equal(rejected.response.statusCode, 400);
  assert.equal((await repo.workspace(account.user.id)).revision, current.revision);
});

test('preallocated import IDs survive receipt replay and permit dependent edits', async () => {
  const account = await repo.login({ sub: randomUUID(), email: 'import-map@example.com' });
  const initial = await repo.workspace(account.user.id);
  const source = upgradeOptionalPriority(initial);
  source.boards[0]!.name = 'Preallocated import';
  source.tasks = [{ id: 'source-task', boardId: source.boards[0]!.id, name: 'Imported task',
    deadline: '2030-01-01T23:55:00.000Z', createdAt: '2026-12-19T10:00:00.000Z',
    isCompleted: false, typeIndex: 0, priorityIndex: 0, subjectId: null, typeId: null, description: null }];
  source.weeklyItems = [{ id: 'source-content', taskId: 'source-task', name: 'Imported task',
    priorityIndex: 0, isCompleted: false, textColor: null, description: null }];
  source.weeklyPlacements = [{ id: 'source-placement', itemId: 'source-content', date: '2030-01-01', position: 0, isCompleted: false }];
  const kinds = ['boards', 'subjects', 'boardTypes', 'tasks', 'weeklyItems', 'weeklyPlacements'] as const;
  const importIds = Object.fromEntries(kinds.flatMap(kind => (source[kind] ?? []).map(row => [`${kind}:${row.id}`, randomUUID()])));
  const body = { revision: initial.revision, operationId: randomUUID(), sourceId: randomUUID(), data: source, importIds };
  const h5 = { authorization: `Bearer ${account.token}`, 'x-workspace-schema': '5' };
  const call = (payload: unknown) => app.inject({ method: 'POST', url: '/workspace/import', headers: h5, payload });
  const result = await call(body);
  assert.equal(result.statusCode, 200, result.body);
  const saved = result.json<Workspace>();
  assert.equal(saved.tasks[0]!.id, importIds['tasks:source-task']);
  assert.equal(saved.weeklyPlacements![0]!.id, importIds['weeklyPlacements:source-placement']);
  const task = saved.tasks[0]!;
  task.name = 'Edited before import receipt arrived';
  const edited = await app.inject({ method: 'PUT', url: '/workspace', headers: h5,
    payload: { revision: saved.revision, operationId: randomUUID(), data: (({ revision: _revision, ...data }) => data)(saved) } });
  assert.equal(edited.statusCode, 200, edited.body);
  const replay = await call(body);
  assert.equal(replay.statusCode, 200, replay.body);
  assert.equal(replay.json<Workspace>().tasks[0]!.name, task.name);
  const changedMap = { ...importIds, 'tasks:source-task': randomUUID() };
  assert.equal((await call({ ...body, importIds: changedMap })).json().code, 'operation_id_reused');
  const secondOperation = await call({ ...body, revision: replay.json<Workspace>().revision,
    operationId: randomUUID(), importIds: changedMap });
  assert.equal(secondOperation.json().code, 'already_imported');
  assert.equal((await repo.workspace(account.user.id)).revision, replay.json<Workspace>().revision);
});

test('import map validation is atomic for missing, extra, duplicate and occupied IDs', async () => {
  const account = await repo.login({ sub: randomUUID(), email: 'invalid-import-map@example.com' });
  const initial = await repo.workspace(account.user.id);
  const source = upgradeOptionalPriority(initial);
  source.boards[0]!.name = 'Invalid map fixture';
  const kinds = ['boards', 'subjects', 'boardTypes', 'tasks', 'weeklyItems', 'weeklyPlacements'] as const;
  const ids = Object.fromEntries(kinds.flatMap(kind => (source[kind] ?? []).map(row => [`${kind}:${row.id}`, randomUUID()])));
  const keys = Object.keys(ids);
  for (const bad of [{}, { ...ids, 'boards:extra': randomUUID() },
    { ...ids, [keys[0]!]: initial.boards[0]!.id },
    { ...ids, [keys[1]!]: ids[keys[0]!] }]) {
    const response = await app.inject({ method: 'POST', url: '/workspace/import',
      headers: { authorization: `Bearer ${account.token}`, 'x-workspace-schema': '5' },
      payload: { revision: initial.revision, operationId: randomUUID(), sourceId: randomUUID(), data: source, importIds: bad } });
    assert.equal(response.statusCode, 400, response.body);
    assert.equal((await repo.workspace(account.user.id)).revision, initial.revision);
  }
});

test('prepared import recovery is atomic and keeps mixed daily history', async () => {
  const account = await repo.login({ sub: randomUUID(), email: 'prepared-import@example.com' });
  const initial = await repo.workspace(account.user.id);
  const data = upgradeOptionalPriority(initial);
  data.boards.push({ ...data.boards[0]!, id: 'prepared-board', name: data.boards[0]!.name, sortOrder: 1 });
  data.subjects.push(...Array.from({ length: 26 }, (_, index) => ({ id: `legacy-subject-${index}`,
    boardId: 'prepared-board', name: index === 0 ? 'Legacy subject '.repeat(5) : `Subject ${index}`,
    color: 0xff64b5f6, sortOrder: index })));

  data.tasks.push({ id: 'prepared-task', boardId: 'prepared-board', name: 'Before correction',
    deadline: '2030-01-01T23:55:00.000Z', createdAt: '2026-12-19T10:00:00.000Z',
    isCompleted: true, typeIndex: 0, priorityIndex: 0, subjectId: null, typeId: null, description: null });
  data.weeklyItems!.push({ id: 'prepared-content', taskId: 'prepared-task', name: 'Before correction',
    priorityIndex: 0, isCompleted: true, textColor: null, description: null });
  data.weeklyPlacements!.push(
    { id: 'prepared-one', itemId: 'prepared-content', date: '2030-01-01', position: 0, isCompleted: true },
    { id: 'prepared-two', itemId: 'prepared-content', date: '2030-01-02', position: 0, isCompleted: false });
  const sourceId = randomUUID();
  const headers5 = { authorization: `Bearer ${account.token}`, 'x-workspace-schema': '5' };
  const call = (payload: unknown) => app.inject({ method: 'POST', url: '/workspace/import', headers: headers5, payload });
  const rejected = await call({ revision: initial.revision, operationId: randomUUID(), sourceId, preparedImport: true, data });
  assert.equal(rejected.statusCode, 400, rejected.body);
  assert.equal((await repo.workspace(account.user.id)).revision, initial.revision);
  assert.equal(await repo.db.collection('imports').countDocuments({ _id: sourceId }), 0);
  data.boards[1]!.name = 'Corrected import';
  data.tasks[0]!.name = 'Latest local task';
  const body = { revision: initial.revision, operationId: randomUUID(), sourceId, preparedImport: true, data };
  const accepted = await call(body);
  assert.equal(accepted.statusCode, 200, accepted.body);
  assert.equal(accepted.json<Workspace>().tasks[0]!.name, 'Latest local task');
  assert.deepEqual(accepted.json<Workspace>().weeklyPlacements!.map(p => p.isCompleted), [true, false]);
  assert.equal((await call(body)).statusCode, 200);
  assert.equal(await repo.db.collection('imports').countDocuments({ _id: sourceId }), 1);
  const repeated = await call({ ...body, revision: accepted.json<Workspace>().revision, operationId: randomUUID() });
  assert.equal(repeated.json().code, 'already_imported');
});
async function login(sub = randomUUID()) {
  const response = await app.inject({ method: 'POST', url: '/auth/google', payload: { idToken: sub, platform: 'android' } });
  assert.equal(response.statusCode, 200, response.body);
  return response.json<{ token: string; user: { id: string } }>();
}
const headers = (token: string) => ({ authorization: `Bearer ${token}`, 'x-workspace-schema': '3' });
async function state(token: string): Promise<Workspace> {
  const response = await app.inject({ url: '/workspace', headers: headers(token) });
  assert.equal(response.statusCode, 200, response.body); return response.json();
}
const save = (token: string, workspace: Workspace, operationId = randomUUID()) => {
  const { revision, ...data } = workspace;
  return app.inject({ method: 'PUT', url: '/workspace', headers: headers(token), payload: { revision, operationId, data } });
};

test('reminders survive old clients, explicit inheritance, imports and isolated accounts', async () => {
  // Provision isolated fixtures directly; do not consume the shared auth-route
  // rate-limit budget that the authentication tests exercise below.
  const a = await repo.login({sub:randomUUID(),email:'a@example.com'});
  const b = await repo.login({sub:randomUUID(),email:'b@example.com'});
  const initial = await state(a.token);
  initial.notificationPreferences = { advanceMinutes: 60, atDeadline: true };
  initial.tasks.push({ id: 'reminder-task', name: 'Reminder', boardId: 'default-board',
    subjectId: null, description: null, deadline: '2027-01-01T12:00:00Z', createdAt: '2026-11-13T00:00:00Z',
    typeIndex: 0, priorityIndex: 0, isCompleted: false, reminderMinutes: 15 });
  assert.equal((await save(a.token, initial)).statusCode, 200);
  const legacy = await state(a.token);
  delete legacy.notificationPreferences; delete legacy.tasks[0]!.reminderMinutes;
  legacy.tasks[0]!.name = 'Old client rename';
  assert.equal((await save(a.token, legacy)).statusCode, 200);
  const preserved = await state(a.token);
  assert.deepEqual(preserved.notificationPreferences, { advanceMinutes: 60, atDeadline: true });
  assert.equal(preserved.tasks[0]!.reminderMinutes, 15);
  assert.equal(preserved.tasks[0]!.name, 'Old client rename');
  preserved.tasks[0]!.reminderMinutes = null;
  assert.equal((await save(a.token, preserved)).statusCode, 200);
  const inherited = await state(a.token);
  assert.equal(inherited.tasks[0]!.reminderMinutes, null);
  const invalid = { ...inherited, notificationPreferences: { advanceMinutes: 0, atDeadline: false } };
  assert.equal((await save(a.token, invalid)).statusCode, 400);
  assert.equal((await state(b.token)).notificationPreferences, undefined);
  assert.equal((await state(b.token)).tasks.length, 0);
  const legacyImport = {boards:[{id:'imported',name:'Imported',sortOrder:0,createdAt:'2026-01-01T00:00:00Z'}],subjects:[],tasks:[]};
  const response = await app.inject({method:'POST',url:'/workspace/import',headers:headers(a.token),
    payload:{revision:inherited.revision,operationId:randomUUID(),sourceId:randomUUID(),data:legacyImport}});
  assert.equal(response.statusCode,200,response.body);
  assert.deepEqual((await state(a.token)).notificationPreferences,{advanceMinutes:60,atDeadline:true});
});

test('customization upgrade preserves task types and rejects stale clients without data loss', async () => {
  const { token } = await login();
  const legacy = await state(token);
  legacy.subjects.push({ id: 'math', name: 'Mathematics', boardId: 'default-board', color: 0xffaabbcc });
  legacy.tasks.push({ id: 'task', name: 'Test', boardId: 'default-board', subjectId: 'math',
    description: null, deadline: '2026-10-25T22:55:00.000Z', createdAt: '2026-10-22T12:00:00.000Z',
    isCompleted: false, typeIndex: 2, priorityIndex: 1 });
  assert.equal((await save(token, legacy)).statusCode, 200);
  const current = await state(token);
  const migrated = { ...upgradeWorkspace(current), revision: current.revision };
  assert.equal(migrated.tasks[0]!.typeId, migrated.boardTypes![1]!.id);
  assert.equal((await save(token, migrated)).statusCode, 200);
  const updated = await state(token);
  assert.equal(updated.schemaVersion, 2);
  assert.equal(updated.subjects[0]!.id, 'math');
  assert.equal(updated.tasks[0]!.typeId, migrated.tasks[0]!.typeId);
  assert.equal(updated.typeLists!.length, 5);
  const outdated = { ...current, revision: updated.revision };
  outdated.boards[0]!.name = 'Old client change';
  const rejected = await save(token, outdated);
  assert.equal(rejected.statusCode, 409);
  assert.equal(rejected.json().code, 'client_upgrade_required');
  assert.equal((await state(token)).tasks[0]!.typeId, migrated.tasks[0]!.typeId);
  assert.notEqual((await state(token)).boards[0]!.name, 'Old client change');
});

test('legacy imports stay additive after customization is enabled', async () => {
  const { token } = await login();
  const initial = await state(token);
  assert.equal((await save(token, { ...upgradeWorkspace(initial), revision: initial.revision })).statusCode, 200);
  const customized = await state(token);
  const oldImport = { boards: [{ id: 'old', name: 'Imported', createdAt: '2026-01-01T00:00:00Z', sortOrder: 0 }],
    subjects: [{ id: 'old-subject', name: 'Subject', boardId: 'old', color: 0xffaabbcc }],
    tasks: [{ id: 'old-task', name: 'Legacy task', boardId: 'old', subjectId: 'old-subject', description: null,
      deadline: '2026-10-25T22:55:00.000Z', createdAt: '2026-10-22T12:00:00.000Z',
      isCompleted: false, typeIndex: 1, priorityIndex: 1 }] };
  const response = await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(token),
    payload: { revision: customized.revision, operationId: randomUUID(), sourceId: randomUUID(), data: oldImport } });
  assert.equal(response.statusCode, 200, response.body);
  const merged = await state(token);
  assert.equal(merged.boards.length, 2);
  assert.equal(merged.tasks.length, 1);
  const task = merged.tasks[0]!;
  assert.equal(merged.boardTypes!.find(type => type.id === task.typeId)?.name, 'Homework');
  assert.equal(merged.boardTypes!.find(type => type.id === task.typeId)?.boardId, task.boardId);
  assert.equal(merged.typeLists!.length, 5);
});

test('readiness pings MongoDB and anonymous access is rejected', async () => {
  assert.equal((await app.inject('/health/live')).statusCode, 200);
  assert.equal((await app.inject('/health/ready')).statusCode, 200);
  assert.equal((await app.inject('/workspace')).statusCode, 401);
  assert.equal((await app.inject({ method: 'PUT', url: '/workspace', payload: {} })).statusCode, 401);
});
test('rejects forged, wrong-audience, expired, wrong-issuer and unverified identities', async () => {
  for (const idToken of ['forged', 'wrong-audience', 'expired', 'wrong-issuer', 'unverified']) {
    const response = await app.inject({ method: 'POST', url: '/auth/google', payload: { idToken, platform: 'android' } });
    assert.equal(response.statusCode, 401);
  }
});
test('stable Google identity and revocable sessions survive API restart', async () => {
  const first = await login('stable-user'); const second = await login('stable-user');
  assert.equal(first.user.id, second.user.id);
  const restarted = await buildApp(new Repository(client, 'microplanner_test'), config);
  assert.equal((await restarted.inject({ url: '/auth/me', headers: headers(first.token) })).statusCode, 200);
  await app.inject({ method: 'POST', url: '/auth/logout', headers: headers(first.token) });
  assert.equal((await restarted.inject({ url: '/workspace', headers: headers(first.token) })).statusCode, 401);
  assert.equal((await restarted.inject({ url: '/workspace', headers: headers(second.token) })).statusCode, 200);
  await restarted.close();
});
test('all workspace reads and writes are isolated by the authenticated user', async () => {
  const a = await login(); const b = await login();
  const data = await state(a.token);
  data.boards[0]!.name = 'A private board';
  data.subjects.push({ id: 'math', name: 'Mathematics', boardId: 'default-board', color: 0xffaabbcc });
  data.tasks.push({ id: 'task', name: 'Private task', boardId: 'default-board', subjectId: 'math',
    description: 'Preserve me', deadline: '2026-10-25T22:55:00.000Z', createdAt: '2026-10-22T12:00:00.000Z',
    isCompleted: false, typeIndex: 2, priorityIndex: 2 });
  assert.equal((await save(a.token, data)).statusCode, 200);
  const saved = await state(a.token);
  assert.equal(saved.tasks[0]!.deadline, data.tasks[0]!.deadline);
  const other = await state(b.token);
  assert.equal(other.tasks.length, 0); assert.equal(other.subjects.length, 0);
  assert.equal(other.boards[0]!.name, 'Board 1');
  const withOwner = { ...data, ownerId: a.user.id };
  const invalid = await app.inject({ method: 'PUT', url: '/workspace', headers: headers(b.token),
    payload: { revision: 0, operationId: randomUUID(), data: withOwner } });
  assert.equal(invalid.statusCode, 400);
  other.tasks = data.tasks; // Foreign board/subject relations are not valid in B's space.
  assert.equal((await save(b.token, other)).statusCode, 400);
  assert.equal((await state(a.token)).tasks.length, 1);
  // B can use the same entity ID in its own account without changing A.
  other.tasks = []; other.boards[0]!.name = 'B board';
  assert.equal((await save(b.token, other)).statusCode, 200);
  assert.equal((await state(a.token)).boards[0]!.name, 'A private board');
});
test('retries are idempotent and stale or concurrent edits do not overwrite data', async () => {
  const { token } = await login(); const original = await state(token); const op = randomUUID();
  original.boards[0]!.name = 'First';
  assert.equal((await save(token, original, op)).statusCode, 200);
  assert.equal((await save(token, original, op)).statusCode, 200);
  assert.equal((await state(token)).revision, 1);
  assert.equal((await save(token, original)).statusCode, 409);
  const current = await state(token);
  const results = await Promise.all([save(token, current), save(token, current)]);
  assert.deepEqual(results.map(r => r.statusCode).sort(), [200, 409]);
  assert.equal((await state(token)).revision, 2);
});
test('a delayed retry stays idempotent after more than fifty later saves', async () => {
  const { token } = await login();
  const first = await state(token);
  const operation = randomUUID();
  first.boards[0]!.name = 'Initial operation';
  assert.equal((await save(token, first, operation)).statusCode, 200);
  for (let i = 0; i < 52; i++) {
    const current = await state(token);
    current.boards[0]!.name = `Later change ${i}`;
    assert.equal((await save(token, current)).statusCode, 200);
  }
  const beforeRetry = await state(token);
  const retry = await save(token, first, operation);
  assert.equal(retry.statusCode, 200, retry.body);
  assert.deepEqual(await state(token), beforeRetry);
  const changedPayload = structuredClone(first);
  changedPayload.boards[0]!.name = 'Different operation';
  const mismatch = await save(token, changedPayload, operation);
  assert.equal(mismatch.statusCode, 409);
  assert.equal(mismatch.json().code, 'operation_id_reused');
  assert.deepEqual(await state(token), beforeRetry);
});
test('invalid domain values and duplicate or cross-board references are rejected', async () => {
  const { token } = await login(); const original = await state(token);
  original.boards.push({ ...original.boards[0]! });
  assert.equal((await save(token, original)).statusCode, 400);
  const valid = await state(token);
  valid.subjects.push({ id: 'subject', name: 'Bad relation', boardId: 'someone-elses-board', color: 1 });
  assert.equal((await save(token, valid)).statusCode, 400);
  assert.equal((await state(token)).revision, 0);
});
test('import commits atomically, preserves existing cloud data and cannot migrate twice or to another account', async () => {
  const a = await login(); const b = await login(); const original = await state(a.token);
  const sourceId = randomUUID(); const { revision, ...data } = original;
  data.boards[0]!.name = 'Imported local board';
  data.subjects.push({ id: 'local-subject', name: 'Old subject', boardId: 'default-board', color: 7 });
  data.tasks.push({ id: 'local-task', name: 'Old task', boardId: 'default-board', subjectId: 'local-subject',
    description: null, deadline: '2026-11-01T12:00:00.000Z', createdAt: '2026-10-20T12:00:00.000Z',
    isCompleted: true, typeIndex: 0, priorityIndex: 1 });
  const payload = { revision, operationId: randomUUID(), sourceId, data };
  const call = (token: string) => app.inject({ method: 'POST', url: '/workspace/import', headers: headers(token), payload });
  assert.equal((await call(a.token)).statusCode, 200);
  const imported = await state(a.token);
  assert.equal(imported.boards.length, 2); assert.equal(imported.tasks.length, 1);
  assert.notEqual(imported.tasks[0]!.boardId, 'default-board');
  assert.equal(imported.tasks[0]!.subjectId, imported.subjects[0]!.id);
  assert.equal((await call(a.token)).statusCode, 200);
  assert.equal((await state(a.token)).tasks.length, 1);
  assert.equal((await call(b.token)).statusCode, 409);
  assert.equal((await state(b.token)).tasks.length, 0);
});
test('desktop OAuth binds redirect, PKCE, nonce and single-use challenge', async () => {
  const verifier = randomBytes(32).toString('base64url');
  const codeChallenge = createHash('sha256').update(verifier).digest('base64url');
  const payload = { redirectUri: 'http://127.0.0.1:54321/oauth/callback', codeChallenge, state: randomBytes(32).toString('base64url') };
  assert.equal((await app.inject({ method: 'POST', url: '/auth/windows/start',
    payload: { ...payload, redirectUri: 'https://evil.example/oauth/callback' } })).statusCode, 400);
  const start = await app.inject({ method: 'POST', url: '/auth/windows/start', payload });
  assert.equal(start.statusCode, 200);
  const details = start.json<{ challengeId: string; authorizationUrl: string }>();
  const authorizationUrl = new URL(details.authorizationUrl);
  assert.equal(authorizationUrl.searchParams.get('code_challenge'), codeChallenge);
  assert.equal(authorizationUrl.searchParams.get('code_challenge_method'), 'S256');
  currentNonce = authorizationUrl.searchParams.get('nonce')!;
  const complete = { challengeId: details.challengeId, code: 'code', verifier };
  assert.equal((await app.inject({ method: 'POST', url: '/auth/windows/complete',
    payload: { ...complete, verifier: randomBytes(32).toString('base64url') } })).statusCode, 401);
  const signedIn = await app.inject({ method: 'POST', url: '/auth/windows/complete', payload: complete });
  assert.equal(signedIn.statusCode, 200, signedIn.body);
  assert.equal((await app.inject({ method: 'POST', url: '/auth/windows/complete', payload: complete })).statusCode, 401);
});
test('server errors never echo credentials or raw database errors', async () => {
  const { token } = await login();
  const broken = await buildApp({
    authenticate: async () => { throw new Error('mongodb+srv://user:TOP_SECRET@host'); },
  } as unknown as Repository, config);
  const result = await broken.inject({ url: '/workspace', headers: headers(token) });
  assert.equal(result.statusCode, 503); assert.ok(!result.body.includes('TOP_SECRET'));
  await broken.close();
});
test('the production Google verifier rejects an unsigned token', async () => {
  const realVerifier = await buildApp(repo, config);
  const response = await realVerifier.inject({ method: 'POST', url: '/auth/google',
    payload: { idToken: 'not-a-signed-google-token', platform: 'android' } });
  assert.equal(response.statusCode, 401);
  await realVerifier.close();
});
test('missing desktop configuration fails before opening a Google consent flow', async () => {
  const unconfigured = await buildApp(repo, config);
  const response = await unconfigured.inject({ method: 'POST', url: '/auth/windows/start', payload: {
    redirectUri: 'http://127.0.0.1:54321/oauth/callback',
    codeChallenge: randomBytes(32).toString('base64url'), state: randomBytes(32).toString('base64url'),
  } });
  assert.equal(response.statusCode, 503);
  assert.equal(response.json().code, 'google_not_configured');
  await unconfigured.close();
});

test('Vercel rate limits span instances and ignore a spoofed external proxy header', async () => {
  const hosted = readConfig({ MONGODB_URI: mongo.getUri(), MONGODB_DB: 'microplanner_test', VERCEL: '1' });
  const first = await buildApp(repo, hosted);
  const second = await buildApp(new Repository(client, 'microplanner_test'), hosted);
  try {
    // Two instances must share the same twenty-request authentication allowance.
    const results = await Promise.all(Array.from({ length: 21 }, (_, i) =>
      (i % 2 ? first : second).inject({ method: 'POST', url: '/auth/google', payload: {}, headers: {
        'x-vercel-forwarded-for': '203.0.113.100', 'x-forwarded-for': `198.51.100.${i}`,
      } })));
    assert.equal(results.filter(r => r.statusCode === 429).length, 1);
    assert.equal(results.filter(r => r.statusCode === 400).length, 20);
    const independent = await first.inject({ method: 'POST', url: '/auth/google', payload: {},
      headers: { 'x-vercel-forwarded-for': '203.0.113.101' } });
    assert.equal(independent.statusCode, 400);
    assert.equal(independent.headers['cache-control'], 'no-store');
  } finally { await first.close(); await second.close(); }
});

test('oversized saves and merged imports roll back without losing prior cloud data', async () => {
  const { token } = await login();
  const original = await state(token);
  const task = { id: 'large', name: 'Task', boardId: 'default-board', subjectId: null,
    description: 'a'.repeat(19000), deadline: '2026-11-01T12:00:00.000Z',
    createdAt: '2026-10-20T12:00:00.000Z', isCompleted: false, typeIndex: 0, priorityIndex: 1 };
  original.tasks = Array.from({ length: 211 }, (_, i) => ({ ...task, id: `large-${i}` }));
  assert.equal((await save(token, original)).statusCode, 413);
  assert.equal((await state(token)).revision, 0);
  original.tasks = original.tasks.slice(0, 110);
  assert.equal((await save(token, original)).statusCode, 200);
  const { revision, ...data } = await state(token);
  const imported = await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(token),
    payload: { revision, data, sourceId: randomUUID(), operationId: randomUUID() } });
  assert.equal(imported.statusCode, 413);
  assert.equal((await state(token)).tasks.length, 110);
  assert.equal((await state(token)).revision, revision);
});

test('runtime retries initialization failures and shares initialization across warm requests', async t => {
  let initializations = 0;
  const original = Repository.prototype.initialize;
  t.mock.method(Repository.prototype, 'initialize', async function (this: Repository) {
    if (++initializations === 1) throw new Error('Temporary initialization failure');
    return original.call(this);
  });
  const runtime = await createRuntime(readConfig({ MONGODB_URI: mongo.getUri(), MONGODB_DB: 'runtime_test' }));
  try {
    assert.equal((await runtime.inject('/health/live')).statusCode, 200);
    assert.equal((await runtime.inject('/health/ready')).statusCode, 503);
    const responses = await Promise.all(Array.from({ length: 8 }, () => runtime.inject('/health/ready')));
    assert.ok(responses.every(r => r.statusCode === 200));
    assert.equal(initializations, 2);
  } finally { await runtime.close(); t.mock.restoreAll(); }
});


test('board title limits apply to writes without blocking unchanged legacy titles', async () => {
  const { token, user } = await login();
  const original = await state(token);
  original.boards[0]!.name = 'a'.repeat(51);
  assert.equal((await save(token, original)).statusCode, 400);
  assert.equal((await state(token)).revision, 0);
  original.boards[0]!.name = 'a'.repeat(50);
  assert.equal((await save(token, original)).statusCode, 200);
  await repo.db.collection('boards').updateOne({ ownerId: user.id, id: 'default-board' }, { $set: { name: 'legacy'.repeat(20) } });
  const legacy = await state(token);
  legacy.subjects.push({ id: 'new-subject', name: 'Math', boardId: 'default-board', color: 7 });
  assert.equal((await save(token, legacy)).statusCode, 200);
  const renamed = await state(token);
  renamed.boards[0]!.name = 'b'.repeat(51);
  assert.equal((await save(token, renamed)).statusCode, 400);
  assert.equal((await state(token)).boards[0]!.name, 'legacy'.repeat(20));
  const imported = { boards: [{ ...renamed.boards[0]!, id: 'another-board' }], tasks: [], subjects: [] };
  assert.equal((await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(token),
    payload: { revision: renamed.revision, operationId: randomUUID(), sourceId: randomUUID(), data: imported } })).statusCode, 400);
  assert.equal((await state(token)).boards.length, 1);
});


test('duplicate names are rejected atomically for both schema versions and after revision conflicts', async () => {
  const { token } = await login();
  let current = await state(token);
  current.subjects.push({ id: 'math', name: 'Math', boardId: 'default-board', color: 1 });
  assert.equal((await save(token, current)).statusCode, 200);
  current = await state(token);
  const duplicate = { ...current, subjects: [...current.subjects,
    { ...current.subjects[0]!, id: 'duplicate', name: ' MATH ', color: 2 }] };
  const rejected = await save(token, duplicate);
  assert.equal(rejected.statusCode, 400);
  assert.equal(rejected.json().code, 'duplicate_name');
  assert.deepEqual(await state(token), current);
  const next = { ...upgradeWorkspace(current), revision: current.revision };
  next.subjects.push({ ...next.subjects[0]!, id: 'second', name: 'Physics' });
  assert.equal((await save(token, next)).statusCode, 200);
  next.subjects[0]!.name = 'physics';
  assert.equal((await save(token, next)).statusCode, 409);
  next.revision = (await state(token)).revision;
  assert.equal((await save(token, next)).statusCode, 400);
  assert.deepEqual((await state(token)).subjects.map(s => s.name).sort(), ['Math', 'Physics']);
});


test('account deletion requires a fresh matching identity, erases every owner record, and cannot replay', async t => {
  const subject = randomUUID();
  const a = await repo.login({ sub: subject, email: 'delete@example.com' });
  const second = await repo.login({ sub: subject, email: 'delete@example.com' });
  const keeper = await repo.login({ sub: randomUUID(), email: 'keep@example.com' });
  const ownerId = a.user.id;
  const request = (path: string, payload: object, token?: string) => app.inject({
    method: 'POST', url: `/account/deletion/${path}`,
    headers: token ? headers(token) : {}, payload,
  });
  const me = await app.inject({ url: '/auth/me', headers: headers(second.token) });
  const key = me.json<{ accountStatusKey: string }>().accountStatusKey;
  const status = () => request('status', { ownerId, key });
  const authorize = (idToken: string) => request('google', { idToken, platform: 'android' }, a.token);
  const verify = await authorize(subject);
  assert.equal(verify.statusCode, 200, verify.body);
  const { grant } = verify.json<{ grant: string }>();
  assert.equal((await authorize('stale:' + subject)).statusCode, 401);
  assert.equal((await authorize(randomUUID())).statusCode, 403);
  assert.equal((await request('commit', { grant })).statusCode, 401);
  assert.equal((await request('commit', { grant }, second.token)).statusCode, 403);
  assert.equal((await request('commit', { grant }, keeper.token)).statusCode, 403);
  assert.equal((await request('commit', { grant, ownerId: keeper.user.id }, a.token)).statusCode, 400);
  assert.equal((await request('status', { ownerId: keeper.user.id, key })).statusCode, 403);
  assert.deepEqual((await status()).json(), { status: 'active' });

  const seed = await state(a.token);
  seed.subjects.push({ id: 'subject', boardId: 'default-board', name: 'Subject', color: 0xffaabbcc });
  seed.tasks.push({
    id: 'task', boardId: 'default-board', name: 'Task', subjectId: 'subject',
    description: null, deadline: '2027-01-01T12:00:00Z', createdAt: '2026-11-18T12:00:00Z',
    typeIndex: 0, priorityIndex: 0, isCompleted: false,
  });
  const workspace = { ...upgradeWeekly(seed), revision: seed.revision };
  workspace.weeklyItems = [{ id: 'weekly-item', taskId: 'task', name: 'Task', description: null,
    priorityIndex: 0, isCompleted: false, textColor: null }];
  workspace.weeklyPlacements = [{ id: 'weekly-placement', itemId: 'weekly-item', date: '2026-12-11', position: 0 }];
  assert.equal((await save(a.token, workspace)).statusCode, 200);
  await repo.db.collection('imports').insertOne({ ownerId });
  await repo.challenge('http://127.0.0.1:3001/oauth/callback', 'unused', { ownerId, token: a.token });

  // Force failure after workspace rows and sessions have been deleted inside the
  // transaction. Their real database state must roll back together.
  const collection = repo.db.collection.bind(repo.db);
  const failure = t.mock.method(repo.db, 'collection', (name: string) => {
    const selected = collection(name);
    if (name === 'imports') {
      selected.deleteMany = async () => { throw new Error('Simulated deletion failure'); };
    }
    return selected;
  });
  assert.equal((await request('commit', { grant }, a.token)).statusCode, 503);
  failure.mock.restore();
  assert.equal((await state(second.token)).tasks.length, 1);
  assert.equal((await state(second.token)).weeklyPlacements!.length, 1);
  assert.deepEqual((await status()).json(), { status: 'active' });

  const keeperBefore = await state(keeper.token);
  const revision = await state(a.token);
  const concurrentImport = app.inject({
    method: 'POST', url: '/workspace/import', headers: headers(second.token),
    payload: {
      sourceId: randomUUID(), operationId: randomUUID(), revision: revision.revision,
      data: { boards: [], tasks: [], subjects: [] },
    },
  });
  const [deleted, replay, renewed, written, imported] = await Promise.all([
    request('commit', { grant }, a.token),
    request('commit', { grant }, a.token),
    repo.login({ sub: subject, email: 'delete@example.com' }).catch(() => null),
    save(second.token, revision),
    concurrentImport,
  ]);
  assert.deepEqual([deleted.statusCode, replay.statusCode].sort(), [200, 401]);
  assert.ok([200, 401, 409].includes(written.statusCode));
  assert.ok([200, 400, 401, 409].includes(imported.statusCode));
  assert.deepEqual((await status()).json(), { status: 'deleted' });
  for (const name of ['boards', 'subjects', 'tasks', 'boardTypes', 'typeLists', 'weeklyItems', 'weeklyPlacements', 'imports',
    'sessions', 'operationReceipts', 'oauthChallenges', 'deletionGrants']) {
    assert.equal(await repo.db.collection(name).countDocuments({ ownerId }), 0, name);
  }
  for (const session of [a, second, ...(renewed?.user.id === ownerId ? [renewed] : [])]) {
    assert.equal((await app.inject({ url: '/workspace', headers: headers(session.token) })).statusCode, 401);
  }
  assert.deepEqual(await state(keeper.token), keeperBefore);
  const fresh = await repo.login({ sub: subject, email: 'delete@example.com' });
  assert.notEqual(fresh.user.id, ownerId);
  assert.equal((await state(fresh.token)).tasks.length, 0);
});


test('Windows deletion uses a separate Google challenge bound to its original session', async () => {
  const user = await repo.login({ sub: 'desktop-user', email: 'desktop-user@example.com' });
  const otherSession = await repo.login({ sub: 'desktop-user', email: 'desktop-user@example.com' });
  const verifier = randomBytes(32).toString('base64url');
  const payload = {
    redirectUri: 'http://127.0.0.1:24000/oauth/callback',
    codeChallenge: createHash('sha256').update(verifier).digest('base64url'),
    state: randomBytes(32).toString('base64url'),
  };
  const start = await app.inject({
    method: 'POST', url: '/account/deletion/windows/start', headers: headers(user.token), payload,
  });
  assert.equal(start.statusCode, 200, start.body);
  const challenge = start.json<{ challengeId: string; authorizationUrl: string }>();
  currentNonce = new URL(challenge.authorizationUrl).searchParams.get('nonce')!;
  const complete = (url: string, token: string) => app.inject({
    method: 'POST', url, headers: headers(token),
    payload: { challengeId: challenge.challengeId, verifier, code: 'fake-code' },
  });
  assert.equal((await complete('/auth/windows/complete', user.token)).statusCode, 401);
  assert.equal((await complete('/account/deletion/windows/complete', otherSession.token)).statusCode, 401);
  const result = await complete('/account/deletion/windows/complete', user.token);
  assert.equal(result.statusCode, 200, result.body);
  assert.deepEqual(Object.keys(result.json()), ['grant']);
  assert.equal((await complete('/account/deletion/windows/complete', user.token)).statusCode, 401);
  assert.equal((await state(user.token)).boards.length, 1);
});


test('weekly planning round-trips, imports atomically and protects older clients and other accounts', async () => {
  const a = await repo.login({ sub: randomUUID(), email: 'weekly-a@example.com' });
  const b = await repo.login({ sub: randomUUID(), email: 'weekly-b@example.com' });
  const base = await state(a.token);
  const data = upgradeWeekly(base);
  data.tasks.push({ id: 'weekly-task', name: 'Board source', boardId: 'default-board',
    subjectId: null, typeId: null, description: 'Source details', priorityIndex: 2, typeIndex: 0,
    deadline: '2027-01-03T22:55:00Z', createdAt: '2026-12-11T00:00:00Z', isCompleted: false });
  data.weeklyItems = [
    { id: 'linked-content', taskId: 'weekly-task', name: 'Board source', description: 'Source details', priorityIndex: 2, isCompleted: false, textColor: null },
    { id: 'standalone', taskId: null, name: 'Independent', description: 'Notes', priorityIndex: 1, isCompleted: true, textColor: 0xff112233 },
  ];
  data.weeklyPlacements = [
    { id: 'monday', itemId: 'linked-content', date: '2026-12-07', position: 0 },
    { id: 'wednesday', itemId: 'linked-content', date: '2026-12-09', position: 0 },
    { id: 'independent-row', itemId: 'standalone', date: '2026-12-09', position: 1 },
  ];
  const initial = { ...data, revision: base.revision };
  const operation = randomUUID();
  assert.equal((await save(a.token, initial, operation)).statusCode, 200);
  assert.equal((await save(a.token, initial, operation)).statusCode, 200);
  const saved = await state(a.token);
  assert.equal(saved.revision, base.revision + 1);
  assert.equal(saved.schemaVersion, 3);
  assert.equal(saved.weeklyPlacements!.length, 3);
  assert.equal(saved.tasks[0]!.deadline, '2027-01-03T22:55:00Z');
  saved.weeklyPreferences = { ...saved.weeklyPreferences!, firstWeekday: 7, showCompleted: false };
  assert.equal((await save(a.token, saved)).statusCode, 200);
  const legacyRead = await app.inject({ url: '/workspace', headers: { authorization: `Bearer ${a.token}` } });
  assert.equal(legacyRead.statusCode, 200);
  const legacy = legacyRead.json<Workspace>();
  assert.equal(legacy.schemaVersion, 2);
  assert.equal(legacy.weeklyItems, undefined);
  assert.equal(legacy.boardTypes!.length, saved.boardTypes!.length);
  assert.equal(legacy.tasks[0]!.typeId, null);
  legacy.tasks[0]!.name = 'Unsafe old write';
  const rejected = await save(a.token, legacy);
  assert.equal(rejected.statusCode, 409);
  assert.equal(rejected.json().code, 'client_upgrade_required');
  assert.equal((await state(a.token)).tasks[0]!.name, 'Board source');
  assert.equal((await state(b.token)).weeklyItems, undefined);
  const bState = await state(b.token);
  const foreign = { ...upgradeWeekly(bState), revision: bState.revision,
    weeklyItems: saved.weeklyItems, weeklyPlacements: saved.weeklyPlacements };
  assert.equal((await save(b.token, foreign)).statusCode, 400);
  const current = await state(a.token);
  const imported = { ...data, boards: data.boards.map(board => ({ ...board, name: 'Imported weekly source' })) };
  const sourceId = randomUUID();
  const response = await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(a.token),
    payload: { revision: current.revision, operationId: randomUUID(), sourceId, data: imported } });
  assert.equal(response.statusCode, 200, response.body);
  const merged = await state(a.token);
  assert.equal(merged.weeklyPlacements!.length, 6);
  assert.equal(merged.weeklyItems!.length, 4);
  assert.equal(merged.weeklyPreferences!.firstWeekday, 7);
  assert.equal(merged.weeklyPreferences!.showCompleted, false);
  const importedSource = merged.weeklyItems!.find(item => item.taskId !== null && item.id !== 'linked-content')!;
  assert.notEqual(importedSource.taskId, 'weekly-task');
  assert.ok(merged.tasks.some(task => task.id === importedSource.taskId));
  assert.equal(new Set(merged.weeklyPlacements!.map(row => `${row.date}:${row.position}`)).size, 6);
  const replay = await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(a.token),
    payload: { revision: merged.revision, operationId: randomUUID(), sourceId, data: imported } });
  assert.equal(replay.statusCode, 200);
  assert.equal((await state(a.token)).weeklyPlacements!.length, 6);
});

test('individual daily completion migrates, propagates atomically and protects legacy receipts and imports', async () => {
  const account = await repo.login({ sub: randomUUID(), email: 'daily@example.com' });
  const seed = await state(account.token);
  const legacy = upgradeWeekly(seed);
  legacy.tasks = [{ id: 'daily-task', boardId: 'default-board', name: 'Daily source',
    description: null, subjectId: null, typeIndex: 0, typeId: null, priorityIndex: 1,
    deadline: '2027-01-01T00:00:00Z', createdAt: '2026-12-15T00:00:00Z', isCompleted: false }];
  legacy.weeklyItems = [{ id: 'daily-content', taskId: 'daily-task', name: 'Daily source',
    description: null, priorityIndex: 1, isCompleted: false, textColor: null }];
  legacy.weeklyPlacements = [
    { id: 'daily-mon', itemId: 'daily-content', date: '2026-12-14', position: 0 },
    { id: 'daily-wed', itemId: 'daily-content', date: '2026-12-16', position: 0 },
  ];
  const legacyId = randomUUID();
  assert.equal((await save(account.token, { ...legacy, revision: seed.revision }, legacyId)).statusCode, 200);
  const dailyHeaders = { ...headers(account.token), 'x-workspace-schema': '4' };
  const read = async (): Promise<Workspace> => {
    const response = await app.inject({ url: '/workspace', headers: dailyHeaders });
    assert.equal(response.statusCode, 200, response.body);
    return response.json();
  };
  const write = async (value: Workspace) => {
    const { revision, ...data } = value;
    const response = await app.inject({ method: 'PUT', url: '/workspace', headers: dailyHeaders,
      payload: { revision, operationId: randomUUID(), data } });
    assert.equal(response.statusCode, 200, response.body);
    return response.json<Workspace>();
  };
  let current = await read();
  assert.equal(current.schemaVersion, 4);
  current.weeklyPlacements![0]!.isCompleted = true;
  current = await write(current);
  assert.deepEqual(current.weeklyPlacements!.map(p => p.isCompleted), [true, false]);
  assert.equal(current.tasks[0]!.isCompleted, false);
  current.tasks[0]!.isCompleted = true;
  current = await write(current);
  assert.deepEqual(current.weeklyPlacements!.map(p => p.isCompleted), [true, true]);
  current.weeklyPlacements![0]!.isCompleted = false;
  current = await write(current);
  assert.deepEqual((await read()).weeklyPlacements!.map(p => p.isCompleted), [false, true]);
  // An older schema-4 client still tries to clear history when reopening.
  current.weeklyPreferences!.reopenLinkedItems = true;
  current.weeklyPlacements![1]!.isCompleted = false;
  current.tasks[0]!.isCompleted = false;
  current = await write(current);
  assert.deepEqual(current.weeklyPlacements!.map(p => p.isCompleted), [false, true]);
  assert.equal('reopenLinkedItems' in (await read()).weeklyPreferences!, false);
  current.weeklyPreferences!.completeLinkedItems = false;
  current.tasks[0]!.isCompleted = true;
  current = await write(current);
  assert.deepEqual(current.weeklyPlacements!.map(p => p.isCompleted), [false, true]);
  const invalid = structuredClone(current);
  delete invalid.weeklyPreferences!.completeLinkedItems;
  const { revision, ...invalidData } = invalid;
  const rejected = await app.inject({ method: 'PUT', url: '/workspace', headers: dailyHeaders,
    payload: { revision, operationId: randomUUID(), data: invalidData } });
  assert.equal(rejected.statusCode, 400);
  const outdated = await app.inject({ url: '/workspace', headers: headers(account.token) });
  assert.equal(outdated.json().code, 'client_upgrade_required');
  const downgrade = await save(account.token, { ...legacy, revision: current.revision });
  assert.equal(downgrade.json().code, 'client_upgrade_required');
  const oldImport = await app.inject({ method: 'POST', url: '/workspace/import', headers: headers(account.token),
    payload: { revision: current.revision, operationId: randomUUID(), sourceId: randomUUID(), data: legacy } });
  assert.equal(oldImport.json().code, 'client_upgrade_required');
  assert.equal((await read()).revision, current.revision, 'An unsupported client must be rejected before committing an import');
  // An exact already accepted request remains idempotent after the upgrade.
  const replay = await app.inject({ method: 'PUT', url: '/workspace', headers: dailyHeaders,
    payload: { revision: seed.revision, operationId: legacyId, data: legacy } });
  assert.equal(replay.statusCode, 200, replay.body);
  assert.equal(replay.json().revision, current.revision);
  current.weeklyPreferences!.completeLinkedItems = true;
  current = await write(current);
  const imported = upgradeDailyCompletion(legacy);
  imported.boards[0]!.name = 'Imported daily history';
  imported.tasks[0]!.isCompleted = true;
  imported.weeklyPlacements![0]!.isCompleted = true;
  imported.weeklyPlacements![1]!.isCompleted = false;
  const response = await app.inject({ method: 'POST', url: '/workspace/import', headers: dailyHeaders,
    payload: { revision: current.revision, operationId: randomUUID(), sourceId: randomUUID(), data: imported } });
  assert.equal(response.statusCode, 200, response.body);
  const history = response.json<Workspace>().weeklyPlacements!.filter(p => !p.id.startsWith('daily-'));
  assert.equal(history.length, 2);
  assert.deepEqual(history.map(p => p.isCompleted).sort(), [false, true]);
});


test('optional independent priority persists, imports and rejects unsupported clients atomically', async () => {
  const a = await repo.login({ sub: randomUUID(), email: 'optional@example.com' });
  const initial = await state(a.token);
  const h5 = { ...headers(a.token), 'x-workspace-schema': '5' };
  const h4 = { ...headers(a.token), 'x-workspace-schema': '4' };
  const legacy = upgradeDailyCompletion(initial);
  legacy.weeklyItems = [{ id: 'plain', taskId: null, name: 'Existing high', description: null,
    priorityIndex: 2, isCompleted: false, textColor: null }];
  legacy.weeklyPlacements = [{ id: 'day', itemId: 'plain', date: '2027-01-04', position: 0, isCompleted: true }];
  const seed = await app.inject({ method: 'PUT', url: '/workspace', headers: h4,
    payload: { revision: initial.revision, operationId: randomUUID(), data: legacy } });
  assert.equal(seed.statusCode, 200, seed.body);
  const view = await app.inject({ url: '/workspace', headers: h5 });
  const current = view.json<Workspace>();
  assert.equal(current.schemaVersion, 5);
  assert.equal(current.weeklyItems![0]!.priorityIndex, 2);
  assert.equal((await repo.workspace(a.user.id)).schemaVersion, 4, 'Read projection must not rewrite persisted records');
  current.weeklyItems![0]!.priorityIndex = null;
  const { revision, ...data } = current;
  const request = { revision, operationId: randomUUID(), data };
  const saved = await app.inject({ method: 'PUT', url: '/workspace', headers: h5, payload: request });
  assert.equal(saved.statusCode, 200, saved.body);
  assert.equal(saved.json().weeklyItems[0].priorityIndex, null);
  assert.equal(saved.json().weeklyPlacements[0].isCompleted, true);
  assert.deepEqual((await app.inject({ method: 'PUT', url: '/workspace', headers: h5, payload: request })).json(), saved.json());
  const canonical = await repo.workspace(a.user.id);
  assert.equal(canonical.schemaVersion, 5);
  for (const method of ['GET', 'PUT', 'POST'] as const) {
    const response = await app.inject({ method, url: method === 'POST' ? '/workspace/import' : '/workspace', headers: h4,
      ...(method === 'GET' ? {} : { payload: { revision: canonical.revision, operationId: randomUUID(), data: legacy,
        ...(method === 'POST' ? { sourceId: randomUUID() } : {}) } }) });
    assert.equal(response.json().code, 'client_upgrade_required', response.body);
  }
  await assert.rejects(() => repo.save(a.user.id, canonical.revision, randomUUID(), legacy, randomUUID(), 4), /Update microplanner/);
  assert.equal((await repo.workspace(a.user.id)).revision, canonical.revision);
  const imported = upgradeOptionalPriority(legacy);
  imported.boards[0]!.name = 'Imported optional priority';
  imported.weeklyItems![0]!.priorityIndex = null;
  const merged = await app.inject({ method: 'POST', url: '/workspace/import', headers: h5,
    payload: { revision: canonical.revision, operationId: randomUUID(), sourceId: randomUUID(), data: imported } });
  assert.equal(merged.statusCode, 200, merged.body);
  assert.equal(merged.json().weeklyItems.length, 2);
  assert.ok(merged.json().weeklyItems.every((i: { priorityIndex: number | null }) => i.priorityIndex === null));
  assert.ok(merged.json().weeklyPlacements.every((p: { isCompleted: boolean }) => p.isCompleted));
});
