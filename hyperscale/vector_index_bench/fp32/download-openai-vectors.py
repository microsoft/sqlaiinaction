"""
Download OpenAI 1536-dim embeddings from VDBBench S3 and import into SQL Server.

Downloads real OpenAI embeddings (text-embedding-ada-002 on C4 web corpus) from the
VDBBench public S3 bucket, then inserts them into dbo.VectorBench as VECTOR(1536).

Source: https://github.com/zilliztech/VectorDBBench
Dataset: OpenAI Large (5M vectors, 1536 dims, cosine metric)
Format:  Parquet files with columns: id (int), emb (list<float32>)
License: Public benchmark dataset, anonymous S3 access

Usage:
    # Download only (2 files ≈ 1M rows, ~5-6 GB)
    python download-openai-vectors.py --download-only --rows 1000000

    # Download + import to localhost
    python download-openai-vectors.py --server localhost --database vectorbench_fp32 --trusted --rows 1000000

    # Download + import to Azure SQL DB
    python download-openai-vectors.py --server zavafinsql.database.windows.net --database zavafinvector2 --rows 1000000

    # Import only (already downloaded)
    python download-openai-vectors.py --server localhost --database vectorbench_fp32 --trusted --skip-download

Requirements:
    pip install s3fs pyarrow mssql-python
"""

import argparse
import json
import math
import os
import pathlib
import time

S3_BUCKET = "assets.zilliz.com"
S3_DATASET = "benchmark/openai_large_5m"
ROWS_PER_FILE = 500_000
TOTAL_FILES = 10
DATA_DIR = pathlib.Path(__file__).parent / "data"


def download_parquet_files(num_files: int):
    """Download parquet files from VDBBench S3 (anonymous access)."""
    import s3fs

    DATA_DIR.mkdir(parents=True, exist_ok=True)

    fs = s3fs.S3FileSystem(anon=True, client_kwargs={"region_name": "us-west-2"})

    for i in range(num_files):
        filename = f"shuffle_train-{i:02d}-of-{TOTAL_FILES:02d}.parquet"
        s3_path = f"{S3_BUCKET}/{S3_DATASET}/{filename}"
        local_path = DATA_DIR / filename

        if local_path.exists():
            # Validate size matches remote
            remote_info = fs.info(s3_path)
            remote_size = remote_info.get("size", 0)
            local_size = local_path.stat().st_size
            if remote_size == local_size:
                print(f"  [{i+1}/{num_files}] {filename} — already downloaded ({local_size:,} bytes)")
                continue
            else:
                print(f"  [{i+1}/{num_files}] {filename} — size mismatch, re-downloading")

        print(f"  [{i+1}/{num_files}] Downloading {filename} ...")
        start = time.time()
        fs.download(s3_path, str(local_path))
        elapsed = time.time() - start
        size_mb = local_path.stat().st_size / (1024 * 1024)
        print(f"           {size_mb:,.1f} MB in {elapsed:.1f}s ({size_mb/elapsed:.1f} MB/s)")

    print(f"\n  Downloaded {num_files} files to {DATA_DIR}")


def import_to_sql(server: str, database: str, trusted: bool, num_files: int, max_rows: int, batch_size: int):
    """Read parquet files and insert vectors into dbo.VectorBench."""
    import pyarrow.parquet as pq
    import mssql_python

    if trusted:
        conn_str = (
            f"Server={server};"
            f"Database={database};"
            f"Trusted_Connection=yes;"
            f"TrustServerCertificate=yes;"
        )
    else:
        conn_str = (
            f"Server={server};"
            f"Database={database};"
            f"Authentication=ActiveDirectoryDefault;"
            f"Encrypt=yes;"
            f"TrustServerCertificate=no;"
        )

    print(f"\n  Connecting to {server} / {database} ...")
    conn = mssql_python.connect(conn_str, autocommit=True)
    cursor = conn.cursor()

    # Check existing rows
    cursor.execute("SELECT COUNT(*) FROM dbo.VectorBench")
    existing = cursor.fetchone()[0]
    print(f"  Existing rows: {existing:,}")

    if existing >= max_rows:
        print(f"  Already have {existing:,} rows (target: {max_rows:,}). Nothing to do.")
        cursor.close()
        conn.close()
        return

    remaining = max_rows - existing
    print(f"  Need to insert: {remaining:,} rows")
    print(f"  Batch size: {batch_size}")

    total_inserted = 0
    start_time = time.time()
    reconnect_interval = 200_000
    rows_since_reconnect = 0

    for file_idx in range(num_files):
        if total_inserted >= remaining:
            break

        filename = f"shuffle_train-{file_idx:02d}-of-{TOTAL_FILES:02d}.parquet"
        filepath = DATA_DIR / filename

        if not filepath.exists():
            print(f"  ERROR: {filename} not found. Run with --download-only first.")
            break

        print(f"\n  Reading {filename} ...")
        table = pq.read_table(filepath)
        embeddings = table.column("emb")
        file_rows = len(embeddings)
        print(f"  {file_rows:,} vectors in file")

        file_inserted = 0
        batch_count = 0

        while file_inserted < file_rows and total_inserted < remaining:
            # Reconnect periodically to avoid token expiry
            if rows_since_reconnect >= reconnect_interval:
                print(f"  Reconnecting (token refresh after {rows_since_reconnect:,} rows)...")
                try:
                    cursor.close()
                    conn.close()
                except Exception:
                    pass
                conn = mssql_python.connect(conn_str, autocommit=True)
                cursor = conn.cursor()
                rows_since_reconnect = 0

            current_batch = min(batch_size, file_rows - file_inserted, remaining - total_inserted)

            values_list = []
            for j in range(current_batch):
                row_idx = file_inserted + j
                vec = embeddings[row_idx].as_py()  # list of floats
                vec_json = json.dumps(vec)
                values_list.append(f"('{vec_json}')")

            sql = f"INSERT INTO dbo.VectorBench (Vec) VALUES {','.join(values_list)}"

            try:
                cursor.execute(sql)
            except Exception as e:
                print(f"  ERROR at batch {batch_count}: {e}")
                print(f"  Attempting reconnect and retry...")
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
                    print(f"  RETRY FAILED: {e2}")
                    raise

            file_inserted += current_batch
            total_inserted += current_batch
            batch_count += 1
            rows_since_reconnect += current_batch

            if batch_count % 50 == 0:
                elapsed = time.time() - start_time
                rate = total_inserted / elapsed if elapsed > 0 else 0
                eta_min = (remaining - total_inserted) / rate / 60 if rate > 0 else 0
                print(
                    f"  {existing + total_inserted:>10,} / {max_rows:,} rows "
                    f"({total_inserted / remaining * 100:5.1f}%) | "
                    f"{rate:,.0f} rows/sec | "
                    f"ETA: {eta_min:.1f} min"
                )

        print(f"  File {file_idx}: inserted {file_inserted:,} rows")

    elapsed = time.time() - start_time
    cursor.execute("SELECT COUNT(*) FROM dbo.VectorBench")
    final_count = cursor.fetchone()[0]

    print(f"\n  Done. Inserted {total_inserted:,} rows in {elapsed:.1f}s ({total_inserted/elapsed:,.0f} rows/sec)")
    print(f"  Final row count: {final_count:,}")

    cursor.close()
    conn.close()


def main():
    parser = argparse.ArgumentParser(
        description="Download OpenAI 1536-dim vectors from VDBBench S3 and import into SQL Server"
    )
    parser.add_argument("--server", help="SQL Server name")
    parser.add_argument("--database", help="Database name")
    parser.add_argument("--trusted", action="store_true", help="Use Windows Auth")
    parser.add_argument("--rows", type=int, default=1_000_000, help="Number of rows to import (default: 1000000)")
    parser.add_argument("--batch-size", type=int, default=10, help="Rows per INSERT (default: 10)")
    parser.add_argument("--download-only", action="store_true", help="Download files only, don't import")
    parser.add_argument("--skip-download", action="store_true", help="Skip download, import from existing files")
    args = parser.parse_args()

    num_files = math.ceil(args.rows / ROWS_PER_FILE)
    num_files = min(num_files, TOTAL_FILES)

    print("=" * 60)
    print(" OpenAI 1536-dim Vector Download + Import")
    print("=" * 60)
    print(f"  Source:     s3://{S3_BUCKET}/{S3_DATASET}/")
    print(f"  Files:      {num_files} of {TOTAL_FILES} (shuffle_train-*.parquet)")
    print(f"  Target:     {args.rows:,} rows")
    print(f"  Dimensions: 1536 (float32, OpenAI text-embedding-ada-002)")
    print(f"  Local dir:  {DATA_DIR}")
    print()

    # Step 1: Download
    if not args.skip_download:
        print("Step 1: Downloading from S3 (anonymous access)...")
        download_parquet_files(num_files)
    else:
        print("Step 1: Skipping download (--skip-download)")

    # Step 2: Import
    if args.download_only:
        print("\nStep 2: Skipping import (--download-only)")
    else:
        if not args.server or not args.database:
            parser.error("--server and --database are required for import (or use --download-only)")
        print(f"\nStep 2: Importing into {args.server} / {args.database} ...")
        import_to_sql(args.server, args.database, args.trusted, num_files, args.rows, args.batch_size)

    print("\nComplete.")


if __name__ == "__main__":
    main()
