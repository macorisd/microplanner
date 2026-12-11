import { z } from 'zod';
import type { Workspace, WorkspaceData } from './domain.js';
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
  priorityIndex: z.number().int().min(0).max(2), isCompleted: z.boolean(),
  textColor: z.number().int().min(0xff000000).max(0xffffffff).nullable(),
}).strict();
export const weeklyPlacementSchema = z.object({
  id, itemId: id, date: plannedDate, position: z.number().int().min(0).max(Number.MAX_SAFE_INTEGER),
}).strict();
export const weeklyPreferencesSchema = z.object({
  firstWeekday: z.number().int().min(1).max(7),
  highlightDays: z.array(z.number().int().min(1).max(7)).max(7)
    .refine(days => new Set(days).size === days.length),
  showCompleted: z.boolean(), showWeekNumbers: z.boolean(),
  defaultPriorityIndex: z.number().int().min(0).max(2), openLastWeek: z.boolean(),
}).strict();
export const defaultWeeklyPreferences = {
  firstWeekday: 1, highlightDays: [6, 7], showCompleted: true,
  showWeekNumbers: false, defaultPriorityIndex: 1, openLastWeek: false,
};

export function upgradeWeekly(data: WorkspaceData): WorkspaceData {
  const upgraded = upgradeWorkspace(data);
  return {
    boards: upgraded.boards, subjects: upgraded.subjects, tasks: upgraded.tasks,
    boardTypes: upgraded.boardTypes, typeLists: upgraded.typeLists,
    ...(upgraded.notificationPreferences === undefined ? {} : { notificationPreferences: upgraded.notificationPreferences }),
    schemaVersion: 3,
    weeklyItems: upgraded.weeklyItems ?? [],
    weeklyPlacements: upgraded.weeklyPlacements ?? [],
    weeklyPreferences: upgraded.weeklyPreferences ?? { ...defaultWeeklyPreferences },
  };
}

/** Old clients can read their known task/customization format, but cannot save
 * a downgraded full snapshot after the account has enabled weekly planning. */
export function workspaceForClient(data: Workspace, acceptsWeekly: boolean): Workspace {
  if (acceptsWeekly || data.schemaVersion !== 3) return data;
  const { weeklyItems, weeklyPlacements, weeklyPreferences, ...known } = data;
  return { ...known, schemaVersion: 2 };
}
