/** Last known state, so the app opens with data even without network. */

import { toast } from './toast'

const PREFIX = 'cache-v1:'

export function readCache<T>(key: string): T | null {
  try {
    const raw = localStorage.getItem(PREFIX + key)
    return raw ? (JSON.parse(raw) as T) : null
  } catch {
    return null
  }
}

let warned = false

export function writeCache(key: string, value: unknown) {
  try {
    localStorage.setItem(PREFIX + key, JSON.stringify(value))
  } catch (err) {
    // Silent, a full storage would leave an outdated copy for offline use.
    if (!warned && err instanceof DOMException && err.name === 'QuotaExceededError') {
      warned = true
      toast('Storage full: the offline copy is incomplete', { duration: 6000 })
    }
  }
}

export function removeCache(key: string) {
  try {
    localStorage.removeItem(PREFIX + key)
  } catch {
    /* storage unavailable */
  }
}

export function clearCache() {
  try {
    Object.keys(localStorage)
      .filter((k) => k.startsWith(PREFIX))
      .forEach((k) => localStorage.removeItem(k))
  } catch {
    /* storage unavailable */
  }
}
