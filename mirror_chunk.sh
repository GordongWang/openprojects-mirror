#!/usr/bin/env bash
set -uo pipefail
CHUNK="$1"
CSV="chunks/chunk-${CHUNK}.csv"
LEDGER="ledger-${CHUNK}.tsv"
REMOTE_BASE="gdrive:GordonWPS/OpenProjects"
: > "$LEDGER"

upload_ledger() {
  rclone copyto "$LEDGER" "$REMOTE_BASE/_ledger/${LEDGER}" --retries 5 --retries-sleep 45s --low-level-retries 15 >/dev/null 2>&1 || true
}
trap upload_ledger EXIT

n=0
while IFS=, read -r full size mode; do
  [ "$full" = "full_name" ] && continue
  owner="${full%%/*}"; repo="${full#*/}"
  if [ "$mode" = "snap" ]; then
    dest="$REMOTE_BASE/github/${owner}/${repo}.snapshot.tar.gz"
    if [ -n "$(rclone lsf "$dest" 2>/dev/null)" ] || [ -n "$(rclone lsf "$dest.parts" 2>/dev/null)" ]; then
      printf '%s\tSKIP\t0\t0\n' "$full" >> "$LEDGER"
      continue
    fi
    rm -rf work repo.snapshot.tar.gz parts
    ok=""
    for try in 1 2 3; do
      if git clone --depth 1 --single-branch --quiet "https://github.com/${full}.git" work 2>clone.err; then ok=1; break; fi
      sleep $((try * 30))
    done
    if [ -z "$ok" ]; then
      printf '%s\tFAIL_CLONE\t0\t0\n' "$full" >> "$LEDGER"
      echo "FAIL_CLONE $full: $(tail -1 clone.err)"
      continue
    fi
    lfs=0
    [ -n "$(git -C work lfs ls-files 2>/dev/null | head -1)" ] && lfs=1
    if ! tar czf repo.snapshot.tar.gz -C work . 2>tar.err || [ ! -s repo.snapshot.tar.gz ]; then
      printf '%s\tFAIL_TAR\t0\t%s\n' "$full" "$lfs" >> "$LEDGER"
      rm -rf work repo.snapshot.tar.gz
      continue
    fi
    rm -rf work
    local_size=$(stat -c %s repo.snapshot.tar.gz)
    if [ "$local_size" -gt 2000000000 ]; then
      mkdir parts
      split -b 2000M -a 3 repo.snapshot.tar.gz parts/part-
      rm -f repo.snapshot.tar.gz
      if rclone copy parts "$dest.parts" --transfers 4 --retries 5 --retries-sleep 45s --low-level-retries 15 --tpslimit 2 --timeout 300s 2>up.err; then
        bad=0
        for p in parts/part-*; do
          rs=$(rclone lsl "$dest.parts/$(basename "$p")" 2>/dev/null | awk '{print $1}')
          [ "$rs" = "$(stat -c %s "$p")" ] || bad=1
        done
        if [ "$bad" = 0 ]; then
          printf '%s\tOK\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
          echo "OK $full $local_size (parts)"
        else
          printf '%s\tFAIL_VERIFY\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
        fi
      else
        printf '%s\tFAIL_UPLOAD\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
        echo "FAIL_UPLOAD $full: $(tail -1 up.err)"
      fi
      rm -rf parts
    else
      if rclone copyto repo.snapshot.tar.gz "$dest" --retries 5 --retries-sleep 45s --low-level-retries 15 --tpslimit 2 --timeout 300s 2>up.err; then
        remote_size=""
    for vtry in 1 2 3; do
      remote_size=$(rclone lsl "$dest" 2>/dev/null | awk '{print $1}')
      [ -n "$remote_size" ] && break
      sleep 15
    done
        if [ "$remote_size" = "$local_size" ]; then
          printf '%s\tOK\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
          echo "OK $full $local_size"
        else
          printf '%s\tFAIL_VERIFY\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
        fi
      else
        printf '%s\tFAIL_UPLOAD\t%s\t%s\n' "$full" "$local_size" "$lfs" >> "$LEDGER"
        echo "FAIL_UPLOAD $full: $(tail -1 up.err)"
      fi
      rm -f repo.snapshot.tar.gz
    fi
    n=$((n + 1))
    [ $((n % 10)) -eq 0 ] && upload_ledger
    continue
  fi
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
  if ! git -c pack.threads=1 -c pack.windowMemory=512m -C work.git bundle create "$PWD/repo.bundle" --branches --tags 2>bundle.err || [ ! -s repo.bundle ]; then
    printf '%s\tFAIL_BUNDLE\t0\t%s\n' "$full" "$lfs" >> "$LEDGER"
    echo "FAIL_BUNDLE $full: $(tail -1 bundle.err)"
    rm -rf work.git repo.bundle
    continue
  fi
  rm -rf work.git
  local_size=$(stat -c %s repo.bundle)
  if rclone copyto repo.bundle "$dest" --retries 5 --retries-sleep 45s --low-level-retries 15 --tpslimit 2 --timeout 300s --contimeout 60s 2>up.err; then
    remote_size=""
    for vtry in 1 2 3; do
      remote_size=$(rclone lsl "$dest" 2>/dev/null | awk '{print $1}')
      [ -n "$remote_size" ] && break
      sleep 15
    done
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