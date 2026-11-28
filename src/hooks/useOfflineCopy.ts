import { useEffect } from 'react'
import { hasSession, supabase } from '../lib/supabase'
import { mfaPending } from '../lib/mfa'
import { writeCache } from '../lib/cache'
import { overlay } from '../lib/outbox'
import type { Issue, Note } from '../lib/types'
import { fetchProjects } from './useProjects'
import { ISSUE_COLUMNS } from './useIssues'
import { NOTE_COLUMNS } from './useNotes'

/** PostgREST answers at most this many rows per request (Supabase's default max_rows). */
const PAGE = 1000
/** A refresh downloads every issue and note: not more often than this when the app comes back. */
const MIN_INTERVAL_MS = 2 * 60_000
/** While the app stays open, realtime keeps the open page current, but not the cache of the others. */
const PERIOD_MS = 10 * 60_000

async function fetchAll<T>(table: 'issues' | 'notes', columns: string): Promise<T[] | null> {
  const rows: T[] = []
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await supabase.from(table).select(columns).order('id').range(from, from + PAGE - 1)
    if (error) return null
    rows.push(...(data as T[]))
    if (data.length < PAGE) return rows
  }
}

/** Writes the cache of every page from the server, as if each had just been opened. False when offline. */
async function refresh() {
  // While a code is due the policies answer with empty lists, which would wipe the cache.
  if (mfaPending() || !(await hasSession())) return false
  const [projects, issues, notes] = await Promise.all([
    fetchProjects(),
    fetchAll<Issue>('issues', ISSUE_COLUMNS),
    fetchAll<Note>('notes', NOTE_COLUMNS),
  ])
  if (projects) writeCache('projects', overlay('projects', projects))
  if (issues) {
    writeCache('issues:all', overlay('issues', issues))
    const ids = new Set([...(projects ?? []).map((p) => p.id), ...issues.map((x) => x.project_id)])
    for (const id of ids) {
      const own = issues.filter((x) => x.project_id === id)
      writeCache(`issues:${id}`, overlay('issues', own, (r) => r.project_id === id))
    }
  }
  if (notes) writeCache('notes', overlay('notes', notes))
  return Boolean(projects && issues && notes)
}

/**
 * Keeps a local copy of all projects, issues and notes while the network is there, so that the app opens offline
 * (after a reboot too) on the last state seen online, including pages never opened on this device.
 */
export function useOfflineCopy(enabled: boolean) {
  useEffect(() => {
    if (!enabled) return
    // Installed app: ask the browser not to evict its storage (cache, session, outbox) when space runs low.
    if (matchMedia('(display-mode: standalone)').matches) navigator.storage?.persist?.().catch(() => {})

    let last = 0
    let running = false
    const run = async (force = false) => {
      if (running || document.visibilityState !== 'visible') return
      if (!force && Date.now() - last < MIN_INTERVAL_MS) return
      running = true
      try {
        if (await refresh()) last = Date.now()
      } finally {
        running = false
      }
    }
    const onVisible = () => void run()
    const onOnline = () => void run(true)

    void run(true)
    const timer = setInterval(() => void run(true), PERIOD_MS)
    document.addEventListener('visibilitychange', onVisible)
    addEventListener('online', onOnline)
    return () => {
      clearInterval(timer)
      document.removeEventListener('visibilitychange', onVisible)
      removeEventListener('online', onOnline)
    }
  }, [enabled])
}
