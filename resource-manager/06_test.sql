-- =============================================================================
-- 06_test.sql
-- Demo user'lar ve service -> consumer group doğrulaması.
-- Adım A: sysdba olarak PDB1'de çalıştırın.
-- Adım B: client'tan her service'e bağlanıp kontrol sorgusunu çalıştırın.
-- =============================================================================

-- ----------------------------- Adım A ----------------------------------------
-- Şifreleri kendi ortamınıza göre değiştirin.
CREATE USER app_user    IDENTIFIED BY "Demo#App_2026"    QUOTA 100M ON users;
CREATE USER report_user IDENTIFIED BY "Demo#Report_2026" QUOTA 100M ON users;
CREATE USER etl_user    IDENTIFIED BY "Demo#Etl_2026"    QUOTA 1G   ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE JOB TO app_user, report_user, etl_user;
GRANT SELECT ON v_$session TO app_user, report_user, etl_user;

-- ----------------------------- Adım B ----------------------------------------
-- Bağlantılar (tnsnames.ora'daki alias'larla):
--   sqlplus app_user/"Demo#App_2026"@OLTP
--   sqlplus report_user/"Demo#Report_2026"@REPORT
--   sqlplus etl_user/"Demo#Etl_2026"@OLTP      <- ORACLE_USER kuralı mı, SERVICE mı?
--   sqlplus etl_user/"Demo#Etl_2026"@BATCH
-- Her bağlantıda:

COLUMN service    FORMAT A15
COLUMN cons_group FORMAT A14
COLUMN username   FORMAT A12
SELECT SYS_CONTEXT('USERENV','SERVICE_NAME') service,
       SYS_CONTEXT('USERENV','SESSION_USER') username,
       resource_consumer_group               cons_group
  FROM v$session
 WHERE sid = SYS_CONTEXT('USERENV','SID');

-- Beklenen:
--   OLTP_SVC   / APP_USER    -> OLTP_CG
--   REPORT_SVC / REPORT_USER -> REPORT_CG
--   OLTP_SVC   / ETL_USER    -> OLTP_CG   (SERVICE_NAME > ORACLE_USER önceliği)
--   BATCH_SVC  / ETL_USER    -> BATCH_CG

-- ----------------------------- Adım C (runaway testi) ------------------------
-- OLTP_SVC üzerinden 60 CPU saniyesini aşan bir call -> geçici REPORT_CG.
-- Başka bir session'dan 05_monitoring.sql bölüm 5 ile izleyin:
--   orig_consumer_group = OLTP_CG, current_consumer_group = REPORT_CG
DECLARE
  l NUMBER := 0;
BEGIN
  FOR i IN 1 .. 2e9 LOOP
    l := MOD(l + i, 7919);
  END LOOP;
END;
/
-- Aynı bloğu REPORT_SVC'de 15 dk'dan uzun çalıştırırsanız
-- ORA-56735: elapsed time limit exceeded - call aborted  (CANCEL_SQL) alırsınız.

-- ----------------------------- Adım D (scheduler job) ------------------------
-- etl_user olarak: job ETL_JOB_CLASS ile BATCH_SVC'de, BATCH_CG'de çalışır.
-- BEGIN
--   DBMS_SCHEDULER.CREATE_JOB(
--     job_name   => 'NIGHTLY_LOAD',
--     job_type   => 'PLSQL_BLOCK',
--     job_action => 'BEGIN DBMS_SESSION.SLEEP(30); END;',
--     job_class  => 'SYS.ETL_JOB_CLASS',
--     repeat_interval => 'FREQ=DAILY;BYHOUR=22',
--     enabled    => TRUE);
-- END;
-- /
