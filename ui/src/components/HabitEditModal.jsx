import { useMemo, useState } from 'react'
import { Archive, ArchiveRestore, Star, Trash2 } from 'lucide-react'
import { isArchived, isDailyHabit, periodLabel } from '../dates.js'
import { Modal, Spinner } from './ui.jsx'

function parseTags(text) {
  const parts = String(text || '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean)
  return [...new Set(parts)].slice(0, 12)
}

export default function HabitEditModal({ mode, habit, onClose, actions }) {
  const editing = mode === 'edit' && !!habit
  const [name, setName] = useState(habit?.name || '')
  const [tagsText, setTagsText] = useState((habit?.tags || []).join(', '))
  const [star, setStar] = useState(!!habit?.star)
  const [flexible, setFlexible] = useState(!!(habit?.period && !isDailyHabit(habit)))
  const [target, setTarget] = useState(String(habit?.period?.target_count || 3))
  const [count, setCount] = useState(String(habit?.period?.period_count || 1))
  const [unit, setUnit] = useState(habit?.period?.period_type || 'W')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [confirmDelete, setConfirmDelete] = useState(false)

  const tags = useMemo(() => parseTags(tagsText), [tagsText])
  const previewLabel = useMemo(() => {
    const t = Math.max(1, Number(target) || 1)
    const c = Math.max(1, Number(count) || 1)
    return periodLabel({ period_type: unit, period_count: c, target_count: t })
  }, [target, count, unit])

  async function submit(e) {
    e?.preventDefault()
    setError('')
    const nm = name.trim()
    if (!nm) {
      setError('Bitte einen Namen für die Gewohnheit eingeben.')
      return
    }
    let period = null
    if (flexible) {
      const t = Number(target)
      const c = Number(count)
      if (!Number.isInteger(t) || t < 1 || t > 100 || !Number.isInteger(c) || c < 1 || c > 100) {
        setError('Bitte gültige Zahlen für die Häufigkeit angeben (1–100).')
        return
      }
      period = { period_type: unit, period_count: c, target_count: t }
    }
    setBusy(true)
    try {
      if (editing) {
        const patch = { name: nm, tags, star }
        if (flexible) patch.period = period
        else if (habit.period && !isDailyHabit(habit)) {
          patch.period = { period_type: 'D', period_count: 1, target_count: 1 }
        }
        const ok = await actions.updateHabit(habit.id, patch)
        if (ok) {
          actions.toast('Gewohnheit gespeichert.', 'success')
          onClose()
        } else {
          setError('Speichern fehlgeschlagen – bitte erneut versuchen.')
        }
      } else {
        const ok = await actions.createHabit({ name: nm, tags, star, period })
        if (ok) onClose()
        else setError('Anlegen fehlgeschlagen – bitte erneut versuchen.')
      }
    } finally {
      setBusy(false)
    }
  }

  async function toggleArchive() {
    if (!editing) return
    const archived = isArchived(habit)
    const ok = await actions.updateHabit(habit.id, { status: archived ? 'active' : 'archive' })
    if (ok) {
      actions.toast(archived ? 'Gewohnheit reaktiviert.' : 'Gewohnheit archiviert.', 'success')
      onClose()
    }
  }

  async function doDelete() {
    if (!editing) return
    const ok = await actions.deleteHabit(habit.id)
    if (ok) {
      actions.toast(`„${habit.name}“ wurde gelöscht.`, 'success')
      onClose()
    }
  }

  if (confirmDelete && editing) {
    return (
      <Modal
        open
        onClose={() => setConfirmDelete(false)}
        title="Gewohnheit endgültig löschen?"
        subtitle={`„${habit.name}“ und alle Einträge werden entfernt.`}
        footer={
          <>
            <div className="modal-foot-left" />
            <div className="modal-foot-right">
              <button type="button" className="btn btn-ghost" onClick={() => setConfirmDelete(false)}>
                Abbrechen
              </button>
              <button type="button" className="btn btn-danger" onClick={doDelete}>
                <Trash2 size={16} /> Endgültig löschen
              </button>
            </div>
          </>
        }
      >
        <div className="confirm-box">
          <p>
            Alle Einträge und Notizen dieser Gewohnheit gehen unwiderruflich verloren. Zum
            Ausblenden kannst du sie stattdessen archivieren.
          </p>
        </div>
      </Modal>
    )
  }

  return (
    <Modal
      open
      onClose={onClose}
      title={editing ? 'Gewohnheit bearbeiten' : 'Neue Gewohnheit'}
      subtitle={
        editing
          ? 'Name, Tags, Häufigkeit und Favorit anpassen.'
          : 'Klein anfangen – der Name ist das Wichtigste.'
      }
      footer={
        <>
          <div className="modal-foot-left">
            {editing ? (
              <>
                <button type="button" className="btn btn-ghost btn-sm" onClick={toggleArchive}>
                  {isArchived(habit) ? (
                    <>
                      <ArchiveRestore size={15} /> Reaktivieren
                    </>
                  ) : (
                    <>
                      <Archive size={15} /> Archivieren
                    </>
                  )}
                </button>
                <button
                  type="button"
                  className="btn btn-ghost btn-sm btn-ghost-danger"
                  onClick={() => setConfirmDelete(true)}
                >
                  <Trash2 size={15} /> Löschen
                </button>
              </>
            ) : null}
          </div>
          <div className="modal-foot-right">
            <button type="button" className="btn btn-ghost" onClick={onClose}>
              Abbrechen
            </button>
            <button type="submit" form="habit-edit-form" className="btn btn-primary" disabled={busy}>
              {busy ? <Spinner size={16} /> : null} {editing ? 'Speichern' : 'Anlegen'}
            </button>
          </div>
        </>
      }
    >
      <form id="habit-edit-form" className="form-stack" onSubmit={submit}>
        {error ? (
          <div className="form-error" role="alert">
            {error}
          </div>
        ) : null}

        <label className="field">
          <span>Name</span>
          <input
            className="input"
            type="text"
            placeholder="z. B. Wasser trinken"
            value={name}
            onChange={(e) => setName(e.target.value)}
            maxLength={120}
            autoFocus
          />
        </label>

        <label className="field">
          <span>Tags (durch Komma getrennt)</span>
          <input
            className="input"
            type="text"
            placeholder="z. B. Gesundheit, Morgenroutine"
            value={tagsText}
            onChange={(e) => setTagsText(e.target.value)}
          />
          {tags.length > 0 ? (
            <div className="tag-preview">
              {tags.map((t) => (
                <span className="chip" key={t}>
                  {t}
                </span>
              ))}
            </div>
          ) : null}
        </label>

        <div className="field">
          <span>Ziel</span>
          <div className="segmented segmented-wide">
            <button
              type="button"
              className={`seg-btn ${!flexible ? 'is-active' : ''}`}
              onClick={() => setFlexible(false)}
            >
              Täglich
            </button>
            <button
              type="button"
              className={`seg-btn ${flexible ? 'is-active' : ''}`}
              onClick={() => setFlexible(true)}
            >
              Flexible Häufigkeit
            </button>
          </div>
        </div>

        {flexible ? (
          <div className="freq-block">
            <div className="freq-row">
              <input
                className="input input-num"
                type="number"
                min="1"
                max="100"
                inputMode="numeric"
                value={target}
                onChange={(e) => setTarget(e.target.value)}
                aria-label="Anzahl Erledigungen"
              />
              <span className="freq-x">× in</span>
              <input
                className="input input-num"
                type="number"
                min="1"
                max="100"
                inputMode="numeric"
                value={count}
                onChange={(e) => setCount(e.target.value)}
                aria-label="Anzahl Zeiträume"
              />
              <select className="input select" value={unit} onChange={(e) => setUnit(e.target.value)} aria-label="Zeiteinheit">
                <option value="W">Woche(n)</option>
                <option value="M">Monat(e)</option>
                <option value="Y">Jahr(e)</option>
                <option value="D">Tag(en)</option>
              </select>
            </div>
            <p className="field-hint">Vorschau: {previewLabel}</p>
          </div>
        ) : (
          <p className="field-hint">Jeden Tag – zählt als tägliche Gewohnheit mit Serie.</p>
        )}

        <label className="toggle-row">
          <input type="checkbox" checked={star} onChange={(e) => setStar(e.target.checked)} />
          <span className="toggle-ui" />
          <span className="toggle-text">
            <Star size={15} className="star-icon" fill={star ? 'currentColor' : 'none'} /> Als Favorit
            markieren
          </span>
        </label>
      </form>
    </Modal>
  )
}
