CREATE TRIGGER IF NOT EXISTS queue_page AFTER INSERT ON book_event
WHEN NEW.event_type = 'page' AND NEW.page_count > 0
BEGIN
    INSERT INTO progress_cursor(book_id, event_id)
    VALUES ((SELECT book_id FROM book_session WHERE id = NEW.session_id), NEW.id)
    ON CONFLICT(book_id) DO UPDATE SET event_id = excluded.event_id;
END;
