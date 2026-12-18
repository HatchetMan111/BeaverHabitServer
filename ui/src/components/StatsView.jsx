import { BarChart3, CheckCircle2, Flame, Star, Target, TrendingUp } from 'lucide-react'
import {
  addDays,
  completionRate,
  countDoneInRange,
  doneSet,
  isArchived,
  isDailyHabit,
  lastNDays,
  periodLabel,
  periodProgress,
  sortByOrder,
  streakInfo,
  todayISO,
} from '../dates.js'
import { DayBars, EmptyState, Heatmap, StatCard } from './ui.jsx'

export default function StatsView({ habits, order, actions, onOpenDetail, onOpenCreate }) {
  const today = todayISO()
  const active = sortByOrder(
    habits.filter((h) => !isArchived(h)),
    order,
  )
  const archivedCount = habits.filter(isArchived).length
  const days30 = lastNDays(30, today)
  const counts30 = days30.map((day) => active.reduce((n, h) => n + (doneSet(h).has(day) ? 1 : 0), 0))
  const dailyActive = active.filter(isDailyHabit)

  const totalDone = active.reduce((n, h) => n + streakInfo(h, today).total, 0)
  const bestOverall = active.length ? Math.max(...active.map((h) => streakInfo(h, today).best)) : 0
  const rate30 = dailyActive.length
    ? Math.round(dailyActive.reduce((sum, h) => sum + completionRate(h, 30, today), 0) / dailyActive.length)
    : null

  const heatValue = (iso) => active.reduce((n, h) => n + (doneSet(h).has(iso) ? 1 : 0), 0)
  const heatLabel = (iso) => {
    const v = heatValue(iso)
    const dt = new Date(`${iso}T12:00:00`)
    return `${dt.toLocaleDateString('de-DE', { weekday: 'short', day: 'numeric', month: 'short' })}: ${v} von ${active.length} erledigt`
  }

  return (
    <div className="view">
      <div className="view-head">
        <div>
          <p className="eyebrow">Auswertung</p>
          <h1>Statistik</h1>
          <p className="sub">Trends, Serien und Muster – ganz ohne Cloud-Analytics.</p>
        </div>
      </div>

      {active.length === 0 ? (
        <EmptyState
          icon={<span className="empty-beaver">📊</span>}
          title="Noch keine Daten"
          text="Lege Gewohnheiten an und hake sie ab – dann füllt sich hier deine Statistik."
          action={
            <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
              Gewohnheit anlegen
            </button>
          }
        />
      ) : (
        <>
          <div className="kpi-grid">
            <StatCard
              label="Aktive Gewohnheiten"
              value={active.length}
              sub={archivedCount ? `${archivedCount} archiviert` : 'alle aktiv'}
              icon={Target}
            />
            <StatCard
              label="Erledigungen gesamt"
              value={totalDone}
              sub="über alle aktiven Gewohnheiten"
              icon={CheckCircle2}
            />
            <StatCard
              label="Längste Serie"
              value={`${bestOverall} ${bestOverall === 1 ? 'Tag' : 'Tage'}`}
              sub="beste Serie einer Gewohnheit"
              icon={Flame}
            />
            <StatCard
              label="30-Tage-Quote"
              value={rate30 === null ? '–' : `${rate30}%`}
              sub={rate30 === null ? 'nur für tägliche Gewohnheiten' : 'tägliche Gewohnheiten'}
              icon={TrendingUp}
            />
          </div>

          <div className="stats-grid">
            <section className="card chart-card">
              <div className="card-head">
                <div>
                  <h3>Aktivität</h3>
                  <p>Erledigte Gewohnheiten pro Tag – letzte 30 Tage</p>
                </div>
                <BarChart3 size={19} className="card-head-icon" />
              </div>
              <DayBars days={days30} counts={counts30} today={today} />
            </section>

            <section className="card chart-card">
              <div className="card-head">
                <div>
                  <h3>Heatmap</h3>
                  <p>Konstanz über die letzten 26 Wochen</p>
                </div>
              </div>
              <Heatmap
                weeks={26}
                today={today}
                valueFor={heatValue}
                max={active.length}
                labelFor={heatLabel}
                cellSize={15}
              />
              <div className="heat-legend">
                <span>weniger</span>
                <span className="heat-cell heat-0" />
                <span className="heat-cell heat-1" />
                <span className="heat-cell heat-2" />
                <span className="heat-cell heat-3" />
                <span className="heat-cell heat-4" />
                <span>mehr</span>
              </div>
            </section>
          </div>

          <section className="stats-habits">
            <h2 className="section-title">Gewohnheiten im Detail</h2>
            <div className="habit-stat-list">
              {active.map((habit) => {
                const info = streakInfo(habit, today)
                const pp = periodProgress(habit, today)
                const rate = completionRate(habit, 30, today)
                const done30 = countDoneInRange(habit, addDays(today, -29), today)
                const daily = isDailyHabit(habit)
                return (
                  <button
                    type="button"
                    className="habit-stat card"
                    key={habit.id}
                    onClick={() => onOpenDetail(habit.id)}
                  >
                    <div className="hs-head">
                      <span className="hs-name">
                        {habit.name}
                        {habit.star ? (
                          <Star size={14} className="star-icon" fill="currentColor" />
                        ) : null}
                      </span>
                      <span className="pill pill-soft">{periodLabel(habit.period)}</span>
                    </div>
                    <div className="hs-metrics">
                      {pp ? (
                        <span className={`pill ${pp.done ? 'pill-good' : ''}`}>
                          {pp.count}/{pp.target} aktuell
                        </span>
                      ) : (
                        <span className="pill">
                          <Flame size={13} /> {info.current} {info.current === 1 ? 'Tag' : 'Tage'} Serie
                        </span>
                      )}
                      <span className="pill">Beste: {info.best}</span>
                      <span className="pill">{done30} in 30 Tagen</span>
                    </div>
                    {daily ? (
                      <div className="rate-row">
                        <div className="rate-track">
                          <div className="rate-fill" style={{ width: `${rate}%` }} />
                        </div>
                        <span className="rate-num">{rate}%</span>
                      </div>
                    ) : (
                      <div className="rate-note">Häufigkeitsziel – Fortschritt siehe oben</div>
                    )}
                  </button>
                )
              })}
            </div>
          </section>
        </>
      )}
    </div>
  )
}
