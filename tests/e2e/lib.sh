#!/bin/bash
#
# lib.sh: shared helpers for the end-to-end harness scripts, which run on
# the controller VM. Source it, then call e2e_load_config before anything
# else.
#
# Site settings come from ~/.config/ohmydebn-e2e/config (see
# config.example), or from the directory in OHMYDEBN_E2E_CONFIG_DIR.
#
# The API token never goes on a command line, where any process on the
# controller could read it from /proc: e2e_load_config writes the
# Authorization header to a mode-600 temporary file that curl reads, and
# removes it on exit.

E2E_CONFIG_DIR="${OHMYDEBN_E2E_CONFIG_DIR:-$HOME/.config/ohmydebn-e2e}"
E2E_HEADER_FILE=""

e2e_die() {
  echo "e2e: $*" >&2
  exit 1
}

e2e_cleanup() {
  [ -n "$E2E_HEADER_FILE" ] && rm -f "$E2E_HEADER_FILE"
  return 0
}

# Loads the site config, checks it, and prepares the API header. Sets an
# EXIT trap that removes the header file, so a caller that needs its own
# EXIT trap should call e2e_cleanup from it.
e2e_load_config() {
  local config="$E2E_CONFIG_DIR/config" name mode
  [ -f "$config" ] || e2e_die "no config at $config (start from tests/e2e/config.example)"
  # shellcheck disable=SC1090
  . "$config"
  for name in PVE_HOST PVE_NODE PVE_POOL PVE_VM_STORAGE PVE_ISO_STORAGE PVE_BRIDGE \
    E2E_VMID_MIN PVE_TOKEN_FILE PVE_CA_FILE; do
    [ -n "${!name:-}" ] || e2e_die "$name isn't set in $config"
  done
  [ -s "$PVE_TOKEN_FILE" ] || e2e_die "no API token at $PVE_TOKEN_FILE"
  mode=$(stat -c %a "$PVE_TOKEN_FILE")
  [ "$mode" = 600 ] || [ "$mode" = 400 ] ||
    e2e_die "$PVE_TOKEN_FILE is mode $mode; make it readable only by you (chmod 600)"
  grep -q '^[^=]*!.*=' "$PVE_TOKEN_FILE" ||
    e2e_die "$PVE_TOKEN_FILE should hold one line: user@realm!tokenid=secret"
  [ -s "$PVE_CA_FILE" ] ||
    e2e_die "no CA certificate at $PVE_CA_FILE (copy /etc/pve/pve-root-ca.pem from the Proxmox host)"

  E2E_API="https://$PVE_HOST:8006/api2/json"
  E2E_HEADER_FILE=$(mktemp)
  chmod 600 "$E2E_HEADER_FILE"
  trap e2e_cleanup EXIT
  printf 'Authorization: PVEAPIToken=%s\n' "$(tr -d '\n' <"$PVE_TOKEN_FILE")" >"$E2E_HEADER_FILE"
}

# e2e_call <method> <path> [curl args...]: prints the HTTP status code, a
# space, and the response body. Never fails on an HTTP error, so callers
# can check for the refusals they expect. Data goes in curl args, such as
# --data-urlencode name=value.
e2e_call() {
  local method="$1" path="$2" body code
  shift 2
  body=$(mktemp)
  code=$(curl -s --cacert "$PVE_CA_FILE" -H @"$E2E_HEADER_FILE" -X "$method" \
    -o "$body" -w '%{http_code}' "$E2E_API$path" "$@") || code=000
  printf '%s %s\n' "$code" "$(cat "$body")"
  rm -f "$body"
}

# e2e_api <method> <path> [curl args...]: prints the response's "data" as
# JSON, or fails with Proxmox's message on any non-2xx status.
e2e_api() {
  local reply code
  reply=$(e2e_call "$@")
  code=${reply%% *}
  if [[ "$code" != 2* ]]; then
    echo "e2e: $1 $2 failed ($code): ${reply#* }" >&2
    return 1
  fi
  python3 -c 'import json, sys; print(json.dumps(json.load(sys.stdin).get("data")))' <<<"${reply#* }"
}

# e2e_wait_task <upid> [timeout seconds]: waits for a Proxmox task to
# finish; succeeds only if it ended "OK".
e2e_wait_task() {
  local upid="$1" timeout="${2:-300}" status i
  for ((i = 0; i < timeout; i++)); do
    status=$(e2e_api GET "/nodes/$PVE_NODE/tasks/$upid/status") || return 1
    if python3 -c 'import json, sys; sys.exit(json.loads(sys.argv[1])["status"] != "stopped")' "$status"; then
      python3 -c 'import json, sys; e = json.loads(sys.argv[1]).get("exitstatus"); print(e); sys.exit(e != "OK")' "$status"
      return
    fi
    sleep 1
  done
  echo "e2e: task $upid still running after ${timeout}s" >&2
  return 1
}

# e2e_next_vmid: the lowest free VM ID from E2E_VMID_MIN up. Asks
# /cluster/nextid about each candidate rather than listing VMs: the token
# only sees VMs in its pool, so a list would miss everyone else's IDs.
e2e_next_vmid() {
  local id reply
  for ((id = E2E_VMID_MIN; id < E2E_VMID_MIN + 1000; id++)); do
    reply=$(e2e_call GET "/cluster/nextid?vmid=$id")
    if [[ "$reply" == 2* ]]; then
      echo "$id"
      return
    fi
  done
  echo "e2e: no free VM ID from $E2E_VMID_MIN up" >&2
  return 1
}
