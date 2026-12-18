import { useState } from 'react'
import { AlertCircle, Eye, EyeOff } from 'lucide-react'
import * as api from '../api.js'
import BeaverMark from './BeaverMark.jsx'
import { Spinner } from './ui.jsx'

export default function AuthScreen({ onAuthenticated, notice }) {
  const [mode, setMode] = useState('login')
  const [email, setEmail] = useState('')
  const [password, setPassword] = useState('')
  const [password2, setPassword2] = useState('')
  const [showPw, setShowPw] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  const switchMode = (next) => {
    setMode(next)
    setError('')
    setPassword('')
    setPassword2('')
  }

  async function submit(e) {
    e.preventDefault()
    setError('')
    const mail = email.trim()
    if (!mail || !mail.includes('@')) {
      setError('Bitte eine gültige E-Mail-Adresse eingeben.')
      return
    }
    if (!password) {
      setError('Bitte ein Passwort eingeben.')
      return
    }
    if (mode === 'register') {
      if (password.length < 8) {
        setError('Das Passwort muss mindestens 8 Zeichen lang sein.')
        return
      }
      if (password !== password2) {
        setError('Die Passwörter stimmen nicht überein.')
        return
      }
    }
    setBusy(true)
    try {
      if (mode === 'register') {
        await api.register(mail, password)
      }
      await api.login(mail, password)
      onAuthenticated({ email: mail.toLowerCase() })
    } catch (err) {
      setError(err?.message || 'Anmeldung fehlgeschlagen. Bitte erneut versuchen.')
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="auth-page">
      <div className="auth-brand">
        <div className="auth-brand-top">
          <span className="brand-mark brand-mark-lg">
            <BeaverMark size={28} />
          </span>
          <span className="brand-name brand-name-lg">
            Beaver<span>Habits</span>
          </span>
        </div>
        <div className="auth-brand-copy">
          <h1>
            Kleine Gewohnheiten.
            <br />
            Klarer Überblick.
          </h1>
          <p>
            Dein selbstgehosteter Gewohnheits-Tracker – ohne Cloud, ohne Ziele-Zwang. Täglich
            abhaken, Serien sehen, Muster erkennen.
          </p>
          <ul className="auth-points">
            <li>Heute-Ansicht mit Fortschritt und Serien</li>
            <li>Verlauf mit Tages-Grid und Notizen</li>
            <li>Statistik mit Heatmap und 30-Tage-Trend</li>
          </ul>
        </div>
        <div className="auth-brand-foot">ModernUI · läuft lokal auf deinem Server</div>
      </div>

      <div className="auth-panel">
        <form className="auth-card" onSubmit={submit}>
          <div className="auth-card-head">
            <h2>{mode === 'login' ? 'Willkommen zurück' : 'Konto erstellen'}</h2>
            <p>
              {mode === 'login'
                ? 'Melde dich mit deinem BeaverHabits-Konto an.'
                : 'Lege dein Konto an – es gilt auch für die klassische Oberfläche.'}
            </p>
          </div>

          {notice && !error ? (
            <div className="form-note" role="status">
              <AlertCircle size={16} /> {notice}
            </div>
          ) : null}
          {error ? (
            <div className="form-error" role="alert">
              <AlertCircle size={16} /> {error}
            </div>
          ) : null}

          <label className="field">
            <span>E-Mail</span>
            <input
              className="input"
              type="email"
              autoComplete="email"
              inputMode="email"
              placeholder="du@example.com"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              autoFocus
            />
          </label>

          <label className="field">
            <span>Passwort</span>
            <div className="pw-wrap">
              <input
                className="input"
                type={showPw ? 'text' : 'password'}
                autoComplete={mode === 'login' ? 'current-password' : 'new-password'}
                placeholder={mode === 'register' ? 'mindestens 8 Zeichen' : '••••••••'}
                value={password}
                onChange={(e) => setPassword(e.target.value)}
              />
              <button
                type="button"
                className="pw-toggle"
                onClick={() => setShowPw((v) => !v)}
                aria-label={showPw ? 'Passwort verbergen' : 'Passwort anzeigen'}
              >
                {showPw ? <EyeOff size={18} /> : <Eye size={18} />}
              </button>
            </div>
          </label>

          {mode === 'register' ? (
            <label className="field">
              <span>Passwort bestätigen</span>
              <input
                className="input"
                type={showPw ? 'text' : 'password'}
                autoComplete="new-password"
                placeholder="Passwort wiederholen"
                value={password2}
                onChange={(e) => setPassword2(e.target.value)}
              />
            </label>
          ) : null}

          <button type="submit" className="btn btn-primary btn-block btn-lg" disabled={busy}>
            {busy ? (
              <>
                <Spinner size={17} /> Bitte warten…
              </>
            ) : mode === 'login' ? (
              'Anmelden'
            ) : (
              'Konto erstellen & anmelden'
            )}
          </button>

          <div className="auth-switch">
            {mode === 'login' ? (
              <>
                Noch kein Konto?{' '}
                <button type="button" onClick={() => switchMode('register')}>
                  Konto erstellen
                </button>
              </>
            ) : (
              <>
                Schon registriert?{' '}
                <button type="button" onClick={() => switchMode('login')}>
                  Anmelden
                </button>
              </>
            )}
          </div>
          <div className="auth-foot-link">
            <a href="/">Klassische Oberfläche öffnen</a>
          </div>
        </form>
      </div>
    </div>
  )
}
