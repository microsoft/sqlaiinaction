"""
Vector Index Benchmark (FP32) — Import OpenAI Vectors from Parquet
Reads real OpenAI text-embedding-3-large vectors from downloaded VDBBench
parquet files and inserts them into dbo.VectorBench.

Source: VDBBench OpenAI Large dataset (5M vectors, 1536 dims)
        https://github.com/zilliztech/VectorDBBench
        S3: s3://assets.zilliz.com/benchmark/openai_large_5m/

Parquet files must be in the data/ subdirectory. Download them first with:
    python download-openai-vectors.py --download-only --rows 1000000

Usage:
    # Azure AD Default
    python import-openai-vectors.py --server myserver.database.windows.net --database vectorbench

    # Windows Auth (localhost)
    python import-openai-vectors.py --server localhost --database vectorbench --trusted

    # Limit rows (default: all rows in downloaded files)
    python import-openai-vectors.py --server localhost --database vectorbench --trusted --rows 1000000
"""

import argparse
import json
import os
import time

import pyarrow.parquet as pq
import mssql_python


def build_connection_string(server: str, database: str, trusted: bool = False) -> str:
    if trusted:
        return (
            f"Server={server};"
            f"Database={database};"
            f"Trusted_Connection=yes;"
            f"TrustServerCertificate=yes;"
        )
    return (
        f"Server={server};"
        f"Database={database};"
        f"Authentication=ActiveDirectoryDefault;"
        f"Encrypt=yes;"
        f"TrustServerCertificate=no;"
    )


def get_current_row_count(cursor) -> int:
    cursor.execute("SELECT COUNT(*) FROM dbo.VectorBench")
    row = cursor.fetchone()
    return row[0] if row else 0


def log(msg: str, label: str = ""):
    prefix = f"[{label}] " if label else ""
    print(f"{prefix}{msg}", flush=True)


def get_parquet_files(data_dir: str) -> list[str]:
    """Find all parquet files in the data directory, sorted by name."""
    files = sorted([
        os.path.join(data_dir, f)
        for f in os.listdir(data_dir)
        if f.endswith(".parquet")
    ])
    return files


def import_vectors(server: str, database: str, max_rows: int, batch_size: int,
                   label: str = "", trusted: bool = False, data_dir: str = "data"):
    parquet_files = get_parquet_files(data_dir)
    if not parquet_files:
        log(f"ERROR: No parquet files found in {data_dir}/", label)
        log("  Run: python download-openai-vectors.py --download-only --rows 1000000", label)
        return

    log(f"  Found {len(parquet_files)} parquet file(s) in {data_dir}/", label)
    for f in parquet_files:
        log(f"    {os.path.basename(f)}", label)

    conn_str = build_connection_string(server, database, trusted=trusted)

    log(f"Connecting to {server} / {database} ...", label)
    conn = mssql_python.connect(conn_str, autocommit=True)
    cursor = conn.cursor()

    existing = get_current_row_count(cursor)
    log(f"  Existing rows: {existing:,}", label)

    if existing >= max_rows:
        log(f"  Already have {existing:,} rows (target: {max_rows:,}). Nothing to do.", label)
        cursor.close()
        conn.close()
        return

    remaining = max_rows - existing
    log(f"  Need to insert: {remaining:,} rows", label)
    log(f"  Batch size: {batch_size}", label)
    log(f"  Source: Real OpenAI embeddings (text-embedding-3-large, 1536 dims)", label)
    log("", label)

    start_time = time.time()
    total_inserted = 0
    batches = 0
    reconnect_interval = 200_000
    rows_since_reconnect = 0

    # Track how many rows we've skipped (for resume support)
    rows_to_skip = existing

    for pq_file in parquet_files:
        if total_inserted >= remaining:
            break

        log(f"  Reading {os.path.basename(pq_file)} ...", label)
        table = pq.read_table(pq_file)
        num_rows_in_file = table.num_rows
        log(f"    {num_rows_in_file:,} rows in file", label)

        emb_col = table.column("emb")

        for row_idx in range(num_rows_in_file):
            if total_inserted >= remaining:
                break

            # Skip rows we've already inserted (resume support)
            if rows_to_skip > 0:
                rows_to_skip -= 1
                continue

            # Periodic reconnection to prevent Azure AD token expiry
            if rows_since_reconnect >= reconnect_interval:
                log(f"  Reconnecting (token refresh after {rows_since_reconnect:,} rows)...", label)
                try:
                    cursor.close()
                    conn.close()
                except Exception:
                    pass
                conn = mssql_python.connect(conn_str, autocommit=True)
                cursor = conn.cursor()
                rows_since_reconnect = 0

            # Accumulate a batch
            values_list = []
            batch_count = 0
            while batch_count < batch_size and total_inserted + batch_count < remaining and row_idx + batch_count < num_rows_in_file:
                if rows_to_skip > 0:
                    rows_to_skip -= 1
                    batch_count += 1
                    continue
                vec = emb_col[row_idx + batch_count].as_py()
                vec_json = json.dumps(vec)
                values_list.append(f"('{vec_json}')")
                batch_count += 1

            if not values_list:
                row_idx += batch_count
                continue

            sql = f"INSERT INTO dbo.VectorBench (Vec) VALUES {','.join(values_list)}"

            try:
                cursor.execute(sql)
            except Exception as e:
                log(f"  ERROR at batch {batches}: {e}", label)
                log(f"  Attempting reconnect and retry...", label)
                try:
                    cursor.close()
                    conn.close()
                except Exception:
                    pass
                conn = mssql_python.connect(conn_str, autocommit=True)
                cursor = conn.cursor()
                rows_since_reconnect = 0
                try:
                    cursor.execute(sql)
                except Exception as e2:
                    log(f"  RETRY FAILED: {e2}", label)
                    raise

            actual_inserted = len(values_list)
            total_inserted += actual_inserted
            batches += 1
            rows_since_reconnect += actual_inserted

            # Advance row_idx past the batch (minus 1 since the for loop increments)
            row_idx += batch_count - 1

            if batches % 50 == 0:
                elapsed = time.time() - start_time
                rate = total_inserted / elapsed if elapsed > 0 else 0
                eta_seconds = (remaining - total_inserted) / rate if rate > 0 else 0
                eta_min = eta_seconds / 60
                log(
                    f"  {existing + total_inserted:>10,} / {max_rows:,} rows "
                    f"({total_inserted / remaining * 100:5.1f}%) | "
                    f"{rate:,.0f} rows/sec | "
                    f"ETA: {eta_min:.1f} min",
                    label
                )

        # Free memory for this file
        del table, emb_col

    elapsed = time.time() - start_time
    final_count = get_current_row_count(cursor)

    log("", label)
    log(f"  Done. Inserted {total_inserted:,} rows in {elapsed:.1f}s ({total_inserted/elapsed:,.0f} rows/sec)", label)
    log(f"  Final row count: {final_count:,}", label)

    cursor.close()
    conn.close()


def main():
    parser = argparse.ArgumentParser(description="Import OpenAI vectors from parquet into VectorBench")
    parser.add_argument("--server", required=True)
    parser.add_argument("--database", required=True)
    parser.add_argument("--rows", type=int, default=1_000_000, help="Max rows to import (default: 1000000)")
    parser.add_argument("--batch-size", type=int, default=10, help="Rows per INSERT (default: 10)")
    parser.add_argument("--label", default="")
    parser.add_argument("--trusted", action="store_true", help="Use Windows Auth")
    parser.add_argument("--data-dir", default="data", help="Directory containing parquet files")
    args = parser.parse_args()

    log("=" * 60, args.label)
    log(" Vector Index Benchmark (FP32) — Import OpenAI Vectors", args.label)
    log("=" * 60, args.label)
    log(f"  Server:     {args.server}", args.label)
    log(f"  Database:   {args.database}", args.label)
    log(f"  Target:     {args.rows:,} rows", args.label)
    log(f"  Batch size: {args.batch_size}", args.label)
    log(f"  Source:     OpenAI text-embedding-3-large (1536 dims)", args.label)
    log(f"  Data dir:   {args.data_dir}", args.label)
    log("", args.label)

    import_vectors(args.server, args.database, args.rows, args.batch_size,
                   args.label, trusted=args.trusted, data_dir=args.data_dir)


if __name__ == "__main__":
    main()
