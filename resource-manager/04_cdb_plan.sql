-- =============================================================================
-- 04_cdb_plan.sql
-- Multitenant: PDB'ler arası kaynak paylaşımı (CDB resource plan) +
-- PDB seviyesinde instance caging / memory limitleri.
-- Çalıştırma: sqlplus / as sysdba  (CDB$ROOT)
-- =============================================================================
SET SERVEROUTPUT ON
WHENEVER SQLERROR EXIT FAILURE
ALTER SESSION SET CONTAINER = CDB$ROOT;

EXEC DBMS_RESOURCE_MANAGER.CLEAR_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.CREATE_PENDING_AREA;

BEGIN
  DBMS_RESOURCE_MANAGER.CREATE_CDB_PLAN(
    plan    => 'CDB_PLAN',
    comment => 'PDB''ler arası CPU / parallel server paylaşımı');

  -- PDB1: kritik üretim -> 3 share, limitsiz
  DBMS_RESOURCE_MANAGER.CREATE_CDB_PLAN_DIRECTIVE(
    plan                  => 'CDB_PLAN',
    pluggable_database    => 'PDB1',
    shares                => 3,
    utilization_limit     => 100,
    parallel_server_limit => 100);

  -- PDB2: test/QA -> 1 share, en fazla %50 CPU, parallel server'ların %30'u
  DBMS_RESOURCE_MANAGER.CREATE_CDB_PLAN_DIRECTIVE(
    plan                  => 'CDB_PLAN',
    pluggable_database    => 'PDB2',
    shares                => 1,
    utilization_limit     => 50,
    parallel_server_limit => 30);

  -- Plana eklenmemiş / sonradan açılan PDB'ler
  DBMS_RESOURCE_MANAGER.UPDATE_CDB_DEFAULT_DIRECTIVE(
    plan                      => 'CDB_PLAN',
    new_shares                => 1,
    new_utilization_limit     => 30,
    new_parallel_server_limit => 20);

  -- Otomatik bakım işleri (stats, segment advisor)
  DBMS_RESOURCE_MANAGER.UPDATE_CDB_AUTOTASK_DIRECTIVE(
    plan                  => 'CDB_PLAN',
    new_shares            => 1,
    new_utilization_limit => 40);
END;
/

EXEC DBMS_RESOURCE_MANAGER.VALIDATE_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.SUBMIT_PENDING_AREA;

ALTER SYSTEM SET resource_manager_plan = 'CDB_PLAN' SCOPE = BOTH;

-- -----------------------------------------------------------------------------
-- Instance caging (CDB) ve PDB seviyesinde hard limitler (19c)
-- cpu_count yalnızca bir resource plan aktifken uygulanır.
-- Değerleri sunucunuza göre ayarlayın.
-- -----------------------------------------------------------------------------
-- ALTER SYSTEM SET cpu_count = 16 SCOPE = BOTH;                 -- tüm CDB

-- ALTER SESSION SET CONTAINER = PDB2;
-- ALTER SYSTEM SET cpu_count            = 4   SCOPE = BOTH;    -- PDB2 en fazla 4 CPU
-- ALTER SYSTEM SET sga_target           = 4G  SCOPE = BOTH;
-- ALTER SYSTEM SET pga_aggregate_target = 1G  SCOPE = BOTH;
-- ALTER SYSTEM SET pga_aggregate_limit  = 3G  SCOPE = BOTH;
-- ALTER SYSTEM SET max_iops             = 5000 SCOPE = BOTH;   -- Exadata dışı
-- ALTER SESSION SET CONTAINER = CDB$ROOT;

COLUMN plan               FORMAT A10
COLUMN pluggable_database FORMAT A25
SELECT plan, pluggable_database, shares, utilization_limit util,
       parallel_server_limit px_limit
  FROM dba_cdb_rsrc_plan_directives
 WHERE plan = 'CDB_PLAN'
 ORDER BY shares DESC NULLS LAST;
