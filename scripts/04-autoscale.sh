#!/usr/bin/env bash
# Step 4 - autoscaling: load-test sklearn-iris-autoscale with hey and record the replica count.
#   DURATION=60s CONCURRENCY=20 ./scripts/04-autoscale.sh
# Tip: for the screenshot, also run in a 2nd terminal:  kubectl get pods -n lab2 -w
source "$(dirname "$0")/common.sh"
exec > >(tee "${RESULTS}/04-autoscale.log") 2>&1
DURATION="${DURATION:-60s}"
CONCURRENCY="${CONCURRENCY:-20}"
ISVC=sklearn-iris-autoscale
SEL="serving.kserve.io/inferenceservice=${ISVC}"

if [[ "${KEEP_IRIS:-false}" != "true" ]]; then
  banner "Free memory: delete sklearn-iris from steps 2-3 (KEEP_IRIS=true to skip)"
  run kubectl delete isvc sklearn-iris -n "${NS}" --ignore-not-found
fi

banner "Deploy ${ISVC} (minReplicas 0, maxReplicas 5, concurrency target 1)"
run kubectl apply -n "${NS}" -f "${REPO_ROOT}/manifests/04-sklearn-iris-autoscale.yaml"
wait_isvc_rollout "${ISVC}"
run kubectl get isvc "${ISVC}" -n "${NS}"

ensure_port_forward
SERVICE_HOSTNAME=$(service_hostname "${ISVC}")
ENDPOINT="${URL}/v1/models/${ISVC}:predict"

watch_replicas() {
  printf '%-10s %8s %8s %8s\n' TIME DESIRED ACTUAL RUNNING
  while true; do
    local kpa running
    kpa=$(kubectl get kpa -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null | awk '{d+=$2; a+=$3} END {printf "%d %d", d, a}')
    running=$(kubectl get pods -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null | grep -c ' Running ' || true)
    printf '%-10s %8s %8s %8s\n' "$(date +%H:%M:%S)" ${kpa:-0 0} "${running}"
    sleep 3
  done
}

banner "Replicas before load"
run kubectl get pods -n "${NS}" -l "${SEL}"

banner "Load test: ${DURATION}, concurrency ${CONCURRENCY}  (replica samples every 3s)"
watch_replicas &
WATCHER=$!
trap 'kill ${WATCHER} 2>/dev/null || true' EXIT

if command -v hey >/dev/null; then
  hey -z "${DURATION}" -c "${CONCURRENCY}" -m POST -host "${SERVICE_HOSTNAME}" -T "application/json" \
    -D "${REPO_ROOT}/test-data/iris-input.json" "${ENDPOINT}" > "${RESULTS}/04-hey-report.txt"
else
  python3 "${REPO_ROOT}/tools/loadgen.py" --url "${ENDPOINT}" --host "${SERVICE_HOSTNAME}" \
    --data "${REPO_ROOT}/test-data/iris-input.json" --duration "${DURATION%s}" --concurrency "${CONCURRENCY}" \
    > "${RESULTS}/04-hey-report.txt"
fi

echo "---- load finished, keep watching scale-down for 90s ----"
sleep 90
kill "${WATCHER}" 2>/dev/null || true

banner "Load-test report"
cat "${RESULTS}/04-hey-report.txt"

banner "Knative autoscaler view"
run kubectl get kpa -n "${NS}" -l "${SEL}"
run kubectl get pods -n "${NS}" -l "${SEL}"
echo
echo "Logs saved to results/04-autoscale.log and results/04-hey-report.txt"
