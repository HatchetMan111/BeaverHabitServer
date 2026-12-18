import { Check, Flame, MessageSquare, Plus, Star } from 'lucide-react'
import {
  addDays,
  dateLongDE,
  dayNum,
  doneSet,
  greeting,
  isArchived,
  isDailyHabit,
  lastNDays,
  periodLabel,
  periodProgress,
  recordMap,
  sortByOrder,
  streakInfo,
  todayISO,
  weekdayShort,
  weekDays,
} from '../dates.js'
import { EmptyState, ProgressRing } from './ui.jsx'

function periodWindowText(type) {
  switch (type) {
    case 'W':
      return 'diese Woche'
    case 'M':
      return 'diesen Monat'
    case 'Y':
      return 'dieses Jahr'
    default:
      return 'aktuell'
  }
}

function TodayHabit({ habit, today, actions, onOpenDetail }) {
  const done = doneSet(habit).has(today)
  const records = recordMap(habit)
  const todayRecord = records.get(today)
  const info = streakInfo(habit, today)
  const pp = periodProgress(habit, today)
  const daily = isDailyHabit(habit)
  const days = weekDays(today)
  const doneDays = doneSet(habit)

  return (
    <div className={`today-row card ${done ? 'is-done' : ''}`}>
      <button
        type="button"
        className={`check-btn ${done ? 'checked' : ''}`}
        onClick={() => actions.toggleTick(habit.id, today)}
        aria-pressed={done}
        aria-label={done ? `${habit.name} für heute wieder öffnen` : `${habit.name} für heute erledigen`}
      >
        {done ? <Check size={22} strokeWidth={3.2} /> : null}
      </button>

      <button type="button" className="today-main" onClick={() => onOpenDetail(habit.id)}>
        <span className="today-name">
          {habit.name}
          {habit.star ? <Star size={15} className="star-icon" fill="currentColor" /> : null}
          {todayRecord && todayRecord.text ? (
            <span className="note-flag" title="Notiz vorhanden">
              <MessageSquare size={13} />
            </span>
          ) : null}
        </span>
        <span className="today-meta">
          {habit.tags.map((tag) => (
            <span className="chip" key={tag}>
              {tag}
            </span>
          ))}
          {pp ? (
            <span className={`pill ${pp.done ? 'pill-good' : ''}`} title={periodLabel(habit.period)}>
              {pp.count}/{pp.target} {periodWindowText(habit.period.period_type)}
            </span>
          ) : (
            <span className="pill">
              <Flame size={13} /> {info.current} {info.current === 1 ? 'Tag' : 'Tage'} Serie
            </span>
          )}
          {!daily ? <span className="pill pill-soft">{periodLabel(habit.period)}</span> : null}
        </span>
      </button>

      <div className="today-week" aria-hidden="true">
        {days.map((day) => {
          const hit = doneDays.has(day)
          return (
            <span
              key={day}
              className={`week-dot ${hit ? 'hit' : ''} ${day === today ? 'is-today' : ''} ${day > today ? 'is-future' : ''}`}
              title={`${weekdayShort(day)} ${dayNum(day)}.`}
            />
          )
        })}
      </div>
    </div>
  )
}

export default function TodayView({ habits, order, actions, loading, onOpenDetail, onOpenCreate }) {
  const today = todayISO()
  const active = sortByOrder(
    habits.filter((h) => !isArchived(h)),
    order,
  )
  const doneCount = active.filter((h) => doneSet(h).has(today)).length
  const pct = active.length ? Math.round((doneCount / active.length) * 100) : 0
  const last7 = lastNDays(7, today)
  const weekCounts = last7.map((day) => active.filter((h) => doneSet(h).has(day)).length)

  const heroTitle =
    active.length === 0
      ? 'Noch keine Gewohnheiten'
      : doneCount === active.length
        ? 'Alles erledigt für heute'
        : `${active.length - doneCount} ${active.length - doneCount === 1 ? 'Gewohnheit' : 'Gewohnheiten'} offen für heute`
  const heroText =
    active.length === 0
      ? 'Lege deine erste Gewohnheit an – klein, konkret und täglich machbar.'
      : doneCount === active.length
        ? 'Stark! Du hast dir den Feierabend verdient.'
        : 'Kleine Schritte zählen. Ein Tipp auf den Kreis genügt.'

  return (
    <div className="view">
      <div className="view-head">
        <div>
          <p className="eyebrow">{greeting()}</p>
          <h1>Heute</h1>
          <p className="sub">{dateLongDE(today)}</p>
        </div>
        <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
          <Plus size={18} /> Neue Gewohnheit
        </button>
      </div>

      {loading && habits.length === 0 ? (
        <div className="card loading-card">Gewohnheiten werden geladen …</div>
      ) : active.length === 0 ? (
        <EmptyState
          icon={<span className="empty-beaver">🦫</span>}
          title="Der erste Schritt zählt"
          text="Noch gibt es keine aktiven Gewohnheiten. Starte mit etwas Kleinem – z. B. „Wasser trinken“, „10 Minuten lesen“ oder „20 Liegestütze“."
          action={
            <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
              <Plus size={18} /> Erste Gewohnheit anlegen
            </button>
          }
        />
      ) : (
        <>
          <section className="hero card">
            <ProgressRing value={pct} size={132} stroke={11}>
              <strong>{doneCount}</strong>
              <span>von {active.length}</span>
            </ProgressRing>

            <div className="hero-copy">
              <h2>{heroTitle}</h2>
              <p>{heroText}</p>
              <div className="hero-week" aria-label="Erledigungen der letzten 7 Tage">
                {last7.map((day, i) => {
                  const count = weekCounts[i]
                  const h = active.length ? Math.round((count / active.length) * 100) : 0
                  const isToday = day === today
                  return (
                    <div className="hw-col" key={day}>
                      <div className="hw-track">
                        <div
                          className={`hw-fill ${isToday ? 'is-today' : ''} ${count === 0 ? 'is-zero' : ''}`}
                          style={{ height: count === 0 ? 3 : `${Math.max(12, h)}%` }}
                        />
                      </div>
                      <span className={`hw-label ${isToday ? 'is-today' : ''}`}>
                        {weekdayShort(day)} {dayNum(day)}.
                      </span>
                    </div>
                  )
                })}
              </div>
            </div>
          </section>

          <section className="today-list" aria-label="Gewohnheiten für heute">
            {active.map((habit) => (
              <TodayHabit
                key={habit.id}
                habit={habit}
                today={today}
                actions={actions}
                onOpenDetail={onOpenDetail}
              />
            ))}
          </section>

          <p className="view-hint">
            Tipp: Auf den Namen tippen öffnet Details, Heatmap und Notizen.
          </p>
        </>
      )}
    </div>
  )
}
