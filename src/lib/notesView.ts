import { NOTE_KINDS, type NoteKind } from './types'

const VIEW_KEY = 'notes-view'

/** Type of notes shown, kept on this device. */
export function storedNotesView(): NoteKind {
  try {
    const stored = localStorage.getItem(VIEW_KEY)
    return NOTE_KINDS.find((k) => k.id === stored)?.id ?? 'pro'
  } catch {
    return 'pro'
  }
}

export function storeNotesView(kind: NoteKind) {
  try {
    localStorage.setItem(VIEW_KEY, kind)
  } catch {
    /* storage unavailable: the choice lasts until the page closes */
  }
}
