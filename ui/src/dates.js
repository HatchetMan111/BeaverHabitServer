// Datums-, Serien- und Häufigkeits-Helfer für die ModernUI (lokal, ohne Bibliothek).

const WEEKDAYS_SHORT = ['So', 'Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa']
const WEEKDAYS_LONG = ['Sonntag', 'Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag']
const MONTHS_SHORT = ['Jan', 'Feb', 'Mär', 'Apr', 'Mai', 'Jun', 'Jul', 'Aug', 'Sep', 'Okt', 'Nov', 'Dez']

export function toISO(d) {
  const y = d.getFullYear()
  const m = String(d.getMonth() + 1).padStart(2, '0')
  const day = String(d.getDate()).padStart(2, '0')
  return `${y}-${m}-${day}`
}

export function fromISO(iso) {
  const [y, m, d] = String(iso).split('-').map(Number)
  return new Date(y, m - 1, d, 12, 0, 0)
}

export function todayISO() {
  return toISO(new Date())
}

export function addDays(iso, delta) {
  const dt = fromISO(iso)
  dt.setDate(dt.getDate() + delta)
  return toISO(dt)
}

export function diffDays(a, b) {
  return Math.round((fromISO(a).getTime() - fromISO(b).getTime()) / 86400000)
}

export function weekdayShort(iso) {
  return WEEKDAYS_SHORT[fromISO(iso).getDay()]
}

export function weekdayLong(iso) {
  return WEEKDAYS_LONG[fromISO(iso).getDay()]
}

export function dayNum(iso) {
  return fromISO(iso).getDate()
}

export function monthShort(iso) {
  return MONTHS_SHORT[fromISO(iso).getMonth()]
}

export function dateLongDE(iso) {
  const dt = fromISO(iso)
  const weekday = WEEKDAYS_LONG[dt.getDay()]
  const month = new Intl.DateTimeFormat('de-DE', { month: 'long' }).format(dt)
  return `${weekday}, ${dt.getDate()}. ${month} ${dt.getFullYear()}`
}

export function greeting(now = new Date()) {
  const h = now.getHours()
  if (h < 5) return 'Gute Nacht'
  if (h < 11) return 'Guten Morgen'
  if (h < 18) return 'Guten Tag'
  return 'Guten Abend'
}

export function lastNDays(n, end = todayISO()) {
  const out = []
  for (let i = n - 1; i >= 0; i--) out.push(addDays(end, -i))
  return out
}

export function weekStart(iso) {
  const dow = (fromISO(iso).getDay() + 6) % 7 // Montag = 0
  return addDays(iso, -dow)
}

export function weekDays(iso) {
  const start = weekStart(iso)
  return Array.from({ length: 7 }, (_, i) => addDays(start, i))
}

// ── Habit-Helfer ───────────────────────────────────────────────────────────

export function normalizeHabit(raw) {
  const h = raw || {}
  return {
    id: String(h.id ?? ''),
    name: String(h.name ?? ''),
    tags: Array.isArray(h.tags) ? h.tags : [],
    star: !!h.star,
    status: h.status || 'active',
    period: h.period || null,
    records: Array.isArray(h.records) ? h.records : [],
  }
}

export function isDailyHabit(habit) {
  const p = habit?.period
  if (!p) return true
  return p.period_type === 'D' && Number(p.period_count) === 1 && Number(p.target_count) === 1
}

export function doneSet(habit) {
  const set = new Set()
  for (const r of habit?.records || []) {
    if (r && r.done && r.day) set.add(r.day)
  }
  return set
}

export function recordMap(habit) {
  const map = new Map()
  for (const r of habit?.records || []) {
    if (r && r.day) map.set(r.day, r)
  }
  return map
}

/** Aktuelle Serie (Tage in Folge) + längste Serie + Gesamtzahl erledigter Tage. */
export function streakInfo(habit, today = todayISO()) {
  const done = doneSet(habit)
  const days = [...done].filter((d) => d <= today).sort()

  let current = 0
  let cursor = done.has(today) ? today : addDays(today, -1)
  // Ein heute noch nicht erledigter Tag bricht die Serie nicht ab – sie läuft bis gestern.
  while (done.has(cursor) && cursor <= today) {
    current++
    cursor = addDays(cursor, -1)
  }

  let best = 0
  let run = 0
  let prev = null
  for (const day of days) {
    if (prev && addDays(prev, 1) === day) run++
    else run = 1
    if (run > best) best = run
    prev = day
  }

  return { current, best, total: days.length }
}

/** Anzahl erledigter Tage im Zeitraum [start, end] (inklusive). */
export function countDoneInRange(habit, start, end) {
  let n = 0
  for (const day of doneSet(habit)) {
    if (day >= start && day <= end) n++
  }
  return n
}

/** Erledigungsquote der letzten `days` Tage in Prozent (0–100). */
export function completionRate(habit, days = 30, today = todayISO()) {
  const start = addDays(today, -(days - 1))
  return Math.min(100, Math.round((countDoneInRange(habit, start, today) / days) * 100))
}

const UNIT_WORD = {
  D: ['Tag', 'Tage'],
  W: ['Woche', 'Wochen'],
  M: ['Monat', 'Monate'],
  Y: ['Jahr', 'Jahre'],
}

export function periodLabel(period) {
  if (!period) return 'Täglich'
  const { period_type: type, period_count: count, target_count: target } = period
  if (type === 'D' && Number(count) === 1 && Number(target) === 1) return 'Täglich'
  if (Number(count) === 1) {
    if (type === 'D') return `${target}× pro Tag`
    if (type === 'W') return `${target}× pro Woche`
    if (type === 'M') return `${target}× pro Monat`
    return `${target}× pro Jahr`
  }
  const [one, many] = UNIT_WORD[type] || UNIT_WORD.W
  return `${target}× alle ${count} ${Number(count) === 1 ? one : many}`
}

/** Fortschritt im laufenden Zeitfenster für Häufigkeits-Habits (z. B. 3× pro Woche). */
export function periodProgress(habit, today = todayISO()) {
  const p = habit?.period
  if (!p || isDailyHabit(habit)) return null
  const dt = fromISO(today)
  let start
  let end
  if (p.period_type === 'W') {
    const dow = (dt.getDay() + 6) % 7
    start = addDays(today, -dow)
    end = addDays(start, 7 * Number(p.period_count) - 1)
  } else if (p.period_type === 'M') {
    start = toISO(new Date(dt.getFullYear(), dt.getMonth(), 1))
    end = toISO(new Date(dt.getFullYear(), dt.getMonth() + Number(p.period_count), 0))
  } else if (p.period_type === 'Y') {
    start = `${dt.getFullYear()}-01-01`
    end = `${dt.getFullYear() + Number(p.period_count) - 1}-12-31`
  } else {
    start = addDays(today, -(Number(p.period_count) - 1))
    end = today
  }
  const upto = end > today ? today : end
  const count = countDoneInRange(habit, start, upto)
  return {
    count,
    target: Number(p.target_count),
    start,
    end,
    done: count >= Number(p.target_count),
  }
}

/** Aktive/archivierte Habits in der gespeicherten Reihenfolge. */
export function sortByOrder(habits, order) {
  const index = new Map((order || []).map((id, i) => [String(id), i]))
  return [...habits].sort((a, b) => {
    const ia = index.has(a.id) ? index.get(a.id) : Number.MAX_SAFE_INTEGER
    const ib = index.has(b.id) ? index.get(b.id) : Number.MAX_SAFE_INTEGER
    if (ia !== ib) return ia - ib
    return a.name.localeCompare(b.name, 'de')
  })
}

export function statusOf(habit) {
  return habit.status || 'active'
}

export function isArchived(habit) {
  return statusOf(habit) === 'archive'
}
