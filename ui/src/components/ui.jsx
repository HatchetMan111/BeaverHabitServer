import { useEffect } from 'react'
import { AlertCircle, CheckCircle2, Info, X } from 'lucide-react'
import { addDays, fromISO, monthShort, todayISO, toISO, weekStart } from '../dates.js'

export function Spinner({ size = 18 }) {
  return <span className="spinner" style={{ width: size, height: size }} aria-hidden="true" />
}

export function ToastStack({ toasts, onDismiss }) {
  if (!toasts.length) return null
  return (
    <div className="toast-stack" role="status" aria-live="polite">
      {toasts.map((t) => (
        <div key={t.id} className={`toast toast-${t.kind || 'info'}`}>
          {t.kind === 'error' ? (
            <AlertCircle size={17} />
          ) : t.kind === 'success' ? (
            <CheckCircle2 size={17} />
          ) : (
            <Info size={17} />
          )}
          <span>{t.message}</span>
          <button type="button" className="toast-close" onClick={() => onDismiss(t.id)} aria-label="Schließen">
            <X size={14} />
          </button>
        </div>
      ))}
    </div>
  )
}

export function Modal({ open, onClose, title, subtitle, children, footer, size = 'md' }) {
  useEffect(() => {
    if (!open) return undefined
    const onKey = (e) => {
      if (e.key === 'Escape') onClose?.()
    }
    document.addEventListener('keydown', onKey)
    const prev = document.body.style.overflow
    document.body.style.overflow = 'hidden'
    return () => {
      document.removeEventListener('keydown', onKey)
      document.body.style.overflow = prev
    }
  }, [open, onClose])

  if (!open) return null
  return (
    <div
      className="modal-overlay"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) onClose?.()
      }}
    >
      <div className={`modal modal-${size}`} role="dialog" aria-modal="true" aria-label={title}>
        <div className="modal-head">
          <div>
            <h2>{title}</h2>
            {subtitle ? <p className="modal-sub">{subtitle}</p> : null}
          </div>
          <button type="button" className="icon-btn" onClick={onClose} aria-label="Schließen">
            <X size={19} />
          </button>
        </div>
        <div className="modal-body">{children}</div>
        {footer ? <div className="modal-foot">{footer}</div> : null}
      </div>
    </div>
  )
}

export function ProgressRing({ value = 0, size = 124, stroke = 11, children }) {
  const radius = (size - stroke) / 2
  const circumference = 2 * Math.PI * radius
  const clamped = Math.max(0, Math.min(100, value))
  const offset = circumference - (clamped / 100) * circumference
  return (
    <div className="ring-wrap" style={{ width: size, height: size }}>
      <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="ring-svg">
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke="var(--ring-track)"
          strokeWidth={stroke}
        />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke="var(--accent)"
          strokeWidth={stroke}
          strokeLinecap="round"
          strokeDasharray={circumference}
          strokeDashoffset={offset}
          transform={`rotate(-90 ${size / 2} ${size / 2})`}
          className="ring-progress"
        />
      </svg>
      <div className="ring-label">{children}</div>
    </div>
  )
}

export function StatCard({ label, value, sub, icon: Icon }) {
  return (
    <div className="stat-card card">
      <div className="stat-card-top">
        <span className="stat-label">{label}</span>
        {Icon ? (
          <span className="stat-icon">
            <Icon size={17} />
          </span>
        ) : null}
      </div>
      <div className="stat-value">{value}</div>
      {sub ? <div className="stat-sub">{sub}</div> : null}
    </div>
  )
}

/**
 * GitHub-artige Heatmap: Spalten = Wochen (Montag oben), Zeilen = Wochentage.
 * valueFor(iso) liefert eine Zahl 0..max. Mit Monats- und Wochentags-Beschriftung.
 */
export function Heatmap({ weeks = 26, today = todayISO(), valueFor, max = 1, labelFor, cellSize = 13 }) {
  const end = today
  const start = weekStart(addDays(end, -(weeks - 1) * 7))
  const columns = []
  let cursor = start
  while (cursor <= end) {
    const col = []
    for (let i = 0; i < 7; i++) col.push(addDays(cursor, i))
    columns.push(col)
    cursor = addDays(cursor, 7)
  }

  const monthLabels = []
  let prevMonth = -1
  for (const col of columns) {
    const mid = fromISO(col[3]).getMonth()
    if (mid !== prevMonth) {
      monthLabels.push(monthShort(col[3]))
      prevMonth = mid
    } else {
      monthLabels.push('')
    }
  }

  const level = (iso) => {
    if (iso > end) return -1
    const v = valueFor(iso) || 0
    if (v <= 0) return 0
    if (max <= 1) return 4
    return Math.min(4, Math.max(1, Math.ceil((v / max) * 4)))
  }

  const gap = 4
  const gridStyle = { gridTemplateColumns: `repeat(${columns.length}, ${cellSize}px)` }
  const weekdays = ['Mo', '', 'Mi', '', 'Fr', '', '']

  return (
    <div className="heatmap-scroll">
      <div className="heatmap-wrap" style={{ '--cell': `${cellSize}px`, '--hgap': `${gap}px` }}>
        <div className="heatmap-months" style={{ ...gridStyle, gap: `${gap}px`, marginLeft: `${24 + cellSize + gap}px` }}>
          {monthLabels.map((lbl, i) => (
            <span key={i} className="hm-month">
              {lbl}
            </span>
          ))}
        </div>
        <div className="heatmap-body">
          <div className="heatmap-weekdays" style={{ gridTemplateRows: `repeat(7, ${cellSize}px)`, gap: `${gap}px` }}>
            {weekdays.map((w, i) => (
              <span key={i} className="hm-weekday">
                {w}
              </span>
            ))}
          </div>
          <div className="heatmap" style={{ ...gridStyle, gap: `${gap}px` }}>
            {columns.map((col, ci) => (
              <div className="heatmap-col" key={ci} style={{ gap: `${gap}px` }}>
                {col.map((iso) => {
                  const lv = level(iso)
                  return (
                    <span
                      key={iso}
                      className={`heat-cell heat-${lv < 0 ? 'void' : lv}`}
                      title={
                        iso > end
                          ? ''
                          : labelFor
                            ? labelFor(iso)
                            : `${fromISO(iso).toLocaleDateString('de-DE')}: ${valueFor(iso) || 0}`
                      }
                    />
                  )
                })}
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  )
}

/** Balkendiagramm für Tageswerte (z. B. letzte 30 Tage). */
export function DayBars({ days, counts, today = todayISO() }) {
  const max = Math.max(1, ...counts)
  return (
    <div className="bars">
      {days.map((day, i) => {
        const count = counts[i] || 0
        const h = count > 0 ? Math.max(10, Math.round((count / max) * 100)) : 0
        const showLabel = i === days.length - 1 || i % 5 === 0
        const dt = fromISO(day)
        return (
          <div className="bar-col" key={day}>
            <div className="bar-track">
              <div
                className={`bar-fill ${day === today ? 'is-today' : ''} ${count === 0 ? 'is-zero' : ''}`}
                style={{ height: count === 0 ? 3 : `${h}%` }}
                title={`${dt.toLocaleDateString('de-DE', { weekday: 'short', day: 'numeric', month: 'short' })}: ${count} erledigt`}
              />
            </div>
            <span className="bar-label">{showLabel ? `${dt.getDate()}.${dt.getMonth() + 1}.` : ''}</span>
          </div>
        )
      })}
    </div>
  )
}

export function EmptyState({ icon, title, text, action }) {
  return (
    <div className="empty card">
      {icon ? <div className="empty-icon">{icon}</div> : null}
      <h3>{title}</h3>
      {text ? <p>{text}</p> : null}
      {action || null}
    </div>
  )
}

export { toISO }
