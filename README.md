# openprojects-mirror

Orchestration repo for archiving high-value GitHub projects (stars > 1000, active within 1 year, licensed, deduped against the gitcc corpus) to Google Drive as full-history git bundles.

- `chunks/chunk-XXXX.csv` — repo batches (size-balanced, <= 10 GB / 120 repos; 3-6 GB repos get solo chunks; ids 0410+ are depth=1 snapshot mode for >6 GB repos)
- `chunks.json` — chunk manifest (id, repo count, estimated GB)
- `outliers.csv` — repos > 6 GB, archived as depth=1 snapshots (China egress IPs blocked/throttled by Google; runner disk too small for full history)
- `mirror_chunk.sh` — per-chunk worker: clone --mirror -> git bundle --branches --tags (PR refs excluded) -> rclone upload -> size verify -> delete local; snap mode: clone --depth 1 -> tar.gz (split 2 GB parts if oversized); ledger per chunk
- Drive layout: `GordonWPS/OpenProjects/github/<owner>/<repo>.bundle`, ledgers at `GordonWPS/OpenProjects/_ledger/ledger-XXXX.tsv` (full_name, status, bytes, has_lfs)
- Bundles exclude LFS objects; `has_lfs=1` flags repos whose LFS payloads need a separate pass
- Restore: `git clone <repo>.bundle <dir>` (split-part bundles for outliers: `cat parts > repo.bundle` first)

Dispatch: `gh workflow run mirror.yml -f from=<first> -f to=<last>` (max 256 chunks per run; daily upload budget <= 650 GB to stay under Drive's 750 GB/day account cap).
Re-runs are cheap: existing bundles are skipped via remote existence check.