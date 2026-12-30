-- Keep one durable cursor per book. Comparing event IDs also covers page
-- turns in the same second as an upload. Do not queue session boundaries.
CREATE TABLE IF NOT EXISTS progress_cursor (
    book_id INTEGER PRIMARY KEY REFERENCES book(id),
    event_id INTEGER NOT NULL,
    uploaded_id INTEGER NOT NULL DEFAULT 0
);

-- Import unsent pages once, honoring the old timestamp-based acknowledgments.
INSERT OR IGNORE INTO progress_cursor(book_id, event_id)
SELECT s.book_id, MAX(e.id) FROM book_session s
JOIN book_event e ON e.session_id = s.id
LEFT JOIN book_sync_status ack ON ack.book_id = s.book_id AND ack.sync_type = 'progress'
WHERE e.event_type = 'page' AND e.page_count > 0 AND e.created_at > COALESCE(ack.last_synced_at, 0)
  AND NOT EXISTS (SELECT 1 FROM progress_cursor)
GROUP BY s.book_id;

CREATE VIEW IF NOT EXISTS pending_progress AS
SELECT c.book_id, c.event_id FROM progress_cursor c
JOIN book b ON b.id = c.book_id
WHERE b.grimmory_id IS NOT NULL AND c.event_id > c.uploaded_id;
