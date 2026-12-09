-- =============================================================================
-- 02_resource_plan.sql
-- Consumer group, DAYTIME_PLAN / NIGHT_PLAN ve service -> group mapping.
-- Çalıştırma: sqlplus / as sysdba  ->  ALTER SESSION SET CONTAINER = PDB1;
-- =============================================================================
SET SERVEROUTPUT ON
WHENEVER SQLERROR EXIT FAILURE

-- db_domain set ise service adı domain'li gelir (ör. OLTP_SVC.CORP.LOCAL).
-- Kontrol: SELECT name FROM v$active_services;
DEFINE SVC_SUFFIX = ''

-- Tekrar çalıştırılabilir olsun: önce eski pending area'yı temizle
EXEC DBMS_RESOURCE_MANAGER.CLEAR_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.CREATE_PENDING_AREA;

-- -----------------------------------------------------------------------------
-- 1) Consumer group'lar
-- -----------------------------------------------------------------------------
BEGIN
  DBMS_RESOURCE_MANAGER.CREATE_CONSUMER_GROUP(
    consumer_group => 'OLTP_CG',
    comment        => 'Online uygulama - kısa, kritik transaction''lar');
  DBMS_RESOURCE_MANAGER.CREATE_CONSUMER_GROUP(
    consumer_group => 'REPORT_CG',
    comment        => 'BI / ad-hoc raporlama');
  DBMS_RESOURCE_MANAGER.CREATE_CONSUMER_GROUP(
    consumer_group => 'BATCH_CG',
    comment        => 'ETL ve gece batch job''ları');
END;
/

-- -----------------------------------------------------------------------------
-- 2) DAYTIME_PLAN – gündüz OLTP öncelikli
--    mgmt_p1 değerleri aynı level'da toplam <= 100
-- -----------------------------------------------------------------------------
BEGIN
  DBMS_RESOURCE_MANAGER.CREATE_PLAN(
    plan    => 'DAYTIME_PLAN',
    comment => 'Mesai saatleri: OLTP öncelikli, rapor ve batch sınırlı');

  -- Admin / background işler
  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan             => 'DAYTIME_PLAN',
    group_or_subplan => 'SYS_GROUP',
    comment          => 'SYS / SYSTEM',
    mgmt_p1          => 10);

  -- OLTP: en yüksek pay, parallel yok.
  -- 60 CPU saniyesini aşan "kaçak" sorgu o call süresince REPORT_CG'ye düşer,
  -- call bitince OLTP_CG'ye geri döner (switch_for_call).
  -- Idle kalıp lock tutan session'lar 5 dk sonra kill edilir.
  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'DAYTIME_PLAN',
    group_or_subplan         => 'OLTP_CG',
    comment                  => 'OLTP',
    mgmt_p1                  => 55,
    parallel_degree_limit_p1 => 1,
    switch_group             => 'REPORT_CG',
    switch_time              => 60,
    switch_for_call          => TRUE,
    max_idle_blocker_time    => 300);

  -- REPORT: %20 garanti, en fazla %40 CPU, DOP 4, aynı anda 10 aktif session
  -- (fazlası 5 dk kuyrukta bekler, sonra hata alır),
  -- 15 dk'yı aşan / aşacağı tahmin edilen sorgu iptal edilir.
  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'DAYTIME_PLAN',
    group_or_subplan         => 'REPORT_CG',
    comment                  => 'Raporlama - kontrollü',
    mgmt_p1                  => 20,
    utilization_limit        => 40,
    parallel_degree_limit_p1 => 4,
    active_sess_pool_p1      => 10,
    queueing_p1              => 300,
    switch_group             => 'CANCEL_SQL',
    switch_time              => 900,
    switch_estimate          => TRUE,
    switch_for_call          => TRUE,
    max_idle_time            => 3600);

  -- BATCH: gündüz kısıtlı
  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'DAYTIME_PLAN',
    group_or_subplan         => 'BATCH_CG',
    comment                  => 'Batch - gündüz kısıtlı',
    mgmt_p1                  => 10,
    utilization_limit        => 30,
    parallel_degree_limit_p1 => 8,
    active_sess_pool_p1      => 4,
    session_pga_limit        => 2048);     -- MB, 18c+

  -- Zorunlu: plana uymayan her şey
  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'DAYTIME_PLAN',
    group_or_subplan         => 'OTHER_GROUPS',
    comment                  => 'Eşleşmeyen session''lar',
    mgmt_p1                  => 5,
    utilization_limit        => 20,
    parallel_degree_limit_p1 => 2);
END;
/

-- -----------------------------------------------------------------------------
-- 3) NIGHT_PLAN – gece Batch öncelikli
-- -----------------------------------------------------------------------------
BEGIN
  DBMS_RESOURCE_MANAGER.CREATE_PLAN(
    plan    => 'NIGHT_PLAN',
    comment => 'Gece: batch/ETL öncelikli');

  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan => 'NIGHT_PLAN', group_or_subplan => 'SYS_GROUP',
    comment => 'SYS', mgmt_p1 => 5);

  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'NIGHT_PLAN',
    group_or_subplan         => 'BATCH_CG',
    comment                  => 'Batch - tam güç',
    mgmt_p1                  => 60,
    parallel_degree_limit_p1 => 16);

  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan                     => 'NIGHT_PLAN',
    group_or_subplan         => 'REPORT_CG',
    comment                  => 'Gece raporları',
    mgmt_p1                  => 20,
    parallel_degree_limit_p1 => 8,
    switch_group             => 'CANCEL_SQL',
    switch_time              => 3600,
    switch_for_call          => TRUE);

  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan => 'NIGHT_PLAN', group_or_subplan => 'OLTP_CG',
    comment => 'Gece OLTP trafiği', mgmt_p1 => 10,
    parallel_degree_limit_p1 => 1);

  DBMS_RESOURCE_MANAGER.CREATE_PLAN_DIRECTIVE(
    plan => 'NIGHT_PLAN', group_or_subplan => 'OTHER_GROUPS',
    comment => 'Diğer + ORA$AUTOTASK (stats, advisor)', mgmt_p1 => 5);
END;
/

-- -----------------------------------------------------------------------------
-- 4) Mapping kuralları
--    Varsayılan öncelik sırası: EXPLICIT > SERVICE_MODULE_ACTION > SERVICE_MODULE
--    > MODULE_NAME_ACTION > MODULE_NAME > SERVICE_NAME > ORACLE_USER > CLIENT_*
-- -----------------------------------------------------------------------------
BEGIN
  -- Ana kural: service -> consumer group
  DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(
    attribute => DBMS_RESOURCE_MANAGER.SERVICE_NAME,
    value     => 'OLTP_SVC&SVC_SUFFIX',   consumer_group => 'OLTP_CG');
  DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(
    attribute => DBMS_RESOURCE_MANAGER.SERVICE_NAME,
    value     => 'REPORT_SVC&SVC_SUFFIX', consumer_group => 'REPORT_CG');
  DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(
    attribute => DBMS_RESOURCE_MANAGER.SERVICE_NAME,
    value     => 'BATCH_SVC&SVC_SUFFIX',  consumer_group => 'BATCH_CG');

  -- Ek kural: ETL user'ı hangi service'ten gelirse gelsin BATCH_CG
  -- (SERVICE_NAME, ORACLE_USER'dan önce gelir; service mapping varsa o kazanır)
  DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(
    attribute => DBMS_RESOURCE_MANAGER.ORACLE_USER,
    value     => 'ETL_USER',    consumer_group => 'BATCH_CG');

  -- Ek kural: OLTP service'ine SQL Developer ile bağlanan geliştirici
  -- OLTP önceliği almasın (MODULE_NAME, SERVICE_NAME'den önce gelir)
  DBMS_RESOURCE_MANAGER.SET_CONSUMER_GROUP_MAPPING(
    attribute => DBMS_RESOURCE_MANAGER.MODULE_NAME,
    value     => 'SQL Developer', consumer_group => 'REPORT_CG');
END;
/

-- -----------------------------------------------------------------------------
-- 5) Doğrula ve uygula
-- -----------------------------------------------------------------------------
EXEC DBMS_RESOURCE_MANAGER.VALIDATE_PENDING_AREA;
EXEC DBMS_RESOURCE_MANAGER.SUBMIT_PENDING_AREA;

-- -----------------------------------------------------------------------------
-- 6) Switch privilege – mapping'in uygulanabilmesi için şart
-- -----------------------------------------------------------------------------
BEGIN
  FOR g IN (SELECT 'OLTP_CG' cg FROM dual UNION ALL
            SELECT 'REPORT_CG'   FROM dual UNION ALL
            SELECT 'BATCH_CG'    FROM dual) LOOP
    DBMS_RESOURCE_MANAGER_PRIVS.GRANT_SWITCH_CONSUMER_GROUP(
      grantee_name   => 'PUBLIC',
      consumer_group => g.cg,
      grant_option   => FALSE);
  END LOOP;
END;
/

-- -----------------------------------------------------------------------------
-- 7) Planı aktive et (03 script'i scheduler window'larını kurana kadar)
-- -----------------------------------------------------------------------------
ALTER SYSTEM SET resource_manager_plan = 'DAYTIME_PLAN' SCOPE = BOTH;

-- -----------------------------------------------------------------------------
-- 8) Özet
-- -----------------------------------------------------------------------------
COLUMN plan              FORMAT A14
COLUMN group_or_subplan  FORMAT A14
SELECT plan, group_or_subplan, mgmt_p1, utilization_limit util,
       parallel_degree_limit_p1 dop, active_sess_pool_p1 sess_pool,
       switch_group, switch_time
  FROM dba_rsrc_plan_directives
 WHERE plan IN ('DAYTIME_PLAN','NIGHT_PLAN')
 ORDER BY plan, mgmt_p1 DESC;

COLUMN attribute       FORMAT A15
COLUMN value           FORMAT A20
COLUMN consumer_group  FORMAT A12
SELECT attribute, value, consumer_group
  FROM dba_rsrc_group_mappings
 WHERE consumer_group IN ('OLTP_CG','REPORT_CG','BATCH_CG')
 ORDER BY attribute, value;
