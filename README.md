# Oracle DB Architecture

An interactive walkthrough of how a transaction (UPDATE + COMMIT) moves through the Oracle Database architecture.

- `index.html`: the site, with two views switched from the top bar:
  - **Transaction Flow**: step-by-step viewer. Click the diagram or use the â€¹ â€º buttons / arrow keys to move between steps.
  - **Architecture Poster**: one-page poster of the architecture (Turkish).
  - **Resource Manager**: Resource Manager + service management example (Turkish). Overview page plus one page per step with explanation and the script (copy / download). Deep links: `#rm`, `#rm-1a`, `#rm-2`, â€¦ `#rm-99`.
  - **Bulk Update**: PL/SQL example (Turkish): cursor + BULK COLLECT + FORALL with a commit interval computed from avg_row_len, block size and db_file_multiblock_read_count, with an interactive calculator. Link: `#bulk`.
- `plsql/bulk_update_commit.sql`: the script shown in the Bulk Update tab.
- `resource-manager/`: the SQL / shell scripts shown in the Resource Manager tab.

Live: https://burakuysal8.github.io/oracle-db-arch/
- `architecture.png`: the architecture diagram (instance, SGA, PGA, background processes, physical files).
- `transaction-flow.gif`: the same 7 steps as an animated GIF.

## Steps

1. Connect and send SQL
2. Parse (shared pool: library cache, dictionary cache)
3. Read the block (buffer cache, datafiles on a cache miss)
4. Change in memory (dirty block, redo into the log buffer)
5. COMMIT (LGWR writes redo to the online redo log files)
6. Checkpoint (CKPT signals DBWR to write dirty blocks)
7. Archive (ARCn copies filled redo logs)
