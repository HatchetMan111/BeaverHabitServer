import { BarChart3, CheckCircle2, ExternalLink, LayoutGrid, ListChecks, LogOut, Moon, Sun } from 'lucide-react'
import BeaverMark from './BeaverMark.jsx'

const NAV = [
  { id: 'today', href: '#/today', label: 'Heute', icon: CheckCircle2 },
  { id: 'matrix', href: '#/matrix', label: 'Verlauf', icon: LayoutGrid },
  { id: 'habits', href: '#/habits', label: 'Gewohnheiten', icon: ListChecks },
  { id: 'stats', href: '#/stats', label: 'Statistik', icon: BarChart3 },
]

export default function Shell({ route, theme, onToggleTheme, email, onLogout, children }) {
  const initial = (email || '?').slice(0, 1).toUpperCase()

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <a className="brand" href="#/today">
          <span className="brand-mark">
            <BeaverMark size={25} />
          </span>
          <span className="brand-name">
            Beaver<span>Habits</span>
          </span>
        </a>

        <nav className="nav" aria-label="Hauptnavigation">
          {NAV.map(({ id, href, label, icon: Icon }) => (
            <a key={id} href={href} className={`nav-item ${route === id ? 'is-active' : ''}`}>
              <Icon size={19} strokeWidth={2.1} />
              <span>{label}</span>
            </a>
          ))}
        </nav>

        <div className="sidebar-foot">
          <button type="button" className="side-action" onClick={onToggleTheme}>
            {theme === 'dark' ? <Sun size={17} /> : <Moon size={17} />}
            <span>{theme === 'dark' ? 'Heller Modus' : 'Dunkler Modus'}</span>
          </button>

          <div className="user-row">
            <span className="avatar" aria-hidden="true">
              {initial}
            </span>
            <span className="user-email" title={email || ''}>
              {email}
            </span>
            <button type="button" className="icon-btn" onClick={onLogout} title="Abmelden" aria-label="Abmelden">
              <LogOut size={17} />
            </button>
          </div>

          <a className="side-link" href="/" target="_blank" rel="noreferrer">
            <ExternalLink size={14} /> Klassische Oberfläche
          </a>
        </div>
      </aside>

      <header className="mobile-header">
        <a className="brand" href="#/today">
          <span className="brand-mark brand-mark-sm">
            <BeaverMark size={21} />
          </span>
          <span className="brand-name">
            Beaver<span>Habits</span>
          </span>
        </a>
        <div className="mobile-actions">
          <button type="button" className="icon-btn" onClick={onToggleTheme} aria-label="Design wechseln">
            {theme === 'dark' ? <Sun size={19} /> : <Moon size={19} />}
          </button>
          <button type="button" className="icon-btn" onClick={onLogout} aria-label="Abmelden">
            <LogOut size={18} />
          </button>
        </div>
      </header>

      <main className="main">
        <div className="page">{children}</div>
      </main>

      <nav className="mobile-nav" aria-label="Navigation">
        {NAV.map(({ id, href, label, icon: Icon }) => (
          <a key={id} href={href} className={`mnav-item ${route === id ? 'is-active' : ''}`}>
            <Icon size={20} strokeWidth={2.1} />
            <span>{label}</span>
          </a>
        ))}
      </nav>
    </div>
  )
}
