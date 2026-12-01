\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
CREATE FUNCTION today_msk() RETURNS date LANGUAGE sql STABLE AS $$
    SELECT (statement_timestamp() AT TIME ZONE 'Europe/Moscow')::date
$$;
CREATE FUNCTION seats_used(p_teacher bigint) RETURNS bigint LANGUAGE sql STABLE AS $$
    SELECT count(*) FROM application
    WHERE teacher_id=p_teacher AND state IN ('accepted','working')
$$;
CREATE FUNCTION check_application() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    t teacher%ROWTYPE;
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'История заявок сохраняется'; END IF;
    IF TG_OP='INSERT' AND NEW.state <> 'sent' THEN RAISE EXCEPTION 'Начальный статус — sent'; END IF;
    IF TG_OP='UPDATE' THEN
        IF (NEW.id,NEW.student_id,NEW.teacher_id,NEW.created_at) IS DISTINCT FROM
           (OLD.id,OLD.student_id,OLD.teacher_id,OLD.created_at) THEN
            RAISE EXCEPTION 'Нельзя менять участников или идентификатор заявки';
        END IF;
        IF NEW.auto_confirm <> OLD.auto_confirm AND OLD.state NOT IN ('sent','review','favorite') THEN
            RAISE EXCEPTION 'Выбор автоподтверждения уже зафиксирован';
        END IF;
        IF NEW.topic IS DISTINCT FROM OLD.topic THEN RAISE EXCEPTION 'Тема отправленной заявки зафиксирована'; END IF;
        IF NEW.state <> OLD.state AND NOT (
            (OLD.state='sent' AND NEW.state IN ('review','withdrawn')) OR
            (OLD.state='review' AND NEW.state IN ('favorite','accepted','rejected','withdrawn')) OR
            (OLD.state='favorite' AND NEW.state IN ('review','accepted','rejected','withdrawn')) OR
            (OLD.state='accepted' AND NEW.state IN ('working','withdrawn')) OR
            (OLD.state='working' AND NEW.state='closed')
        ) THEN RAISE EXCEPTION 'Недопустимый переход % → %',OLD.state,NEW.state; END IF;
    END IF;
    -- Операции с выбором студента сериализуются по строке его профиля.
    PERFORM 1 FROM student WHERE id=NEW.student_id FOR UPDATE;
    IF TG_OP='INSERT' OR (NEW.state='accepted' AND NEW.state IS DISTINCT FROM OLD.state) THEN
        SELECT * INTO STRICT t FROM teacher WHERE id=NEW.teacher_id FOR UPDATE;
        IF t.verification <> 'verified' OR t.deadline < today_msk() OR
            (t.hard_limit AND seats_used(t.id) >= t.capacity) THEN
            RAISE EXCEPTION 'Отбор закрыт или исчерпан строгий лимит';
        END IF;
        IF EXISTS (SELECT FROM application WHERE student_id=NEW.student_id AND state='working') THEN
            RAISE EXCEPTION 'У студента уже есть работа';
        END IF;
    END IF;
    IF NEW.state NOT IN ('sent','review','favorite','accepted') THEN NEW.priority := NULL; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER application_guard BEFORE INSERT OR UPDATE OR DELETE ON application
FOR EACH ROW EXECUTE FUNCTION check_application();

CREATE FUNCTION application_effects() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP='INSERT' THEN
        INSERT INTO notification(recipient_id,application_id,kind,body)
        VALUES(NEW.teacher_id,NEW.id,'new','Поступила новая заявка');
    ELSIF NEW.state='accepted' THEN
        IF NEW.auto_confirm THEN
            UPDATE application SET state='working' WHERE id=NEW.id;
        ELSE
            INSERT INTO notification(recipient_id,application_id,kind,body)
            VALUES(NEW.student_id,NEW.id,'offer','Преподаватель готов руководить работой. Подтвердите выбор.');
        END IF;
    ELSIF NEW.state='working' THEN
        UPDATE application SET state='withdrawn'
        WHERE student_id=NEW.student_id AND id<>NEW.id AND state IN ('sent','review','favorite','accepted');
        INSERT INTO work(application_id) VALUES(NEW.id);
        INSERT INTO notification(recipient_id,application_id,kind,body)
        VALUES(NEW.student_id,NEW.id,'confirmed','Руководитель подтверждён');
    ELSIF NEW.state='rejected' THEN
        INSERT INTO notification(recipient_id,application_id,kind,body)
        VALUES(NEW.student_id,NEW.id,'rejected',NEW.reason);
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER application_new AFTER INSERT ON application FOR EACH ROW EXECUTE FUNCTION application_effects();
CREATE TRIGGER application_changed AFTER UPDATE OF state ON application FOR EACH ROW
WHEN (OLD.state <> NEW.state) EXECUTE FUNCTION application_effects();

CREATE FUNCTION work_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'История работы сохраняется'; END IF;
    IF TG_OP='INSERT' THEN
        IF NEW.state<>'active' OR NOT EXISTS (SELECT FROM application WHERE id=NEW.application_id AND state='working') THEN
            RAISE EXCEPTION 'Работу создают при подтверждении заявки';
        END IF;
    ELSE
        IF OLD.state<>'active' OR NEW.state='active' OR
           (NEW.application_id,NEW.started_at) IS DISTINCT FROM (OLD.application_id,OLD.started_at) THEN
            RAISE EXCEPTION 'Допускается только завершение действующей работы';
        END IF;
        NEW.ended_at := statement_timestamp();
        UPDATE stage SET ended_at=NEW.ended_at WHERE work_id=OLD.application_id AND ended_at IS NULL;
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER work_before BEFORE INSERT OR UPDATE OR DELETE ON work FOR EACH ROW EXECUTE FUNCTION work_guard();
CREATE FUNCTION work_effects() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP='INSERT' THEN
        INSERT INTO stage(work_id,ordinal,title,started_at)
        VALUES(NEW.application_id,1,'Уточнение темы и задач',NEW.started_at);
    ELSE
        UPDATE application SET state='closed',reason=NEW.interruption_reason WHERE id=NEW.application_id;
        IF NEW.state='interrupted' THEN
            INSERT INTO notification(recipient_id,application_id,kind,body)
            SELECT teacher_id,id,'interrupted',NEW.interruption_reason FROM application WHERE id=NEW.application_id;
        END IF;
    END IF;
    RETURN NULL;
END $$;
CREATE TRIGGER work_after AFTER INSERT OR UPDATE ON work FOR EACH ROW EXECUTE FUNCTION work_effects();

CREATE FUNCTION crm_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE parent_key text; parent_id bigint; work_key bigint; record_data jsonb;
BEGIN
    parent_key := TG_ARGV[0];
    record_data := CASE WHEN TG_OP='DELETE' THEN to_jsonb(OLD) ELSE to_jsonb(NEW) END;
    parent_id := (record_data->>parent_key)::bigint;
    IF TG_OP='UPDATE' AND (to_jsonb(OLD)->parent_key <> record_data->parent_key OR NEW.id<>OLD.id) THEN
        RAISE EXCEPTION 'Нельзя переносить записи между работами или задачами';
    END IF;
    CASE parent_key
      WHEN 'work_id' THEN work_key := parent_id;
      WHEN 'stage_id' THEN SELECT work_id INTO work_key FROM stage WHERE id=parent_id;
      WHEN 'task_id' THEN SELECT s.work_id INTO work_key FROM task t JOIN stage s ON s.id=t.stage_id WHERE t.id=parent_id;
    END CASE;
    PERFORM 1 FROM work WHERE application_id=work_key AND state='active' FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Работа отсутствует или закрыта для изменений'; END IF;
    IF TG_TABLE_NAME='stage' THEN
        IF TG_OP='DELETE' OR (TG_OP='UPDATE' AND (OLD.ended_at IS NOT NULL OR
           (NEW.ordinal,NEW.started_at) IS DISTINCT FROM (OLD.ordinal,OLD.started_at))) THEN
            RAISE EXCEPTION 'Историю этапов изменять нельзя';
        END IF;
        IF TG_OP='INSERT' AND (NEW.ended_at IS NOT NULL OR NEW.ordinal <>
            (SELECT coalesce(max(ordinal),0)+1 FROM stage WHERE work_id=work_key)
            OR NEW.started_at < (SELECT max(ended_at) FROM stage WHERE work_id=work_key)) THEN
            RAISE EXCEPTION 'Нарушена последовательность этапов';
        END IF;
    ELSIF TG_TABLE_NAME='task' THEN
        IF TG_OP='INSERT' AND (NEW.state<>'open' OR NOT EXISTS
            (SELECT FROM stage WHERE id=parent_id AND ended_at IS NULL)) THEN RAISE EXCEPTION 'Задача создаётся открытой в текущем этапе'; END IF;
        IF TG_OP='UPDATE' AND NEW.state<>OLD.state AND NOT
            ((OLD.state IN ('open','revision') AND NEW.state='done') OR
             (OLD.state='done' AND NEW.state IN ('approved','revision'))) THEN RAISE EXCEPTION 'Недопустимый переход задачи'; END IF;
    ELSIF TG_TABLE_NAME='material' AND TG_OP<>'DELETE' THEN
        PERFORM 1 FROM task WHERE id=parent_id AND state IN ('open','revision') FOR UPDATE;
        IF NOT FOUND THEN RAISE EXCEPTION 'Материалы изменяют в открытой задаче или при доработке'; END IF;
    ELSIF TG_TABLE_NAME='meeting' THEN
        IF (TG_OP='INSERT' AND NEW.state<>'planned') OR
           (TG_OP='UPDATE' AND OLD.state<>'planned' AND NEW.state<>OLD.state) THEN RAISE EXCEPTION 'Недопустимый переход встречи'; END IF;
    END IF;
    IF TG_OP='DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER stage_guard BEFORE INSERT OR UPDATE OR DELETE ON stage FOR EACH ROW EXECUTE FUNCTION crm_guard('work_id');
CREATE TRIGGER task_guard BEFORE INSERT OR UPDATE OR DELETE ON task FOR EACH ROW EXECUTE FUNCTION crm_guard('stage_id');
CREATE TRIGGER meeting_guard BEFORE INSERT OR UPDATE OR DELETE ON meeting FOR EACH ROW EXECUTE FUNCTION crm_guard('task_id');
CREATE TRIGGER material_guard BEFORE INSERT OR UPDATE OR DELETE ON material FOR EACH ROW EXECUTE FUNCTION crm_guard('task_id');
CREATE TRIGGER note_guard BEFORE INSERT OR UPDATE OR DELETE ON note FOR EACH ROW EXECUTE FUNCTION crm_guard('work_id');

-- Закрытие этапа и открытие следующего составляют одну транзакцию.
CREATE FUNCTION consistent_lifecycle() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE k bigint; a app_state; w work_state; current_stages int;
BEGIN
    CASE TG_TABLE_NAME
      WHEN 'stage' THEN k:=NEW.work_id;
      WHEN 'work' THEN k:=NEW.application_id;
      ELSE k:=NEW.id;
    END CASE;
    SELECT ap.state,wo.state INTO a,w FROM application ap LEFT JOIN work wo ON wo.application_id=ap.id WHERE ap.id=k;
    SELECT count(*) INTO current_stages FROM stage WHERE work_id=k AND ended_at IS NULL;
    IF (a='working') IS DISTINCT FROM coalesce(w='active',false)
       OR (a='closed') IS DISTINCT FROM coalesce(w IN ('submitted','interrupted'),false)
       OR current_stages <> (CASE WHEN w='active' THEN 1 ELSE 0 END) THEN
        RAISE EXCEPTION 'Несогласованность заявки, работы и текущего этапа (%)',k;
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER app_lifecycle AFTER UPDATE ON application DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW WHEN (NEW.state IN ('working','closed')) EXECUTE FUNCTION consistent_lifecycle();
CREATE CONSTRAINT TRIGGER stage_lifecycle AFTER INSERT OR UPDATE ON stage DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION consistent_lifecycle();
CREATE CONSTRAINT TRIGGER work_lifecycle AFTER INSERT OR UPDATE ON work DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION consistent_lifecycle();

CREATE FUNCTION review_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP='UPDATE' AND NEW.work_id<>OLD.work_id THEN RAISE EXCEPTION 'Перенос отзыва запрещён'; END IF;
    IF NOT EXISTS (SELECT FROM work WHERE application_id=NEW.work_id AND state='submitted') THEN
        RAISE EXCEPTION 'Оставить отзыв можно только после сдачи';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER review_guard BEFORE INSERT OR UPDATE ON review FOR EACH ROW EXECUTE FUNCTION review_guard();

CREATE FUNCTION notify_crm_change() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE stage_key bigint; recipient bigint; app_id bigint; message text; to_teacher boolean:=false;
BEGIN
    IF TG_TABLE_NAME='task' THEN
        stage_key:=NEW.stage_id;
        IF TG_OP='INSERT' THEN message:='Поставлена новая задача';
        ELSIF NEW.state='done' THEN message:='Студент выполнил задачу'; to_teacher:=true;
        ELSIF NEW.state='revision' THEN message:='Задача возвращена на доработку';
        ELSE message:='Преподаватель принял задачу'; END IF;
    ELSE
        SELECT stage_id INTO STRICT stage_key FROM task WHERE id=NEW.task_id;
        IF TG_TABLE_NAME='material' THEN message:='Студент добавил материал'; to_teacher:=true;
        ELSE message:='Назначена встреча по задаче'; END IF;
    END IF;
    SELECT a.id,CASE WHEN to_teacher THEN a.teacher_id ELSE a.student_id END INTO STRICT app_id,recipient
    FROM stage s JOIN application a ON a.id=s.work_id WHERE s.id=stage_key;
    INSERT INTO notification(recipient_id,application_id,kind,body)
    VALUES(recipient,app_id,TG_TABLE_NAME,message);
    RETURN NULL;
END $$;
CREATE TRIGGER new_task_notice AFTER INSERT ON task FOR EACH ROW EXECUTE FUNCTION notify_crm_change();
CREATE TRIGGER task_state_notice AFTER UPDATE OF state ON task FOR EACH ROW
WHEN (OLD.state<>NEW.state) EXECUTE FUNCTION notify_crm_change();
CREATE TRIGGER meeting_notice AFTER INSERT ON meeting FOR EACH ROW EXECUTE FUNCTION notify_crm_change();
CREATE TRIGGER material_notice AFTER INSERT ON material FOR EACH ROW EXECUTE FUNCTION notify_crm_change();

COMMIT;
