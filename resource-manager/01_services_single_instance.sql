-- =============================================================================
-- 01_services_single_instance.sql
-- Single instance (non-RAC) ortamda DBMS_SERVICE ile service oluşturma.
-- Çalıştırma: sqlplus / as sysdba  ->  ALTER SESSION SET CONTAINER = PDB1;
-- RAC / Oracle Restart varsa bunun yerine 01_services_rac.sh kullanın.
-- =============================================================================
SET SERVEROUTPUT ON
WHENEVER SQLERROR EXIT FAILURE

PROMPT >>> Container kontrolü
SELECT SYS_CONTEXT('USERENV','CON_NAME') AS con_name FROM dual;

-- -----------------------------------------------------------------------------
-- 1) Service'leri oluştur (19c: parameter_array ile HA attribute'ları)
-- -----------------------------------------------------------------------------
DECLARE
  PROCEDURE create_svc (p_name VARCHAR2, p_failover VARCHAR2, p_goal VARCHAR2) IS
    l_params DBMS_SERVICE.SVC_PARAMETER_ARRAY;
    l_cnt    PLS_INTEGER;
  BEGIN
    SELECT COUNT(*) INTO l_cnt FROM dba_services WHERE name = p_name;
    IF l_cnt > 0 THEN
      DBMS_OUTPUT.PUT_LINE(p_name || ' zaten var, atlanıyor.');
      RETURN;
    END IF;

    l_params('goal')                      := p_goal;          -- SERVICE_TIME | THROUGHPUT
    l_params('clb_goal')                  := 'SHORT';         -- connection load balancing
    l_params('aq_ha_notifications')       := 'TRUE';          -- FAN event'leri
    l_params('failover_type')             := p_failover;      -- TRANSACTION | SELECT | AUTO
    l_params('failover_method')           := 'BASIC';
    l_params('failover_retries')          := '30';
    l_params('failover_delay')            := '10';
    l_params('drain_timeout')             := '300';           -- planlı bakımda session drain
    l_params('stop_option')               := 'IMMEDIATE';
    IF p_failover = 'TRANSACTION' THEN                        -- Application Continuity
      l_params('commit_outcome')            := 'TRUE';        -- Transaction Guard
      l_params('retention_timeout')         := '86400';
      l_params('replay_initiation_timeout') := '600';
    END IF;

    DBMS_SERVICE.CREATE_SERVICE(
      service_name    => p_name,
      network_name    => p_name,
      parameter_array => l_params);
    DBMS_OUTPUT.PUT_LINE(p_name || ' oluşturuldu.');
  END;
BEGIN
  create_svc('OLTP_SVC',   'TRANSACTION', 'SERVICE_TIME');  -- uygulama, AC açık
  create_svc('REPORT_SVC', 'SELECT',      'THROUGHPUT');    -- BI, select failover
  create_svc('BATCH_SVC',  'NONE',        'THROUGHPUT');    -- ETL, failover yok
END;
/

-- -----------------------------------------------------------------------------
-- 2) Service'leri başlat
-- -----------------------------------------------------------------------------
BEGIN
  FOR s IN (SELECT name FROM dba_services
             WHERE name IN ('OLTP_SVC','REPORT_SVC','BATCH_SVC')
               AND name NOT IN (SELECT name FROM v$active_services)) LOOP
    DBMS_SERVICE.START_SERVICE(s.name);
    DBMS_OUTPUT.PUT_LINE(s.name || ' başlatıldı.');
  END LOOP;
END;
/

-- -----------------------------------------------------------------------------
-- 3) Restart / Data Guard role change sonrası otomatik başlatma
--    Primary  : OLTP_SVC, BATCH_SVC, REPORT_SVC
--    Standby  : sadece REPORT_SVC (Active Data Guard read-only raporlama)
--    (Oracle Restart/RAC'de bu trigger'a gerek yok: srvctl -role kullanılır)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TRIGGER sys.trg_manage_services
AFTER STARTUP OR DB_ROLE_CHANGE ON DATABASE
DECLARE
  l_role v$database.database_role%TYPE;

  PROCEDURE start_svc (p VARCHAR2) IS
  BEGIN
    DBMS_SERVICE.START_SERVICE(p);
  EXCEPTION WHEN OTHERS THEN NULL;      -- ORA-44305: zaten çalışıyor
  END;
  PROCEDURE stop_svc (p VARCHAR2) IS
  BEGIN
    DBMS_SERVICE.STOP_SERVICE(p);
  EXCEPTION WHEN OTHERS THEN NULL;      -- ORA-44311: zaten durmuş
  END;
BEGIN
  SELECT database_role INTO l_role FROM v$database;

  IF l_role = 'PRIMARY' THEN
    start_svc('OLTP_SVC');
    start_svc('BATCH_SVC');
    start_svc('REPORT_SVC');
  ELSIF l_role = 'PHYSICAL STANDBY' THEN
    stop_svc('OLTP_SVC');
    stop_svc('BATCH_SVC');
    start_svc('REPORT_SVC');
  END IF;
END;
/

-- -----------------------------------------------------------------------------
-- 4) Kontrol
-- -----------------------------------------------------------------------------
COLUMN name            FORMAT A15
COLUMN network_name    FORMAT A15
COLUMN failover_type   FORMAT A12
COLUMN goal            FORMAT A12
COLUMN commit_outcome  FORMAT A8
SELECT s.name, s.network_name, s.failover_type, s.goal, s.commit_outcome,
       CASE WHEN a.name IS NULL THEN 'STOPPED' ELSE 'RUNNING' END AS state
  FROM dba_services s
  LEFT JOIN v$active_services a ON a.name = s.name
 WHERE s.name IN ('OLTP_SVC','REPORT_SVC','BATCH_SVC')
 ORDER BY s.name;

PROMPT Listener tarafı:  lsnrctl services  |  lsnrctl status
