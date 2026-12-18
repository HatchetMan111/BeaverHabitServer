import { useEffect, useState } from 'react'
import { Check, MessageSquare, Pencil, Save, Star } from 'lucide-react'
import {
  completionRate,
  doneSet,
  isDailyHabit,
  periodLabel,
  periodProgress,
  recordMap,
  streakInfo,
  todayISO,
} from '../dates.js'
import { Heatmap, Modal, Spinner } from './ui.jsx'

function shortDate(iso) {
  const dt = new Date(`${iso}T12:00:00`)
  return dt.toLocaleDateString('de-DE', { weekday: 'short', day: 'numeric', month: 'short', year: 'numeric' })
}

export default function HabitDetailModal({ habit, onClose, onEdit, actions }) {
  const today = todayISO()
  const [note, setNote] = useState('')
  const [saving, setSaving] = useState(false)

  const todayRecord = recordMap(habit).get(today)
  const todayText = todayRecord?.text || ''

  useEffect(() => {
    setNote(todayText)
  }, [habit?.id, today, todayText])

  if (!habit) return null

  const done = doneSet(habit).has(today)
  const doneDays = doneSet(habit)
  const info = streakInfo(habit, today)
  const pp = periodProgress(habit, today)
  const rate = completionRate(habit, 30, today)
  const daily = isDailyHabit(habit)

  const notes = [...(habit.records || [])]
    .filter((r) => r.text && String(r.text).trim())
    .sort((a, b) => String(b.day).localeCompare(String(a.day)))
    .slice(0, 12)

  async function saveNote() {
    setSaving(true)
    const text = note.trim()
    const ok = await actions.setNote(habit.id, today, text ? text : null)
    setSaving(false)
    if (ok) actions.toast('Notiz gespeichert.', 'success')
  }

  return (
    <Modal
      open
      onClose={onClose}
      title={habit.name}
      subtitle={`${periodLabel(habit.period)} · ${info.total} erledigte Tage`}
      size="lg"
      footer={
        <>
          <div className="modal-foot-left">
            <button type="button" className="btn btn-secondary" onClick={() => onEdit(habit)}>
              <Pencil size={16} /> Bearbeiten
            </button>
          </div>
          <div className="modal-foot-right">
            <button type="button" className="btn btn-ghost" onClick={onClose}>
              Schließen
            </button>
          </div>
        </>
      }
    >
      <div className="detail-head">
        <button
          type="button"
          className={`check-btn check-btn-lg ${done ? 'checked' : ''}`}
          onClick={() => actions.toggleTick(habit.id, today)}
          aria-pressed={done}
          aria-label={done ? 'Heute wieder öffnen' : 'Für heute erledigen'}
        >
          {done ? <Check size={26} strokeWidth={3.2} /> : null}
        </button>
        <div>
          <p className="detail-status">{done ? 'Heute erledigt' : 'Für heute noch offen'}</p>
          <div className="today-meta">
            {habit.tags.map((tag) => (
              <span className="chip" key={tag}>
                {tag}
              </span>
            ))}
            {habit.star ? (
              <span className="pill pill-gold">
                <Star size={13} fill="currentColor" /> Favorit
              </span>
            ) : null}
          </div>
        </div>
      </div>

      <div className="detail-stats">
        {pp ? (
          <div className={`dstat ${pp.done ? 'is-good' : ''}`}>
            <span>Aktuell</span>
            <strong>
              {pp.count}/{pp.target}
            </strong>
            <em>{periodLabel(habit.period)}</em>
          </div>
        ) : (
          <div className="dstat">
            <span>Serie</span>
            <strong>{info.current}</strong>
            <em>{info.current === 1 ? 'Tag' : 'Tage'} in Folge</em>
          </div>
        )}
        <div className="dstat">
          <span>Beste Serie</span>
          <strong>{info.best}</strong>
          <em>{info.best === 1 ? 'Tag' : 'Tage'}</em>
        </div>
        <div className="dstat">
          <span>Gesamt</span>
          <strong>{info.total}</strong>
          <em>erledigte Tage</em>
        </div>
        <div className="dstat">
          <span>30-Tage-Quote</span>
          <strong>{rate}%</strong>
          <em>{daily ? 'tägliches Ziel' : 'Fortschritt'}</em>
        </div>
      </div>

      <section className="detail-section">
        <h4>Heatmap – letzte 26 Wochen</h4>
        <Heatmap
          weeks={26}
          today={today}
          valueFor={(iso) => (doneDays.has(iso) ? 1 : 0)}
          max={1}
          labelFor={(iso) => `${shortDate(iso)} · ${doneDays.has(iso) ? 'erledigt' : 'offen'}`}
        />
      </section>

      <section className="detail-section">
        <h4>
          <MessageSquare size={15} /> Notiz für heute
        </h4>
        <textarea
          className="input textarea"
          rows={3}
          maxLength={1024}
          placeholder="Wie lief es? (optional)"
          value={note}
          onChange={(e) => setNote(e.target.value)}
        />
        <div className="note-actions">
          <span className="muted">{note.length}/1024</span>
          <button type="button" className="btn btn-primary btn-sm" onClick={saveNote} disabled={saving}>
            {saving ? <Spinner size={14} /> : <Save size={15} />} Notiz speichern
          </button>
        </div>
      </section>

      {notes.length > 0 ? (
        <section className="detail-section">
          <h4>Letzte Notizen</h4>
          <ul className="notes-list">
            {notes.map((r) => (
              <li key={r.day}>
                <span className="note-day">{shortDate(r.day)}</span>
                <p>{r.text}</p>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </Modal>
  )
}
