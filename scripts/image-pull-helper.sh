#!/usr/bin/env bash
# Helper for slow / flaky networks inside the kind node.
# Every 10s it looks for pods whose image is still missing on the node after 45s
# (ErrImagePull / ImagePullBackOff / stuck ContainerCreating), pulls the image on the
# host with docker (usually much faster), imports it into the node's containerd and
# recreates the pod. `kind load docker-image` is avoided on purpose: it fails with the
# Docker containerd image store ("content digest ... not found").
#   ./scripts/image-pull-helper.sh [extra images to prefetch...] &     (runs until killed)
export PATH="$HOME/bin:$PATH"
NODE="${NODE:-${CLUSTER:-kserve}-control-plane}"
TMP="$(mktemp -d)"

on_node() { docker exec "${NODE}" crictl inspecti "$1" >/dev/null 2>&1; }

fast_load() {
  local image="$1" tar="${TMP}/img.tar"
  on_node "${image}" && return 0
  echo "[image-pull-helper] host pull ${image}"
  for _ in 1 2 3; do docker pull -q --platform linux/amd64 "${image}" >/dev/null 2>&1 && break; sleep 3; done
  if docker save --platform linux/amd64 "${image}" > "${tar}" 2>/dev/null || docker save "${image}" > "${tar}" 2>/dev/null; then
    docker exec -i "${NODE}" ctr -n k8s.io images import --platform linux/amd64 - < "${tar}" >/dev/null 2>&1
  fi
  rm -f "${tar}"
  # registers digest-only references; blobs are already local so this is quick
  for _ in 1 2 3; do on_node "${image}" && break; docker exec "${NODE}" crictl pull "${image}" >/dev/null 2>&1; done
  on_node "${image}" && echo "[image-pull-helper] ready on node: ${image}"
}

for image in "$@"; do fast_load "${image}"; done

while true; do
  now=$(date +%s)
  kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}{" "}{.metadata.name}{" "}{.metadata.creationTimestamp}{" "}{range .status.initContainerStatuses[*]}{.state.waiting.reason}{"="}{.image}{" "}{end}{range .status.containerStatuses[*]}{.state.waiting.reason}{"="}{.image}{" "}{end}{"\n"}{end}' 2>/dev/null \
  | while read -r ns pod created rest; do
      [[ -z "${rest}" ]] && continue
      age=$(( now - $(date -d "${created}" +%s) ))
      fixed=false
      for entry in ${rest}; do
        reason="${entry%%=*}"; image="${entry#*=}"
        case "${reason}" in
          ErrImagePull|ImagePullBackOff) ;;
          ContainerCreating|PodInitializing) [[ ${age} -gt 45 ]] || continue ;;
          *) continue ;;
        esac
        on_node "${image}" && continue
        fast_load "${image}" && fixed=true
      done
      if [[ "${fixed}" == "true" ]]; then
        echo "[image-pull-helper] recreate ${ns}/${pod}"
        kubectl delete pod -n "${ns}" "${pod}" --wait=false >/dev/null 2>&1
      fi
    done
  sleep 10
done
