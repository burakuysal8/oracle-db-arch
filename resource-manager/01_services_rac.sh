#!/bin/bash
# =============================================================================
# 01_services_rac.sh
# RAC (2 node: ORCL1, ORCL2) üzerinde srvctl ile service yönetimi - 19c syntax.
# oracle OS user'ı ile, ORACLE_HOME = database home iken çalıştırın.
# =============================================================================
set -euo pipefail

DB=ORCL
PDB=PDB1

# -----------------------------------------------------------------------------
# 1) OLTP_SVC: her iki node'da aktif, Application Continuity (TAC/AC) açık
# -----------------------------------------------------------------------------
srvctl add service -db $DB -service OLTP_SVC -pdb $PDB \
  -preferred ORCL1,ORCL2 \
  -role PRIMARY -policy AUTOMATIC \
  -failovertype TRANSACTION -commit_outcome TRUE \
  -failoverretry 30 -failoverdelay 10 \
  -replay_init_time 600 -retention 86400 \
  -notification TRUE \
  -clbgoal SHORT -rlbgoal SERVICE_TIME \
  -drain_timeout 300 -stopoption IMMEDIATE

# -----------------------------------------------------------------------------
# 2) REPORT_SVC: tercihen node 2, node 2 düşerse node 1'e geçer.
#    Ayrıca Active Data Guard standby'da da çalışabilir (-role).
# -----------------------------------------------------------------------------
srvctl add service -db $DB -service REPORT_SVC -pdb $PDB \
  -preferred ORCL2 -available ORCL1 \
  -role PRIMARY,PHYSICAL_STANDBY -policy AUTOMATIC \
  -failovertype SELECT -failoverretry 30 -failoverdelay 10 \
  -notification TRUE -clbgoal LONG -rlbgoal THROUGHPUT \
  -drain_timeout 120 -stopoption IMMEDIATE

# -----------------------------------------------------------------------------
# 3) BATCH_SVC: sadece node 1 (cache affinity), node 1 düşerse node 2
# -----------------------------------------------------------------------------
srvctl add service -db $DB -service BATCH_SVC -pdb $PDB \
  -preferred ORCL1 -available ORCL2 \
  -role PRIMARY -policy AUTOMATIC \
  -failovertype NONE -clbgoal LONG -rlbgoal THROUGHPUT \
  -drain_timeout 600 -stopoption TRANSACTIONAL

# -----------------------------------------------------------------------------
# 4) Başlat ve kontrol et
# -----------------------------------------------------------------------------
srvctl start service -db $DB -service OLTP_SVC,REPORT_SVC,BATCH_SVC
srvctl status service -db $DB
srvctl config service -db $DB -service OLTP_SVC

# =============================================================================
# OPERASYONEL KOMUTLAR (örnek – gerektiğinde elle çalıştırın)
# =============================================================================
: <<'OPS'
# Planlı bakım: node 1'i boşalt – session'lar drain_timeout içinde node 2'ye geçer
srvctl stop instance -db ORCL -node racnode1 -drain_timeout 300 -stopoption IMMEDIATE -failover

# Tek bir service'i başka instance'a taşı (session drain ile)
srvctl relocate service -db ORCL -service REPORT_SVC -oldinst ORCL2 -newinst ORCL1 \
  -drain_timeout 60 -stopoption IMMEDIATE

# Bakım sonrası service'i tercih edilen instance'a geri al
srvctl relocate service -db ORCL -service REPORT_SVC -oldinst ORCL1 -newinst ORCL2

# Gün içinde batch'i geçici durdur (yeni bağlantı alınmaz, mevcutlar biter)
srvctl stop service -db ORCL -service BATCH_SVC -drain_timeout 600 -stopoption TRANSACTIONAL

# Service attribute değiştir
srvctl modify service -db ORCL -service OLTP_SVC -drain_timeout 120
srvctl modify service -db ORCL -service BATCH_SVC -modifyconfig -preferred ORCL1,ORCL2

# Kaldırma
srvctl stop   service -db ORCL -service BATCH_SVC
srvctl remove service -db ORCL -service BATCH_SVC
OPS
