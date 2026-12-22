/** Pure text normalization shared by domain and host adapters. No I/O, secrets or host state. */

/**
 * @param {unknown} value
 * @param {number} limit
 * @returns {string}
 */
export function truncateText(value, limit) {
  const text = typeof value === 'string' ? value : String(value ?? '')
  if (text.length <= limit) return text
  return `${text.slice(0, Math.max(0, limit - 1))}…`
}
