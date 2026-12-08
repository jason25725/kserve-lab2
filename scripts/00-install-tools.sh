#!/usr/bin/env bash
# Step 0a - install the tools inside WSL Ubuntu (run once).
#   * docker.io + hey from apt (needs sudo)
#   * kind / kubectl / helm as user binaries in ~/bin
set -euo pipefail

KIND_VERSION=v0.30.0
KUBECTL_VERSION=v1.34.1
HELM_VERSION=v3.18.6

echo ">>> apt: docker.io, hey, git, curl, jq"
sudo apt-get update
sudo apt-get install -y docker.io git curl jq
sudo apt-get install -y hey || echo "(hey not in apt -> scripts fall back to tools/loadgen.py)"
sudo usermod -aG docker "$USER"
sudo systemctl enable --now docker 2>/dev/null || sudo service docker start

echo ">>> kind / kubectl / helm -> ~/bin"
mkdir -p "$HOME/bin"
cd "$HOME/bin"
curl -fsSLo kind "https://kind.sigs.k8s.io/dl/${KIND_VERSION}/kind-linux-amd64"
curl -fsSLo kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
curl -fsSL "https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz" | tar xz --strip-components=1 linux-amd64/helm
chmod +x kind kubectl helm

# Kubernetes-heavy stacks (Istio/Knative) need more inotify watches than the default
sudo sysctl -w fs.inotify.max_user_watches=524288 fs.inotify.max_user_instances=512

cat <<'EOF'

Done. Now:
  1. Close this WSL terminal and open a new one (so the docker group applies),
     or run:  newgrp docker
  2. Add ~/bin to PATH if it isn't already:
       echo 'export PATH=$HOME/bin:$PATH' >> ~/.bashrc && source ~/.bashrc
  3. Check:  docker ps && kind version && kubectl version --client && helm version
EOF
