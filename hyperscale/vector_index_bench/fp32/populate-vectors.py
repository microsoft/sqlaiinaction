"""
Vector Index Benchmark (FP32) — Populate 1M Random Vectors
Uses mssql-python driver to insert 1M rows of VECTOR(1536) into dbo.VectorBench.

Compares localhost vs Azure SQL DB using full-precision float32 vectors.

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


# ---------- Clustered vector generation ----------
# Real embeddings (e.g., text-embedding-3-large) are not uniformly distributed.
# They form clusters around semantic topics. We simulate this with:
#   - 100 cluster centers (random unit vectors, generated once from seed)
#   - Each vector is a cluster center + Gaussian noise (spread=0.15)
#   - Result is unit-normalized, like real embeddings
# This gives DiskANN a realistic graph topology to build.

CLUSTER_CENTERS = None  # Initialized once in populate() after seeding
NUM_CLUSTERS = 100
CLUSTER_SPREAD = 0.15   # Std dev of noise around each center


def init_cluster_centers(dim: int = 1536, num_clusters: int = NUM_CLUSTERS):
    """Generate fixed cluster centers from the current random state."""
    global CLUSTER_CENTERS
    centers = np.random.randn(num_clusters, dim).astype(np.float32)
    # Normalize each center to unit length
    norms = np.linalg.norm(centers, axis=1, keepdims=True)
    CLUSTER_CENTERS = centers / norms


def generate_vector_json(dim: int = 1536) -> str:
    """Generate a clustered unit-normalized vector as a JSON array string."""
    # Pick a random cluster center
    idx = np.random.randint(0, len(CLUSTER_CENTERS))
    center = CLUSTER_CENTERS[idx]
    # Add Gaussian noise around the center
    noise = np.random.randn(dim).astype(np.float32) * CLUSTER_SPREAD
    vec = center + noise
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


def populate(server: str, database: str, total_rows: int, batch_size: int, label: str = "", trusted: bool = False, seed: int = 42):
    # Seed numpy so both localhost and Azure get identical vectors
    np.random.seed(seed)
    log(f"  Random seed: {seed} (deterministic — identical data on all targets)", label)
    log(f"  Distribution: clustered ({NUM_CLUSTERS} centers, spread={CLUSTER_SPREAD})", label)

    # Initialize cluster centers from the seeded state (before any vector generation)
    init_cluster_centers(1536)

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
    log(f"  Vector dimensions: 1536 (float32)", label)
    log("", label)

    # Build INSERT with multiple VALUES rows per batch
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

        # Build batch INSERT — column is VECTOR(1536) so server
        # handles implicit conversion from JSON string, no CAST needed
        values_list = []
        for _ in range(current_batch):
            vec_json = generate_vector_json(1536)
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
    parser = argparse.ArgumentParser(description="Populate VectorBench with random float32 vectors")
    parser.add_argument("--server", required=True, help="SQL Server name (e.g., server.database.windows.net)")
    parser.add_argument("--database", required=True, help="Database name")
    parser.add_argument("--rows", type=int, default=1_000_000, help="Total rows to populate (default: 1000000)")
    parser.add_argument("--batch-size", type=int, default=10, help="Rows per INSERT statement (default: 10)")
    parser.add_argument("--label", default="", help="Label prefix for log output (e.g., 'LOCAL' or 'AZURE')")
    parser.add_argument("--trusted", action="store_true", help="Use Windows Auth (Trusted_Connection) instead of Azure AD")
    parser.add_argument("--seed", type=int, default=42, help="Random seed for reproducible vectors (default: 42)")
    args = parser.parse_args()

    label = args.label
    log("=" * 60, label)
    log(" Vector Index Benchmark (FP32) — Populate", label)
    log("=" * 60, label)
    log(f"  Server:     {args.server}", label)
    log(f"  Database:   {args.database}", label)
    log(f"  Target:     {args.rows:,} rows", label)
    log(f"  Batch size: {args.batch_size}", label)
    log(f"  Vector:     1536-dim float32", label)
    log(f"  Seed:       {args.seed}", label)
    log("", label)

    populate(args.server, args.database, args.rows, args.batch_size, label, trusted=args.trusted, seed=args.seed)


if __name__ == "__main__":
    main()
