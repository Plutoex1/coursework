\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path=thesis,pg_catalog;
-- Только пустая учебная схема. Весь набор либо вставляется целиком, либо откатывается.
DO $$ BEGIN IF EXISTS(SELECT FROM account) THEN RAISE EXCEPTION 'Для fill.sql нужна пустая схема'; END IF; END $$;
INSERT INTO faculty(name) VALUES('Факультет ПИиКТ'),('Факультет ИТиП');
INSERT INTO direction(name) VALUES('Программная инженерия'),('Прикладная информатика');
-- Учебные профили без возможности входа: маркер заведомо не является хешем пароля для входа.
INSERT INTO account(id,role,full_name,login,email,password_hash)
SELECT i,'teacher',n,'t'||i,'t'||i||'@example.invalid','!disabled'
FROM unnest(ARRAY['Кузнецов Дмитрий Андреевич','Смирнова Анна Игоревна','Волков Олег Сергеевич',
'Михайлова Алла Олеговна','Соколов Иван Петрович','Семенова Елена Павловна','Белова Ирина Олеговна','Павлов Максим Ильич'])
WITH ORDINALITY AS x(n,i);
INSERT INTO account(id,role,full_name,login,email,password_hash)
SELECT 100+n,'student','Студент '||n,'s'||n,'s'||n||'@example.invalid','!disabled' FROM generate_series(1,14)n;
INSERT INTO account(id,role,full_name,login,email,password_hash) VALUES(900,'admin','Администратор деканата','dean','dean@example.invalid','!disabled');
SELECT setval(pg_get_serial_sequence('account','id'),900);
INSERT INTO teacher(id,faculty_id,contacts,capacity,hard_limit,deadline,verification)
SELECT id,1+(id%2),'t'||id||'@example.invalid',CASE WHEN id=2 THEN 1 ELSE 15 END,id=2,
 today_msk()+CASE WHEN id=7 THEN -1 ELSE 14 END,
 CASE WHEN id=8 THEN 'pending' ELSE 'verified' END FROM account WHERE role='teacher';
INSERT INTO student(id,direction_id,group_name,course,degree,mean_grade)
SELECT id,1+(id%2),'P34'||(10+id%3),4,'bachelor',3.5+(id%14)*0.1 FROM account WHERE role='student';
INSERT INTO subject_grade SELECT id,'Базы данных',4+(id%2) FROM student;
INSERT INTO area(teacher_id,direction_id,title,description,keywords) VALUES
(1,1,'Компьютерное зрение','Анализ медицинских изображений','сегментация распознавание'),
(1,2,'Машинное обучение','Обучение и оценка моделей','нейросети'),
(2,1,'Информационные системы','Хранение и обработка данных','PostgreSQL'),
(7,2,'Графовые модели','Прикладные методы','графы'),
(1,1,'Прежняя область','Архив','архив');
UPDATE area SET is_open=false WHERE title='Прежняя область';
SELECT submit_application(101,1,'Сегментация медицинских изображений',true) AS active_id \gset
CALL decide_application(1,:active_id,'review');
CALL decide_application(1,:active_id,'accepted');
INSERT INTO task(stage_id,description,deadline) SELECT id,'Подготовить обзор методов',today_msk()+5 FROM stage WHERE work_id=:active_id RETURNING id AS task_id \gset
INSERT INTO meeting(task_id,scheduled_at,format) VALUES(:task_id,current_timestamp,'online');
UPDATE meeting SET state='held',summary='Выбраны критерии сравнения' WHERE task_id=:task_id;
INSERT INTO material(task_id,title,url,student_comment) VALUES(:task_id,'Обзор','https://example.invalid/review','Первая версия');
INSERT INTO note(work_id,body) VALUES(:active_id,'На следующей встрече обсудить выбор метрики');
SELECT submit_application(102,2,'Проверка плана SQL') AS offer_id \gset
CALL decide_application(2,:offer_id,'review');
CALL decide_application(2,:offer_id,'accepted');
SELECT submit_application(103,1,'Классификация рентгеновских снимков',true) AS past_id \gset
CALL decide_application(1,:past_id,'review');
CALL decide_application(1,:past_id,'accepted');
CALL finish_work(:past_id,5);
INSERT INTO review(work_id,strictness,flexibility,involvement,comment) VALUES(:past_id,4,3,5,'Подробно обсуждали результаты экспериментов.');
SELECT submit_application(104,1,'Анализ изображений') AS favorite_id \gset
CALL decide_application(1,:favorite_id,'review');
CALL decide_application(1,:favorite_id,'favorite');
COMMIT;
ANALYZE;
