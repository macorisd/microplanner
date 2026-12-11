import assert from 'node:assert/strict';
import { test } from 'node:test';
import { dataSchema } from '../src/domain.js';
import { plannedDate, upgradeWeekly } from '../src/weekly-plan.js';

const legacy = { boards: [{ id: 'b', name: 'Board', createdAt: '2026-12-11T00:00:00Z', sortOrder: 0 }],
  subjects: [], tasks: [], notificationPreferences: { advanceMinutes: 45, atDeadline: true } };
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
