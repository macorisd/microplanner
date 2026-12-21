import { z } from 'zod';
import { ApiError, type Workspace, type WorkspaceData } from './domain.js';
import { upgradeWorkspace } from './customization-migration.js';

const id = z.string().min(1).max(150).regex(/^[\w-]+$/);
export const plannedDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/).refine(value => {
  const date = new Date(`${value}T00:00:00Z`);
  return value >= '1900-01-01' && value <= '2999-12-31' &&
    Number.isFinite(date.getTime()) && date.toISOString().slice(0, 10) === value;
});
export const weeklyItemSchema = z.object({
  id, taskId: id.nullable(), name: z.string().trim().min(1).max(300),
  description: z.string().max(20000).nullable(),
  priorityIndex: z.number().int().min(0).max(2).nullable(), isCompleted: z.boolean(),
  textColor: z.number().int().min(0xff000000).max(0xffffffff).nullable(),
}).strict();
export const weeklyPlacementSchema = z.object({
  id, itemId: id, date: plannedDate, position: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
  isCompleted: z.boolean().optional(),
}).strict();
export const weeklyPreferencesSchema = z.object({
  firstWeekday: z.number().int().min(1).max(7),
  highlightDays: z.array(z.number().int().min(1).max(7)).max(7)
    .refine(days => new Set(days).size === days.length),
  showCompleted: z.boolean(), showWeekNumbers: z.boolean(),
  defaultPriorityIndex: z.number().int().min(0).max(2), openLastWeek: z.boolean(),
  completeLinkedItems: z.boolean().optional(),
  showCompletedDeadlines: z.boolean().optional(),
  rememberLastView: z.boolean().optional(),
  rememberFlippedDays: z.boolean().optional(),
  // Accepted only for earlier clients' exact queued payloads; never honored.
  reopenLinkedItems: z.boolean().optional(),
}).strict();
export const defaultWeeklyPreferences = {
  firstWeekday: 1, highlightDays: [6, 7], showCompleted: true,
  showWeekNumbers: false, defaultPriorityIndex: 1, openLastWeek: false,
  showCompletedDeadlines: true, rememberLastView: true, rememberFlippedDays: false,
};

/** Old exact payloads omit display flags; omission must preserve newer choices. */
export function mergeWeeklyDisplayPreferences(previous: WorkspaceData, next: WorkspaceData): WorkspaceData {
  if (!next.weeklyPreferences) return next;
  const saved = previous.weeklyPreferences;
  const preferences = next.weeklyPreferences;
  const remember = preferences.rememberLastView ?? saved?.rememberLastView ?? true;
  return { ...next, weeklyPreferences: { ...preferences,
    showCompletedDeadlines: preferences.showCompletedDeadlines ?? saved?.showCompletedDeadlines ?? true,
    rememberLastView: remember,
    rememberFlippedDays: remember && (preferences.rememberFlippedDays ?? saved?.rememberFlippedDays ?? false),
  } };
}

export function upgradeWeekly(data: WorkspaceData): WorkspaceData {
  const upgraded = upgradeWorkspace(data);
  return {
    boards: upgraded.boards, subjects: upgraded.subjects, tasks: upgraded.tasks,
    boardTypes: upgraded.boardTypes, typeLists: upgraded.typeLists,
    ...(upgraded.notificationPreferences === undefined ? {} : { notificationPreferences: upgraded.notificationPreferences }),
    schemaVersion: (upgraded.schemaVersion ?? 1) >= 5 ? 5 : upgraded.schemaVersion === 4 ? 4 : 3,
    weeklyItems: upgraded.weeklyItems ?? [],
    weeklyPlacements: upgraded.weeklyPlacements ?? [],
    weeklyPreferences: upgraded.weeklyPreferences ?? { ...defaultWeeklyPreferences },
  };
}

/** Schema-3 accounts retain legacy read views. Individual completion requires
 * an updated client so mixed daily states are never flattened into shared state. */
export function workspaceForClient(data: Workspace, capability: string | string[] | undefined): Workspace {
  if (capability === '5' && (data.schemaVersion ?? 1) >= 3) {
    return { ...upgradeOptionalPriority(data), revision: data.revision };
  }
  if (data.schemaVersion === 5) {
    throw new ApiError(409, 'client_upgrade_required', 'Update microplanner to use optional planned-item priority.');
  }
  if (capability === '4' && (data.schemaVersion ?? 1) >= 3) {
    return { ...upgradeDailyCompletion(data), revision: data.revision };
  }
  if (data.schemaVersion === 4) {
    throw new ApiError(409, 'client_upgrade_required', 'Update microplanner to use individual planned-day completion.');
  }
  if (capability === '3' || data.schemaVersion !== 3) return data;
  const { weeklyItems, weeklyPlacements, weeklyPreferences, ...known } = data;
  return { ...known, schemaVersion: 2 };
}

/** Materialize each legacy visible state once; explicit daily states always win. */
export function upgradeDailyCompletion(data: WorkspaceData): WorkspaceData {
  const weekly = upgradeWeekly(data);
  const tasks = new Map(weekly.tasks.map(task => [task.id, task.isCompleted]));
  const items = new Map((weekly.weeklyItems ?? []).map(item =>
    [item.id, tasks.get(item.taskId ?? '') ?? item.isCompleted]));
  const { reopenLinkedItems: _retired, ...preferences }: NonNullable<WorkspaceData['weeklyPreferences']> =
    weekly.weeklyPreferences ?? defaultWeeklyPreferences;
  const complete = preferences.completeLinkedItems ?? true;
  return {
    ...weekly, schemaVersion: weekly.schemaVersion === 5 ? 5 : 4,
    weeklyPlacements: (weekly.weeklyPlacements ?? []).map(placement => ({
      ...placement, isCompleted: placement.isCompleted ?? items.get(placement.itemId) ?? false,
    })),
    weeklyPreferences: { ...preferences, completeLinkedItems: complete },
  };
}

/** Preserve every existing explicit priority; only new independent items use null. */
export function upgradeOptionalPriority(data: WorkspaceData): WorkspaceData {
  return { ...upgradeDailyCompletion(data), schemaVersion: 5 };
}

/** Runs in the workspace transaction; refresh and unrelated edits never propagate. */
export function propagateTaskCompletion(previous: WorkspaceData, next: WorkspaceData, includeCreated = true): WorkspaceData {
  if ((next.schemaVersion ?? 1) < 4) return next;
  next = upgradeDailyCompletion(next);
  const before = upgradeDailyCompletion(previous);
  const old = new Map(previous.tasks.map(task => [task.id, task.isCompleted]));
  const preferences = next.weeklyPreferences!;
  const changed = new Map(next.tasks.filter(task =>
    (old.has(task.id) ? old.get(task.id) !== task.isCompleted : includeCreated && task.isCompleted) &&
    task.isCompleted && preferences.completeLinkedItems)
    .map(task => [task.id, task.isCompleted]));
  const reopened = new Set(next.tasks.filter(task => old.get(task.id) === true && !task.isCompleted).map(task => task.id));
  const previousPlacements = new Map(before.weeklyPlacements!.map(placement => [placement.id, placement]));
  const content = new Map(next.weeklyItems!.map(item => [item.id, item.taskId]));
  const items = new Map((next.weeklyItems ?? [])
    .filter(item => changed.has(item.taskId ?? ''))
    .map(item => [item.id, changed.get(item.taskId!)!]));
  return { ...next, weeklyPlacements: next.weeklyPlacements!.map(placement => {
    const saved = previousPlacements.get(placement.id);
    // Older clients may still submit their locally derived reopening. Preserve
    // recorded daily work in the same transaction as the canonical task edit.
    if (reopened.has(content.get(placement.itemId) ?? '') && saved?.itemId === placement.itemId) {
      return { ...placement, isCompleted: saved.isCompleted! };
    }
    return items.has(placement.itemId) ? { ...placement, isCompleted: items.get(placement.itemId)! } : placement;
  }) };
}
