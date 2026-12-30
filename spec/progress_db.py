"""Exercise the migration against a pre-upgrade database and same-second turns."""
import sqlite3
import unittest
from pathlib import Path

MIGRATIONS = Path(__file__).resolve().parents[1] / "grimmory.koplugin/grimmory/migrations"


class ProgressTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        for path in sorted(MIGRATIONS.glob("[1-3]_*.sql")):
            self.db.executescript(path.read_text())
        for book in (1, 2, 3):
            self.db.execute("INSERT INTO book VALUES (?, ?, 'hash', ?)",
                            (book, str(book), book if book != 3 else None))
            self.db.execute("INSERT INTO book_session VALUES (?, ?)", (book, book))

    def migrate(self):
        for path in sorted(MIGRATIONS.glob("[45]_*.sql")):
            self.db.executescript(path.read_text())

    def event(self, book, kind="page"):
        return self.db.execute(
            "INSERT INTO book_event(session_id,event_type,created_at,page_count) VALUES (?,?,10,100)",
            (book, kind),
        ).lastrowid

    def pending(self):
        return list(self.db.execute("SELECT * FROM pending_progress ORDER BY book_id"))

    def test_migration(self):
        self.event(1)
        self.db.execute("INSERT INTO book_sync_status VALUES (1,1,'progress',10)")
        page = self.event(2)
        self.event(3)
        self.migrate()
        self.assertEqual(self.pending(), [(2, page)])

    def test_new_turn_during_upload(self):
        self.migrate()
        self.event(1, "session-start")
        self.assertEqual(self.pending(), [])
        first = self.event(1)
        last = self.event(1)
        self.event(1, "session-end")
        self.db.execute("UPDATE progress_cursor SET uploaded_id = ?", (first,))
        self.assertEqual(self.pending(), [(1, last)])
        self.db.execute("UPDATE progress_cursor SET uploaded_id = ?", (last,))
        self.migrate()
        self.assertEqual(self.pending(), [])


if __name__ == "__main__":
    unittest.main()
