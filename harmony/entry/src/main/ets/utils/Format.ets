/** Pure display formatting shared by presentation code. No state, I/O or kit dependencies. */

export function padTwo(value: number): string {
  return value < 10 ? '0' + value.toString() : value.toString();
}

export function formatClock(timestamp: number): string {
  if (timestamp <= 0) return '--:--';
  const date = new Date(timestamp);
  return padTwo(date.getHours()) + ':' + padTwo(date.getMinutes()) + ':' + padTwo(date.getSeconds());
}

export function formatHistoryTime(timestamp: number): string {
  if (timestamp <= 0) return '';
  const date = new Date(timestamp);
  return padTwo(date.getMonth() + 1) + '-' + padTwo(date.getDate()) + ' ' +
    padTwo(date.getHours()) + ':' + padTwo(date.getMinutes());
}

export function formatFileSize(bytes: number): string {
  if (bytes < 0) return '';
  if (bytes < 1024) return bytes.toString() + ' B';
  if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + ' KB';
  return (bytes / 1024 / 1024).toFixed(1) + ' MB';
}

export function shortId(id: string): string {
  if (id.length <= 16) return id;
  return id.substring(0, 8) + '…' + id.substring(id.length - 4);
}

/** Matches DSH StatsPills.formatTokensPerSecond. */
export function formatTokenVelocity(tps: number): string {
  const value = Math.max(0, tps);
  return value >= 10 ? Math.round(value).toString() : (Math.round(value * 10) / 10).toString();
}

/** Matches DSH formatTokens: raw <1000, K below a million, M above; >=100 is integer. */
export function formatCompactTokenCount(value: number): string {
  if (value < 1000) return Math.round(value).toString();
  if (value < 1000000) {
    const scaled = value / 1000;
    return (scaled >= 100 ? Math.round(scaled) : Math.round(scaled * 10) / 10).toString() + 'K';
  }
  const scaled = value / 1000000;
  return (scaled >= 100 ? Math.round(scaled) : Math.round(scaled * 10) / 10).toString() + 'M';
}

export function formatAlertThreshold(value: number): string {
  const text = value.toFixed(2);
  if (text.endsWith('.00')) return text.substring(0, text.length - 3);
  if (text.endsWith('0')) return text.substring(0, text.length - 1);
  return text;
}

export function formatProgressDuration(baseMs: number, receivedAt: number, now: number,
  available: boolean, running: boolean): string {
  let elapsed = available ? baseMs : 0;
  if (available && running) elapsed += Math.max(0, now - receivedAt);
  const totalSeconds = Math.floor(elapsed / 1000);
  const minutes = Math.floor(totalSeconds / 60);
  const seconds = totalSeconds % 60;
  if (minutes > 0) return minutes.toString() + '分' + (seconds < 10 ? '0' : '') + seconds.toString() + '秒';
  return seconds.toString() + '秒';
}
