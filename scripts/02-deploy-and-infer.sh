#!/usr/bin/env bash
# Step 2 - deploy sklearn-iris, wait for READY=True, call the V1 and V2 inference protocols.
source "$(dirname "$0")/common.sh"
exec > >(tee "${RESULTS}/02-deploy-and-infer.log") 2>&1

banner "Deploy InferenceService"
run kubectl apply -n "${NS}" -f "${REPO_ROOT}/manifests/01-sklearn-iris.yaml"
wait_isvc_rollout sklearn-iris
run kubectl get isvc sklearn-iris -n "${NS}"
run kubectl get pods -n "${NS}" -l serving.kserve.io/inferenceservice=sklearn-iris

ensure_port_forward
SERVICE_HOSTNAME=$(service_hostname sklearn-iris)
echo "SERVICE_HOSTNAME=${SERVICE_HOSTNAME}  URL=${URL}"

banner "V1 protocol: POST /v1/models/sklearn-iris:predict"
run curl -s -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
  "${URL}/v1/models/sklearn-iris:predict" -d @"${REPO_ROOT}/test-data/iris-input.json"
echo

banner "V2 protocol: model metadata  GET /v2/models/sklearn-iris"
run curl -s -H "Host: ${SERVICE_HOSTNAME}" "${URL}/v2/models/sklearn-iris"
echo

banner "V2 protocol: POST /v2/models/sklearn-iris/infer"
run curl -s -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
  "${URL}/v2/models/sklearn-iris/infer" -d @"${REPO_ROOT}/test-data/iris-input-v2.json"
echo
echo
echo "Log saved to results/02-deploy-and-infer.log"
