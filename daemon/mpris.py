"""MPRIS2 DBus interface — enables KDE media keys and OSD."""

import logging

import dbus
import dbus.service

logger = logging.getLogger('koda-daemon.mpris')

BUS_NAME = 'org.mpris.MediaPlayer2.koda'
OBJECT_PATH = '/org/mpris/MediaPlayer2'
ROOT_IFACE = 'org.mpris.MediaPlayer2'
PLAYER_IFACE = 'org.mpris.MediaPlayer2.Player'
PROPS_IFACE = 'org.freedesktop.DBus.Properties'


class MprisObject(dbus.service.Object):
    """Implements both org.mpris.MediaPlayer2 and org.mpris.MediaPlayer2.Player
    on a single DBus object at /org/mpris/MediaPlayer2."""

    def __init__(self, bus, player, queue_manager):
        bus_name = dbus.service.BusName(BUS_NAME, bus=bus)
        super().__init__(bus_name, OBJECT_PATH)
        self._player = player
        self._queue = queue_manager

    # ------------------------------------------------------------------
    # org.freedesktop.DBus.Properties
    # ------------------------------------------------------------------

    @dbus.service.method(PROPS_IFACE, in_signature='ss', out_signature='v')
    def Get(self, interface, prop):
        props = self._all_props(interface)
        if prop not in props:
            raise dbus.exceptions.DBusException(
                f'Property {prop} not found on {interface}',
                name='org.freedesktop.DBus.Error.InvalidArgs',
            )
        return props[prop]

    @dbus.service.method(PROPS_IFACE, in_signature='s', out_signature='a{sv}')
    def GetAll(self, interface):
        return dbus.Dictionary(self._all_props(interface), signature='sv')

    @dbus.service.method(PROPS_IFACE, in_signature='ssv', out_signature='')
    def Set(self, interface, prop, value):
        if interface == PLAYER_IFACE and prop == 'Volume':
            self._player.set_volume(float(value))

    @dbus.service.signal(PROPS_IFACE, signature='sa{sv}as')
    def PropertiesChanged(self, interface, changed, invalidated):
        pass

    # ------------------------------------------------------------------
    # org.mpris.MediaPlayer2 (app-level)
    # ------------------------------------------------------------------

    @dbus.service.method(ROOT_IFACE)
    def Raise(self):
        pass

    @dbus.service.method(ROOT_IFACE)
    def Quit(self):
        pass

    # ------------------------------------------------------------------
    # org.mpris.MediaPlayer2.Player
    # ------------------------------------------------------------------

    @dbus.service.method(PLAYER_IFACE)
    def Play(self):
        self._player.play()

    @dbus.service.method(PLAYER_IFACE)
    def Pause(self):
        self._player.pause()

    @dbus.service.method(PLAYER_IFACE)
    def PlayPause(self):
        self._player.play_pause()

    @dbus.service.method(PLAYER_IFACE)
    def Stop(self):
        self._player.pause()

    @dbus.service.method(PLAYER_IFACE)
    def Next(self):
        track = self._queue.next()
        if track:
            self._player.play_video(track['videoId'])
            self._emit_track_changed()

    @dbus.service.method(PLAYER_IFACE)
    def Previous(self):
        track = self._queue.previous()
        if track:
            self._player.play_video(track['videoId'])
            self._emit_track_changed()

    @dbus.service.method(PLAYER_IFACE, in_signature='x')
    def Seek(self, offset_us: int):
        new_pos = self._player.get_position() + offset_us / 1_000_000
        self._player.seek(new_pos)
        self.Seeked(int(new_pos * 1_000_000))

    @dbus.service.method(PLAYER_IFACE, in_signature='ox')
    def SetPosition(self, track_id, position_us: int):
        self._player.seek(position_us / 1_000_000)
        self.Seeked(position_us)

    @dbus.service.method(PLAYER_IFACE, in_signature='s')
    def OpenUri(self, uri: str):
        pass

    @dbus.service.signal(PLAYER_IFACE, signature='x')
    def Seeked(self, position_us: int):
        pass

    # ------------------------------------------------------------------
    # Notification helpers (called from daemon callbacks)
    # ------------------------------------------------------------------

    def notify_stopped(self):
        """Call when the queue is exhausted and playback has truly ended."""
        self.PropertiesChanged(
            PLAYER_IFACE,
            dbus.Dictionary({'PlaybackStatus': dbus.String('Stopped')}, signature='sv'),
            dbus.Array([], signature='s'),
        )

    def notify_playback_changed(self, is_playing: bool):
        track = self._queue.get_current()
        changed = {
            'PlaybackStatus': dbus.String('Playing' if is_playing else 'Paused'),
            'Metadata': dbus.Dictionary(self._build_metadata(track), signature='sv'),
            'Volume': dbus.Double(self._player.get_volume()),
        }
        self.PropertiesChanged(
            PLAYER_IFACE,
            dbus.Dictionary(changed, signature='sv'),
            dbus.Array([], signature='s'),
        )

    def notify_track_changed(self):
        track = self._queue.get_current()
        changed = {
            'PlaybackStatus': dbus.String('Playing'),
            'Metadata': dbus.Dictionary(self._build_metadata(track), signature='sv'),
            'CanGoNext': dbus.Boolean(self._queue.get_current_index() + 1 < len(self._queue)),
            'CanGoPrevious': dbus.Boolean(self._queue.get_current_index() > 0),
        }
        self.PropertiesChanged(
            PLAYER_IFACE,
            dbus.Dictionary(changed, signature='sv'),
            dbus.Array([], signature='s'),
        )

    # ------------------------------------------------------------------
    # Internal property builders
    # ------------------------------------------------------------------

    def _all_props(self, interface: str) -> dict:
        if interface == ROOT_IFACE:
            return {
                'CanQuit':            dbus.Boolean(False),
                'CanRaise':           dbus.Boolean(False),
                'HasTrackList':       dbus.Boolean(False),
                'Identity':           dbus.String('Kōda'),
                'SupportedUriSchemes': dbus.Array([], signature='s'),
                'SupportedMimeTypes': dbus.Array([], signature='s'),
            }
        if interface == PLAYER_IFACE:
            return self._player_props()
        return {}

    def _player_props(self) -> dict:
        track = self._queue.get_current()
        idx = self._queue.get_current_index()
        total = len(self._queue)

        if track and not self._player.is_paused():
            status = 'Playing'
        elif track:
            status = 'Paused'
        else:
            status = 'Stopped'

        return {
            'PlaybackStatus': dbus.String(status),
            'LoopStatus':     dbus.String('None'),
            'Rate':           dbus.Double(1.0),
            'Shuffle':        dbus.Boolean(False),
            'Metadata':       dbus.Dictionary(self._build_metadata(track), signature='sv'),
            'Volume':         dbus.Double(self._player.get_volume()),
            'Position':       dbus.Int64(int(self._player.get_position() * 1_000_000)),
            'MinimumRate':    dbus.Double(1.0),
            'MaximumRate':    dbus.Double(1.0),
            'CanGoNext':      dbus.Boolean(idx + 1 < total),
            'CanGoPrevious':  dbus.Boolean(idx > 0),
            'CanPlay':        dbus.Boolean(track is not None),
            'CanPause':       dbus.Boolean(track is not None),
            'CanSeek':        dbus.Boolean(True),
            'CanControl':     dbus.Boolean(True),
        }

    def _build_metadata(self, track: dict | None) -> dict:
        no_track = dbus.ObjectPath('/org/mpris/MediaPlayer2/TrackList/NoTrack')
        if not track:
            return {'mpris:trackid': no_track}

        video_id = track.get('videoId', '')
        art_url = track.get('artUrl') or track.get('artUrlRemote', '')

        return {
            'mpris:trackid': dbus.ObjectPath(f'/net/koda/track/{video_id.replace("-", "_")}'),
            'xesam:title':   dbus.String(track.get('title', 'Unknown')),
            'xesam:artist':  dbus.Array([dbus.String(track.get('artist', ''))], signature='s'),
            'xesam:album':   dbus.String(track.get('album', '')),
            'mpris:length':  dbus.Int64(int(track.get('duration', 0) * 1_000_000)),
            'mpris:artUrl':  dbus.String(art_url),
        }

    def _emit_track_changed(self):
        self.notify_track_changed()
