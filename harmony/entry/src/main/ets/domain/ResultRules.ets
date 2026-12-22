/** Pure result/file presentation rules; interacts with no filesystem, picker, network or ArkUI state. */
import { DeliverableModel } from '../model/Models';
import { formatFileSize } from '../utils/Format';

export function presentedFiles(items: DeliverableModel[]): DeliverableModel[] {
  const result: DeliverableModel[] = [];
  for (const item of items) {
    if (item.source !== 'changed') result.push(item);
  }
  return result;
}

export function changedFiles(items: DeliverableModel[]): DeliverableModel[] {
  const result: DeliverableModel[] = [];
  for (const item of items) {
    if (item.source === 'changed') result.push(item);
  }
  return result;
}

export function visibleChangedFiles(items: DeliverableModel[], expanded: boolean): DeliverableModel[] {
  const changed = changedFiles(items);
  return expanded ? changed : changed.slice(0, 4);
}

export function sumAddedLines(items: DeliverableModel[]): number {
  let total = 0;
  for (const item of items) {
    if (item.source === 'changed' && item.added > 0) total += item.added;
  }
  return total;
}

export function sumDeletedLines(items: DeliverableModel[]): number {
  let total = 0;
  for (const item of items) {
    if (item.source === 'changed' && item.deleted > 0) total += item.deleted;
  }
  return total;
}

export function editedFilePath(item: DeliverableModel): string {
  if (item.displayPath.length > 0) return item.displayPath;
  const separator = item.description.indexOf(' · ');
  if (separator > 0) return item.description.substring(0, separator);
  return item.description.length > 0 ? item.description : item.name;
}

export function deliverableBadge(name: string): string {
  const dot = name.lastIndexOf('.');
  if (dot >= 0 && dot < name.length - 1) {
    const extension = name.substring(dot + 1).toUpperCase();
    return extension.length <= 5 ? extension : 'FILE';
  }
  return 'FILE';
}

export function deliverableMeta(item: DeliverableModel): string {
  const parts: string[] = [];
  if (item.size >= 0) parts.push(formatFileSize(item.size));
  if (item.source === 'changed') {
    parts.push(item.turn > 0 ? '第 ' + item.turn.toString() + ' 轮生成/修改' : '本轮生成/修改');
  } else if (item.turn > 0) {
    parts.push('第 ' + item.turn.toString() + ' 轮交付');
  }
  return parts.join(' · ');
}

export function deliverableActionLabel(item: DeliverableModel, downloadingId: string, savedIds: string[]): string {
  if (downloadingId === item.id) return '保存中…';
  return savedIds.includes(item.id) ? '已保存' : '下载';
}
