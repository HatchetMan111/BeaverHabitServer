"""BeaverHabits ModernUI – ASGI-Mount für das React/Vite-Frontend unter /modern.

Wird von gunicorn als ``modern_app:app`` geladen (WorkingDirectory=/opt/beaverhabits,
PYTHONPATH=/opt/beaverhabits-modern). Importiert die unveränderte Upstream-App und
hängt die vorkompilierten ModernUI-Assets unter ``/modern`` an – kein Eingriff in den
Upstream-Checkout, überlebt Updates. Fehlt das Frontend, läuft die klassische UI weiter.

Hinweis: NiceGUI (``ui.run_with``) hängt seinen eigenen Catch-all-Mount ans Ende der
Route-Liste (Pfad ``""``). Deshalb werden die ModernUI-Routen *davor* einsortiert,
sonst würde der Catch-all jede Anfrage abfangen.
"""

from pathlib import Path

from fastapi.responses import RedirectResponse
from starlette.routing import Mount, Route
from starlette.staticfiles import StaticFiles

from beaverhabits.main import app

_STATIC_DIR = Path(__file__).resolve().parent / "static"


async def _modern_redirect(_request):
    return RedirectResponse(url="/modern/", status_code=307)


if (_STATIC_DIR / "index.html").is_file():
    _modern_routes = [
        Route("/modern", endpoint=_modern_redirect, methods=["GET"], include_in_schema=False),
        Mount(
            "/modern",
            app=StaticFiles(directory=str(_STATIC_DIR), html=True),
            name="modern_ui",
        ),
    ]

    # Vor dem NiceGUI-Catch-all-Mount (Pfad "" oder "/") einsortieren.
    _routes = app.router.routes
    _insert_at = len(_routes)
    for _idx, _route in enumerate(_routes):
        if isinstance(_route, Mount) and getattr(_route, "path", None) in ("", "/"):
            _insert_at = _idx
            break
    for _offset, _route in enumerate(_modern_routes):
        _routes.insert(_insert_at + _offset, _route)
