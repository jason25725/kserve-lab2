#!/usr/bin/env bash
# Step 4 - autoscaling: load-test sklearn-iris-autoscale with hey and record the replica count.
#   DURATION=90s CONCURRENCY=20 ./scripts/04-autoscale.sh
# Tip: for the screenshot, also run in a 2nd terminal:  kubectl get pods -n lab2 -w
source "$(dirname "$0")/common.sh"
exec > >(tee "${RESULTS}/04-autoscale.log") 2>&1
DURATION="${DURATION:-90s}"
CONCURRENCY="${CONCURRENCY:-20}"
ISVC=sklearn-iris-autoscale
SEL="serving.kserve.io/inferenceservice=${ISVC}"

if [[ "${KEEP_IRIS:-false}" != "true" ]]; then
  banner "Free memory: delete sklearn-iris from steps 2-3 (KEEP_IRIS=true to skip)"
  run kubectl delete isvc sklearn-iris -n "${NS}" --ignore-not-found
fi

banner "Deploy ${ISVC} (minReplicas 1, maxReplicas 5, concurrency target 1)"
apply_retry -n "${NS}" -f "${REPO_ROOT}/manifests/04-sklearn-iris-autoscale.yaml"
wait_isvc_rollout "${ISVC}"
run kubectl get isvc "${ISVC}" -n "${NS}"

ensure_port_forward
SERVICE_HOSTNAME=$(service_hostname "${ISVC}")
ENDPOINT="${URL}/v1/models/${ISVC}:predict"

ready_pods() {
  kubectl get pods -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null \
    | awk '$3=="Running" {split($2,r,"/"); if (r[1]==r[2]) n++} END {print n+0}'
}

watch_replicas() {
  printf '%-10s %8s %8s %8s %8s\n' TIME DESIRED ACTUAL PODS READY
  while true; do
    local kpa pods
    kpa=$(kubectl get kpa -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null | awk '{d+=$2; a+=$3} END {printf "%d %d", d, a}')
    pods=$(kubectl get pods -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null | grep -vc Terminating || true)
    printf '%-10s %8s %8s %8s %8s\n' "$(date +%H:%M:%S)" ${kpa:-0 0} "${pods}" "$(ready_pods)"
    sleep 3
  done
}

banner "Warm-up: wait for one ready pod and a successful request"
for _ in $(seq 60); do
  code=$(curl -s -o /dev/null -m 30 -w '%{http_code}' -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
    "${ENDPOINT}" -d @"${REPO_ROOT}/test-data/iris-input.json" || true)
  [[ "${code}" == "200" ]] && break
  sleep 3
done
echo "warm-up request: HTTP ${code}"
# let leftover replicas from an earlier run scale back down to minReplicas (1)
for _ in $(seq 60); do
  [[ $(kubectl get pods -n "${NS}" -l "${SEL}" --no-headers 2>/dev/null | wc -l) -le 1 ]] && break
  sleep 5
done

banner "Replicas before load"
run kubectl get pods -n "${NS}" -l "${SEL}"

banner "Load test: ${DURATION}, concurrency ${CONCURRENCY}  (replica samples every 3s)"
watch_replicas &
WATCHER=$!
trap 'kill ${WATCHER} 2>/dev/null || true' EXIT

if command -v hey >/dev/null; then
  hey -z "${DURATION}" -c "${CONCURRENCY}" -t 60 -m POST -host "${SERVICE_HOSTNAME}" -T "application/json" \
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
