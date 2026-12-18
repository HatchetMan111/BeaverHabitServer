import { Check, Star } from 'lucide-react'
import {
  dayNum,
  doneSet,
  isArchived,
  lastNDays,
  monthShort,
  recordMap,
  sortByOrder,
  todayISO,
  weekdayShort,
} from '../dates.js'
import { EmptyState } from './ui.jsx'

const RANGES = [
  { days: 7, label: '7 Tage' },
  { days: 14, label: '14 Tage' },
  { days: 30, label: '30 Tage' },
]

export default function MatrixView({ habits, order, actions, onOpenDetail, onOpenCreate, range, setRange }) {
  const today = todayISO()
  const active = sortByOrder(
    habits.filter((h) => !isArchived(h)),
    order,
  )
  const days = lastNDays(range, today)

  return (
    <div className="view">
      <div className="view-head">
        <div>
          <p className="eyebrow">Tages-Grid</p>
          <h1>Verlauf</h1>
          <p className="sub">Erledigte Tage im Überblick – direkt antippbar.</p>
        </div>
        <div className="segmented" role="group" aria-label="Zeitraum">
          {RANGES.map((r) => (
            <button
              key={r.days}
              type="button"
              className={`seg-btn ${range === r.days ? 'is-active' : ''}`}
              onClick={() => setRange(r.days)}
            >
              {r.label}
            </button>
          ))}
        </div>
      </div>

      {active.length === 0 ? (
        <EmptyState
          icon={<span className="empty-beaver">🗓️</span>}
          title="Noch nichts zu zeigen"
          text="Sobald du Gewohnheiten anlegst, erscheint hier dein Tages-Grid."
          action={
            <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
              Gewohnheit anlegen
            </button>
          }
        />
      ) : (
        <div className="matrix-card card">
          <div className="matrix-scroll">
            <div className="matrix" style={{ '--cols': days.length }}>
              <div className="matrix-row matrix-headrow">
                <div className="matrix-name matrix-corner">Gewohnheit</div>
                {days.map((day) => {
                  const dt = day.slice(8, 10)
                  const isToday = day === today
                  const isFirstOfMonth = day.endsWith('-01')
                  return (
                    <div
                      key={day}
                      className={`matrix-dayhead ${isToday ? 'is-today' : ''}`}
                      title={`${weekdayShort(day)}, ${dayNum(day)}. ${monthShort(day)}`}
                    >
                      <span className="md-weekday">{weekdayShort(day)}</span>
                      <span className={`md-num ${isFirstOfMonth ? 'is-month' : ''}`}>{Number(dt)}</span>
                    </div>
                  )
                })}
              </div>

              {active.map((habit) => {
                const done = doneSet(habit)
                const records = recordMap(habit)
                return (
                  <div className="matrix-row" key={habit.id}>
                    <button
                      type="button"
                      className="matrix-name matrix-name-btn"
                      onClick={() => onOpenDetail(habit.id)}
                      title="Details öffnen"
                    >
                      <span className="mn-text">{habit.name}</span>
                      {habit.star ? <Star size={13} className="star-icon" fill="currentColor" /> : null}
                    </button>
                    {days.map((day) => {
                      const hit = done.has(day)
                      const rec = records.get(day)
                      const hasNote = !!(rec && rec.text && rec.text.trim())
                      const isToday = day === today
                      return (
                        <div key={day} className={`matrix-cell ${isToday ? 'is-today' : ''}`}>
                          <button
                            type="button"
                            className={`cell-btn ${hit ? 'checked' : ''} ${hasNote ? 'has-note' : ''}`}
                            onClick={() => actions.toggleTick(habit.id, day)}
                            aria-pressed={hit}
                            aria-label={`${habit.name} am ${dayNum(day)}. ${monthShort(day)} ${hit ? 'öffnen' : 'erledigen'}`}
                            title={hasNote ? `${hit ? 'Erledigt' : 'Offen'} · Notiz: ${rec.text}` : undefined}
                          >
                            {hit ? <Check size={14} strokeWidth={3.4} /> : null}
                          </button>
                        </div>
                      )
                    })}
                  </div>
                )
              })}
            </div>
          </div>
          <div className="matrix-legend">
            <span>
              <span className="legend-dot checked">
                <Check size={11} strokeWidth={3.4} />
              </span>{' '}
              erledigt
            </span>
            <span>
              <span className="legend-dot has-note" /> Notiz vorhanden
            </span>
            <span>
              <span className="legend-today" /> heute
            </span>
          </div>
        </div>
      )}
    </div>
  )
}
