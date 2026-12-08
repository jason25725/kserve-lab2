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
# Slow networks: re-pull images that time out (helm --wait keeps its default 5m timeout)
"$(dirname "$0")/image-pull-helper.sh" &
HELPER=$!
trap 'kill ${HELPER} 2>/dev/null || true' EXIT
# A failed (timed-out) knative-operator release blocks a re-run; remove it so the installer retries
if helm list -n knative-operator --failed 2>/dev/null | grep -q knative-operator; then
  run helm uninstall knative-operator -n knative-operator
fi
# istiod requests 2Gi memory by default; lower the request so it fits a small laptop/kind node
ISTIOD_ARGS="--set pilot.resources.requests.cpu=100m --set pilot.resources.requests.memory=256Mi"
export ISTIOD_EXTRA_ARGS="${ISTIOD_ARGS}"

# The KServe installer pulls Istio from https://istio-release.storage.googleapis.com/charts.
# That host (and the gcr.io OCI charts) started answering 403 Forbidden during this lab, so if it
# is unreachable install the same Istio version from the GitHub release tarball instead; the
# KServe installer then sees "Istio is already installed" and skips it.
ISTIO_VERSION="${ISTIO_VERSION:-1.27.1}"
istio_repo=$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 https://istio-release.storage.googleapis.com/charts/index.yaml || true)
if [[ "${istio_repo}" != "200" ]] && ! helm status istiod -n istio-system >/dev/null 2>&1; then
  banner "Istio helm repo returned ${istio_repo:-no answer} -> install Istio ${ISTIO_VERSION} from GitHub release"
  ISTIO_DIR="$HOME/istio-${ISTIO_VERSION}"
  [[ -d "${ISTIO_DIR}" ]] || curl -fsSL "https://github.com/istio/istio/releases/download/${ISTIO_VERSION}/istio-${ISTIO_VERSION}-linux-amd64.tar.gz" | tar xz -C "$HOME"
  CHARTS="${ISTIO_DIR}/manifests/charts"
  run helm upgrade --install istio-base "${CHARTS}/base" -n istio-system --create-namespace --set defaultRevision=default --wait
  # shellcheck disable=SC2086
  run helm upgrade --install istiod "${CHARTS}/istio-control/istio-discovery" -n istio-system \
    --set proxy.autoInject=disabled \
    --set pilot.env.ENABLE_GATEWAY_API_INFERENCE_EXTENSION=true \
    --set pilot.env.SUPPORT_GATEWAY_API_INFERENCE_EXTENSION=true \
    ${ISTIOD_ARGS} --wait
  run helm upgrade --install istio-ingressgateway "${CHARTS}/gateway" -n istio-system
  run kubectl rollout status -n istio-system deploy/istio-ingressgateway --timeout=300s
fi

( cd "${KSERVE_SRC}" && ./hack/kserve-install.sh --serverless )
kill "${HELPER}" 2>/dev/null || true

# On a slow (WSL virtual) disk etcd can stall >10s, the single KServe controller then loses
# its leader-election lease and crash-loops (and its webhook refuses InferenceService creates).
# With one replica leader election is not needed, so turn it off.
banner "KServe controller: disable leader election (single replica)"
idx=$(kubectl get deploy -n kserve kserve-controller-manager -o jsonpath='{.spec.template.spec.containers[*].name}' | tr ' ' '\n' | grep -n '^manager$' | cut -d: -f1)
kubectl patch deploy -n kserve kserve-controller-manager --type=json \
  -p "[{\"op\":\"replace\",\"path\":\"/spec/template/spec/containers/$((idx-1))/args\",\"value\":[\"--metrics-addr=127.0.0.1:8080\",\"--leader-elect=false\"]}]"
run kubectl rollout status -n kserve deploy/kserve-controller-manager --timeout=300s

banner "Installed components"
run kubectl get pods -n cert-manager
run kubectl get pods -n istio-system
run kubectl get pods -n knative-serving
run kubectl get pods -n kserve
run kubectl get clusterservingruntimes

kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f -
ensure_port_forward
echo "Ingress reachable at ${URL}"
