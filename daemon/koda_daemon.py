#!/usr/bin/env python3
"""Kōda daemon — YouTube Music background service."""

import json
import logging
import signal
import sys
import threading
import time

import dbus
import dbus.service
import dbus.mainloop.glib
from gi.repository import GLib

from auth import AuthManager
from player import Player
from queue_manager import QueueManager
from mpris import MprisObject
from ytmusic_client import YTMusicClient

logging.basicConfig(
    level=logging.INFO,
    format='%(asctime)s [koda-daemon] %(levelname)s: %(message)s',
)
logger = logging.getLogger('koda-daemon')

BUS_NAME = 'net.koda.Player'
OBJECT_PATH = '/net/koda/Player'
INTERFACE = 'net.koda.Player'


class KodaPlayer(dbus.service.Object):
    def __init__(self, bus):
        bus_name = dbus.service.BusName(BUS_NAME, bus=bus)
        super().__init__(bus_name, OBJECT_PATH)

        self._auth = AuthManager()
        self._auth.on_auth_complete = lambda: GLib.idle_add(self._on_auth_complete)
        self._auth.on_auth_required = lambda: GLib.idle_add(self._on_auth_required)

        self._ytclient: YTMusicClient | None = None
        self._ytclient_lock = threading.Lock()  # only one ytmusicapi call at a time
        self._search_cache: dict[tuple, tuple[list, float]] = {}  # (q,type) → (results, ts)
        self._search_cache_ttl = 300  # 5 minutes
        self._queue_exhausted = False  # True after last track ends; cleared on new playback
        self._shuffle = False
        self._loop_status = 'None'   # 'None' | 'Track' | 'Playlist'

        self._queue = QueueManager()

        self._player = Player()
        self._player.on_track_ended = lambda: GLib.idle_add(self._on_track_ended)
        self._player.on_playback_state_changed = lambda playing: GLib.idle_add(
            self._on_playback_state_changed, playing
        )

        self._mpris = MprisObject(bus, self._player, self._queue)

        if self._auth.is_authenticated():
            self._ytclient = YTMusicClient(self._auth.get_ytmusic())

        try:
            self._player.start()
        except Exception as e:
            logger.error('Failed to start mpv: %s', e)

    # ------------------------------------------------------------------
    # Auth
    # ------------------------------------------------------------------

    def _on_auth_complete(self):
        logger.info('Auth complete — emitting AuthComplete signal')
        ytmusic = self._auth.get_ytmusic()
        if ytmusic:
            self._ytclient = YTMusicClient(ytmusic)
        self.AuthComplete()
        return False

    def _on_auth_required(self):
        logger.info('Auth required — emitting AuthRequired signal')
        self.AuthRequired()
        return False

    @dbus.service.method(INTERFACE, in_signature='', out_signature='b')
    def GetAuthStatus(self):
        return dbus.Boolean(self._auth.is_authenticated())

    @dbus.service.method(INTERFACE, in_signature='', out_signature='s')
    def BeginAuth(self):
        """Trigger browser cookie detection. Returns 'detecting' immediately;
        AuthComplete or AuthRequired signal fires when done."""
        status = self._auth.begin_auth()
        logger.info('BeginAuth() started, status=%s', status)
        return status

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def SignOut(self):
        self._auth.clear_auth()
        self.AuthRequired()

    # ------------------------------------------------------------------
    # Search & library (Phase 4)
    # ------------------------------------------------------------------

    @dbus.service.method(INTERFACE, in_signature='ss', out_signature='s',
                         async_callbacks=('_return_cb', '_error_cb'))
    def Search(self, query, filter_type, _return_cb, _error_cb):
        query, filter_type = str(query).strip(), str(filter_type).strip()
        if not query or not self._ytclient:
            _return_cb(json.dumps([]))
            return
        cache_key = (query, filter_type)
        cached = self._search_cache.get(cache_key)
        if cached and time.monotonic() - cached[1] < self._search_cache_ttl:
            _return_cb(json.dumps(cached[0]))
            return

        def _do():
            with self._ytclient_lock:
                try:
                    results = self._ytclient.search(query, filter_type)
                    self._search_cache[cache_key] = (results, time.monotonic())
                    GLib.idle_add(_return_cb, json.dumps(results))
                except Exception as e:
                    logger.error('Search error: %s', e)
                    GLib.idle_add(_return_cb, json.dumps([]))

        threading.Thread(target=_do, daemon=True, name='koda-search').start()

    @dbus.service.method(INTERFACE, in_signature='s', out_signature='s',
                         async_callbacks=('_return_cb', '_error_cb'))
    def GetLibrary(self, section, _return_cb, _error_cb):
        section = str(section)
        if not self._ytclient:
            _return_cb(json.dumps([]))
            return

        def _do():
            with self._ytclient_lock:
                try:
                    if section == 'liked':
                        result = self._ytclient.get_library_songs()
                    elif section == 'playlists':
                        result = self._ytclient.get_library_playlists()
                    else:
                        result = []
                    GLib.idle_add(_return_cb, json.dumps(result))
                except Exception as e:
                    logger.error('GetLibrary(%s) error: %s', section, e)
                    GLib.idle_add(_return_cb, json.dumps([]))

        threading.Thread(target=_do, daemon=True, name='koda-library').start()

    @dbus.service.method(INTERFACE, in_signature='s', out_signature='s',
                         async_callbacks=('_return_cb', '_error_cb'))
    def GetPlaylistTracks(self, playlistId, _return_cb, _error_cb):
        playlistId = str(playlistId)
        if not self._ytclient:
            _return_cb(json.dumps([]))
            return

        def _do():
            with self._ytclient_lock:
                try:
                    result = self._ytclient.get_playlist_tracks(playlistId)
                    GLib.idle_add(_return_cb, json.dumps(result))
                except Exception as e:
                    logger.error('GetPlaylistTracks(%s) error: %s', playlistId, e)
                    GLib.idle_add(_return_cb, json.dumps([]))

        threading.Thread(target=_do, daemon=True, name='koda-playlist').start()

    # ------------------------------------------------------------------
    # Queue
    # ------------------------------------------------------------------

    @dbus.service.method(INTERFACE, in_signature='s', out_signature='i',
                         async_callbacks=('_return_cb', '_error_cb'))
    def AddPlaylistToQueue(self, playlistId, _return_cb, _error_cb):
        """Fetch all tracks from a playlist and append them to the queue.
        Returns the number of tracks added."""
        playlistId = str(playlistId)
        if not self._ytclient:
            _return_cb(dbus.Int32(0))
            return

        def _do():
            with self._ytclient_lock:
                try:
                    tracks = self._ytclient.get_playlist_tracks(playlistId)
                except Exception as e:
                    logger.error('AddPlaylistToQueue(%s) error: %s', playlistId, e)
                    GLib.idle_add(_return_cb, dbus.Int32(0))
                    return

            def _enqueue():
                was_empty = len(self._queue) == 0
                start_pb = was_empty or self._queue_exhausted
                for t in tracks:
                    self._queue.add(t)
                self.QueueChanged()
                if start_pb and tracks:
                    self._queue_exhausted = False
                    if not was_empty:
                        self._queue.jump_to(len(self._queue) - len(tracks))
                    self._start_current_track()
                _return_cb(dbus.Int32(len(tracks)))

            GLib.idle_add(_enqueue)

        threading.Thread(target=_do, daemon=True, name='koda-pl-enqueue').start()

    # ------------------------------------------------------------------
    # Queue
    # ------------------------------------------------------------------

    @dbus.service.method(INTERFACE, in_signature='', out_signature='s')
    def GetQueue(self):
        return json.dumps(self._queue.get_queue())

    @dbus.service.method(INTERFACE, in_signature='s', out_signature='')
    def AddToQueue(self, videoId):
        videoId = str(videoId)
        logger.info('AddToQueue(%s)', videoId)
        # Try to get real metadata; fall back to minimal dict
        track = None
        if self._ytclient:
            # Check recent search cache first (avoids extra network call)
            for (results, _) in self._search_cache.values():
                for r in results:
                    if r.get('videoId') == videoId:
                        track = r
                        break
                if track:
                    break
            if not track:
                track = self._ytclient.get_song(videoId)
        if not track:
            track = {
                'videoId': videoId, 'title': videoId, 'artist': '',
                'album': '', 'duration': 0, 'artUrl': '', 'artUrlRemote': '',
                'type': 'song', 'explicit': False, 'liked': False,
            }
        was_empty = len(self._queue) == 0
        start_playback = was_empty or self._queue_exhausted
        self._queue.add(track)
        logger.info('Queue now has %d track(s)', len(self._queue))
        self.QueueChanged()
        if start_playback:
            self._queue_exhausted = False
            if not was_empty:
                # Jump to the newly added track (queue was exhausted; old tracks already played)
                self._queue.jump_to(len(self._queue) - 1)
            GLib.idle_add(self._start_current_track)

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def ClearQueue(self):
        # Keep the current track so playback continues; only upcoming tracks are removed.
        self._queue.clear_keeping_current()
        self.QueueChanged()

    @dbus.service.method(INTERFACE, in_signature='i', out_signature='')
    def RemoveFromQueue(self, pos):
        self._queue.remove(int(pos))
        self.QueueChanged()

    @dbus.service.method(INTERFACE, in_signature='ii', out_signature='')
    def ReorderQueue(self, from_pos, to_pos):
        self._queue.reorder(int(from_pos), int(to_pos))
        self.QueueChanged()

    @dbus.service.method(INTERFACE, in_signature='i', out_signature='')
    def JumpTo(self, pos):
        track = self._queue.jump_to(int(pos))
        if track:
            self._queue_exhausted = False
            GLib.idle_add(self._start_current_track)

    # ------------------------------------------------------------------
    # Playback
    # ------------------------------------------------------------------

    @dbus.service.method(INTERFACE, in_signature='', out_signature='s')
    def GetNowPlaying(self):
        track = self._queue.get_current()
        if not track:
            return json.dumps({})
        return json.dumps({
            **track,
            'isPlaying':       not self._player.is_paused(),
            'position':        self._player.get_position(),
            'duration':        self._player.get_duration() or track.get('duration', 0),
            'volume':          self._player.get_volume(),
            'currentPosition': self._queue.get_current_index(),
            'shuffle':         self._shuffle,
            'loopStatus':      self._loop_status,
        })

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def Play(self):
        if self._queue_exhausted and self._queue.get_current():
            self._queue_exhausted = False
            GLib.idle_add(self._start_current_track)
        elif self._queue.get_current():
            self._player.play()

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def Pause(self):
        self._player.pause()

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def PlayPause(self):
        if self._queue_exhausted and self._queue.get_current():
            self._queue_exhausted = False
            GLib.idle_add(self._start_current_track)
        else:
            self._player.play_pause()

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def Next(self):
        track = self._queue.next()
        if track:
            self._player.play_video(track['videoId'])
            self._emit_track_changed(track)

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def Previous(self):
        track = self._queue.previous()
        if track:
            self._player.play_video(track['videoId'])
            self._emit_track_changed(track)

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def ToggleShuffle(self):
        self._shuffle = not self._shuffle
        logger.info('Shuffle: %s', self._shuffle)

    @dbus.service.method(INTERFACE, in_signature='', out_signature='')
    def CycleRepeat(self):
        states = ['None', 'Track', 'Playlist']
        self._loop_status = states[(states.index(self._loop_status) + 1) % 3]
        logger.info('LoopStatus: %s', self._loop_status)

    @dbus.service.method(INTERFACE, in_signature='d', out_signature='')
    def Seek(self, position_seconds):
        self._player.seek(float(position_seconds))

    @dbus.service.method(INTERFACE, in_signature='d', out_signature='')
    def SetVolume(self, volume):
        self._player.set_volume(float(volume))

    # ------------------------------------------------------------------
    # Internal playback helpers
    # ------------------------------------------------------------------

    def _start_current_track(self):
        track = self._queue.get_current()
        logger.info('_start_current_track: track=%s', track.get('videoId') if track else None)
        if track:
            try:
                self._player.play_video(track['videoId'])
                logger.info('play_video returned, emitting track changed')
                self._emit_track_changed(track)
            except Exception as e:
                logger.error('Failed to play %s: %s', track.get('videoId'), e)
        return False

    def _on_track_ended(self):
        logger.info('Track ended (shuffle=%s loop=%s)', self._shuffle, self._loop_status)

        if self._loop_status == 'Track':
            track = self._queue.get_current()
            if track:
                try:
                    self._player.play_video(track['videoId'])
                except Exception as e:
                    logger.error('Failed to repeat track: %s', e)
            return False

        track = self._queue.next_random() if self._shuffle else self._queue.next()

        if track is None and self._loop_status == 'Playlist':
            track = self._queue.jump_to(0)

        if track:
            try:
                self._player.play_video(track['videoId'])
                self._emit_track_changed(track)
            except Exception as e:
                logger.error('Failed to play next track: %s', e)
        else:
            self._queue_exhausted = True
            self._mpris.notify_stopped()
        self.QueueChanged()
        return False

    def _on_playback_state_changed(self, is_playing: bool):
        if is_playing:
            self._queue_exhausted = False
        self.PlaybackStateChanged(dbus.Boolean(is_playing))
        self._mpris.notify_playback_changed(is_playing)
        return False

    def _emit_track_changed(self, track: dict):
        self.TrackChanged(json.dumps(track))
        self._mpris.notify_track_changed()
        self.QueueChanged()

    # ------------------------------------------------------------------
    # Signals
    # ------------------------------------------------------------------

    @dbus.service.signal(INTERFACE, signature='')
    def AuthComplete(self):
        pass

    @dbus.service.signal(INTERFACE, signature='')
    def AuthRequired(self):
        pass

    @dbus.service.signal(INTERFACE, signature='s')
    def TrackChanged(self, track_json):
        pass

    @dbus.service.signal(INTERFACE, signature='b')
    def PlaybackStateChanged(self, is_playing):
        pass

    @dbus.service.signal(INTERFACE, signature='')
    def QueueChanged(self):
        pass


def main():
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)

    try:
        bus = dbus.SessionBus()
    except dbus.exceptions.DBusException as e:
        logger.error('Failed to connect to session bus: %s', e)
        sys.exit(1)

    koda = KodaPlayer(bus)  # noqa: F841 — kept alive by mainloop

    loop = GLib.MainLoop()

    def handle_shutdown(signum, frame):
        logger.info('Received signal %d, shutting down…', signum)
        koda._player.stop()
        loop.quit()

    signal.signal(signal.SIGTERM, handle_shutdown)
    signal.signal(signal.SIGINT, handle_shutdown)

    logger.info('Kōda daemon ready')
    loop.run()
    logger.info('Kōda daemon stopped')


if __name__ == '__main__':
    main()
