import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import * as api from './api.js'
import { normalizeHabit } from './dates.js'
import AuthScreen from './components/AuthScreen.jsx'
import Shell from './components/Shell.jsx'
import TodayView from './components/TodayView.jsx'
import MatrixView from './components/MatrixView.jsx'
import HabitsView from './components/HabitsView.jsx'
import StatsView from './components/StatsView.jsx'
import HabitDetailModal from './components/HabitDetailModal.jsx'
import HabitEditModal from './components/HabitEditModal.jsx'
import BeaverMark from './components/BeaverMark.jsx'
import { Spinner, ToastStack } from './components/ui.jsx'

const THEME_KEY = 'beaver_modern_theme_v1'
const ROUTES = ['today', 'matrix', 'habits', 'stats']

function initialTheme() {
  try {
    const stored = localStorage.getItem(THEME_KEY)
    if (stored === 'light' || stored === 'dark') return stored
  } catch {
    /* ignorieren */
  }
  return window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light'
}

function parseRoute() {
  const raw = window.location.hash.replace(/^#\/?/, '').split('?')[0]
  return ROUTES.includes(raw) ? raw : 'today'
}

function useHashRoute() {
  const [route, setRoute] = useState(parseRoute)
  useEffect(() => {
    const onChange = () => setRoute(parseRoute())
    window.addEventListener('hashchange', onChange)
    return () => window.removeEventListener('hashchange', onChange)
  }, [])
  return route
}

function applySnapshotToState(snap) {
  const habits = (snap.habits || [])
    .map(normalizeHabit)
    .filter((h) => h.id && h.status !== 'soft_delete')
  const ids = new Set(habits.map((h) => h.id))
  const order = []
  for (const rawId of snap.order || []) {
    const id = String(rawId)
    if (ids.has(id) && !order.includes(id)) order.push(id)
  }
  for (const h of habits) {
    if (!order.includes(h.id)) order.push(h.id)
  }
  return { habits, order }
}

export default function App() {
  const [session, setSession] = useState(() => {
    const token = api.getToken()
    return token ? { token, email: api.getStoredEmail() } : null
  })
  const [booting, setBooting] = useState(() => !!api.getToken())
  const [notice, setNotice] = useState('')
  const [theme, setTheme] = useState(initialTheme)
  const [habits, setHabits] = useState([])
  const [order, setOrder] = useState([])
  const [loading, setLoading] = useState(false)
  const [toasts, setToasts] = useState([])
  const [detailId, setDetailId] = useState(null)
  const [editState, setEditState] = useState(null)
  const [matrixRange, setMatrixRange] = useState(14)
  const toastId = useRef(0)
  const route = useHashRoute()

  useEffect(() => {
    document.documentElement.dataset.theme = theme
    try {
      localStorage.setItem(THEME_KEY, theme)
    } catch {
      /* ignorieren */
    }
  }, [theme])

  const pushToast = useCallback((message, kind = 'info') => {
    const id = ++toastId.current
    setToasts((list) => [...list.slice(-3), { id, message, kind }])
    window.setTimeout(() => {
      setToasts((list) => list.filter((t) => t.id !== id))
    }, 3600)
  }, [])

  const dismissToast = useCallback((id) => {
    setToasts((list) => list.filter((t) => t.id !== id))
  }, [])

  const handleUnauthorized = useCallback(() => {
    api.clearSession()
    setSession(null)
    setHabits([])
    setOrder([])
    setDetailId(null)
    setEditState(null)
    setNotice('Deine Sitzung ist abgelaufen – bitte neu anmelden.')
  }, [])

  const handleError = useCallback(
    (err) => {
      if (err && err.code === 'unauthorized') {
        handleUnauthorized()
        return
      }
      pushToast(err?.message || 'Etwas ist schiefgelaufen.', 'error')
    },
    [handleUnauthorized, pushToast],
  )

  // Gespeicherte Session beim Start prüfen
  useEffect(() => {
    if (!api.getToken()) {
      setBooting(false)
      return undefined
    }
    let alive = true
    api
      .me()
      .then((user) => {
        if (!alive) return
        setSession({ token: api.getToken(), email: user?.email || api.getStoredEmail() })
        setBooting(false)
      })
      .catch((err) => {
        if (!alive) return
        if (err?.code === 'unauthorized') {
          api.clearSession()
          setSession(null)
          setNotice('Deine Sitzung ist abgelaufen – bitte neu anmelden.')
        }
        setBooting(false)
      })
    return () => {
      alive = false
    }
  }, [])

  const applySnapshot = useCallback((snap) => {
    const next = applySnapshotToState(snap)
    setHabits(next.habits)
    setOrder(next.order)
  }, [])

  const reload = useCallback(
    async ({ silent = false } = {}) => {
      if (!silent) setLoading(true)
      try {
        applySnapshot(await api.fetchExport())
        return true
      } catch (err) {
        handleError(err)
        return false
      } finally {
        if (!silent) setLoading(false)
      }
    },
    [applySnapshot, handleError],
  )

  // Daten laden, sobald eine Session existiert
  useEffect(() => {
    if (!session?.token) return undefined
    let alive = true
    setLoading(true)
    api
      .fetchExport()
      .then((snap) => {
        if (alive) applySnapshot(snap)
      })
      .catch((err) => {
        if (alive) handleError(err)
      })
      .finally(() => {
        if (alive) setLoading(false)
      })
    return () => {
      alive = false
    }
  }, [session?.token, applySnapshot, handleError])

  const handleAuthenticated = useCallback(({ email }) => {
    setNotice('')
    setSession({ token: api.getToken(), email })
  }, [])

  const handleLogout = useCallback(async () => {
    await api.logout()
    api.clearSession()
    setSession(null)
    setHabits([])
    setOrder([])
    setDetailId(null)
    setEditState(null)
    setNotice('')
  }, [])

  const actions = useMemo(() => {
    const patchLocal = (id, updater) => {
      setHabits((list) =>
        list.map((h) => {
          if (h.id !== id) return h
          return typeof updater === 'function' ? updater(h) : { ...h, ...updater }
        }),
      )
    }
    const findHabit = (id) => habits.find((h) => h.id === id)

    const toggleTick = async (habitId, day) => {
      const habit = findHabit(habitId)
      if (!habit) return false
      const current = !!(habit.records || []).find((r) => r.day === day)?.done
      const next = !current
      patchLocal(habitId, (h) => {
        const records = [...(h.records || [])]
        const idx = records.findIndex((r) => r.day === day)
        if (idx >= 0) records[idx] = { ...records[idx], done: next }
        else records.push({ day, done: next, text: '' })
        return { ...h, records }
      })
      try {
        await api.tickHabit(habitId, day, next)
        return true
      } catch (err) {
        patchLocal(habitId, (h) => {
          const records = [...(h.records || [])]
          const idx = records.findIndex((r) => r.day === day)
          if (idx >= 0) records[idx] = { ...records[idx], done: current }
          return { ...h, records }
        })
        handleError(err)
        return false
      }
    }

    const setNote = async (habitId, day, text) => {
      const habit = findHabit(habitId)
      if (!habit) return false
      const current = !!(habit.records || []).find((r) => r.day === day)?.done
      try {
        await api.tickHabit(habitId, day, current, text)
        patchLocal(habitId, (h) => {
          const records = [...(h.records || [])]
          const idx = records.findIndex((r) => r.day === day)
          if (idx >= 0) records[idx] = { ...records[idx], text: text || '' }
          else records.push({ day, done: current, text: text || '' })
          return { ...h, records }
        })
        return true
      } catch (err) {
        handleError(err)
        return false
      }
    }

    const createHabit = async ({ name, tags, star, period }) => {
      try {
        const created = await api.createHabit(name)
        const patch = {}
        if (tags && tags.length) patch.tags = tags
        if (star) patch.star = true
        if (period) patch.period = period
        if (Object.keys(patch).length) await api.updateHabit(created.id, patch)
        const nextOrder = [...order.filter((id) => id !== created.id), created.id]
        try {
          await api.setOrder(nextOrder)
        } catch {
          /* Reihenfolge ist optional */
        }
        await reload({ silent: true })
        pushToast(`„${name}“ wurde angelegt.`, 'success')
        return true
      } catch (err) {
        handleError(err)
        return false
      }
    }

    const updateHabit = async (id, patch) => {
      try {
        await api.updateHabit(id, patch)
        patchLocal(id, (h) => {
          const next = { ...h }
          if ('name' in patch) next.name = patch.name
          if ('star' in patch) next.star = !!patch.star
          if ('tags' in patch) next.tags = patch.tags || []
          if ('status' in patch) next.status = patch.status
          if ('period' in patch) next.period = patch.period
          return next
        })
        return true
      } catch (err) {
        handleError(err)
        return false
      }
    }

    const deleteHabit = async (id) => {
      try {
        await api.deleteHabit(id)
        const nextOrder = order.filter((x) => x !== id)
        setHabits((list) => list.filter((h) => h.id !== id))
        setOrder(nextOrder)
        try {
          await api.setOrder(nextOrder)
        } catch {
          /* optional */
        }
        return true
      } catch (err) {
        handleError(err)
        return false
      }
    }

    const reorder = async (nextOrder) => {
      const previous = order
      setOrder(nextOrder)
      try {
        await api.setOrder(nextOrder)
      } catch (err) {
        setOrder(previous)
        handleError(err)
      }
    }

    return {
      toggleTick,
      setNote,
      createHabit,
      updateHabit,
      deleteHabit,
      reorder,
      reload,
      toast: pushToast,
    }
  }, [habits, order, reload, handleError, pushToast])

  const detailHabit = detailId ? habits.find((h) => h.id === detailId) || null : null
  const editHabit = editState?.habitId ? habits.find((h) => h.id === editState.habitId) || null : null

  const openDetail = (id) => setDetailId(id)
  const openCreate = () => setEditState({ mode: 'create', habitId: null })
  const openEdit = (habit) => {
    if (!habit) return
    setDetailId(null)
    setEditState({ mode: 'edit', habitId: habit.id })
  }

  if (booting) {
    return (
      <div className="boot-screen">
        <span className="boot-mark">
          <BeaverMark size={42} />
        </span>
        <Spinner size={22} />
        <p>BeaverHabits wird geladen …</p>
      </div>
    )
  }

  if (!session) {
    return (
      <>
        <AuthScreen onAuthenticated={handleAuthenticated} notice={notice} />
        <ToastStack toasts={toasts} onDismiss={dismissToast} />
      </>
    )
  }

  return (
    <>
      <Shell
        route={route}
        theme={theme}
        onToggleTheme={() => setTheme((t) => (t === 'dark' ? 'light' : 'dark'))}
        email={session.email}
        onLogout={handleLogout}
      >
        {route === 'today' ? (
          <TodayView
            habits={habits}
            order={order}
            actions={actions}
            loading={loading}
            onOpenDetail={openDetail}
            onOpenCreate={openCreate}
          />
        ) : null}
        {route === 'matrix' ? (
          <MatrixView
            habits={habits}
            order={order}
            actions={actions}
            onOpenDetail={openDetail}
            onOpenCreate={openCreate}
            range={matrixRange}
            setRange={setMatrixRange}
          />
        ) : null}
        {route === 'habits' ? (
          <HabitsView
            habits={habits}
            order={order}
            actions={actions}
            onOpenDetail={openDetail}
            onOpenEdit={openEdit}
            onOpenCreate={openCreate}
          />
        ) : null}
        {route === 'stats' ? (
          <StatsView
            habits={habits}
            order={order}
            actions={actions}
            onOpenDetail={openDetail}
            onOpenCreate={openCreate}
          />
        ) : null}
      </Shell>

      {detailHabit ? (
        <HabitDetailModal
          habit={detailHabit}
          onClose={() => setDetailId(null)}
          onEdit={openEdit}
          actions={actions}
        />
      ) : null}

      {editState && (editState.mode === 'create' || editHabit) ? (
        <HabitEditModal
          key={editState.habitId || 'new'}
          mode={editState.mode}
          habit={editState.mode === 'edit' ? editHabit : null}
          onClose={() => setEditState(null)}
          actions={actions}
        />
      ) : null}

      <ToastStack toasts={toasts} onDismiss={dismissToast} />
    </>
  )
}
