"""In-memory queue with SQLite persistence."""

import json
import logging
import random
import sqlite3
from pathlib import Path
from typing import Optional

logger = logging.getLogger('koda-daemon.queue')

DB_PATH = Path.home() / '.local' / 'share' / 'koda' / 'queue.db'


class QueueManager:
    def __init__(self):
        self._queue: list[dict] = []
        self._current: int = -1
        self._db = self._init_db()
        self._restore()

    # ------------------------------------------------------------------
    # Setup
    # ------------------------------------------------------------------

    def _init_db(self) -> sqlite3.Connection:
        DB_PATH.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(DB_PATH), check_same_thread=False)
        conn.execute('''
            CREATE TABLE IF NOT EXISTS queue (
                position INTEGER PRIMARY KEY,
                track_json TEXT NOT NULL
            )
        ''')
        conn.execute('''
            CREATE TABLE IF NOT EXISTS state (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
        ''')
        conn.commit()
        return conn

    def _restore(self):
        try:
            rows = self._db.execute(
                'SELECT track_json FROM queue ORDER BY position'
            ).fetchall()
            self._queue = [json.loads(r[0]) for r in rows]
            row = self._db.execute(
                "SELECT value FROM state WHERE key='current'"
            ).fetchone()
            self._current = int(row[0]) if row else -1
            logger.info('Restored queue: %d tracks, current=%d', len(self._queue), self._current)
        except Exception as e:
            logger.error('Failed to restore queue: %s', e)

    def _persist(self):
        try:
            self._db.execute('DELETE FROM queue')
            for i, track in enumerate(self._queue):
                self._db.execute('INSERT INTO queue VALUES (?, ?)', (i, json.dumps(track)))
            self._db.execute(
                "INSERT OR REPLACE INTO state VALUES ('current', ?)",
                (str(self._current),)
            )
            self._db.commit()
        except Exception as e:
            logger.error('Failed to persist queue: %s', e)

    # ------------------------------------------------------------------
    # Read
    # ------------------------------------------------------------------

    def get_queue(self) -> list[dict]:
        return [dict(t, position=i) for i, t in enumerate(self._queue)]

    def get_current(self) -> Optional[dict]:
        if 0 <= self._current < len(self._queue):
            return dict(self._queue[self._current], position=self._current)
        return None

    def get_current_index(self) -> int:
        return self._current

    def __len__(self) -> int:
        return len(self._queue)

    # ------------------------------------------------------------------
    # Mutations
    # ------------------------------------------------------------------

    def add(self, track: dict) -> int:
        self._queue.append(track)
        if self._current < 0:
            self._current = 0
        pos = len(self._queue) - 1
        self._persist()
        return pos

    def remove(self, position: int):
        if not (0 <= position < len(self._queue)):
            return
        self._queue.pop(position)
        if self._current >= len(self._queue):
            self._current = len(self._queue) - 1
        elif self._current > position:
            self._current -= 1
        self._persist()

    def reorder(self, from_pos: int, to_pos: int):
        n = len(self._queue)
        if not (0 <= from_pos < n and 0 <= to_pos < n):
            return
        track = self._queue.pop(from_pos)
        self._queue.insert(to_pos, track)
        if self._current == from_pos:
            self._current = to_pos
        elif from_pos < self._current <= to_pos:
            self._current -= 1
        elif to_pos <= self._current < from_pos:
            self._current += 1
        self._persist()

    def clear(self):
        self._queue.clear()
        self._current = -1
        self._persist()

    def clear_keeping_current(self):
        """Remove all tracks except the one currently playing."""
        current = self.get_current()
        if current:
            track_data = {k: v for k, v in current.items() if k != 'position'}
            self._queue = [track_data]
            self._current = 0
        else:
            self._queue.clear()
            self._current = -1
        self._persist()

    # ------------------------------------------------------------------
    # Navigation
    # ------------------------------------------------------------------

    def next(self) -> Optional[dict]:
        if self._current + 1 < len(self._queue):
            self._current += 1
            self._persist()
            return self.get_current()
        return None

    def next_random(self) -> Optional[dict]:
        n = len(self._queue)
        if n == 0:
            return None
        choices = [i for i in range(n) if i != self._current]
        self._current = random.choice(choices) if choices else self._current
        self._persist()
        return self.get_current()

    def previous(self) -> Optional[dict]:
        if self._current > 0:
            self._current -= 1
            self._persist()
            return self.get_current()
        return None

    def jump_to(self, position: int) -> Optional[dict]:
        if 0 <= position < len(self._queue):
            self._current = position
            self._persist()
            return self.get_current()
        return None
