// API-Client für die BeaverHabits-REST-API (/api/v1) und fastapi-users-Auth (/auth).
// Same-Origin: die ModernUI wird vom selben FastAPI-Prozess unter /modern ausgeliefert.

const TOKEN_KEY = 'beaver_modern_token_v1'
const EMAIL_KEY = 'beaver_modern_email_v1'

export class ApiError extends Error {
  constructor(message, code = 'api', status = 0) {
    super(message)
    this.name = 'ApiError'
    this.code = code
    this.status = status
  }
}

export function getToken() {
  try {
    return localStorage.getItem(TOKEN_KEY) || ''
  } catch {
    return ''
  }
}

export function getStoredEmail() {
  try {
    return localStorage.getItem(EMAIL_KEY) || ''
  } catch {
    return ''
  }
}

export function saveSession(token, email) {
  try {
    localStorage.setItem(TOKEN_KEY, token || '')
    if (email) localStorage.setItem(EMAIL_KEY, email)
  } catch {
    /* localStorage kann im Privatmodus fehlen – Session gilt dann nur für den Tab */
  }
}

export function clearSession() {
  try {
    localStorage.removeItem(TOKEN_KEY)
    localStorage.removeItem(EMAIL_KEY)
  } catch {
    /* ignorieren */
  }
}

function extractError(data, status) {
  const detail = data && data.detail
  const code = typeof detail === 'string' ? detail : ''
  const messages = {
    REGISTER_USER_ALREADY_EXISTS: 'Ein Konto mit dieser E-Mail existiert bereits.',
    REGISTER_INVALID_PASSWORD: 'Das Passwort erfüllt die Anforderungen nicht (mindestens 8 Zeichen).',
    LOGIN_BAD_CREDENTIALS: 'E-Mail oder Passwort ist falsch.',
    LOGIN_USER_NOT_VERIFIED: 'Das Konto ist noch nicht freigeschaltet.',
    USER_NOT_FOUND: 'Konto nicht gefunden.',
    'Not authenticated': 'Anmeldung erforderlich.',
    'Anmeldung erforderlich': 'Anmeldung erforderlich.',
  }
  if (messages[code]) return messages[code]
  if (typeof detail === 'string') return detail
  if (Array.isArray(detail) && detail.length) {
    const first = detail[0]
    if (first && first.msg) {
      const msg = String(first.msg)
      if (msg.toLowerCase().includes('valid email')) return 'Bitte eine gültige E-Mail-Adresse angeben.'
      if (msg.toLowerCase().includes('password')) return 'Das Passwort erfüllt die Anforderungen nicht (mindestens 8 Zeichen).'
      return msg
    }
  }
  if (status === 403) return 'Keine Berechtigung für diese Aktion.'
  if (status === 404) return 'Nicht gefunden.'
  if (status >= 500) return 'Serverfehler – bitte später erneut versuchen.'
  return `Anfrage fehlgeschlagen (HTTP ${status}).`
}

async function request(path, { method = 'GET', body, form = false, auth = true } = {}) {
  const headers = { Accept: 'application/json' }
  if (auth) {
    const token = getToken()
    if (token) headers.Authorization = `Bearer ${token}`
  }
  let payload
  if (body !== undefined) {
    if (form) {
      headers['Content-Type'] = 'application/x-www-form-urlencoded'
      payload = new URLSearchParams(body).toString()
    } else {
      headers['Content-Type'] = 'application/json'
      payload = JSON.stringify(body)
    }
  }

  let res
  try {
    // redirect: 'manual' – die Upstream-Middleware leitet 401-Antworten auf /login (HTML) um.
    res = await fetch(path, { method, headers, body: payload, redirect: 'manual', cache: 'no-store' })
  } catch {
    throw new ApiError('Server nicht erreichbar. Bitte Verbindung prüfen.', 'network', 0)
  }

  if (res.type === 'opaqueredirect' || (res.status >= 300 && res.status < 400)) {
    throw new ApiError('Anmeldung abgelaufen – bitte neu anmelden.', 'unauthorized', 401)
  }
  if (res.status === 204) return null

  const ct = (res.headers.get('content-type') || '').toLowerCase()
  let data = null
  if (ct.includes('application/json')) {
    data = await res.json().catch(() => null)
  }

  if (!res.ok) {
    if (res.status === 401) throw new ApiError('Anmeldung abgelaufen – bitte neu anmelden.', 'unauthorized', 401)
    throw new ApiError(extractError(data, res.status), 'api', res.status)
  }
  if (data === null && ct.includes('text/html')) {
    throw new ApiError('Unerwartete Antwort erhalten – bitte neu anmelden.', 'unauthorized', 401)
  }
  return data
}

// ── Auth ───────────────────────────────────────────────────────────────────

export async function login(email, password) {
  const data = await request('/auth/login', {
    method: 'POST',
    form: true,
    auth: false,
    body: { username: email.trim(), password },
  })
  if (!data || !data.access_token) throw new ApiError('Anmeldung fehlgeschlagen.', 'api', 0)
  saveSession(data.access_token, email.trim())
  return data
}

export async function register(email, password) {
  return request('/auth/register', {
    method: 'POST',
    auth: false,
    body: { email: email.trim(), password },
  })
}

export async function me() {
  return request('/users/me')
}

export async function logout() {
  try {
    await request('/auth/logout', { method: 'POST' })
  } catch {
    /* JWT bleibt serverseitig gültig, lokale Session wird trotzdem verworfen */
  }
  clearSession()
}

// ── Habit-API (/api/v1) ────────────────────────────────────────────────────

export async function fetchExport() {
  const data = await request('/api/v1/habits/export')
  return {
    habits: Array.isArray(data?.habits) ? data.habits : [],
    order: Array.isArray(data?.order) ? data.order : [],
  }
}

export async function createHabit(name) {
  return request('/api/v1/habits', { method: 'POST', body: { name } })
}

export async function updateHabit(id, patch) {
  return request(`/api/v1/habits/${encodeURIComponent(id)}`, { method: 'PUT', body: patch })
}

export async function deleteHabit(id) {
  return request(`/api/v1/habits/${encodeURIComponent(id)}`, { method: 'DELETE' })
}

export async function tickHabit(id, day, done, text) {
  const body = { done: !!done, date: day, date_fmt: '%Y-%m-%d' }
  if (text !== undefined) body.text = text
  return request(`/api/v1/habits/${encodeURIComponent(id)}/completions`, { method: 'POST', body })
}

export async function setOrder(order) {
  return request('/api/v1/habits/meta', { method: 'PUT', body: { order } })
}
