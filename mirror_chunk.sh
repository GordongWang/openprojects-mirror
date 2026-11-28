#!/usr/bin/env bash
set -uo pipefail
CHUNK="$1"
CSV="chunks/chunk-${CHUNK}.csv"
LEDGER="ledger-${CHUNK}.tsv"
REMOTE_BASE="gdrive:GordonWPS/OpenProjects"
: > "$LEDGER"

upload_ledger() {
  rclone copyto "$LEDGER" "$REMOTE_BASE/_ledger/${LEDGER}" --retries 3 --low-level-retries 5 >/dev/null 2>&1 || true
}
trap upload_ledger EXIT

n=0
while IFS=, read -r full size; do
  [ "$full" = "full_name" ] && continue
  owner="${full%%/*}"; repo="${full#*/}"
  dest="$REMOTE_BASE/github/${owner}/${repo}.bundle"
  if [ -n "$(rclone lsf "$dest" 2>/dev/null)" ]; then
    printf '%s\tSKIP\t0\t0\n' "$full" >> "$LEDGER"
    continue
  fi
  rm -rf work.git repo.bundle
  ok=""
  for try in 1 2 3; do
    if git clone --mirror --quiet "https://github.com/${full}.git" work.git 2>clone.err; then ok=1; break; fi
    sleep $((try * 30))
  done
  if [ -z "$ok" ]; then
    printf '%s\tFAIL_CLONE\t0\t0\n' "$full" >> "$LEDGER"
    echo "FAIL_CLONE $full: $(tail -1 clone.err)"
    continue
  fi
  lfs=0
  [ -n "$(git -C work.git lfs ls-files 2>/dev/null | head -1)" ] && lfs=1
  if ! git -C work.git bundle create "$PWD/repo.bundle" --all 2>bundle.err || [ ! -s repo.bundle ]; then
    printf '%s\tFAIL_BUNDLE\t0\t%s\n' "$full" "$lfs" >> "$LEDGER"
    echo "FAIL_BUNDLE $full: $(tail -1 bundle.err)"
    rm -rf work.git repo.bundle
    continue
  fi
  rm -rf work.git
  local_size=$(stat -c %s repo.bundle)
  if rclone copyto repo.bundle "$dest" --retries 3 --low-level-retries 10 --timeout 300s --contimeout 60s 2>up.err; then
    remote_size=$(rclone lsl "$dest" 2>/dev/null | awk '{print $1}')
    if [ "$remote_size" = "$local_size" ]; then
      printf '%s\tOK\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
      echo "OK $full $local_size"
    else
      printf '%s\tFAIL_VERIFY\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
      echo "FAIL_VERIFY $full local=$local_size remote=$remote_size"
    fi
  else
    printf '%s\tFAIL_UPLOAD\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
    echo "FAIL_UPLOAD $full: $(tail -1 up.err)"
  fi
  rm -f repo.bundle
  n=$((n + 1))
  [ $((n % 10)) -eq 0 ] && upload_ledger
done < "$CSV"
upload_ledger
echo "chunk $CHUNK done: $(awk -F'\t' '$2=="OK"||$2=="SKIP"' "$LEDGER" | wc -l) ok/skip of $(($(wc -l < "$CSV") - 1))"