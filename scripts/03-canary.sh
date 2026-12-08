#!/usr/bin/env bash
# Step 3 - canary rollout: model-2 gets 20% of the traffic, count responses per revision, then promote.
#   N=100 ./scripts/03-canary.sh          (number of requests, default 100)
#   PROMOTE=false ./scripts/03-canary.sh  (keep the 80/20 split)
source "$(dirname "$0")/common.sh"
exec > >(tee "${RESULTS}/03-canary.log") 2>&1
N="${N:-100}"
PROMOTE="${PROMOTE:-true}"

banner "Apply canary (model-2, canaryTrafficPercent: 20)"
# revision serving before the canary (only wait for a new one if the canary isn't fully rolled out yet)
OLD_REV=""
live_uri=$(kubectl get isvc sklearn-iris -n "${NS}" -o jsonpath='{.spec.predictor.model.storageUri}')
created=$(kubectl get isvc sklearn-iris -n "${NS}" -o jsonpath='{.status.components.predictor.latestCreatedRevision}')
if [[ "${live_uri}" != *model-2 || "${created}" != "$(current_revision sklearn-iris)" ]]; then
  OLD_REV=$(current_revision sklearn-iris)
fi
apply_retry -n "${NS}" -f "${REPO_ROOT}/manifests/02-sklearn-iris-canary.yaml"
wait_isvc_rollout sklearn-iris "${OLD_REV}"
run kubectl get isvc sklearn-iris -n "${NS}"
run kubectl get revisions -n "${NS}" -l serving.knative.dev/configuration=sklearn-iris-predictor
run kubectl get pods -n "${NS}" -l serving.kserve.io/inferenceservice=sklearn-iris

ensure_port_forward
SERVICE_HOSTNAME=$(service_hostname sklearn-iris)

banner "Send ${N} requests"
START=$(date -u +%Y-%m-%dT%H:%M:%SZ)
sleep 1
ok=0
for i in $(seq "${N}"); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
    "${URL}/v1/models/sklearn-iris:predict" -d @"${REPO_ROOT}/test-data/iris-input.json")
  [[ "${code}" == "200" ]] && ok=$((ok+1))
done
echo "HTTP 200: ${ok}/${N}"
sleep 3   # let the access logs flush

banner "Requests served per revision (counted from each revision's kserve-container access log)"
printf '%-34s %-58s %8s %8s\n' REVISION STORAGE_URI REQUESTS SHARE
total=0
declare -A counts
revs=$(kubectl get revisions -n "${NS}" -l serving.knative.dev/configuration=sklearn-iris-predictor \
  -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}')
for rev in ${revs}; do
  c=$(kubectl logs -n "${NS}" -l "serving.knative.dev/revision=${rev}" -c kserve-container \
        --since-time="${START}" --tail=-1 --max-log-requests=10 2>/dev/null \
      | grep -cE 'POST /v1/models/sklearn-iris(:|%3A)predict' || true)
  counts[$rev]=$c
  total=$((total + c))
done
for rev in ${revs}; do
  uri=$(kubectl get revision "${rev}" -n "${NS}" -o jsonpath='{.spec.containers[0].env[?(@.name=="STORAGE_URI")].value}' 2>/dev/null)
  [[ -z "${uri}" ]] && uri=$(kubectl get revision "${rev}" -n "${NS}" -o jsonpath='{.metadata.annotations.serving\.kserve\.io/storage-uri}' 2>/dev/null)
  [[ -z "${uri}" ]] && uri=$(kubectl get revision "${rev}" -n "${NS}" -o json | grep -o 'gs://[^"]*' | head -1)
  pct=0; [[ ${total} -gt 0 ]] && pct=$(( 100 * counts[$rev] / total ))
  printf '%-34s %-58s %8s %7s%%\n' "${rev}" "${uri}" "${counts[$rev]}" "${pct}"
done
echo "total counted: ${total} (expected about 80% previous / 20% latest)"
if [[ ${total} -eq 0 ]]; then
  echo "No access-log lines found. Inspect with:"
  echo "  kubectl logs -n ${NS} -l serving.kserve.io/inferenceservice=sklearn-iris -c kserve-container --tail=20"
fi

if [[ "${PROMOTE}" == "true" ]]; then
  banner "Promote: remove canaryTrafficPercent -> 100% to model-2"
  apply_retry -n "${NS}" -f "${REPO_ROOT}/manifests/03-sklearn-iris-promoted.yaml"
  sleep 10
  wait_isvc_rollout sklearn-iris
  run kubectl get isvc sklearn-iris -n "${NS}"
  run kubectl get revisions -n "${NS}" -l serving.knative.dev/configuration=sklearn-iris-predictor
fi
echo
echo "Log saved to results/03-canary.log"
