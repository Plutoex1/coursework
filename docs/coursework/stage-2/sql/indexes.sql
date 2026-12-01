\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
-- Только ускоряющие индексы; индексы целостности создаются вместе с таблицами.
CREATE INDEX ix_inbox ON application(teacher_id,created_at DESC,id DESC);
CREATE INDEX ix_area_words ON area USING gin(search_terms) WHERE is_open;
CREATE INDEX ix_verification_queue ON teacher(registered_at,id) WHERE verification='pending';

COMMIT;
