#!/usr/bin/env bash
# Step 1 - kind cluster + KServe v0.21.0 in Serverless (Knative + Istio) mode.
# Serverless mode is required for canaryTrafficPercent and Knative request-based autoscaling.
source "$(dirname "$0")/common.sh"

KSERVE_VERSION="${KSERVE_VERSION:-v0.21.0}"
KSERVE_SRC="${KSERVE_SRC:-$HOME/kserve-src}"
CLUSTER="${CLUSTER:-kserve}"

banner "kind cluster"
if ! kind get clusters | grep -qx "${CLUSTER}"; then
  run kind create cluster --name "${CLUSTER}" --wait 120s
fi
run kubectl get nodes -o wide

banner "KServe ${KSERVE_VERSION} source (install scripts)"
if [[ ! -d "${KSERVE_SRC}" ]]; then
  run git clone --depth 1 -b "${KSERVE_VERSION}" https://github.com/kserve/kserve.git "${KSERVE_SRC}"
fi

banner "Install cert-manager, Istio, Knative, KServe (serverless)"
# istiod requests 2Gi memory by default; lower the request so it fits a small laptop/kind node
export ISTIOD_EXTRA_ARGS="--set pilot.resources.requests.cpu=100m --set pilot.resources.requests.memory=256Mi"
( cd "${KSERVE_SRC}" && ./hack/kserve-install.sh --serverless )

banner "Installed components"
run kubectl get pods -n cert-manager
run kubectl get pods -n istio-system
run kubectl get pods -n knative-serving
run kubectl get pods -n kserve
run kubectl get clusterservingruntimes

run kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f -
ensure_port_forward
echo "Ingress reachable at ${URL}"
