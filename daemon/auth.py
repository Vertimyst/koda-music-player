"""Authentication manager — extracts browser cookies from Firefox/Chrome to use
ytmusicapi's browser auth (more reliable than OAuth for the YouTube Music internal API)."""

import json
import logging
import os
import tempfile
import threading
import time
from hashlib import sha1
from pathlib import Path
from typing import Callable, Optional

logger = logging.getLogger('koda-daemon.auth')

KEYRING_SERVICE = 'net.koda'
KEYRING_ITEM = 'browser_auth'
FALLBACK_PATH = Path.home() / '.config' / 'koda' / 'browser_auth.json'

ESSENTIAL_COOKIES = {
    # YouTube Music auth — __Secure-3PAPISID is what ytmusicapi's
    # sapisid_from_cookie() extracts for the per-request SAPISIDHASH
    '__Secure-3PAPISID', '__Secure-3PSID', '__Secure-3PSIDCC', '__Secure-3PSIDTS',
    # Google-domain auth (SAPISID lives on .google.com)
    'SAPISID', 'APISID',
    '__Secure-1PAPISID', '__Secure-1PSID', '__Secure-1PSIDCC', '__Secure-1PSIDTS',
    # General session
    'SID', 'HSID', 'SSID', 'SIDCC', 'LOGIN_INFO',
    # YouTube-specific identifiers that some authenticated endpoints check
    'YSC', 'VISITOR_INFO1_LIVE', 'PREF',
}


def _sapisidhash(sapisid: str, origin: str = 'https://music.youtube.com') -> str:
    ts = str(int(time.time()))
    h = sha1(f'{ts} {sapisid} {origin}'.encode()).hexdigest()
    return f'SAPISIDHASH {ts}_{h}'


def _build_auth_json(cookies: dict) -> Optional[str]:
    """Build a ytmusicapi browser-auth JSON string from a cookies dict.

    ytmusicapi 1.7+ detects browser auth by looking for 'authorization' containing
    'SAPISIDHASH'. Without it the auth type defaults to OAUTH_CUSTOM_CLIENT and
    fails. The stored SAPISIDHASH value is a signal only — ytmusicapi regenerates
    a fresh hash from __Secure-3PAPISID on every request (ytmusic.py line 180).

    We prefer __Secure-3PAPISID over SAPISID because that is what ytmusicapi's
    sapisid_from_cookie() extracts (helpers.py line 58).
    """
    # __Secure-3PAPISID (youtube.com domain) is what ytmusicapi uses for per-request hashing.
    # Fall back to SAPISID (google.com domain) if the former isn't present.
    sapisid = cookies.get('__Secure-3PAPISID') or cookies.get('SAPISID')
    if not sapisid:
        return None
    # Only include auth-relevant cookies. All youtube.com + google.com cookies
    # combined exceed 190 KB which causes HTTP connection resets (header too large).
    slim = {k: v for k, v in cookies.items() if k in ESSENTIAL_COOKIES}
    cookie_str = '; '.join(f'{k}={v}' for k, v in slim.items())
    return json.dumps({
        'x-origin':        'https://music.youtube.com',
        'cookie':          cookie_str,
        # Must be present so ytmusicapi recognises this as BROWSER auth.
        # The value is overwritten with a fresh hash on every outgoing request.
        'authorization':   _sapisidhash(sapisid),
        'x-goog-authuser': '0',
    }, ensure_ascii=True)


def _extract_browser_cookies() -> Optional[dict]:
    """Try to extract YouTube cookies from Firefox, then Chrome/Chromium.

    We combine .google.com and .youtube.com cookies: SAPISID typically lives on
    .google.com while __Secure-3PAPISID lives on .youtube.com. youtube.com wins
    on any key collision.
    """
    import browser_cookie3
    for loader, name in [
        (browser_cookie3.firefox, 'Firefox'),
        (browser_cookie3.chrome, 'Chrome'),
        (browser_cookie3.chromium, 'Chromium'),
    ]:
        try:
            google_jar = loader(domain_name='.google.com')
            yt_jar    = loader(domain_name='.youtube.com')
            cookies = {c.name: c.value for c in google_jar}
            cookies.update({c.name: c.value for c in yt_jar})
            if cookies.get('__Secure-3PAPISID') or cookies.get('SAPISID'):
                logger.info('Browser cookies found via %s', name)
                return cookies
        except Exception as e:
            logger.debug('%s cookie extraction failed: %s', name, e)
    return None


class AuthManager:
    def __init__(self):
        self._ytmusic = None
        self._auth_thread: Optional[threading.Thread] = None
        self.on_auth_complete: Optional[Callable] = None
        self.on_auth_required: Optional[Callable] = None
        self._load_existing_auth()

    # ------------------------------------------------------------------
    # Public API
    # ------------------------------------------------------------------

    def is_authenticated(self) -> bool:
        return self._ytmusic is not None

    def get_ytmusic(self):
        return self._ytmusic

    def begin_auth(self) -> str:
        """Attempt authentication from browser cookies in a background thread.
        Emits on_auth_complete or on_auth_required when done.
        Returns a human-readable status string (not a URL)."""
        if self._auth_thread and self._auth_thread.is_alive():
            return 'auth_in_progress'

        self._auth_thread = threading.Thread(
            target=self._auth_from_browser,
            daemon=True,
            name='koda-browser-auth',
        )
        self._auth_thread.start()
        return 'detecting'

    def refresh_auth(self):
        """Re-extract cookies (call if auth starts failing)."""
        self.begin_auth()

    def clear_auth(self):
        self._ytmusic = None
        self._keyring_delete()
        if FALLBACK_PATH.exists():
            FALLBACK_PATH.unlink()
        logger.info('Auth cleared')

    # ------------------------------------------------------------------
    # Internals
    # ------------------------------------------------------------------

    def _auth_from_browser(self):
        cookies = _extract_browser_cookies()
        if not cookies:
            logger.warning('No browser cookies found — user must be logged into YouTube Music in Firefox or Chrome')
            if self.on_auth_required:
                self.on_auth_required()
            return

        auth_json = _build_auth_json(cookies)
        if not auth_json:
            logger.warning('Could not build auth headers from cookies (SAPISID missing)')
            if self.on_auth_required:
                self.on_auth_required()
            return

        # Fresh browser cookies: trust them if __Secure-3PAPISID is present.
        # Making an additional get_liked_songs() call here races with the previous
        # failed validation attempt and hits YouTube's rate limiter. The YTMusic()
        # constructor already validates the cookie structure and fetches a visitor
        # ID; any remaining expiry issues will surface on the first real library
        # call, where the user can trigger re-auth.
        ok = self._init_ytmusic(auth_json, validate=False)
        if ok:
            self._persist_auth(auth_json)
            if self.on_auth_complete:
                self.on_auth_complete()
        else:
            if self.on_auth_required:
                self.on_auth_required()

    def _load_existing_auth(self):
        # Always start with fresh browser cookies. Even when stored auth is
        # structurally valid (passes search), it may have too few cookies for
        # authenticated endpoints like liked songs (YouTube silently returns a
        # "Sign in" page if the session tokens are insufficient). A fresh
        # extraction takes ~1 s and guarantees library calls work.
        cookies = _extract_browser_cookies()
        if cookies:
            auth_json = _build_auth_json(cookies)
            if auth_json:
                ok = self._init_ytmusic(auth_json, validate=False)
                if ok:
                    self._persist_auth(auth_json)
                    return

        # Browser extraction unavailable — fall back to stored auth.
        auth_json = self._keyring_load()
        if auth_json is None and FALLBACK_PATH.exists():
            logger.warning('Keyring unavailable — using fallback %s', FALLBACK_PATH)
            auth_json = FALLBACK_PATH.read_text()
        if auth_json:
            ok = self._init_ytmusic(auth_json, validate=True)
            if ok:
                return
            logger.info('Stored auth stale, user must re-authenticate')

    def _init_ytmusic(self, auth_json: str, validate: bool = True) -> bool:
        from ytmusicapi import YTMusic
        tmp = None
        try:
            with tempfile.NamedTemporaryFile(mode='w', suffix='.json',
                                             delete=False, encoding='ascii') as fh:
                fh.write(auth_json)
                tmp = fh.name
            yt = YTMusic(tmp)
            if validate:
                # Light check: search works without auth but still confirms the
                # YTMusic object can communicate with YouTube's servers.
                yt.search('test', limit=1)
            self._ytmusic = yt
            logger.info('YTMusic authenticated (browser auth)')
            return True
        except Exception as exc:
            logger.warning('YTMusic init/validate failed: %s', exc)
            self._ytmusic = None
            return False
        finally:
            if tmp:
                try:
                    os.unlink(tmp)
                except OSError:
                    pass

    def _persist_auth(self, auth_json: str):
        try:
            self._keyring_save(auth_json)
        except Exception as exc:
            logger.warning('Keyring save failed (%s) — using fallback', exc)
            FALLBACK_PATH.parent.mkdir(parents=True, exist_ok=True)
            FALLBACK_PATH.write_text(auth_json)

    # ------------------------------------------------------------------
    # Keyring
    # ------------------------------------------------------------------

    def _keyring_load(self) -> Optional[str]:
        try:
            import secretstorage
            conn = secretstorage.dbus_init()
            col = secretstorage.get_default_collection(conn)
            items = list(col.search_items({'service': KEYRING_SERVICE, 'item': KEYRING_ITEM}))
            return items[0].get_secret().decode() if items else None
        except Exception as exc:
            logger.debug('Keyring load: %s', exc)
            return None

    def _keyring_save(self, auth_json: str):
        import secretstorage
        conn = secretstorage.dbus_init()
        col = secretstorage.get_default_collection(conn)
        col.create_item(
            KEYRING_SERVICE,
            {'service': KEYRING_SERVICE, 'item': KEYRING_ITEM},
            auth_json.encode(),
            replace=True,
        )

    def _keyring_delete(self):
        try:
            import secretstorage
            conn = secretstorage.dbus_init()
            col = secretstorage.get_default_collection(conn)
            for item in col.search_items({'service': KEYRING_SERVICE, 'item': KEYRING_ITEM}):
                item.delete()
        except Exception as exc:
            logger.debug('Keyring delete: %s', exc)
