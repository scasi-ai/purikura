# Usage: cd <codex-worktree>/service && PIRIKURA_DEV=1 <repo>/.venv/bin/python <repo>/ios/ContractChecks/hosted_owner_recovery.py <codex-worktree>/service
"""Replays the iOS client's owner-recovery requests (HostedKeepsake.swift on claude/recovery-wip)
against Codex's service code with a throwaway data root. Mirrors headers, bodies and decoding."""
import json, sys, tempfile, time
sys.path.insert(0, sys.argv[1])
from pirikura.app import create_app

app = create_app({"ORIGIN": "http://127.0.0.1:8331", "DATA_ROOT": tempfile.mkdtemp(), "TESTING": True})
c = app.test_client()
H = "/api/v1/hosted"
def bearer(t): return {"Authorization": "Bearer " + t}
def ok(r, *codes):
    assert r.status_code in codes, (r.status_code, r.get_data(as_text=True)); return r
def err(r): return json.loads(r.data)["error"]   # client decodes [String: String]["error"]

# HostedKeepsake.create: Creation is encoded with JSONEncoder; nil ttl is omitted.
unlock = int(time.time()) + 3600
r = ok(c.post(H, json={"kind": "capsule", "template": "capsule", "title": "Test capsule", "cues": ["a", "b"],
                       "unlockAt": unlock, "retain": True}), 200, 201)
access = r.get_json(); cid, owner = access["id"], access["ownerToken"]
assert {"id", "ownerToken", "revision", "expires"} <= set(access), access   # HostedAccess fields

def snap(token): return c.get(f"{H}/{cid}", headers=bearer(token))
s = ok(snap(owner), 200).get_json()
assert s["ownerRecoveryEnabled"] is False and s["title"] == "Test capsule" and s["unlockAt"] == unlock and isinstance(s["expires"], int)
for k in ("revision", "sealed", "available", "media"):   # non-optional HostedSnapshot fields
    assert k in s, k

# issueRecovery: POST with bearer and no body -> {"recoveryCode"}
code = ok(c.post(f"{H}/{cid}/owner-recovery", headers=bearer(owner)), 201).get_json()["recoveryCode"]
assert ok(snap(owner), 200).get_json()["ownerRecoveryEnabled"] is True
# Replacing the code (New recovery code) cancels the old one.
old_code, code = code, ok(c.post(f"{H}/{cid}/owner-recovery", headers=bearer(owner)), 201).get_json()["recoveryCode"]
assert err(ok(c.post(f"{H}/{cid}/owner-recovery/prepare", json={"recoveryCode": old_code}), 404)) == "recovery_failed"

# Wrong code / unknown capsule -> neutral 404 recovery_failed (the UI test's case).
assert err(ok(c.post(f"{H}/{cid}/owner-recovery/prepare", json={"recoveryCode": "A" * 43}), 404)) == "recovery_failed"
assert err(ok(c.post(f"{H}/uitest-unknown/owner-recovery/prepare", json={"recoveryCode": "A" * 43}), 404)) == "recovery_failed"

# prepareRecovery: no bearer, body {recoveryCode} -> {ownerToken, confirmBefore}
p = ok(c.post(f"{H}/{cid}/owner-recovery/prepare", json={"recoveryCode": code}), 200).get_json()
new, confirm_before = p["ownerToken"], p["confirmBefore"]
assert isinstance(confirm_before, int) and confirm_before > time.time()
ok(snap(owner), 200)                       # old owner keeps access until confirmation
ok(snap(new), 404)                         # prepared token does nothing yet

# confirmRecovery: bearer = prepared token, no body -> 204; repeat after a lost response -> 204
ok(c.post(f"{H}/{cid}/owner-recovery/confirm", headers=bearer(new)), 204)
ok(c.post(f"{H}/{cid}/owner-recovery/confirm", headers=bearer(new)), 204)
assert err(ok(snap(owner), 404)) == "keepsake_unavailable"   # old phone loses ownership
s2 = ok(snap(new), 200).get_json()            # OwnerRecoveryFlow.finish reads this snapshot
assert s2["ownerRecoveryEnabled"] is False and s2["unlockAt"] == unlock and s2["expires"] == s["expires"]
assert s2["revision"] == s["revision"] and s2["title"] == "Test capsule"
# The consumed code can't be reused.
assert err(ok(c.post(f"{H}/{cid}/owner-recovery/prepare", json={"recoveryCode": code}), 404)) == "recovery_failed"

# Set up again on the new phone, then turn it off (disableRecovery: DELETE with bearer).
ok(c.post(f"{H}/{cid}/owner-recovery", headers=bearer(new)), 201)
ok(c.delete(f"{H}/{cid}/owner-recovery", headers=bearer(new)), 204)
assert ok(snap(new), 200).get_json()["ownerRecoveryEnabled"] is False
print("owner-recovery contract: all checks passed")
