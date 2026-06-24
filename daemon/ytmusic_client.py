"""ytmusicapi wrapper — all methods return plain JSON-serializable dicts."""

import logging
import time
from typing import Optional

logger = logging.getLogger('koda-daemon.ytmusic')


def _best_thumb(thumbnails: list) -> str:
    if not thumbnails:
        return ''
    # Prefer the largest thumbnail
    return thumbnails[-1].get('url', '')


def _normalise_song(item: dict) -> dict:
    artists = item.get('artists') or []
    artist = artists[0]['name'] if artists else ''
    album_obj = item.get('album') or {}
    thumbnails = item.get('thumbnails') or []
    return {
        'videoId':      item.get('videoId', ''),
        'title':        item.get('title', ''),
        'artist':       artist,
        'album':        album_obj.get('name', '') if isinstance(album_obj, dict) else '',
        'duration':     item.get('duration_seconds') or 0,
        'artUrl':       '',
        'artUrlRemote': _best_thumb(thumbnails),
        'type':         'song',
        'explicit':     bool(item.get('isExplicit', False)),
        'liked':        False,
    }


def _normalise_playlist(item: dict) -> dict:
    thumbnails = item.get('thumbnails') or []
    return {
        'playlistId':   item.get('playlistId', ''),
        'title':        item.get('title', ''),
        'count':        item.get('count') or item.get('trackCount') or 0,
        'artUrlRemote': _best_thumb(thumbnails),
        'type':         'playlist',
    }


class YTMusicClient:
    def __init__(self, ytmusic):
        self._yt = ytmusic

    # ------------------------------------------------------------------
    # Search
    # ------------------------------------------------------------------

    def search(self, query: str, filter_type: str = 'songs') -> list[dict]:
        """Search YouTube Music. filter_type: songs | albums | playlists | podcasts"""
        yt_filter_map = {
            'songs':     'songs',
            'albums':    'albums',
            'playlists': 'playlists',
            'podcasts':  'podcasts',
            'all':       None,
        }
        yt_filter = yt_filter_map.get(filter_type, 'songs')
        try:
            results = self._yt.search(query, filter=yt_filter, limit=25)
        except Exception as e:
            logger.error('search(%r, %r) failed: %s', query, filter_type, e)
            return []

        out = []
        for item in results:
            try:
                result_type = (item.get('resultType') or '').lower()
                if result_type == 'song' or filter_type in ('songs', 'all'):
                    if item.get('videoId'):
                        out.append(_normalise_song(item))
                elif result_type == 'album':
                    out.append({
                        'browseId':     item.get('browseId', ''),
                        'title':        item.get('title', ''),
                        'artist':       (item.get('artists') or [{}])[0].get('name', ''),
                        'year':         str(item.get('year', '')),
                        'artUrlRemote': _best_thumb(item.get('thumbnails') or []),
                        'type':         'album',
                    })
                elif result_type == 'playlist':
                    out.append(_normalise_playlist(item))
            except Exception as e:
                logger.debug('Skipping malformed search result: %s', e)
        return out

    # ------------------------------------------------------------------
    # Song
    # ------------------------------------------------------------------

    def get_song(self, video_id: str) -> Optional[dict]:
        """Return a normalised track dict for a single videoId."""
        try:
            data = self._yt.get_song(video_id)
            details = data.get('videoDetails', {})
            thumbnails = (
                details.get('thumbnail', {}).get('thumbnails')
                or data.get('thumbnails')
                or []
            )
            return {
                'videoId':      details.get('videoId', video_id),
                'title':        details.get('title', video_id),
                'artist':       details.get('author', ''),
                'album':        '',
                'duration':     int(details.get('lengthSeconds') or 0),
                'artUrl':       '',
                'artUrlRemote': _best_thumb(thumbnails),
                'type':         'song',
                'explicit':     False,
                'liked':        False,
            }
        except Exception as e:
            logger.error('get_song(%r) failed: %s', video_id, e)
            return None

    # ------------------------------------------------------------------
    # Library
    # ------------------------------------------------------------------

    def get_library_songs(self, limit: int = 100) -> list[dict]:
        last_exc = None
        for attempt in range(3):
            try:
                results = self._yt.get_liked_songs(limit=limit)
                tracks = results.get('tracks') or []
                return [_normalise_song(t) for t in tracks if t.get('videoId')]
            except Exception as e:
                last_exc = e
                if attempt < 2:
                    time.sleep(1.5 * (attempt + 1))
        logger.error('get_library_songs failed after retries: %s', last_exc)
        return []

    def get_library_playlists(self, limit: int = 50) -> list[dict]:
        last_exc = None
        for attempt in range(3):
            try:
                results = self._yt.get_library_playlists(limit=limit)
                return [_normalise_playlist(p) for p in results]
            except Exception as e:
                last_exc = e
                if attempt < 2:
                    time.sleep(1.5 * (attempt + 1))
        logger.error('get_library_playlists failed after retries: %s', last_exc)
        return []

    def get_playlist_tracks(self, playlist_id: str) -> list[dict]:
        last_exc = None
        for attempt in range(3):
            try:
                data = self._yt.get_playlist(playlist_id, limit=100)
                tracks = data.get('tracks') or []
                return [_normalise_song(t) for t in tracks if t.get('videoId')]
            except Exception as e:
                last_exc = e
                if attempt < 2:
                    time.sleep(1.5 * (attempt + 1))
        logger.error('get_playlist_tracks(%r) failed after retries: %s', playlist_id, last_exc)
        return []
