-- =============================================================================
-- 05_monitoring.sql
-- Resource Manager ve service izleme sorguları + operasyonel komutlar.
-- Çalıştırma: PDB1 içinde (CDB sorguları için CDB$ROOT, bölüm 6)
-- =============================================================================
SET LINESIZE 200 PAGESIZE 100

PROMPT ===== 1) Aktif plan =====================================================
COLUMN name FORMAT A20
SELECT name, is_top_plan, cpu_managed, instance_caging, parallel_servers_active,
       parallel_servers_total
  FROM v$rsrc_plan;

SELECT value AS resource_manager_plan
  FROM v$parameter WHERE name = 'resource_manager_plan';

PROMPT ===== 2) Consumer group bazında anlık durum ============================
-- cpu_wait_time yüksekse o group CPU için kuyrukta bekliyor (throttle ediliyor)
COLUMN name FORMAT A14
SELECT name,
       active_sessions                       act_sess,
       queue_length                          queued,
       ROUND(consumed_cpu_time/1000)         cpu_sec,
       ROUND(cpu_wait_time/1000)             cpu_wait_sec,
       cpu_waits,
       requests,
       current_pqs_active                    pq_active,
       pqs_queued,
       sql_canceled,
       active_sess_kill                      killed
  FROM v$rsrc_consumer_group
 ORDER BY consumed_cpu_time DESC;

PROMPT ===== 3) Son 1 dakikalık metrik (CPU kullanımı / throttle) =============
COLUMN consumer_group_name FORMAT A14
SELECT consumer_group_name,
       ROUND(cpu_utilization_limit,1)  util_limit_pct,
       ROUND(avg_cpu_utilization,1)    avg_cpu_pct,
       ROUND(cpu_consumed_time/1000,1) cpu_sec,
       ROUND(cpu_wait_time/1000,1)     throttled_sec,
       num_cpus
  FROM v$rsrcmgrmetric
 ORDER BY avg_cpu_utilization DESC;

PROMPT ===== 4) Service -> session -> consumer group ===========================
COLUMN service_name            FORMAT A15
COLUMN resource_consumer_group FORMAT A14
COLUMN username                FORMAT A15
SELECT service_name, resource_consumer_group, username, status, COUNT(*) sessions
  FROM v$session
 WHERE type = 'USER'
 GROUP BY service_name, resource_consumer_group, username, status
 ORDER BY service_name, resource_consumer_group;

PROMPT ===== 5) Session detayı: neden bu gruba düştü, ne kadar bekliyor ========
COLUMN current_consumer_group  FORMAT A14
COLUMN orig_consumer_group     FORMAT A14
COLUMN mapping_attribute       FORMAT A15
COLUMN state                   FORMAT A12
SELECT s.sid, s.username, s.service_name,
       r.current_consumer_group, r.orig_consumer_group,
       r.mapping_attribute, r.state,
       ROUND(r.consumed_cpu_time/1000) cpu_sec,
       ROUND(r.cpu_wait_time/1000)     cpu_wait_sec,
       r.queue_time_outs, r.current_active_time
  FROM v$rsrc_session_info r
  JOIN v$session s ON s.sid = r.sid
 WHERE s.type = 'USER'
 ORDER BY r.cpu_wait_time DESC
 FETCH FIRST 30 ROWS ONLY;

PROMPT ===== 6) Service performans metrikleri (son 60 sn) =====================
COLUMN service_name FORMAT A15
SELECT service_name,
       ROUND(elapsedpercall/1000, 2) elapsed_ms_per_call,
       ROUND(cpupercall/1000, 2)     cpu_ms_per_call,
       ROUND(callspersec, 1)         calls_per_sec,
       ROUND(dbtimepersec/1000000, 2) dbtime_sec_per_sec
  FROM v$servicemetric
 WHERE group_id = 6                -- 60 sn'lik metric group
   AND service_name IN ('OLTP_SVC','REPORT_SVC','BATCH_SVC')
 ORDER BY service_name;

PROMPT ===== 7) Plan geçiş geçmişi ============================================
COLUMN name FORMAT A20
COLUMN window_name FORMAT A20
SELECT TO_CHAR(start_time,'YYYY-MM-DD HH24:MI') start_time,
       TO_CHAR(end_time,'YYYY-MM-DD HH24:MI')   end_time,
       name, window_name
  FROM v$rsrc_plan_history
 ORDER BY start_time DESC
 FETCH FIRST 20 ROWS ONLY;

PROMPT ===== 8) ASH: son 1 saatte "resmgr:cpu quantum" bekleyen group'lar ======
SELECT g.consumer_group, COUNT(*) samples
  FROM v$active_session_history a
  JOIN dba_rsrc_consumer_groups g ON g.consumer_group_id = a.consumer_group_id
 WHERE a.event = 'resmgr:cpu quantum'
   AND a.sample_time > SYSDATE - 1/24
 GROUP BY g.consumer_group
 ORDER BY samples DESC;

-- =============================================================================
-- 9) CDB seviyesi (CDB$ROOT içinde çalıştırın)
-- =============================================================================
-- SELECT p.pdb_name, r.cpu_utilization_limit, r.avg_cpu_utilization,
--        r.cpu_consumed_time, r.cpu_wait_time, r.running_sessions_limit
--   FROM v$rsrcpdbmetric r JOIN cdb_pdbs p ON p.con_id = r.con_id;

-- =============================================================================
-- 10) OPERASYONEL KOMUTLAR
-- =============================================================================
-- Bir session'ı başka gruba taşı (örn. sorunlu rapor session'ı):
--   EXEC DBMS_RESOURCE_MANAGER.SWITCH_CONSUMER_GROUP_FOR_SESS(
--          session_id => 123, session_serial => 45678, consumer_group => 'BATCH_CG');
--
-- Bir user'ın tüm session'larını taşı:
--   EXEC DBMS_RESOURCE_MANAGER.SWITCH_CONSUMER_GROUP_FOR_USER('REPORT_USER','BATCH_CG');
--
-- Kendi session'ını değiştir (switch privilege gerekir):
--   DECLARE l_old VARCHAR2(30);
--   BEGIN DBMS_SESSION.SWITCH_CURRENT_CONSUMER_GROUP('BATCH_CG', l_old, FALSE); END;
--   /
--
-- Directive'i anlık güncelle (ör. rapor limitini geçici %60'a çıkar):
--   EXEC DBMS_RESOURCE_MANAGER.CREATE_PENDING_AREA;
--   EXEC DBMS_RESOURCE_MANAGER.UPDATE_PLAN_DIRECTIVE( -
--          plan => 'DAYTIME_PLAN', group_or_subplan => 'REPORT_CG', -
--          new_utilization_limit => 60);
--   EXEC DBMS_RESOURCE_MANAGER.VALIDATE_PENDING_AREA;
--   EXEC DBMS_RESOURCE_MANAGER.SUBMIT_PENDING_AREA;
--
-- Acil durumda Resource Manager'ı devre dışı bırak (scheduler da değiştiremez):
--   ALTER SYSTEM SET resource_manager_plan = 'FORCE:' SCOPE = MEMORY;
