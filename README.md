# openprojects-mirror

Orchestration repo for archiving high-value GitHub projects (stars > 1000, active within 1 year, licensed, deduped against the gitcc corpus) to Google Drive as full-history git bundles.

- `chunks/chunk-XXXX.csv` — repo batches (size-balanced, <= 10 GB / 120 repos; 3-6 GB repos get solo chunks)
- `chunks.json` — chunk manifest (id, repo count, estimated GB)
- `outliers.csv` — repos > 6 GB, mirrored from a large-disk host instead of Actions runners
- `mirror_chunk.sh` — per-chunk worker: clone --mirror -> git bundle --all -> rclone upload -> size verify -> delete local; ledger per chunk
- Drive layout: `GordonWPS/OpenProjects/github/<owner>/<repo>.bundle`, ledgers at `GordonWPS/OpenProjects/_ledger/ledger-XXXX.tsv` (full_name, status, bytes, has_lfs)
- Bundles exclude LFS objects; `has_lfs=1` flags repos whose LFS payloads need a separate pass
- Restore: `git clone <repo>.bundle <dir>` (split-part bundles for outliers: `cat parts > repo.bundle` first)

Dispatch: `gh workflow run mirror.yml -f from=<first> -f to=<last>` (max 256 chunks per run; daily upload budget <= 650 GB to stay under Drive's 750 GB/day account cap).
Re-runs are cheap: existing bundles are skipped via remote existence check.