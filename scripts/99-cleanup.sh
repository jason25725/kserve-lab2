#!/usr/bin/env bash
# Delete the whole kind cluster (KServe, Istio, Knative, Argo CD and all models).
export PATH="$HOME/bin:$PATH"
pkill -f "port-forward -n istio-system svc/istio-ingressgateway" 2>/dev/null || true
kind delete cluster --name "${CLUSTER:-kserve}"
