import { useState } from 'react'
import {
  Archive,
  ArchiveRestore,
  ArrowDown,
  ArrowUp,
  CheckCircle2,
  Flame,
  Pencil,
  Plus,
  Star,
  Trash2,
} from 'lucide-react'
import {
  isArchived,
  isDailyHabit,
  periodLabel,
  periodProgress,
  sortByOrder,
  streakInfo,
  todayISO,
} from '../dates.js'
import { EmptyState, Modal } from './ui.jsx'

export default function HabitsView({ habits, order, actions, onOpenEdit, onOpenCreate, onOpenDetail }) {
  const [tab, setTab] = useState('active')
  const [pendingDelete, setPendingDelete] = useState(null)
  const today = todayISO()

  const active = sortByOrder(
    habits.filter((h) => !isArchived(h)),
    order,
  )
  const archived = sortByOrder(
    habits.filter((h) => isArchived(h)),
    order,
  )
  const list = tab === 'active' ? active : archived

  const move = (habit, dir) => {
    const idx = order.indexOf(habit.id)
    if (idx < 0) return
    const visible = new Set(list.map((h) => h.id))
    let j = idx + dir
    while (j >= 0 && j < order.length && !visible.has(order[j])) j += dir
    if (j < 0 || j >= order.length) return
    const next = [...order]
    ;[next[idx], next[j]] = [next[j], next[idx]]
    actions.reorder(next)
  }

  const toggleStar = async (habit) => {
    await actions.updateHabit(habit.id, { star: !habit.star })
  }

  const restore = async (habit) => {
    const ok = await actions.updateHabit(habit.id, { status: 'active' })
    if (ok) actions.toast(`„${habit.name}“ wurde reaktiviert.`, 'success')
  }

  const confirmDelete = async () => {
    const habit = pendingDelete
    if (!habit) return
    setPendingDelete(null)
    const ok = await actions.deleteHabit(habit.id)
    if (ok) actions.toast(`„${habit.name}“ wurde gelöscht.`, 'success')
  }

  return (
    <div className="view">
      <div className="view-head">
        <div>
          <p className="eyebrow">Verwalten</p>
          <h1>Gewohnheiten</h1>
          <p className="sub">Anlegen, sortieren, archivieren – dein System, deine Regeln.</p>
        </div>
        <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
          <Plus size={18} /> Neue Gewohnheit
        </button>
      </div>

      <div className="tabs" role="tablist" aria-label="Filter">
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'active'}
          className={`tab ${tab === 'active' ? 'is-active' : ''}`}
          onClick={() => setTab('active')}
        >
          Aktiv <span className="tab-count">{active.length}</span>
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'archive'}
          className={`tab ${tab === 'archive' ? 'is-active' : ''}`}
          onClick={() => setTab('archive')}
        >
          Archiviert <span className="tab-count">{archived.length}</span>
        </button>
      </div>

      {list.length === 0 ? (
        tab === 'active' ? (
          <EmptyState
            icon={<span className="empty-beaver">🦫</span>}
            title="Noch keine Gewohnheiten"
            text="Lege deine erste Gewohnheit an und starte heute."
            action={
              <button type="button" className="btn btn-primary" onClick={onOpenCreate}>
                <Plus size={18} /> Gewohnheit anlegen
              </button>
            }
          />
        ) : (
          <EmptyState
            icon={<span className="empty-beaver">📦</span>}
            title="Archiv ist leer"
            text="Archivierte Gewohnheiten tauchen hier auf und können jederzeit reaktiviert werden."
          />
        )
      ) : (
        <div className="habit-list">
          {list.map((habit, index) => {
            const info = streakInfo(habit, today)
            const pp = periodProgress(habit, today)
            return (
              <div className="habit-card card" key={habit.id}>
                {tab === 'active' ? (
                  <div className="habit-order">
                    <button
                      type="button"
                      className="icon-btn icon-btn-sm"
                      onClick={() => move(habit, -1)}
                      disabled={index === 0}
                      aria-label="Nach oben"
                      title="Nach oben"
                    >
                      <ArrowUp size={16} />
                    </button>
                    <button
                      type="button"
                      className="icon-btn icon-btn-sm"
                      onClick={() => move(habit, 1)}
                      disabled={index === list.length - 1}
                      aria-label="Nach unten"
                      title="Nach unten"
                    >
                      <ArrowDown size={16} />
                    </button>
                  </div>
                ) : null}

                <button type="button" className="habit-main" onClick={() => onOpenDetail(habit.id)}>
                  <span className="habit-title">
                    {habit.name}
                    {habit.star ? (
                      <Star size={15} className="star-icon" fill="currentColor" />
                    ) : null}
                  </span>
                  <span className="habit-meta">
                    {habit.tags.map((tag) => (
                      <span className="chip" key={tag}>
                        {tag}
                      </span>
                    ))}
                    <span className="pill pill-soft">{periodLabel(habit.period)}</span>
                    {pp ? (
                      <span className={`pill ${pp.done ? 'pill-good' : ''}`}>
                        {pp.count}/{pp.target} aktuell
                      </span>
                    ) : (
                      <span className="pill">
                        <Flame size={13} /> {info.current} {info.current === 1 ? 'Tag' : 'Tage'}
                      </span>
                    )}
                    <span className="pill">
                      <CheckCircle2 size={13} /> {info.total} gesamt
                    </span>
                  </span>
                </button>

                <div className="habit-actions">
                  {tab === 'active' ? (
                    <>
                      <button
                        type="button"
                        className={`icon-btn ${habit.star ? 'is-gold' : ''}`}
                        onClick={() => toggleStar(habit)}
                        title={habit.star ? 'Stern entfernen' : 'Als Favorit markieren'}
                        aria-label={habit.star ? 'Stern entfernen' : 'Als Favorit markieren'}
                      >
                        <Star size={17} fill={habit.star ? 'currentColor' : 'none'} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        onClick={() => onOpenEdit(habit)}
                        title="Bearbeiten"
                        aria-label="Bearbeiten"
                      >
                        <Pencil size={17} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn"
                        onClick={async () => {
                          const ok = await actions.updateHabit(habit.id, { status: 'archive' })
                          if (ok) actions.toast(`„${habit.name}“ wurde archiviert.`, 'info')
                        }}
                        title="Archivieren"
                        aria-label="Archivieren"
                      >
                        <Archive size={17} />
                      </button>
                    </>
                  ) : (
                    <>
                      <button
                        type="button"
                        className="btn btn-secondary btn-sm"
                        onClick={() => restore(habit)}
                      >
                        <ArchiveRestore size={15} /> Reaktivieren
                      </button>
                      <button
                        type="button"
                        className="icon-btn icon-btn-danger"
                        onClick={() => setPendingDelete(habit)}
                        title="Endgültig löschen"
                        aria-label="Endgültig löschen"
                      >
                        <Trash2 size={17} />
                      </button>
                    </>
                  )}
                </div>
              </div>
            )
          })}
        </div>
      )}

      <Modal
        open={!!pendingDelete}
        onClose={() => setPendingDelete(null)}
        title="Gewohnheit löschen?"
        subtitle={pendingDelete ? `„${pendingDelete.name}“ wird endgültig entfernt.` : ''}
        footer={
          <>
            <button type="button" className="btn btn-ghost" onClick={() => setPendingDelete(null)}>
              Abbrechen
            </button>
            <button type="button" className="btn btn-danger" onClick={confirmDelete}>
              <Trash2 size={16} /> Endgültig löschen
            </button>
          </>
        }
      >
        <div className="confirm-box">
          <p>
            Alle Einträge und Notizen dieser Gewohnheit gehen unwiderruflich verloren. Wenn du sie
            nur ausblenden möchtest, nimm stattdessen <strong>Archivieren</strong>.
          </p>
        </div>
      </Modal>
    </div>
  )
}
