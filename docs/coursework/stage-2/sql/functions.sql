\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
-- Идентификатор действующего лица передаёт доверенный сервер из авторизованной сессии.
CREATE FUNCTION submit_application(p_student bigint,p_teacher bigint,p_topic text,p_auto boolean DEFAULT false)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE slot smallint; result bigint;
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    SELECT n INTO slot FROM generate_series(1,5) n WHERE NOT EXISTS
        (SELECT FROM application WHERE student_id=p_student AND priority=n) ORDER BY n LIMIT 1;
    IF slot IS NULL THEN RAISE EXCEPTION 'Уже есть пять активных заявок'; END IF;
    INSERT INTO application(student_id,teacher_id,topic,priority,auto_confirm)
    VALUES(p_student,p_teacher,p_topic,slot,p_auto) RETURNING id INTO result;
    RETURN result;
END $$;
CREATE PROCEDURE decide_application(p_teacher bigint,p_id bigint,p_state app_state,p_reason text DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE a application%ROWTYPE;
BEGIN
    SELECT * INTO STRICT a FROM application WHERE id=p_id AND teacher_id=p_teacher;
    PERFORM 1 FROM student WHERE id=a.student_id FOR UPDATE;
    SELECT * INTO STRICT a FROM application WHERE id=p_id FOR UPDATE;
    IF p_state NOT IN ('review','favorite','accepted','rejected') OR p_state IS NULL THEN
        RAISE EXCEPTION 'Недоступное решение преподавателя';
    END IF;
    IF a.state=p_state OR (p_state='accepted' AND a.auto_confirm AND a.state='working') THEN RETURN; END IF;
    UPDATE application SET state=p_state,reason=p_reason WHERE id=p_id;
END $$;
CREATE PROCEDURE confirm_application(p_student bigint,p_id bigint) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    IF EXISTS (SELECT FROM application WHERE id=p_id AND student_id=p_student AND state='working') THEN RETURN; END IF;
    UPDATE application SET state='working' WHERE id=p_id AND student_id=p_student AND state='accepted';
    IF NOT FOUND THEN RAISE EXCEPTION 'Нет принятой заявки этого студента'; END IF;
END $$;
CREATE PROCEDURE move_stage(p_teacher bigint,p_work bigint,p_title text) LANGUAGE plpgsql AS $$
DECLARE seq_no integer; ts timestamptz:=statement_timestamp();
BEGIN
    PERFORM 1 FROM work w JOIN application a ON a.id=w.application_id
    WHERE w.application_id=p_work AND a.teacher_id=p_teacher AND w.state='active' FOR UPDATE OF w;
    IF NOT FOUND THEN RAISE EXCEPTION 'Активная работа преподавателя не найдена'; END IF;
    UPDATE stage SET ended_at=ts WHERE work_id=p_work AND ended_at IS NULL RETURNING ordinal INTO STRICT seq_no;
    INSERT INTO stage(work_id,ordinal,title,started_at) VALUES(p_work,seq_no+1,p_title,ts);
END $$;
CREATE PROCEDURE finish_work(p_work bigint,p_grade integer) LANGUAGE plpgsql AS $$
BEGIN
    -- Вызов доверенного адаптера. Не сдано = 2; неизвестный результат не закрывает работу.
    PERFORM 1 FROM work WHERE application_id=p_work FOR UPDATE;
    IF EXISTS (SELECT FROM work WHERE application_id=p_work AND state='submitted' AND final_grade=p_grade) THEN RETURN; END IF;
    UPDATE work SET state='submitted',final_grade=p_grade WHERE application_id=p_work AND state='active';
    IF NOT FOUND THEN RAISE EXCEPTION 'Работа уже завершена с другим исходом или отсутствует'; END IF;
END $$;
CREATE PROCEDURE change_supervisor(p_student bigint,p_work bigint,p_reason text) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    UPDATE work w SET state='interrupted',interruption_reason=p_reason FROM application a
    WHERE a.id=w.application_id AND a.student_id=p_student AND a.id=p_work AND w.state='active';
    IF NOT FOUND THEN RAISE EXCEPTION 'Действующая работа студента не найдена'; END IF;
END $$;
CREATE PROCEDURE remind_offers(p_now timestamptz DEFAULT current_timestamp) LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO notification(recipient_id,application_id,kind,body)
    SELECT a.student_id,a.id,'reminder','До окончания отбора осталось не более суток. Подтвердите выбор.'
    FROM application a JOIN teacher t ON t.id=a.teacher_id
    WHERE a.state='accepted' AND p_now < ((t.deadline+1)::timestamp AT TIME ZONE 'Europe/Moscow')
      AND p_now >= ((t.deadline+1)::timestamp AT TIME ZONE 'Europe/Moscow') - interval '24 hours'
    ON CONFLICT (application_id,recipient_id,kind) WHERE kind='reminder' DO NOTHING;
END $$;
CREATE PROCEDURE moderate_comment(p_admin bigint,p_work bigint) LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT FROM account WHERE id=p_admin AND role='admin') THEN RAISE EXCEPTION 'Требуется администратор'; END IF;
    UPDATE review SET hidden=true WHERE work_id=p_work AND comment IS NOT NULL AND NOT hidden;
    IF FOUND THEN
        INSERT INTO audit_event(actor_id,kind,detail) VALUES(p_admin,'hide_comment',jsonb_build_object('work_id',p_work));
    END IF;
END $$;
CREATE PROCEDURE verify_teacher(p_admin bigint,p_teacher bigint,p_approve boolean) LANGUAGE plpgsql AS $$
DECLARE decision text := CASE WHEN p_approve THEN 'verified' ELSE 'rejected' END;
BEGIN
    IF NOT EXISTS (SELECT FROM account WHERE id=p_admin AND role='admin') OR p_approve IS NULL THEN
       RAISE EXCEPTION 'Требуется решение администратора';
    END IF;
    UPDATE teacher SET verification=decision WHERE id=p_teacher AND verification='pending';
    IF NOT FOUND THEN RAISE EXCEPTION 'Преподавателя нет в очереди'; END IF;
    INSERT INTO audit_event(actor_id,kind,detail) VALUES(p_admin,'verify_teacher',jsonb_build_object('teacher',p_teacher,'decision',decision));
    INSERT INTO notification(recipient_id,kind,body) VALUES(p_teacher,'verification',decision);
END $$;

CREATE VIEW teacher_inbox AS
 SELECT id,teacher_id,student_id,topic,state,created_at FROM application;
CREATE VIEW completed_topics AS
 SELECT a.teacher_id,a.topic,w.ended_at,w.final_grade,s.direction_id
 FROM work w JOIN application a ON a.id=w.application_id JOIN student s ON s.id=a.student_id
 WHERE w.state='submitted';
CREATE VIEW review_statistics AS
 SELECT a.teacher_id,count(*) AS reviews,
 round(100*(avg(r.strictness)-1)/4,1) AS strictness_pct,
 round(100*(avg(r.flexibility)-1)/4,1) AS flexibility_pct,
 round(100*(avg(r.involvement)-1)/4,1) AS involvement_pct
 FROM review r JOIN application a ON a.id=r.work_id GROUP BY a.teacher_id;
CREATE VIEW public_comments AS
 SELECT a.teacher_id,u.full_name,r.comment,r.created_at
 FROM review r JOIN application a ON a.id=r.work_id JOIN account u ON u.id=a.student_id
 WHERE NOT r.hidden AND r.comment IS NOT NULL;
CREATE VIEW defense_statistics AS
 SELECT teacher_id,count(*) AS completed,
 round(100.0*count(*) FILTER (WHERE final_grade>=3)/count(*),1) AS pass_pct
 FROM completed_topics GROUP BY teacher_id;
CREATE VIEW task_meetings AS
 SELECT t.id AS task_id,t.stage_id,s.work_id,count(m.id) FILTER (WHERE m.state='held') AS held,
 max(m.scheduled_at) FILTER (WHERE m.state='held') AS last_held
 FROM task t JOIN stage s ON s.id=t.stage_id LEFT JOIN meeting m ON m.task_id=t.id GROUP BY t.id,s.work_id;
CREATE VIEW stage_meetings AS
 SELECT s.id AS stage_id,s.work_id,coalesce(sum(tm.held),0) AS held,max(tm.last_held) AS last_held
 FROM stage s LEFT JOIN task_meetings tm ON tm.stage_id=s.id GROUP BY s.id;
CREATE VIEW work_meetings AS
 SELECT work_id,sum(held) AS held,max(last_held) AS last_held FROM stage_meetings GROUP BY work_id;
CREATE VIEW teacher_board AS
 SELECT a.teacher_id,a.student_id,a.topic,w.application_id AS work_id,s.title AS current_stage,s.started_at
 FROM work w JOIN application a ON a.id=w.application_id JOIN stage s ON s.work_id=w.application_id
 WHERE w.state='active' AND s.ended_at IS NULL;

CREATE FUNCTION find_teachers(p_query text DEFAULT '',p_direction bigint DEFAULT NULL,p_open boolean DEFAULT false)
RETURNS TABLE(teacher_id bigint,full_name text,deadline date,is_open boolean) LANGUAGE plpgsql STABLE AS $$
BEGIN
    IF p_query<>'' THEN
        RETURN QUERY
        WITH candidates AS MATERIALIZED (
            SELECT a.teacher_id FROM area a WHERE a.is_open
              AND a.search_terms @@ plainto_tsquery('russian',p_query)
              AND (p_direction IS NULL OR a.direction_id=p_direction)
            UNION
            SELECT c.teacher_id FROM completed_topics c WHERE (p_direction IS NULL OR c.direction_id=p_direction)
              AND to_tsvector('russian',c.topic::text) @@ plainto_tsquery('russian',p_query)
        ), cards AS MATERIALIZED (
            SELECT t.id,u.full_name::text AS name,t.deadline AS cutoff,
              t.deadline>=today_msk() AND (NOT t.hard_limit OR seats_used(t.id)<t.capacity) AS opened
            FROM candidates c JOIN teacher t ON t.id=c.teacher_id JOIN account u ON u.id=t.id
            WHERE t.verification='verified'
        )
        SELECT c.id,c.name,c.cutoff,c.opened FROM cards c WHERE NOT p_open OR c.opened ORDER BY c.name,c.id;
    ELSE
        RETURN QUERY
        WITH cards AS MATERIALIZED (
            SELECT t.id,u.full_name::text AS name,t.deadline AS cutoff,
              t.deadline>=today_msk() AND (NOT t.hard_limit OR seats_used(t.id)<t.capacity) AS opened
            FROM teacher t JOIN account u ON u.id=t.id WHERE t.verification='verified'
              AND (p_direction IS NULL OR t.id IN (
                SELECT a.teacher_id FROM area a WHERE a.is_open AND a.direction_id=p_direction
                UNION SELECT c.teacher_id FROM completed_topics c WHERE c.direction_id=p_direction))
        )
        SELECT c.id,c.name,c.cutoff,c.opened FROM cards c WHERE NOT p_open OR c.opened ORDER BY c.name,c.id;
    END IF;
END $$;
CREATE FUNCTION chance(p_student bigint,p_teacher bigint)
RETURNS TABLE(category text,student_grade numeric,applicant_avg numeric,applicants bigint,
              favorites bigint,occupied bigint,capacity integer,hard_limit boolean) LANGUAGE sql STABLE AS $$
 WITH pool AS (
   SELECT count(*) AS n,count(*) FILTER(WHERE a.state='favorite') AS f,avg(s.mean_grade) AS g
   FROM application a JOIN student s ON s.id=a.student_id WHERE a.teacher_id=p_teacher
     AND a.state IN ('sent','review','favorite','accepted')
 ), facts AS (
    SELECT s.mean_grade AS grade,p.g,p.n,p.f,seats_used(t.id) AS used,t.capacity,t.hard_limit
    FROM student s CROSS JOIN pool p JOIN teacher t ON t.id=p_teacher WHERE s.id=p_student
 )
 SELECT CASE WHEN capacity<=used THEN 'низкий'
             WHEN n=0 OR (grade>=g AND capacity-used>f AND n<=2*(capacity-used)) THEN 'высокий'
             ELSE 'средний' END,grade,round(g,2),n,f,used,capacity,hard_limit FROM facts
$$;
CREATE PROCEDURE open_application(p_teacher bigint,p_id bigint) LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS(SELECT FROM application WHERE id=p_id AND teacher_id=p_teacher) THEN RAISE EXCEPTION 'Заявка преподавателя не найдена'; END IF;
    UPDATE application SET state='review' WHERE id=p_id AND teacher_id=p_teacher AND state='sent';
END $$;
CREATE PROCEDURE withdraw_application(p_student bigint,p_id bigint) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    UPDATE application SET state='withdrawn' WHERE id=p_id AND student_id=p_student AND priority IS NOT NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Активная заявка студента не найдена'; END IF;
END $$;
CREATE PROCEDURE rank_applications(p_student bigint,p_ids bigint[]) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    IF p_ids IS NULL OR cardinality(p_ids)<>(SELECT count(*) FROM application WHERE student_id=p_student AND priority IS NOT NULL)
       OR cardinality(p_ids)<>(SELECT count(DISTINCT a.id) FROM unnest(p_ids) i JOIN application a ON a.id=i
                               WHERE a.student_id=p_student AND a.priority IS NOT NULL) THEN
        RAISE EXCEPTION 'Передайте все активные заявки студента без повторений';
    END IF;
    SET CONSTRAINTS application_student_id_priority_key DEFERRED;
    UPDATE application a SET priority=x.pos FROM unnest(p_ids) WITH ORDINALITY x(id,pos) WHERE a.id=x.id;
    SET CONSTRAINTS application_student_id_priority_key IMMEDIATE;
END $$;
CREATE FUNCTION teacher_contacts(p_student bigint,p_teacher bigint) RETURNS text LANGUAGE sql STABLE AS $$
    SELECT t.contacts::text FROM teacher t WHERE t.id=p_teacher AND EXISTS
        (SELECT FROM application WHERE student_id=p_student AND teacher_id=t.id)
$$;
CREATE PROCEDURE leave_review(p_student bigint,p_work bigint,p_strict integer,p_flex integer,p_involved integer,p_text text DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS(SELECT FROM application WHERE id=p_work AND student_id=p_student) THEN RAISE EXCEPTION 'Чужая работа'; END IF;
    INSERT INTO review(work_id,strictness,flexibility,involvement,comment)
    VALUES(p_work,p_strict,p_flex,p_involved,nullif(btrim(p_text),''));
END $$;

CREATE PROCEDURE set_auto_confirm(p_student bigint,p_id bigint,p_enabled boolean) LANGUAGE plpgsql AS $$
BEGIN
    PERFORM 1 FROM student WHERE id=p_student FOR UPDATE;
    UPDATE application SET auto_confirm=p_enabled WHERE id=p_id AND student_id=p_student AND state IN ('sent','review','favorite');
    IF NOT FOUND THEN RAISE EXCEPTION 'Настройка доступна до принятия своей заявки'; END IF;
END $$;
CREATE PROCEDURE schedule_meeting(p_teacher bigint,p_task bigint,p_at timestamptz,p_format text) LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS(SELECT FROM task t JOIN stage s ON s.id=t.stage_id JOIN application a ON a.id=s.work_id
                  WHERE t.id=p_task AND a.teacher_id=p_teacher) THEN RAISE EXCEPTION 'Задача преподавателя не найдена'; END IF;
    INSERT INTO meeting(task_id,scheduled_at,format) VALUES(p_task,p_at,p_format);
END $$;
CREATE FUNCTION student_marks(p_teacher bigint,p_student bigint)
RETURNS TABLE(subject text,mark smallint) LANGUAGE sql STABLE AS $$
    SELECT g.subject::text,g.mark FROM subject_grade g WHERE g.student_id=p_student AND
      EXISTS(SELECT FROM application WHERE teacher_id=p_teacher AND student_id=p_student)
    ORDER BY g.subject
$$;
CREATE FUNCTION private_notes(p_teacher bigint,p_work bigint)
RETURNS TABLE(body text,created_at timestamptz) LANGUAGE sql STABLE AS $$
    SELECT n.body::text,n.created_at FROM note n JOIN application a ON a.id=n.work_id
    WHERE a.teacher_id=p_teacher AND n.work_id=p_work ORDER BY n.created_at,n.id
$$;

-- Зафиксировать разрешение имён независимо от search_path клиента.
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT p.oid::regprocedure AS signature,p.prokind FROM pg_proc p
        JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='thesis'
        AND p.prokind IN ('f','p') AND p.prorettype <> 'cstring'::regtype AND p.prosrc NOT LIKE 'enum_%'
        AND p.prolang IN (SELECT oid FROM pg_language WHERE lanname IN ('sql','plpgsql'))
    LOOP
        EXECUTE format('ALTER %s %s SET search_path = pg_catalog, thesis',
            CASE WHEN r.prokind='p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,r.signature);
    END LOOP;
END $$;

COMMIT;
