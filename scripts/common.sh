#!/usr/bin/env bash
# Shared settings for the Lab 2 scripts. Source it: `source scripts/common.sh`
set -euo pipefail

export PATH="$HOME/bin:$PATH"
REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT
export NS="${NS:-lab2}"
export INGRESS_HOST="${INGRESS_HOST:-localhost}"
export INGRESS_PORT="${INGRESS_PORT:-8080}"
export URL="http://${INGRESS_HOST}:${INGRESS_PORT}"
RESULTS="${REPO_ROOT}/results"
mkdir -p "${RESULTS}"

# Print a command, then run it (so screenshots/logs show what was executed)
run() {
  printf '\n\033[1;36m$ %s\033[0m\n' "$*"
  "$@"
}

banner() {
  printf '\n\033[1;33m==== %s ====\033[0m\n' "$*"
}

# Make sure the Istio ingress gateway is reachable on localhost:8080
ensure_port_forward() {
  if ! curl -s -o /dev/null --max-time 2 "${URL}"; then
    echo "Starting port-forward istio-system/istio-ingressgateway -> ${INGRESS_PORT}"
    nohup kubectl port-forward -n istio-system svc/istio-ingressgateway "${INGRESS_PORT}:80" \
      >/tmp/kserve-port-forward.log 2>&1 &
    for _ in $(seq 20); do
      curl -s -o /dev/null --max-time 1 "${URL}" && return 0
      sleep 1
    done
    echo "port-forward did not come up, see /tmp/kserve-port-forward.log" >&2
    return 1
  fi
}

# Host header for an InferenceService, e.g. sklearn-iris.lab2.example.com
service_hostname() {
  kubectl get isvc "$1" -n "${NS}" -o jsonpath='{.status.url}' | cut -d/ -f3
}

# Wait until the newest predictor revision is ready (works after re-applying a changed spec)
wait_isvc_rollout() {
  local name="$1" timeout="${2:-600}"
  for _ in $(seq "${timeout}"); do
    local created ready cond
    created=$(kubectl get isvc "${name}" -n "${NS}" -o jsonpath='{.status.components.predictor.latestCreatedRevision}' 2>/dev/null || true)
    ready=$(kubectl get isvc "${name}" -n "${NS}" -o jsonpath='{.status.components.predictor.latestReadyRevision}' 2>/dev/null || true)
    cond=$(kubectl get isvc "${name}" -n "${NS}" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
    if [[ -n "${created}" && "${created}" == "${ready}" && "${cond}" == "True" ]]; then
      return 0
    fi
    sleep 1
  done
  echo "Timed out waiting for isvc/${name}" >&2
  kubectl describe isvc "${name}" -n "${NS}" | tail -30 >&2
  return 1
}
