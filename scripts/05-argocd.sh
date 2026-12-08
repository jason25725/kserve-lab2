#!/usr/bin/env bash
# Bonus - install Argo CD and let it sync gitops/sklearn-iris (InferenceService) from GitHub.
#   ./scripts/05-argocd.sh https://github.com/<user>/<repo>.git
source "$(dirname "$0")/common.sh"
exec > >(tee "${RESULTS}/05-argocd.log") 2>&1
REPO_URL="${1:-$(git -C "${REPO_ROOT}" remote get-url origin 2>/dev/null || true)}"
[[ -z "${REPO_URL}" ]] && { echo "usage: $0 <public GitHub repo URL>"; exit 1; }
ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.2}"

if [[ "${KEEP_AUTOSCALE:-false}" != "true" ]]; then
  banner "Free memory: delete step-4 InferenceService"
  run kubectl delete isvc sklearn-iris-autoscale -n "${NS}" --ignore-not-found
fi

banner "Install Argo CD ${ARGOCD_VERSION}"
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
run kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
run kubectl rollout status -n argocd deploy/argocd-server --timeout=600s
run kubectl rollout status -n argocd deploy/argocd-repo-server --timeout=600s
run kubectl rollout status -n argocd statefulset/argocd-application-controller --timeout=600s

# On an overloaded kind node in-cluster DNS lookups can time out ("lookup argocd-repo-server ... i/o timeout");
# point the application controller at the repo-server ClusterIP so manifest generation doesn't depend on DNS.
REPO_SERVER_IP=$(kubectl get svc -n argocd argocd-repo-server -o jsonpath='{.spec.clusterIP}')
run kubectl set env -n argocd statefulset/argocd-application-controller \
  "ARGOCD_APPLICATION_CONTROLLER_REPO_SERVER=${REPO_SERVER_IP}:8081"
run kubectl rollout status -n argocd statefulset/argocd-application-controller --timeout=600s

banner "Create the Application (repo: ${REPO_URL})"
sed "s#REPO_URL#${REPO_URL}#" "${REPO_ROOT}/argocd/application.yaml" | kubectl apply -f -

banner "Wait for Synced / Healthy"
for _ in $(seq 120); do
  sync=$(kubectl get application sklearn-iris-gitops -n argocd -o jsonpath='{.status.sync.status}' 2>/dev/null || true)
  health=$(kubectl get application sklearn-iris-gitops -n argocd -o jsonpath='{.status.health.status}' 2>/dev/null || true)
  echo "$(date +%H:%M:%S) sync=${sync:-?} health=${health:-?}"
  [[ "${sync}" == "Synced" && "${health}" == "Healthy" ]] && break
  sleep 5
done

run kubectl get applications -n argocd
run kubectl get isvc -n lab2-gitops

ensure_port_forward
H=$(kubectl get isvc sklearn-iris-gitops -n lab2-gitops -o jsonpath='{.status.url}' | cut -d/ -f3)
banner "Inference on the Argo CD-managed InferenceService"
run curl -s -H "Host: ${H}" -H "Content-Type: application/json" \
  "${URL}/v1/models/sklearn-iris-gitops:predict" -d @"${REPO_ROOT}/test-data/iris-input.json"
echo

cat <<EOF

Argo CD UI (for the screenshot):
  kubectl port-forward -n argocd svc/argocd-server 8443:443
  open https://localhost:8443   user: admin
  password (not saved to the log):
    kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d

GitOps promote demo: change storageUri in gitops/sklearn-iris/inferenceservice.yaml to .../model-2,
git commit + push, then watch:  kubectl get application -n argocd -w   and   kubectl get isvc -n lab2-gitops
EOF
