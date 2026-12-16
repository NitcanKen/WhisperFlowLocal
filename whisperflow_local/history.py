"""SQLite-backed transcription history."""
import json
import sqlite3
import threading
import time

from . import paths

_SCHEMA = """
CREATE TABLE IF NOT EXISTS transcriptions (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    ts REAL NOT NULL,
    raw TEXT NOT NULL,
    formatted TEXT NOT NULL,
    app TEXT,
    profile TEXT,
    engine TEXT NOT NULL DEFAULT ''
);
"""
_FILTER = (" WHERE ?1 = '' OR instr(lower(raw), lower(?1)) "
           "OR instr(lower(formatted), lower(?1)) OR instr(lower(app), lower(?1)) "
           "ORDER BY ts DESC, id DESC")
_CHOSEN = " WHERE id IN (SELECT value FROM json_each(?))"


class History:
    def __init__(self, db_path: str = paths.HISTORY_DB):
        paths.ensure_dirs()
        self._lock = threading.Lock()
        self._conn = sqlite3.connect(db_path, check_same_thread=False)
        with self._lock:
            self._conn.execute(_SCHEMA)
            columns = {row[1] for row in self._conn.execute("PRAGMA table_info(transcriptions)")}
            if "engine" not in columns:
                # Older records have no trustworthy provenance.
                self._conn.execute("ALTER TABLE transcriptions ADD COLUMN engine TEXT NOT NULL DEFAULT ''")
            self._conn.commit()

    def add(self, raw: str, formatted: str, app: str, profile: str, engine: str = "") -> int:
        with self._lock:
            cur = self._conn.execute(
                "INSERT INTO transcriptions (ts, raw, formatted, app, profile, engine) "
                "VALUES (?, ?, ?, ?, ?, ?)",
                (time.time(), raw, formatted, app, profile, engine),
            )
            self._conn.commit()
            return cur.lastrowid

    @staticmethod
    def _entry(row):
        return dict(zip(("id", "ts", "raw", "formatted", "app", "profile", "engine"), row))

    def recent(self, limit: int = 10, query: str = "") -> list:
        # INSTR treats punctuation, % and underscores literally.
        with self._lock:
            rows = self._conn.execute(
                "SELECT id, ts, raw, formatted, app, profile, engine FROM transcriptions" + _FILTER + " LIMIT ?2",
                (query.strip(), limit),
            ).fetchall()
        return [self._entry(row) for row in rows]

    def matching_ids(self, query):
        # Select beyond the first page without loading every transcript.
        with self._lock:
            return [row[0] for row in self._conn.execute(
                "SELECT id FROM transcriptions" + _FILTER, (query.strip(),))]

    def selected(self, ids, *, remove=False):
        # Bind one JSON array so large selections stay within SQLite's parameter limit.
        args = (json.dumps([i for i in ids if type(i) is int and i > 0]),)
        with self._lock, self._conn:
            rows = self._conn.execute(
                "SELECT id, ts, raw, formatted, app, profile, engine FROM transcriptions" +
                _CHOSEN + " ORDER BY ts DESC, id DESC", args).fetchall()
            if remove:
                self._conn.execute("DELETE FROM transcriptions" + _CHOSEN, args)
        return [self._entry(row) for row in rows]

    def restore(self, rows):
        with self._lock, self._conn:
            self._conn.executemany(
                "INSERT INTO transcriptions (id, ts, raw, formatted, app, profile, engine) "
                "VALUES (:id, :ts, :raw, :formatted, :app, :profile, :engine)", rows)

    def get(self, entry_id: int):
        with self._lock:
            row = self._conn.execute(
                "SELECT id, ts, raw, formatted, app, profile, engine FROM transcriptions WHERE id = ?",
                (entry_id,),
            ).fetchone()
        return self._entry(row) if row else None

    def delete(self, entry_id: int) -> None:
        with self._lock, self._conn:
            self._conn.execute("DELETE FROM transcriptions WHERE id = ?", (entry_id,))

    def count(self) -> int:
        with self._lock:
            return self._conn.execute(
                "SELECT COUNT(*) FROM transcriptions"
            ).fetchone()[0]

    def clear(self) -> None:
        with self._lock:
            self._conn.execute("DELETE FROM transcriptions")
            self._conn.commit()

    def close(self) -> None:
        with self._lock:
            self._conn.close()
