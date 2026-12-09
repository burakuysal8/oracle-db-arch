-- =============================================================================
-- 03_plan_switching_windows.sql
-- Scheduler window ile otomatik plan geçişi:
--   Hafta içi 07:00-20:00 -> DAYTIME_PLAN
--   Her gün   20:00-07:00 -> NIGHT_PLAN  (hafta sonu tüm gün NIGHT_PLAN)
-- Çalıştırma: sqlplus / as sysdba  ->  ALTER SESSION SET CONTAINER = PDB1;
-- =============================================================================
SET SERVEROUTPUT ON

-- Eski window'ları sil (tekrar çalıştırılabilirlik)
BEGIN
  FOR w IN (SELECT window_name FROM dba_scheduler_windows
             WHERE window_name IN ('RM_DAY_WINDOW','RM_NIGHT_WINDOW','RM_WEEKEND_WINDOW')) LOOP
    DBMS_SCHEDULER.DROP_WINDOW(w.window_name, force => TRUE);
  END LOOP;
END;
/

BEGIN
  DBMS_SCHEDULER.CREATE_WINDOW(
    window_name     => 'RM_DAY_WINDOW',
    resource_plan   => 'DAYTIME_PLAN',
    start_date      => SYSTIMESTAMP,
    repeat_interval => 'FREQ=WEEKLY;BYDAY=MON,TUE,WED,THU,FRI;BYHOUR=7;BYMINUTE=0;BYSECOND=0',
    duration        => INTERVAL '13' HOUR,
    window_priority => 'HIGH',
    comments        => 'Mesai saatleri - OLTP öncelikli');

  DBMS_SCHEDULER.CREATE_WINDOW(
    window_name     => 'RM_NIGHT_WINDOW',
    resource_plan   => 'NIGHT_PLAN',
    start_date      => SYSTIMESTAMP,
    repeat_interval => 'FREQ=DAILY;BYHOUR=20;BYMINUTE=0;BYSECOND=0',
    duration        => INTERVAL '11' HOUR,
    window_priority => 'LOW',
    comments        => 'Gece - batch öncelikli');

  DBMS_SCHEDULER.CREATE_WINDOW(
    window_name     => 'RM_WEEKEND_WINDOW',
    resource_plan   => 'NIGHT_PLAN',
    start_date      => SYSTIMESTAMP,
    repeat_interval => 'FREQ=WEEKLY;BYDAY=SAT,SUN;BYHOUR=7;BYMINUTE=0;BYSECOND=0',
    duration        => INTERVAL '13' HOUR,
    window_priority => 'LOW',
    comments        => 'Hafta sonu gündüz - batch öncelikli');
END;
/

-- -----------------------------------------------------------------------------
-- Default maintenance window'lar (MONDAY_WINDOW...SUNDAY_WINDOW) açıldığında
-- DEFAULT_MAINTENANCE_PLAN'ı aktive eder ve NIGHT_PLAN'ı ezer.
-- Onları NIGHT_PLAN'a yönlendiriyoruz; autotask işleri OTHER_GROUPS'tan pay alır.
-- -----------------------------------------------------------------------------
BEGIN
  FOR w IN (SELECT window_name FROM dba_scheduler_wingroup_members
             WHERE window_group_name = 'MAINTENANCE_WINDOW_GROUP') LOOP
    DBMS_SCHEDULER.SET_ATTRIBUTE(
      name      => 'SYS.' || w.window_name,
      attribute => 'RESOURCE_PLAN',
      value     => 'NIGHT_PLAN');
    DBMS_OUTPUT.PUT_LINE(w.window_name || ' -> NIGHT_PLAN');
  END LOOP;
END;
/

-- -----------------------------------------------------------------------------
-- Batch job'ları için job class: job'lar BATCH_SVC üzerinden çalışır,
-- mapping sayesinde otomatik BATCH_CG'ye düşer.
-- -----------------------------------------------------------------------------
BEGIN
  DBMS_SCHEDULER.CREATE_JOB_CLASS(
    job_class_name => 'ETL_JOB_CLASS',
    service        => 'BATCH_SVC',
    logging_level  => DBMS_SCHEDULER.LOGGING_RUNS,
    comments       => 'ETL job''ları BATCH_SVC / BATCH_CG');
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE = -27477 THEN NULL; ELSE RAISE; END IF;   -- zaten var
END;
/
GRANT EXECUTE ON sys.etl_job_class TO PUBLIC;

-- -----------------------------------------------------------------------------
-- Notlar
--  * Window kapanırken başka window yoksa plan değişmez; bu yüzden gün tamamen
--    kapsandı (07-20 gündüz, 20-07 gece).
--  * Window'u elle açmak / kapatmak:
--      EXEC DBMS_SCHEDULER.OPEN_WINDOW('RM_NIGHT_WINDOW', INTERVAL '2' HOUR, force => TRUE);
--      EXEC DBMS_SCHEDULER.CLOSE_WINDOW('RM_NIGHT_WINDOW');
--  * Scheduler'ın planı değiştirmesini tamamen engellemek (ör. olay anında):
--      ALTER SYSTEM SET resource_manager_plan = 'FORCE:DAYTIME_PLAN';
--    Geri almak:
--      ALTER SYSTEM SET resource_manager_plan = 'DAYTIME_PLAN';
-- -----------------------------------------------------------------------------
COLUMN window_name   FORMAT A20
COLUMN resource_plan FORMAT A15
COLUMN next_start    FORMAT A35
SELECT window_name, resource_plan, enabled, active,
       TO_CHAR(next_start_date,'YYYY-MM-DD HH24:MI TZR') next_start, duration
  FROM dba_scheduler_windows
 ORDER BY next_start_date;
