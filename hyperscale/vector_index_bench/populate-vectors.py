"""
Vector Index Benchmark — Populate 1M Random Vectors
Uses mssql-python driver to insert 1M rows of VECTOR(3072, float16) into dbo.VectorBench.

Usage:
    python populate-vectors.py --server <server> --database <database> [--rows 1000000] [--batch-size 200]

    # Azure AD Default (picks up az login / Connect-AzAccount)
    python populate-vectors.py --server myserver.database.windows.net --database vectorbench

    # Windows Auth (localhost)
    python populate-vectors.py --server localhost --database vectorbench --trusted
"""

import argparse
import json
import time
import numpy as np
import mssql_python


def build_connection_string(server: str, database: str, trusted: bool = False) -> str:
    """Build a connection string for Azure SQL or localhost."""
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


def generate_vector_json(dim: int = 3072) -> str:
    """Generate a random unit-normalized vector as a JSON array string."""
    vec = np.random.randn(dim).astype(np.float32)
    # Normalize to unit length (typical for embeddings)
    vec = vec / np.linalg.norm(vec)
    return json.dumps(vec.tolist())


def get_current_row_count(cursor) -> int:
    """Get the current number of rows in VectorBench."""
    cursor.execute("SELECT COUNT(*) FROM dbo.VectorBench")
    row = cursor.fetchone()
    return row[0] if row else 0


def log(msg: str, label: str = ""):
    """Print a message with optional label prefix for multi-process visibility."""
    prefix = f"[{label}] " if label else ""
    print(f"{prefix}{msg}", flush=True)


def populate(server: str, database: str, total_rows: int, batch_size: int, label: str = "", trusted: bool = False):
    conn_str = build_connection_string(server, database, trusted=trusted)

    log(f"Connecting to {server} / {database} ...", label)
    conn = mssql_python.connect(conn_str, autocommit=True)
    cursor = conn.cursor()

    # Check current state
    existing = get_current_row_count(cursor)
    log(f"  Existing rows: {existing:,}", label)

    if existing >= total_rows:
        log(f"  Already have {existing:,} rows (target: {total_rows:,}). Nothing to do.", label)
        cursor.close()
        conn.close()
        return

    remaining = total_rows - existing
    log(f"  Need to insert: {remaining:,} rows", label)
    log(f"  Batch size: {batch_size}", label)
    log(f"  Vector dimensions: 3072 (float16)", label)
    log("", label)

    # Build INSERT with multiple VALUES rows per batch
    # Each vector JSON is ~25KB so we keep batches moderate
    start_time = time.time()
    inserted = 0
    batches = 0
    reconnect_interval = 200_000  # Reconnect every 200K rows to avoid token expiry
    rows_since_reconnect = 0

    while inserted < remaining:
        # Periodic reconnection to prevent Azure AD token expiry (~1 hour)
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
            log(f"  Reconnected.", label)

        current_batch = min(batch_size, remaining - inserted)

        # Build batch INSERT — column is VECTOR(3072, float16) so server
        # handles implicit conversion from JSON string, no CAST needed
        values_list = []
        for _ in range(current_batch):
            vec_json = generate_vector_json(3072)
            values_list.append(f"('{vec_json}')")

        sql = f"INSERT INTO dbo.VectorBench (Vec) VALUES {','.join(values_list)}"

        try:
            cursor.execute(sql)
        except Exception as e:
            log(f"  ERROR at batch {batches}: {e}", label)
            log(f"  SQL length: {len(sql):,} chars", label)
            # Try reconnecting and retrying once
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

        inserted += current_batch
        batches += 1
        rows_since_reconnect += current_batch

        # Progress every 50 batches
        if batches % 50 == 0:
            elapsed = time.time() - start_time
            rate = inserted / elapsed if elapsed > 0 else 0
            eta_seconds = (remaining - inserted) / rate if rate > 0 else 0
            eta_min = eta_seconds / 60
            log(
                f"  {existing + inserted:>10,} / {total_rows:,} rows "
                f"({inserted / remaining * 100:5.1f}%) | "
                f"{rate:,.0f} rows/sec | "
                f"ETA: {eta_min:.1f} min",
                label
            )

    elapsed = time.time() - start_time
    final_count = get_current_row_count(cursor)

    log("", label)
    log(f"  Done. Inserted {inserted:,} rows in {elapsed:.1f}s ({inserted/elapsed:,.0f} rows/sec)", label)
    log(f"  Final row count: {final_count:,}", label)

    cursor.close()
    conn.close()


def main():
    parser = argparse.ArgumentParser(description="Populate VectorBench with random vectors")
    parser.add_argument("--server", required=True, help="SQL Server name (e.g., server.database.windows.net)")
    parser.add_argument("--database", required=True, help="Database name")
    parser.add_argument("--rows", type=int, default=1_000_000, help="Total rows to populate (default: 1000000)")
    parser.add_argument("--batch-size", type=int, default=10, help="Rows per INSERT statement (default: 10)")
    parser.add_argument("--label", default="", help="Label prefix for log output (e.g., 'OLD' or 'NEW')")
    parser.add_argument("--trusted", action="store_true", help="Use Windows Auth (Trusted_Connection) instead of Azure AD")
    args = parser.parse_args()

    label = args.label
    log("=" * 60, label)
    log(" Vector Index Benchmark — Populate", label)
    log("=" * 60, label)
    log(f"  Server:     {args.server}", label)
    log(f"  Database:   {args.database}", label)
    log(f"  Target:     {args.rows:,} rows", label)
    log(f"  Batch size: {args.batch_size}", label)
    log("", label)

    populate(args.server, args.database, args.rows, args.batch_size, label, trusted=args.trusted)


if __name__ == "__main__":
    main()
