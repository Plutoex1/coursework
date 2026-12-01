\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
DO $$ BEGIN
 IF current_database()<>'nauchruki_bench' OR EXISTS(SELECT FROM account) THEN
   RAISE EXCEPTION 'Генератор работает только в пустой БД nauchruki_bench';
 END IF;
END $$;
INSERT INTO faculty(name) SELECT 'Факультет '||n FROM generate_series(1,8)n;
INSERT INTO direction(name) SELECT 'Направление '||n FROM generate_series(1,40)n;
INSERT INTO account(id,role,full_name,login,email,password_hash)
SELECT n,'teacher','Преподаватель '||n,'t'||n,'t'||n||'@example.invalid','!disabled' FROM generate_series(1,12000)n
UNION ALL
SELECT 20000+n,'student','Студент '||n,'s'||n,'s'||n||'@example.invalid','!disabled' FROM generate_series(1,30000)n;
SELECT setval(pg_get_serial_sequence('account','id'),50000);
INSERT INTO teacher(id,faculty_id,contacts,capacity,deadline,verification,registered_at)
SELECT n,1+n%8,'t'||n||'@example.invalid',20,today_msk()+30,
 CASE WHEN n>11760 THEN 'pending' ELSE 'verified' END,
 timestamptz '2024-01-01 00:00+03'+n*interval '1 hour' FROM generate_series(1,12000)n;
INSERT INTO student(id,direction_id,group_name,course,degree,mean_grade)
SELECT 20000+n,1+n%40,'P'||(3000+n%400),4,'bachelor',3.0+(n%201)/100.0 FROM generate_series(1,30000)n;
-- Четыре области на карточку. Редкое слово связано с каждым 101-м преподавателем.
INSERT INTO area(teacher_id,direction_id,title,description,keywords,is_open)
SELECT n,1+(n+j)%40,'Область '||j,
 CASE WHEN n%101=0 AND j=1 THEN 'Криобиология' ELSE 'Обработка данных' END,
 (ARRAY['моделирование','физика','разработка','аналитика'])[j], j<>4
FROM generate_series(1,12000)n CROSS JOIN generate_series(1,4)j;
-- Две заявки у каждого; первая у 60% студентов распределена между 40 популярными преподавателями.
INSERT INTO application(student_id,teacher_id,topic,priority,created_at)
SELECT 20000+n,
 CASE WHEN j=1 AND n%10<6 THEN 1+(n*17)%40
      WHEN j=1 THEN 41+(n*97)%5800 ELSE 5841+(n*53)%5900 END,
 'Выпускная работа '||n||' вариант '||j,j,
 timestamptz '2025-09-01 09:00+03'+((n*29+j)%12000)*interval '1 minute'
FROM generate_series(1,30000)n CROSS JOIN generate_series(1,2)j;
UPDATE application SET state='review' WHERE priority=1 AND student_id%3=0;
UPDATE application SET state='rejected',reason='Область не совпала' WHERE state='review' AND student_id%2=0;
UPDATE application SET state='favorite' WHERE state='review' AND student_id%5=0;
-- Примеры сданных работ для поиска по архиву.
UPDATE application SET state='accepted' WHERE state='review' AND student_id%37=0;
UPDATE application SET state='working' WHERE state='accepted';
UPDATE work SET state='submitted',final_grade=4;
COMMIT;
SET search_path=thesis,pg_catalog;
VACUUM ANALYZE application;
VACUUM ANALYZE area;
VACUUM ANALYZE teacher;
ANALYZE;

BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
DROP INDEX ix_inbox,ix_area_words,ix_verification_queue;
\echo before / inbox_hot (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
\echo before / inbox_rare (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
\echo before / area_rare (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
\echo before / area_common (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
\echo before / search_full (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
\echo before / admin_queue (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
\echo before / bulk_verified (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
-- Только ускоряющие индексы; индексы целостности создаются вместе с таблицами.
CREATE INDEX ix_inbox ON application(teacher_id,created_at DESC,id DESC);
CREATE INDEX ix_area_words ON area USING gin(search_terms) WHERE is_open;
CREATE INDEX ix_verification_queue ON teacher(registered_at,id) WHERE verification='pending';

\echo after / inbox_hot (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=1 ORDER BY created_at DESC,id DESC LIMIT 20;
\echo after / inbox_rare (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,student_id,topic,state FROM teacher_inbox WHERE teacher_id=5842 ORDER BY created_at DESC,id DESC LIMIT 20;
\echo after / area_rare (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','криобиология');
\echo after / area_common (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
EXPLAIN (ANALYZE, BUFFERS) SELECT DISTINCT teacher_id FROM area WHERE is_open AND search_terms @@ plainto_tsquery('russian','данные');
\echo after / search_full (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
EXPLAIN (ANALYZE, BUFFERS) SELECT * FROM find_teachers('криобиология',NULL,true);
\echo after / admin_queue (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts FROM teacher WHERE verification='pending' ORDER BY registered_at,id LIMIT 30;
\echo after / bulk_verified (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
CREATE INDEX ix_control_verification ON teacher(verification);
\echo control / bulk_verified (warmup + 7 measured)
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
EXPLAIN (ANALYZE, BUFFERS) SELECT id,contacts,deadline FROM teacher WHERE verification='verified';
ROLLBACK;
