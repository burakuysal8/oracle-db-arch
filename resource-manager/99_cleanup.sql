-- =============================================================================
-- 99_cleanup.sql  -  Kit'in kurduğu her şeyi geri alır.
-- Önce PDB1 bölümünü, sonra CDB$ROOT bölümünü çalıştırın.
-- =============================================================================
SET SERVEROUTPUT ON

-- ------------------------------- PDB1 ----------------------------------------
ALTER SESSION SET CONTAINER = PDB1;
ALTER SYSTEM SET resource_manager_plan = '' SCOPE = BOTH;

BEGIN
  FOR w IN (SELECT window_name FROM dba_scheduler_windows
             WHERE window_name IN ('RM_DAY_WINDOW','RM_NIGHT_WINDOW','RM_WEEKEND_WINDOW')) LOOP
    DBMS_SCHEDULER.DROP_WINDOW(w.window_name, force => TRUE);
  END LOOP;
  -- maintenance window'ları varsayılana döndür
  FOR w IN (SELECT window_name FROM dba_scheduler_wingroup_members
             WHERE window_group_name = 'MAINTENANCE_WINDOW_GROUP') LOOP
    DBMS_SCHEDULER.SET_ATTRIBUTE('SYS.'||w.window_name, 'RESOURCE_PLAN', 'DEFAULT_MAINTENANCE_PLAN');
  END LOOP;
  DBMS_SCHEDULER.DROP_JOB_CLASS('ETL_JOB_CLASS', force => TRUE);
EXCEPTION WHEN OTHERS THEN DBMS_OUTPUT.PUT_LINE('Scheduler: '||SQLERRM);
END;
/

EXEC DBMS_RESOURCE_MANAGER.CLEAR_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.CREATE_PENDING_AREA;
BEGIN
  FOR m IN (SELECT attribute, value FROM dba_rsrc_group_mappings
             WHERE consumer_group IN ('OLTP_CG','REPORT_CG','BATCH_CG')) LOOP
    DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(m.attribute, m.value, NULL);
  END LOOP;
  DBMS_RESOURCE_MANAGER.DELETE_PLAN_CASCADE('DAYTIME_PLAN');  -- group'ları da siler
  DBMS_RESOURCE_MANAGER.DELETE_PLAN('NIGHT_PLAN');
END;
/
EXEC DBMS_RESOURCE_MANAGER.VALIDATE_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.SUBMIT_PENDING_AREA;

DROP TRIGGER sys.trg_manage_services;
BEGIN
  FOR s IN (SELECT name FROM dba_services
             WHERE name IN ('OLTP_SVC','REPORT_SVC','BATCH_SVC')) LOOP
    BEGIN DBMS_SERVICE.STOP_SERVICE(s.name); EXCEPTION WHEN OTHERS THEN NULL; END;
    DBMS_SERVICE.DELETE_SERVICE(s.name);
  END LOOP;
END;
/
DROP USER app_user CASCADE;
DROP USER report_user CASCADE;
DROP USER etl_user CASCADE;

-- ------------------------------- CDB$ROOT ------------------------------------
ALTER SESSION SET CONTAINER = CDB$ROOT;
ALTER SYSTEM SET resource_manager_plan = '' SCOPE = BOTH;
EXEC DBMS_RESOURCE_MANAGER.CLEAR_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.CREATE_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.DELETE_CDB_PLAN('CDB_PLAN');
EXEC DBMS_RESOURCE_MANAGER.VALIDATE_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.SUBMIT_PENDING_AREA;

-- RAC ise service'leri srvctl ile kaldırın:
--   srvctl stop service   -db ORCL -service OLTP_SVC,REPORT_SVC,BATCH_SVC
--   srvctl remove service -db ORCL -service OLTP_SVC
--   srvctl remove service -db ORCL -service REPORT_SVC
--   srvctl remove service -db ORCL -service BATCH_SVC
