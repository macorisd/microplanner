import assert from 'node:assert/strict';
import { test } from 'node:test';
import { dataSchema } from '../src/domain.js';
import { plannedDate, upgradeWeekly, upgradeDailyCompletion, upgradeOptionalPriority, propagateTaskCompletion, workspaceForClient } from '../src/weekly-plan.js';

const legacy = { boards: [{ id: 'b', name: 'Board', createdAt: '2026-12-11T00:00:00Z', sortOrder: 0 }],
  subjects: [], tasks: [], notificationPreferences: { advanceMinutes: 45, atDeadline: true } };

function dailyFixture() {
  const data = upgradeWeekly(legacy);
  data.tasks = [{ id: 't', boardId: 'b', name: 'Task', description: null,
    deadline: '2027-01-01T00:00:00Z', createdAt: '2026-12-11T00:00:00Z',
    subjectId: null, typeIndex: 0, typeId: null, priorityIndex: 1, isCompleted: true }];
  data.weeklyItems = [{ id: 'i', taskId: 't', name: 'Task', description: null,
    priorityIndex: 1, isCompleted: false, textColor: null }];
  data.weeklyPlacements = [
    { id: 'p', itemId: 'i', date: '2026-12-14', position: 0 },
    { id: 'q', itemId: 'i', date: '2026-12-16', position: 0, isCompleted: false },
  ];
  return data;
}

test('daily migration uses the legacy visible state once and preserves explicit overrides', () => {
  const old = dailyFixture();
  const data = upgradeDailyCompletion(old);
  assert.equal(old.schemaVersion, 3);
  assert.equal(data.schemaVersion, 4);
  assert.deepEqual(data.weeklyPlacements!.map(p => p.isCompleted), [true, false]);
  assert.deepEqual(upgradeDailyCompletion(data), data);
  assert.equal(dataSchema.safeParse(data).success, true);
  assert.equal(dataSchema.safeParse({ ...data, weeklyPlacements: old.weeklyPlacements }).success, false);
  assert.equal(dataSchema.safeParse({ ...data, weeklyPreferences: { ...data.weeklyPreferences,
    completeLinkedItems: false, reopenLinkedItems: true } }).success, true);
  const retired = upgradeDailyCompletion({ ...data, weeklyPreferences: {
    ...data.weeklyPreferences!, completeLinkedItems: false, reopenLinkedItems: true } });
  assert.equal('reopenLinkedItems' in retired.weeklyPreferences!, false);
  const viewed = workspaceForClient({ ...old, revision: 3 }, '4');
  assert.equal(viewed.schemaVersion, 4);
  assert.equal(viewed.revision, 3);
  assert.throws(() => workspaceForClient({ ...data, revision: 3 }, '3'), /Update microplanner/);
});

test('completion obeys its setting; reopening always preserves daily history, including old clients', () => {
  for (const complete of [true, false]) {
    const previous = upgradeDailyCompletion(dailyFixture());
    previous.weeklyPreferences = { ...previous.weeklyPreferences!, completeLinkedItems: complete };
    const next = structuredClone(previous);
    next.tasks[0]!.isCompleted = false;
    const undone = propagateTaskCompletion(previous, next);
    assert.deepEqual(undone.weeklyPlacements!.map(p => p.isCompleted), [true, false]);
    for (const retired of [true, false]) {
      const oldClient = structuredClone(next);
      oldClient.weeklyPreferences!.reopenLinkedItems = retired;
      oldClient.weeklyPlacements![0]!.isCompleted = false;
      const preserved = propagateTaskCompletion(previous, oldClient);
      assert.deepEqual(preserved.weeklyPlacements!.map(p => p.isCompleted), [true, false]);
      assert.equal('reopenLinkedItems' in preserved.weeklyPreferences!, false);
    }
    const finished = propagateTaskCompletion(next, previous);
    assert.deepEqual(finished.weeklyPlacements!.map(p => p.isCompleted), complete ? [true, true] : [true, false]);
    assert.deepEqual(propagateTaskCompletion(previous, previous), previous);
    const edited = structuredClone(previous);
    edited.weeklyPlacements![0]!.isCompleted = false;
    assert.deepEqual(propagateTaskCompletion(previous, edited).weeklyPlacements!.map(p => p.isCompleted), [false, false]);
  }
});
test('weekly upgrade retains existing identities and notification preferences', () => {
  const data = upgradeWeekly(legacy);
  assert.equal(data.schemaVersion, 3);
  assert.equal(data.boards[0]!.id, 'b');
  assert.deepEqual(data.weeklyPlacements, []);
  assert.deepEqual(data.notificationPreferences, legacy.notificationPreferences);
  assert.equal(dataSchema.safeParse(data).success, true);
});
test('calendar dates and weekly references are strict', () => {
  assert.equal(plannedDate.safeParse('2028-02-29').success, true);
  for (const date of ['2027-02-29', '2026-13-01', '2026-12-11T00:00:00Z', '1800-01-01']) {
    assert.equal(plannedDate.safeParse(date).success, false, date);
  }
  const data = upgradeWeekly(legacy);
  data.weeklyItems = [{ id: 'i', taskId: null, name: 'Item', description: null,
    priorityIndex: 1, isCompleted: false, textColor: null }];
  data.weeklyPlacements = [{ id: 'p', itemId: 'i', date: '2026-12-11', position: 0 }];
  assert.equal(dataSchema.safeParse(data).success, true);
  assert.equal(dataSchema.safeParse({ ...data, weeklyPlacements: [...data.weeklyPlacements, { ...data.weeklyPlacements[0], id: 'duplicate' }] }).success, false);
  assert.equal(dataSchema.safeParse({ ...data, weeklyItems: [{ ...data.weeklyItems[0], taskId: 'missing' }] }).success, false);
  assert.equal(dataSchema.safeParse({ ...data, schemaVersion: 2 }).success, false);
});


test('optional priority preserves explicit values and only permits null on schema-5 independent content', () => {
  const initial = upgradeOptionalPriority(dailyFixture());
  assert.equal(initial.schemaVersion, 5);
  assert.equal(initial.weeklyItems![0]!.priorityIndex, 1);
  assert.deepEqual(initial.weeklyPlacements!.map(p => p.isCompleted), [true, false]);
  const empty = structuredClone(initial);
  empty.weeklyItems![0]!.priorityIndex = null;
  assert.equal(dataSchema.safeParse(empty).success, false, 'Linked priority remains required');
  empty.weeklyItems![0]!.taskId = null;
  assert.equal(dataSchema.safeParse(empty).success, true);
  assert.equal(dataSchema.safeParse({ ...empty, schemaVersion: 4 }).success, false);
  const view = workspaceForClient({ ...empty, revision: 6 }, '5');
  assert.equal(view.weeklyItems![0]!.priorityIndex, null);
  assert.equal(view.revision, 6);
  assert.throws(() => workspaceForClient({ ...empty, revision: 6 }, '4'), /Update microplanner/);
  assert.deepEqual(upgradeOptionalPriority(empty), empty);
  const previous = structuredClone(initial);
  previous.tasks[0]!.isCompleted = false;
  assert.deepEqual(propagateTaskCompletion(previous, initial).weeklyPlacements!.map(p => p.isCompleted), [true, true]);
});
