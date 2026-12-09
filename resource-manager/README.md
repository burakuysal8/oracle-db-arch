# Oracle Database – Resource Manager + Service Yönetimi Örneği

Bu kit, tek bir PDB üzerinde çalışan üç farklı workload'u (OLTP, Reporting, Batch)
**service** bazında ayırıp **Resource Manager** ile CPU, parallelism, session ve
runaway query kontrolü uygulayan uçtan uca bir örnektir. Hedef sürüm: **Oracle 19c**
(21c/23ai ile de uyumlu). Hem single instance hem RAC senaryosu vardır.

## Mimari

```
            ┌──────────────── PDB1 ────────────────────────────────────┐
 App (OLTP) ──► OLTP_SVC   ──► mapping ──► OLTP_CG   (yüksek öncelik)  │
 BI / Rapor ──► REPORT_SVC ──► mapping ──► REPORT_CG (limitli, CANCEL) │
 ETL / Job  ──► BATCH_SVC  ──► mapping ──► BATCH_CG  (gece öncelikli)  │
 Diğer      ──► PDB1 default service ──► OTHER_GROUPS                  │
            │                                                          │
            │  07:00–20:00  DAYTIME_PLAN   (OLTP önde)                 │
            │  20:00–07:00  NIGHT_PLAN     (Batch önde)  ← Scheduler   │
            └──────────────────────────────────────────────────────────┘
 CDB$ROOT: CDB_PLAN → PDB'ler arası shares / utilization_limit
```

| Service      | Consumer Group | DAYTIME_PLAN                                    | NIGHT_PLAN              |
|--------------|----------------|-------------------------------------------------|-------------------------|
| OLTP_SVC     | OLTP_CG        | %55 CPU, parallel yok, 60 sn CPU üstü → REPORT_CG | %10                     |
| REPORT_SVC   | REPORT_CG      | %20, max %40, DOP 4, 10 aktif session, 15 dk → CANCEL_SQL | %20             |
| BATCH_SVC    | BATCH_CG       | %10, max %30, DOP 8, 4 aktif session             | %60, DOP 16, limitsiz  |
| (diğer)      | OTHER_GROUPS   | %5                                               | %5                      |

## Dosyalar ve çalıştırma sırası

| # | Dosya | Nerede | Ne yapar |
|---|-------|--------|----------|
| 1a | `01_services_single_instance.sql` | PDB1 (SYS) | `DBMS_SERVICE` ile service'leri oluşturur, startup/role-change trigger'ı |
| 1b | `01_services_rac.sh` | Grid/Oracle OS user | `srvctl` ile RAC service'leri (Application Continuity, drain) |
| 2 | `02_resource_plan.sql` | PDB1 (SYS) | Consumer group, DAYTIME/NIGHT plan, directive, service mapping |
| 3 | `03_plan_switching_windows.sql` | PDB1 (SYS) | Scheduler window ile gündüz/gece plan geçişi |
| 4 | `04_cdb_plan.sql` | CDB$ROOT (SYS) | PDB'ler arası CDB plan + PDB seviyesinde instance caging |
| 5 | `05_monitoring.sql` | PDB1 / CDB$ROOT | İzleme sorguları + operasyonel komutlar |
| 6 | `06_test.sql` | PDB1 | Demo user'lar ve service → consumer group doğrulaması |
| – | `tnsnames.ora` | Client | Service bazlı connect string'ler |
| 99 | `99_cleanup.sql` | PDB1 / CDB$ROOT | Her şeyi geri alır |

Single instance için **1a**, RAC (veya Oracle Restart) için **1b** kullanın; ikisini birden değil.

```
sqlplus / as sysdba
SQL> alter session set container = PDB1;
SQL> @01_services_single_instance.sql
SQL> @02_resource_plan.sql
SQL> @03_plan_switching_windows.sql
SQL> alter session set container = CDB$ROOT;
SQL> @04_cdb_plan.sql
```

## Önemli notlar

- **Mapping service adına göre büyük harfle yapılır** (`OLTP_SVC`). Session'ın service adı
  `SYS_CONTEXT('USERENV','SERVICE_NAME')` ile görünenle birebir eşleşmeli
  (`db_domain` set ise domain'li hali gelir — `02_resource_plan.sql` içindeki değişkeni ayarlayın).
- Mapping'in çalışması için session'ın ilgili consumer group'a **switch privilege**'ı olmalı;
  script bunu `PUBLIC`'e verir. Daha sıkı istiyorsanız user/role bazında verin.
- **Instance caging** (`cpu_count`) yalnızca bir resource plan aktifken devreye girer.
- Default maintenance window'lar `DEFAULT_MAINTENANCE_PLAN`'ı aktif eder; `03` script'i
  bunları `NIGHT_PLAN`'a yönlendirir ki gece planı ezilmesin.
- Plan değişikliği her zaman **pending area** üzerinden yapılır:
  `CREATE_PENDING_AREA → değişiklik → VALIDATE → SUBMIT`. Hata olursa `CLEAR_PENDING_AREA`.
- Üretimde önce `05_monitoring.sql` ile `V$RSRC_CONSUMER_GROUP.CPU_WAIT_TIME` değerlerini
  izleyip yüzdeleri gerçek yüke göre ayarlayın.
