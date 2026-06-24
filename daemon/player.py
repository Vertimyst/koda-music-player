"""mpv subprocess management. mpv streams YouTube URLs directly via its
built-in yt-dlp integration — no downloading, no separate URL resolution."""

import json
import logging
import os
import select
import socket
import subprocess
import threading
import time
from pathlib import Path
from typing import Callable, Optional

logger = logging.getLogger('koda-daemon.player')


class Player:
    def __init__(self):
        uid = os.getuid()
        self._sock_path = f'/run/user/{uid}/koda-mpv.sock'
        self._mpv_proc: Optional[subprocess.Popen] = None
        self._sock: Optional[socket.socket] = None

        self._send_lock = threading.Lock()
        self._req_lock = threading.Lock()
        self._next_req_id = 0
        self._pending: dict[int, tuple[threading.Event, dict]] = {}

        self._running = False
        self._reader_thread: Optional[threading.Thread] = None

        # Tracks whether a file is actively loaded/playing.
        # mpv returns pause=false even when idle (no file), so we can't rely
        # on the pause property alone to detect "stopped after track end".
        self._stopped = True

        # Set by the daemon to marshal callbacks onto the GLib loop
        self.on_track_ended: Optional[Callable] = None
        self.on_playback_state_changed: Optional[Callable[[bool], None]] = None

    # ------------------------------------------------------------------
    # Lifecycle
    # ------------------------------------------------------------------

    def start(self):
        sock_path = Path(self._sock_path)
        if sock_path.exists():
            sock_path.unlink()

        self._mpv_proc = subprocess.Popen(
            [
                'mpv', '--no-video', '--no-terminal',
                '--idle=yes',
                f'--input-ipc-server={self._sock_path}',
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        # Wait for socket to appear (up to 3 s)
        for _ in range(30):
            if sock_path.exists():
                break
            time.sleep(0.1)
        else:
            raise RuntimeError('mpv IPC socket did not appear — is mpv installed?')

        self._sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._sock.connect(self._sock_path)

        self._running = True
        self._reader_thread = threading.Thread(
            target=self._reader_loop, daemon=True, name='koda-mpv-reader'
        )
        self._reader_thread.start()

        # Observe pause state so we get property-change events
        self._command(['observe_property', 1, 'pause'])
        logger.info('mpv started (pid %d)', self._mpv_proc.pid)

    def stop_playback(self):
        """Stop current track and return mpv to idle — keeps the process alive."""
        self._stopped = True
        self._command(['stop'])

    def stop(self):
        self._stopped = True
        self._running = False
        if self._sock:
            try:
                self._sock.close()
            except OSError:
                pass
            self._sock = None
        if self._mpv_proc:
            self._mpv_proc.terminate()
            self._mpv_proc = None

    # ------------------------------------------------------------------
    # Playback control
    # ------------------------------------------------------------------

    def play_video(self, video_id: str):
        self._stopped = False
        yt_url = f'https://music.youtube.com/watch?v={video_id}'
        logger.info('play_video: sending loadfile %s', yt_url)
        self._command(['loadfile', yt_url, 'replace'])
        self._command(['set_property', 'pause', False])
        logger.info('play_video: commands sent')

    def play(self):
        self._stopped = False
        self._command(['set_property', 'pause', False])

    def pause(self):
        self._command(['set_property', 'pause', True])

    def play_pause(self):
        paused = self.get_property('pause')
        self._command(['set_property', 'pause', not bool(paused)])

    def seek(self, position_seconds: float):
        self._command(['seek', position_seconds, 'absolute'])

    def set_volume(self, volume: float):
        """volume in [0.0, 1.0]"""
        self._command(['set_property', 'volume', max(0.0, min(1.0, volume)) * 100])

    # ------------------------------------------------------------------
    # State queries
    # ------------------------------------------------------------------

    def is_paused(self) -> bool:
        if self._stopped:
            return True
        return bool(self.get_property('pause'))

    def get_position(self) -> float:
        val = self.get_property('time-pos')
        return float(val) if val is not None else 0.0

    def get_duration(self) -> float:
        val = self.get_property('duration')
        return float(val) if val is not None else 0.0

    def get_volume(self) -> float:
        val = self.get_property('volume')
        return float(val) / 100.0 if val is not None else 1.0

    def get_property(self, name: str, timeout: float = 2.0):
        if not self._sock:
            return None
        with self._req_lock:
            req_id = self._next_req_id
            self._next_req_id += 1
        ev = threading.Event()
        holder: dict = {}
        with self._req_lock:
            self._pending[req_id] = (ev, holder)
        self._send(json.dumps({'command': ['get_property', name], 'request_id': req_id}) + '\n')
        ev.wait(timeout)
        with self._req_lock:
            self._pending.pop(req_id, None)
        return holder.get('data')

    # ------------------------------------------------------------------
    # IPC internals
    # ------------------------------------------------------------------

    def _command(self, args):
        self._send(json.dumps({'command': args}) + '\n')

    def _send(self, data: str):
        if not self._sock:
            return
        try:
            with self._send_lock:
                self._sock.sendall(data.encode())
        except OSError as e:
            logger.warning('mpv send error: %s', e)

    def _reader_loop(self):
        buf = b''
        while self._running and self._sock:
            try:
                rlist, _, _ = select.select([self._sock], [], [], 0.5)
                if not rlist:
                    continue
                chunk = self._sock.recv(4096)
                if not chunk:
                    break
                buf += chunk
                while b'\n' in buf:
                    line, buf = buf.split(b'\n', 1)
                    line = line.strip()
                    if line:
                        self._handle_message(line.decode('utf-8', errors='replace'))
            except OSError:
                break
            except Exception as e:
                if self._running:
                    logger.debug('mpv reader: %s', e)

    def _handle_message(self, line: str):
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            return

        req_id = msg.get('request_id')
        if req_id is not None:
            with self._req_lock:
                pending = self._pending.get(req_id)
            if pending:
                ev, holder = pending
                holder['data'] = msg.get('data')
                ev.set()
            return

        event = msg.get('event')
        if event == 'end-file' and msg.get('reason') == 'eof':
            self._stopped = True
            if self.on_track_ended:
                self.on_track_ended()
        elif event == 'property-change' and msg.get('name') == 'pause':
            is_playing = not bool(msg.get('data', True))
            if self.on_playback_state_changed:
                self.on_playback_state_changed(is_playing)

