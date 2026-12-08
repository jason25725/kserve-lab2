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

# kubectl apply with retries (the KServe webhook can need a moment right after install)
apply_retry() {
  printf '\n\033[1;36m$ kubectl apply %s\033[0m\n' "$*"
  for i in $(seq 12); do
    kubectl apply "$@" && return 0
    echo "  apply failed (attempt ${i}/12), retrying in 10s..."
    sleep 10
  done
  return 1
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

current_revision() {
  kubectl get isvc "$1" -n "${NS}" -o jsonpath='{.status.components.predictor.latestReadyRevision}' 2>/dev/null || true
}

# Wait until the newest predictor revision is ready (works after re-applying a changed spec).
# Optional 2nd arg: the revision that was ready BEFORE the apply -> wait for a different one.
wait_isvc_rollout() {
  local name="$1" old="${2:-}" timeout=600
  for _ in $(seq "${timeout}"); do
    if [[ -n "${old}" && "$(current_revision "${name}")" == "${old}" ]]; then
      sleep 1; continue
    fi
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
