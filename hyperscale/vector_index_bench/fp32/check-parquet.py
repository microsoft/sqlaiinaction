import pyarrow.parquet as pq
import sys

f = sys.argv[1] if len(sys.argv) > 1 else "data/shuffle_train-00-of-10.parquet"
t = pq.read_table(f)
print(f"File: {f}")
print(f"Rows: {t.num_rows:,}")
print(f"Columns: {t.column_names}")
emb = t.column("emb")[0].as_py()
print(f"Dim: {len(emb)}")
print(f"First 5 values: {emb[:5]}")
print(f"Type of values: {type(emb[0])}")
