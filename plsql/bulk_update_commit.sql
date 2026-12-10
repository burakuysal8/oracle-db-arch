-- =============================================================================
-- bulk_update_commit.sql
-- Cursor -> BULK COLLECT (LIMIT counter) -> FORALL UPDATE -> her counter satırda COMMIT
-- counter = FLOOR(block_size / avg_row_len) * db_file_multiblock_read_count
-- Örnek tablo: SH.SALES. Owner, tablo, cursor ve UPDATE'i kendi işinize göre değiştirin.
-- =============================================================================
SET SERVEROUTPUT ON

DECLARE
  -- Hedef tablo
  c_owner   CONSTANT VARCHAR2(128) := 'SH';
  c_table   CONSTANT VARCHAR2(128) := 'SALES';

  -- Hesaplama değişkenleri
  l_block_size      NUMBER;
  l_avg_row_len     NUMBER;
  l_mbrc            NUMBER;        -- db_file_multiblock_read_count
  l_rows_per_block  NUMBER;
  l_counter         PLS_INTEGER;   -- commit aralığı (satır)

  -- 1) Güncellenecek datayı seçen cursor
  CURSOR c_data IS
    SELECT s.ROWID              AS rid,
           s.amount_sold * 1.10 AS new_amount
      FROM sh.sales s
     WHERE s.time_id >= DATE '2026-01-01';

  -- 2) BULK COLLECT için collection'lar
  TYPE t_rid_tab IS TABLE OF ROWID;
  TYPE t_amt_tab IS TABLE OF sh.sales.amount_sold%TYPE;
  l_rids  t_rid_tab;
  l_amts  t_amt_tab;

  l_total_rows  PLS_INTEGER := 0;
  l_batch_no    PLS_INTEGER := 0;
BEGIN
  ---------------------------------------------------------------------------
  -- Commit aralığı hesabı
  ---------------------------------------------------------------------------
  SELECT TO_NUMBER(value) INTO l_mbrc
    FROM v$parameter WHERE name = 'db_file_multiblock_read_count';

  -- Tablonun tablespace'i farklı block size'a sahip olabilir;
  -- partitioned tablolarda tablespace_name boş gelir -> db_block_size kullanılır
  SELECT t.avg_row_len,
         NVL(ts.block_size,
             (SELECT TO_NUMBER(value) FROM v$parameter WHERE name = 'db_block_size'))
    INTO l_avg_row_len, l_block_size
    FROM dba_tables t
    LEFT JOIN dba_tablespaces ts ON ts.tablespace_name = t.tablespace_name
   WHERE t.owner = c_owner
     AND t.table_name = c_table;

  IF NVL(l_avg_row_len, 0) = 0 THEN
    RAISE_APPLICATION_ERROR(-20001,
      c_owner || '.' || c_table || ' için statistics yok. Önce DBMS_STATS.GATHER_TABLE_STATS çalıştırın.');
  END IF;

  l_rows_per_block := FLOOR(l_block_size / l_avg_row_len);   -- 8192/29 = 282
  l_counter        := l_rows_per_block * l_mbrc;              -- 282*128 = 36096

  DBMS_OUTPUT.PUT_LINE('block_size=' || l_block_size || ', avg_row_len=' || l_avg_row_len ||
                       ', rows/block=' || l_rows_per_block || ', mbrc=' || l_mbrc ||
                       ' -> counter=' || l_counter);

  ---------------------------------------------------------------------------
  -- Cursor -> BULK COLLECT (LIMIT counter) -> FORALL -> COMMIT
  ---------------------------------------------------------------------------
  OPEN c_data;
  LOOP
    FETCH c_data BULK COLLECT INTO l_rids, l_amts LIMIT l_counter;
    EXIT WHEN l_rids.COUNT = 0;

    FORALL i IN 1 .. l_rids.COUNT
      UPDATE sh.sales
         SET amount_sold = l_amts(i)
       WHERE ROWID = l_rids(i);

    l_total_rows := l_total_rows + SQL%ROWCOUNT;
    l_batch_no   := l_batch_no + 1;

    COMMIT;   -- her "counter" satırda bir commit

    DBMS_APPLICATION_INFO.SET_MODULE('BULK_UPDATE',
      'batch ' || l_batch_no || ', rows ' || l_total_rows);   -- V$SESSION'dan izlenebilir
  END LOOP;
  CLOSE c_data;

  DBMS_OUTPUT.PUT_LINE('Bitti: ' || l_batch_no || ' batch, ' || l_total_rows || ' satır güncellendi.');

EXCEPTION
  WHEN OTHERS THEN
    IF c_data%ISOPEN THEN CLOSE c_data; END IF;
    ROLLBACK;   -- yalnızca commit edilmemiş son batch geri alınır
    DBMS_OUTPUT.PUT_LINE('Hata, batch ' || (l_batch_no + 1) || ': ' || SQLERRM);
    RAISE;
END;
/
