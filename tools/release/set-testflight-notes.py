#!/usr/bin/env python3
"""Set the TestFlight "What to Test" text of the build that CI just uploaded.

PERSONAL BUILD, NOT FOR UPSTREAM: used only by .github/workflows/testflight.yml
on the fork's testflight/* branches. Adapted from ScrambleGen's
ci/set-testflight-notes.py.

Runs after the upload step on a macOS runner; needs only python3, git and
openssl. Waits for App Store Connect to list and finish processing the build,
then creates or updates its en-US betaBuildLocalization. Never fails the job:
any problem is logged as a warning and the script exits 0 (the workflow step
is also continue-on-error).

The text starts with the branch's own test instructions when the branch has a
tools/release/testflight-what-to-test.txt, followed by the commit subjects on
the branch that are not on the base branch (origin/main), newest first, without
the "ci: retry" commits.

Env in:  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH, MARKETING_VERSION,
         BUILD_NUMBER, BUNDLE_ID, GITHUB_REF_NAME, GITHUB_SHA,
         NOTES_BASE_REF (default origin/main), POLL_SECONDS (30),
         POLL_TIMEOUT (1200), ASC_API_BASE (testing).
Commit subjects are untrusted: they are only ever handled as data here (argv
lists, JSON encoding), never through a shell.
"""
import base64, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

API = os.environ.get("ASC_API_BASE", "https://api.appstoreconnect.apple.com")
LIMIT = 4000
SKIPPED_PREFIXES = ("ci: retry",)
WHAT_TO_TEST = os.path.join(os.path.dirname(os.path.abspath(__file__)), "testflight-what-to-test.txt")


def b64u(b):
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(der):
    """ECDSA DER signature -> 64-byte r||s as JWT ES256 requires."""
    assert der[0] == 0x30
    i = 2 + (der[1] - 0x80 if der[1] & 0x80 else 0)
    parts = []
    for _ in range(2):
        assert der[i] == 0x02
        n = der[i + 1]
        parts.append(int.from_bytes(der[i + 2:i + 2 + n], "big").to_bytes(32, "big"))
        i += 2 + n
    return b"".join(parts)


def make_jwt(key_id, issuer, key_path, now=None):
    now = int(now or time.time())
    head = b64u(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}, separators=(",", ":")).encode())
    body = b64u(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
                           separators=(",", ":")).encode())
    signing_input = f"{head}.{body}".encode()
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key_path], input=signing_input,
                         capture_output=True, check=True).stdout
    return f"{head}.{body}.{b64u(der_to_raw(der))}"


def call(method, path, token, payload=None, query=None):
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": "Bearer " + token, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")[:600]
        raise RuntimeError(f"{method} {path} -> HTTP {e.code}: {detail}")


def git(*args):
    r = subprocess.run(["git", *args], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else ""


def commit_subjects(base_ref):
    """Subjects of the commits on HEAD that are not on `base_ref`, newest first.

    Needs the full history (checkout with fetch-depth: 0). Without the base
    ref it falls back to the newest commits.
    """
    has_base = git("rev-parse", "--verify", "--quiet", f"{base_ref}^{{commit}}").strip() != ""
    args = ["log", "--no-merges", "--format=%s"]
    args += [f"{base_ref}..HEAD"] if has_base else ["-n", "15"]
    subjects = [s.strip() for s in git(*args).splitlines()]
    return [s for s in subjects if s and not s.startswith(SKIPPED_PREFIXES)]


def what_to_test():
    """The branch's own test instructions, or "" when the branch has none."""
    try:
        with open(WHAT_TO_TEST, encoding="utf-8") as f:
            return f.read().strip()
    except OSError:
        return ""


def build_notes(branch, sha, build, version, subjects, instructions=""):
    lines = [f"Branch: {branch}", f"Commit: {sha[:7]}", f"Build: {version} ({build})", ""]
    if instructions:
        lines += ["What to test:", instructions, ""]
    lines += ["Changes:"]
    lines += [f"- {s}" for s in subjects] or ["- (no commits found)"]
    text = "\n".join(lines)
    return text if len(text) <= LIMIT else text[:LIMIT - 1].rstrip() + "…"


def main():
    env = os.environ
    key_id, issuer, key_path = env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], env["ASC_KEY_PATH"]
    version, build = env["MARKETING_VERSION"], env["BUILD_NUMBER"]
    bundle = env["BUNDLE_ID"]
    poll, timeout = int(env.get("POLL_SECONDS", "30")), int(env.get("POLL_TIMEOUT", "1200"))

    notes = build_notes(env.get("GITHUB_REF_NAME", "?"), env.get("GITHUB_SHA", "?" * 7), build, version,
                        commit_subjects(env.get("NOTES_BASE_REF", "origin/main")), what_to_test())
    print("Notes to set:\n" + notes + "\n")

    token = make_jwt(key_id, issuer, key_path)
    apps = call("GET", "/v1/apps", token, query={"filter[bundleId]": bundle})["data"]
    if not apps:
        raise RuntimeError(f"no app with bundle id {bundle} visible to this API key")
    app_id = apps[0]["id"]

    deadline = time.time() + timeout
    build_id = None
    while True:
        token = make_jwt(key_id, issuer, key_path)
        found = call("GET", "/v1/builds", token, query={
            "filter[app]": app_id, "filter[version]": build,
            "filter[preReleaseVersion.version]": version, "limit": "1"})["data"]
        state = found[0]["attributes"].get("processingState") if found else None
        print(f"build {version} ({build}): {state or 'not listed yet'}", flush=True)
        if found and state == "VALID":
            build_id = found[0]["id"]
            break
        if found and state in ("FAILED", "INVALID"):
            raise RuntimeError(f"build processing ended in state {state}")
        if time.time() + poll > deadline:
            raise RuntimeError(f"build still not processed after {timeout}s")
        time.sleep(poll)

    token = make_jwt(key_id, issuer, key_path)
    locs = call("GET", f"/v1/builds/{build_id}/betaBuildLocalizations", token)["data"]
    existing = next((l for l in locs if l["attributes"].get("locale") == "en-US"), None)
    if existing:
        call("PATCH", f"/v1/betaBuildLocalizations/{existing['id']}", token, {
            "data": {"type": "betaBuildLocalizations", "id": existing["id"],
                     "attributes": {"whatsNew": notes}}})
    else:
        call("POST", "/v1/betaBuildLocalizations", token, {
            "data": {"type": "betaBuildLocalizations",
                     "attributes": {"locale": "en-US", "whatsNew": notes},
                     "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
    print(f"TestFlight 'What to Test' set for build {version} ({build}).")


if __name__ == "__main__":
    try:
        main()
    except Exception as e:  # never fail the workflow over release notes
        print(f"::warning::Could not set TestFlight notes: {e}")
        print("Set them by hand: App Store Connect > TestFlight > build > Test Details.")
    sys.exit(0)
