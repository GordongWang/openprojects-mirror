import json, os, subprocess, datetime, urllib.request

REPO = "GordongWang/openprojects-mirror"
BASE = "gdrive:GordonWPS/OpenProjects"
BUDGET_GB = 650
BIG_RESERVE_GB = 300

def rclone(*args):
    return subprocess.run(["rclone", *args], capture_output=True, text=True).stdout

manifest = json.load(open("chunks.json"))
now = datetime.datetime.now(datetime.timezone.utc)
today = now.date()

ledgers = {}
for line in rclone("lsl", f"{BASE}/_ledger").splitlines():
    parts = line.split(None, 3)
    if len(parts) == 4 and parts[3].endswith(".tsv"):
        ledgers[parts[3]] = (int(parts[0]), parts[1] + " " + parts[2])

done, today_gb, failed = set(), 0.0, []
for name, (size, mtime) in ledgers.items():
    cid = name[len("ledger-"):-len(".tsv")]
    body = rclone("cat", f"{BASE}/_ledger/{name}")
    rows = [l.split("\t") for l in body.splitlines() if l]
    ok = sum(1 for r in rows if r[1] in ("OK", "SKIP"))
    bad = [r[0] for r in rows if r[1].startswith("FAIL")]
    entry = next((m for m in manifest if m["id"] == cid), None)
    if entry and ok == entry["n"] and not bad:
        done.add(cid)
    elif bad:
        failed.append(cid)
    if mtime[:10] == str(today):
        today_gb += sum(int(r[2]) for r in rows if r[1] == "OK") / 1e9

big_active = False
if "big.tsv" in ledgers:
    size, mtime = ledgers["big.tsv"]
    mt = datetime.datetime.fromisoformat(mtime.replace(" ", "T")[:19]).replace(tzinfo=datetime.timezone.utc)
    body = rclone("cat", f"{BASE}/_ledger/big.tsv")
    big_ok = sum(1 for l in body.splitlines() if l.split("\t")[1:2] == ["OK"])
    big_active = big_ok < 63 and (now - mt).total_seconds() < 86400

budget = BUDGET_GB - today_gb - (BIG_RESERVE_GB if big_active else 0)
print(f"done={len(done)}/{len(manifest)} failed={len(failed)} today_gb={today_gb:.1f} big_active={big_active} budget={budget:.1f}")

sel, gb = [], 0.0
for m in manifest:
    if m["id"] in done:
        continue
    if gb + m["gb"] > budget or len(sel) >= 256:
        break
    sel.append(m["id"]); gb += m["gb"]

if not sel:
    print("nothing to dispatch (all done or budget exhausted)")
    raise SystemExit(0)

token = os.environ["GH_TOKEN"]
req = urllib.request.Request(
    f"https://api.github.com/repos/{REPO}/actions/runs?per_page=30",
    headers={"Authorization": f"Bearer {token}"})
runs = json.load(urllib.request.urlopen(req))
self_id = os.environ.get("GITHUB_RUN_ID")
if any(r["name"] == "mirror" and r["status"] in ("in_progress", "queued") and str(r["id"]) != self_id for r in runs["workflow_runs"]):
    print("mirror run already active; skip")
    raise SystemExit(0)

print(f"dispatching {len(sel)} chunks, {gb:.1f} GB: {sel[0]}..{sel[-1]}")
payload = json.dumps({"ref": "main", "inputs": {"chunks": ",".join(sel)}}).encode()
req = urllib.request.Request(
    f"https://api.github.com/repos/{REPO}/actions/workflows/mirror.yml/dispatches",
    data=payload, headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"})
urllib.request.urlopen(req)
print("dispatched")