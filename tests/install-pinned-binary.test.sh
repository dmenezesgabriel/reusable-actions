#!/usr/bin/env bash
# Behaviour tests for actions/install-pinned-binary against a local HTTP server.
# The real `run:` script is extracted from the action YAML so retries and error
# paths are tested on the shipped text, with nothing leaving the machine.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRATCH=$(mktemp -d)
SERVER_PID=""
cleanup() {
  [[ -n $SERVER_PID ]] && kill "$SERVER_PID" 2>/dev/null || true
  rm -rf "$SCRATCH"
}
trap cleanup EXIT
FAILURES=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; FAILURES=$((FAILURES + 1)); }
contains() { [[ $1 == *"$2"* ]]; }
request_count() { grep -c "^$1\$" "$SCRATCH/counts" || true; }

SCRIPT="$SCRATCH/install-step.sh"
awk '/^      run: \|$/ { f = 1; next } f' "$REPO_ROOT/actions/install-pinned-binary/action.yml" \
  | sed 's/^        //' > "$SCRIPT"
[[ -s $SCRIPT ]] || { echo "could not extract run block of install-pinned-binary" >&2; exit 1; }

# Tiny assets served by the local HTTP server.
printf '#!/usr/bin/env bash\necho raw-fixture\n' > "$SCRATCH/raw.bin"
tar_payload="$SCRATCH/tar-fixture"
printf '#!/usr/bin/env bash\necho tar-fixture\n' > "$tar_payload"
tar -czf "$SCRATCH/tar.tgz" -C "$SCRATCH" tar-fixture
RAW_SHA=$(sha256sum "$SCRATCH/raw.bin" | cut -d' ' -f1)
TAR_SHA=$(sha256sum "$SCRATCH/tar.tgz" | cut -d' ' -f1)

cat > "$SCRATCH/server.py" <<'PY'
import http.server
import socketserver
import sys
import threading

port_file, raw_file, tar_file, counts_file = sys.argv[1:5]
with open(raw_file, "rb") as fh:
    raw = fh.read()
with open(tar_file, "rb") as fh:
    tar = fh.read()
counts = {}
lock = threading.Lock()

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_GET(self):
        with lock:
            counts[self.path] = counts.get(self.path, 0) + 1
            attempt = counts[self.path]
            with open(counts_file, "a", encoding="utf-8") as fh:
                fh.write(f"{self.path}\n")
        if self.path in ("/flaky-raw", "/flaky-tar") and attempt == 1:
            self.close_connection = True
            self.connection.close()
            return
        if self.path == "/missing":
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        bodies = {"/flaky-raw": raw, "/flaky-tar": tar, "/raw": raw, "/tar": tar}
        body = bodies.get(self.path)
        if body is None:
            self.send_response(404)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True

server = Server(("127.0.0.1", 0), Handler)
with open(port_file, "w", encoding="utf-8") as fh:
    fh.write(str(server.server_address[1]))
server.serve_forever()
PY

: > "$SCRATCH/counts"
python3 "$SCRATCH/server.py" "$SCRATCH/port" "$SCRATCH/raw.bin" "$SCRATCH/tar.tgz" "$SCRATCH/counts" \
  > "$SCRATCH/server.log" 2>&1 &
SERVER_PID=$!
for _ in {1..100}; do
  [[ -s $SCRATCH/port ]] && break
  sleep 0.05
done
PORT=$(cat "$SCRATCH/port")
[[ -n $PORT ]] || { echo "local server did not start" >&2; cat "$SCRATCH/server.log" >&2; exit 1; }

ACTION_OUT="$SCRATCH/action.out"
run_action() {
  local runner_temp=$1 archive_type=$2 name=$3 url=$4 sha=$5 member=${6:-}
  mkdir -p "$runner_temp"
  : > "$SCRATCH/github-output"
  set +e
  RUNNER_TEMP="$runner_temp" GITHUB_OUTPUT="$SCRATCH/github-output" \
    BIN_NAME="$name" ASSET_URL="$url" ASSET_SHA256="$sha" \
    ARCHIVE_TYPE="$archive_type" TAR_MEMBER="$member" \
    bash "$SCRIPT" > "$ACTION_OUT" 2>&1
  ACTION_RC=$?
  set -e
}

# Flaky raw: first connection is dropped, curl retries and succeeds.
run_action "$SCRATCH/rt-raw" raw raw-bin "http://127.0.0.1:$PORT/flaky-raw" "$RAW_SHA" ""
if [[ $ACTION_RC -eq 0 ]] && contains "$(cat "$SCRATCH/github-output")" "binary-path=$SCRATCH/rt-raw/raw-bin" \
  && [[ -x $SCRATCH/rt-raw/raw-bin ]] && cmp -s "$SCRATCH/rt-raw/raw-bin" "$SCRATCH/raw.bin"; then
  pass "transient connection reset on raw recovers"
else
  fail "transient connection reset on raw recovers (rc=$ACTION_RC): $(cat "$ACTION_OUT")"
fi
raw_requests=$(request_count /flaky-raw)
if [[ $raw_requests -eq 2 ]]; then
  pass "raw retried once (2 requests)"
else
  fail "raw retried once (got $raw_requests requests)"
fi

# Flaky tar.gz: same transient failure on the tarball download.
run_action "$SCRATCH/rt-tar" tar.gz tar-fixture "http://127.0.0.1:$PORT/flaky-tar" "$TAR_SHA" "tar-fixture"
if [[ $ACTION_RC -eq 0 ]] && contains "$(cat "$SCRATCH/github-output")" "binary-path=$SCRATCH/rt-tar/tar-fixture" \
  && [[ -x $SCRATCH/rt-tar/tar-fixture ]] && cmp -s "$SCRATCH/rt-tar/tar-fixture" "$tar_payload"; then
  pass "transient connection reset on tar.gz recovers"
else
  fail "transient connection reset on tar.gz recovers (rc=$ACTION_RC): $(cat "$ACTION_OUT")"
fi
tar_requests=$(request_count /flaky-tar)
if [[ $tar_requests -eq 2 ]]; then
  pass "tar.gz retried once (2 requests)"
else
  fail "tar.gz retried once (got $tar_requests requests)"
fi

# Permanent 404: still fails, after retrying all errors (1 initial + 3 retries).
start_ns=$(date +%s%N)
run_action "$SCRATCH/rt-missing" raw missing-bin "http://127.0.0.1:$PORT/missing" "$RAW_SHA" ""
elapsed_ms=$(( ($(date +%s%N) - start_ns) / 1000000 ))
if [[ $ACTION_RC -ne 0 ]] && contains "$(cat "$ACTION_OUT")" "404"; then
  pass "permanent 404 fails with a 404 error in ${elapsed_ms}ms"
else
  fail "permanent 404 fails with a 404 error (rc=$ACTION_RC): $(cat "$ACTION_OUT")"
fi
requests=$(request_count /missing)
if [[ $requests -eq 4 ]]; then
  pass "permanent 404 retried 3 times (4 requests)"
else
  fail "permanent 404 retried 3 times (got $requests requests)"
fi
if [[ ! -s $SCRATCH/github-output ]]; then
  pass "permanent 404 reports no binary-path"
else
  fail "permanent 404 reported a binary-path"
fi
if [[ ! -e $SCRATCH/rt-missing/missing-bin ]]; then
  pass "permanent 404 leaves no binary"
else
  fail "permanent 404 left a binary"
fi

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
