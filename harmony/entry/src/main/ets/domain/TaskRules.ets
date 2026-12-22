/** Pure task-domain rules. UI colors, ArkUI controls and network services do not belong here. */
import { TaskModel } from '../model/Models';

export type TaskPhase = 'approval' | 'running' | 'failed' | 'stopped' | 'attention' | 'completed' | 'history' | 'paused' | 'ended';

export function resolveTaskPhase(task: TaskModel): TaskPhase {
  if (task.waitingApproval) return 'approval';
  if (task.running) return 'running';
  if (task.lastTurnKind === 'error') return 'failed';
  if (task.lastTurnKind === 'aborted' || task.lastTurnKind === 'interrupted' || task.lastTurnKind === 'forked') return 'stopped';
  if (task.lastTurnKind === 'blocked') return 'attention';
  if (task.lastTurnKind === 'completed' || task.lastTurnKind === 'max-tokens') return 'completed';
  if (task.counts.total > 0 && task.counts.completed === task.counts.total) return 'completed';
  if (task.todos.length === 0 && task.history.length > 0) return 'history';
  if (task.counts.total > 0 || task.lastTurnKind.length > 0) return 'paused';
  return 'ended';
}

export function matchesTaskFilter(task: TaskModel, filter: string): boolean {
  if (filter === 'all') return true;
  const phase = resolveTaskPhase(task);
  if (filter === 'active') return phase === 'running' || phase === 'approval';
  if (filter === 'completed') return phase === 'completed';
  if (filter === 'attention') return phase === 'approval' || phase === 'failed' || phase === 'stopped' || phase === 'attention';
  return true;
}

export function filterTasks(tasks: TaskModel[], filter: string): TaskModel[] {
  const result: TaskModel[] = [];
  for (const task of tasks) {
    if (matchesTaskFilter(task, filter)) result.push(task);
  }
  return result;
}

export function countTasks(tasks: TaskModel[], filter: string): number {
  let count = 0;
  for (const task of tasks) {
    if (matchesTaskFilter(task, filter)) count++;
  }
  return count;
}
