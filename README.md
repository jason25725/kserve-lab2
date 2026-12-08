# Lab 2：Serving Models with KServe

MLOps 作業 — *Production-Ready AI Platform on Kubernetes*（講義 p.49–50）

在本機 kind 叢集上安裝 **KServe v0.21.0（Serverless 模式：Knative + Istio）**，部署 scikit-learn iris 模型，
並完成 V1/V2 推論、Canary 部署、Autoscaling 負載測試，以及（Bonus）使用 Argo CD 以 GitOps 方式同步 InferenceService。

> 為什麼用 Serverless 模式：`canaryTrafficPercent` 流量切分與以請求數為基礎的自動擴縮（含 scale-to-zero）都由 Knative 提供；RawDeployment 模式不支援 canary 流量切分。

## 環境

| 項目 | 版本 |
|---|---|
| OS | Windows 11 + WSL2 Ubuntu 26.04（WSL 記憶體 6 GB） |
| Container runtime | Docker (docker.io) |
| Kubernetes | kind v0.30.0（Kubernetes v1.34） |
| KServe | v0.21.0（cert-manager、Istio 1.27.1、Knative Serving 1.21.1） |
| 負載測試 | hey（若無則使用 `tools/loadgen.py`） |
| GitOps | Argo CD v3.6.2 |

## Repository 結構

```
manifests/
  01-sklearn-iris.yaml            # Step 2 InferenceService（model v1，V1+V2 protocol）
  02-sklearn-iris-canary.yaml     # Step 3 Canary：model-2，canaryTrafficPercent: 20
  03-sklearn-iris-promoted.yaml   # Step 3 Promote：移除 canaryTrafficPercent → 100% model-2
  04-sklearn-iris-autoscale.yaml  # Step 4 Autoscaling：concurrency target 1，1–5 replicas
test-data/
  iris-input.json                 # V1 request body
  iris-input-v2.json              # V2 (Open Inference Protocol) request body
scripts/
  common.sh                       # 共用變數、port-forward、等待 rollout
  00-install-tools.sh             # docker / kind / kubectl / helm / hey
  01-setup-cluster.sh             # kind cluster + KServe（serverless），含 Istio / leader election 等修正
  02-deploy-and-infer.sh          # 部署 + V1/V2 推論
  03-canary.sh                    # Canary 80/20 + 每個 revision 的請求數統計 + promote
  04-autoscale.sh                 # hey 負載測試 + replica 數量紀錄
  05-argocd.sh                    # Bonus：Argo CD 同步 InferenceService
  99-cleanup.sh                   # 刪除 kind cluster
  image-pull-helper.sh            # 慢速網路：主機下載映像檔後匯入 kind 節點
tools/
  loadgen.py                      # hey 的 Python 替代品
  log2png.py                      # 將 results/ 的終端機輸出轉成截圖
gitops/sklearn-iris/              # Bonus：Argo CD 追蹤的 InferenceService
argocd/application.yaml           # Bonus：Argo CD Application
results/                          # 各步驟執行輸出 log
screenshots/                      # 執行結果截圖
```

## 執行步驟

所有指令在 WSL Ubuntu 中、repo 根目錄下執行。

### Step 0 – 安裝工具與叢集

```bash
./scripts/00-install-tools.sh      # 需要 sudo；完成後重開 WSL terminal
./scripts/01-setup-cluster.sh      # kind create cluster + KServe v0.21.0 --serverless
```

`01-setup-cluster.sh` 會 clone KServe v0.21.0 並執行官方安裝腳本 `hack/kserve-install.sh --serverless`，
另外把 istiod 的 memory request 從預設 2Gi 降到 256Mi，讓它能在筆電規格的 kind 節點上排程。
Ingress 透過 `kubectl port-forward -n istio-system svc/istio-ingressgateway 8080:80` 開在 `localhost:8080`。

### Step 1 – 部署 InferenceService 與推論（V1 / V2）

```bash
./scripts/02-deploy-and-infer.sh
```

主要指令：

```bash
kubectl apply -n lab2 -f manifests/01-sklearn-iris.yaml
kubectl get isvc sklearn-iris -n lab2          # READY=True
SERVICE_HOSTNAME=$(kubectl get isvc sklearn-iris -n lab2 -o jsonpath='{.status.url}' | cut -d/ -f3)

# V1
curl -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
  http://localhost:8080/v1/models/sklearn-iris:predict -d @test-data/iris-input.json
# {"predictions":[1,1]}

# V2 (Open Inference Protocol)
curl -H "Host: ${SERVICE_HOSTNAME}" -H "Content-Type: application/json" \
  http://localhost:8080/v2/models/sklearn-iris/infer -d @test-data/iris-input-v2.json
```

### Step 2 – Canary Deployment

```bash
./scripts/03-canary.sh             # N=100 個請求；PROMOTE=false 可保留 80/20
```

1. 套用 `02-sklearn-iris-canary.yaml`（storageUri 改為 `model-2`、`canaryTrafficPercent: 20`）
2. `kubectl get isvc` 顯示 `PREV 80 / LATEST 20`，`kubectl get revisions` 顯示兩個 Knative revision
3. 送出 100 個請求，從每個 revision 的 `kserve-container` access log 統計各自處理的請求數
4. 套用 `03-sklearn-iris-promoted.yaml` 將流量 100% 切到新版本（rollback：`canaryTrafficPercent: 0`）

### Step 3 – Autoscaling

```bash
./scripts/04-autoscale.sh          # DURATION=90s CONCURRENCY=20
# 另開一個 terminal 截圖用：kubectl get pods -n lab2 -w
```

`sklearn-iris-autoscale` 設定 `scaleMetric: concurrency`、`scaleTarget: 1`、`minReplicas: 1`、`maxReplicas: 5`。
腳本先送一個 warm-up 請求，再以 `hey -z 90s -c 20 -t 60` 產生負載，每 3 秒紀錄 Knative KPA 的
DESIRED / ACTUAL 以及 pod 數與 Ready pod 數，負載結束後再觀察 90 秒的 scale-down。

> `minReplicas: 0`（scale-to-zero）也能運作，但在這台筆電的 kind 節點上從 0 冷啟動 5 個 pod 約需 2 分鐘，
> 超過 `hey` 的請求逾時，因此負載測試改為保留 1 個 warm pod。

### Bonus – Argo CD

```bash
./scripts/05-argocd.sh https://github.com/<user>/<repo>.git
```

Argo CD Application（`argocd/application.yaml`）追蹤本 repo 的 `gitops/sklearn-iris/`，
`automated: {prune: true, selfHeal: true}`，同步到 namespace `lab2-gitops`。
修改 `storageUri` 並 push 即可觸發新版本部署；`git revert` 即 rollback。

### 清除

```bash
./scripts/99-cleanup.sh
```

## 執行結果

| 項目 | 結果 |
|---|---|
| InferenceService | `sklearn-iris` `READY=True`（[log](results/02-deploy-and-infer.log)） |
| V1 `POST /v1/models/sklearn-iris:predict` | `{"predictions":[1,1]}` |
| V2 `POST /v2/models/sklearn-iris/infer` | `outputs: [{"name":"output-0","datatype":"INT32","shape":[2],"data":[1,1]}]` |
| Canary（`canaryTrafficPercent: 20`，100 個請求） | `PREV 80 / LATEST 20`；revision 00001（model）**78** 個、00002（model-2）**22** 個（[log](results/03-canary.log)） |
| Promote | 移除 `canaryTrafficPercent` → 100% 到 00002（[log](results/03-canary-promote.log)） |
| Bonus：Argo CD v3.6.2 | Application `sklearn-iris-gitops` **Synced / Healthy**，isvc `READY=True`，推論 `{"predictions":[1,1]}`（[log](results/05-argocd.log)） |
| Autoscaling（90s，concurrency 20） | Ready replicas **1 → 5 → 1**；5019 個請求全部 HTTP 200，約 54 req/s（[log](results/04-autoscale.log)、[hey](results/04-hey-report.txt)） |

> 為了確保截圖可讀性，終端機截圖（1–4 及 `05-argocd-synced.png`）由 [`tools/log2png.py`](tools/log2png.py) 將 `results/` 中的實際終端機輸出轉成圖片（未修改內容）；Argo CD 網頁介面（`05b`、`05c`）為瀏覽器實際截圖。

### 1. KServe Deployment（READY=True）
![isvc ready](screenshots/01-isvc-ready.png)

### 2. Model Inference（V1 / V2 protocol）
![inference](screenshots/02-inference-v1-v2.png)

### 3. Canary Deployment（各版本請求數）
![canary](screenshots/03-canary-split.png)

### 4. Autoscaling（負載測試期間 replica 變化）
![autoscale](screenshots/04-autoscale.png)
![autoscale report](screenshots/04b-autoscale-report.png)

### Bonus：Argo CD（GitOps 同步 InferenceService）
![argocd](screenshots/05-argocd-synced.png)

Argo CD 網頁介面（瀏覽器實際截圖）：

Application 列表：Source 為 `https://github.com/jason25725/kserve-lab2.git/gitops/sklearn-iris`（branch `main`），Destination `in-cluster/lab2-gitops`，狀態 Healthy / Synced。

![argocd apps list](screenshots/05c-argocd-apps-list.png)

![argocd apps tile](screenshots/05c-argocd-apps.png)

資源樹：Git 中只有一個 InferenceService，KServe / Knative 依它自動產生 Service、VirtualService、Knative Service、Configuration、Route，Argo CD 追蹤全部資源的健康狀態。

![argocd ui](screenshots/05b-argocd-ui.png)

完整文字輸出見 [`results/`](results/)。

## Troubleshooting

實作中遇到的問題與解法（8 GB RAM 筆電 + WSL2 + kind）：

| 問題 | 原因 | 解法 |
|---|---|---|
| Knative pod 卡在 `ErrImagePull` / `ContainerCreating`，安裝逾時 | kind 節點內連 gcr.io 很慢，主機本身正常 | [`scripts/image-pull-helper.sh`](scripts/image-pull-helper.sh)：在主機 `docker pull` 後以 `ctr images import` 匯入節點 |
| `kind load docker-image` 失敗：`content digest ... not found` | kind 與 Docker containerd image store 的 `--all-platforms` 相容性問題 | 改用 `docker save --platform linux/amd64 \| ctr -n k8s.io images import` |
| KServe webhook `connection refused`，controller CrashLoopBackOff（`leader election lost`） | WSL 虛擬磁碟偶發延遲，etcd 回應超過 10 秒，lease 續約失敗 | 單一 replica 不需要 leader election：`--leader-elect=false`（已寫入 `01-setup-cluster.sh`） |
| `protocolVersion: v2` 的 isvc 一直沒 Ready | 未指定 runtime 時 KServe 改選 MLServer（數 GB 映像檔） | 指定 `runtime: kserve-sklearnserver`（同時支援 V1/V2） |
| V1 curl 回 `Expected 2D array, got scalar array` | 少了 `Content-Type: application/json` | 加上 header |
| Argo CD `ComparisonError ... lookup argocd-repo-server ... i/o timeout` | 節點負載高時叢集內 DNS 查詢逾時 | application controller 改用 repo-server 的 ClusterIP（`ARGOCD_APPLICATION_CONTROLLER_REPO_SERVER`，已寫入 `05-argocd.sh`） |
| 安裝 Istio 時 `istio-release.storage.googleapis.com/charts ... 403 Forbidden` | Istio 的 Google 下載點（含 gcr.io OCI chart）拒絕未驗證請求 | 改從 GitHub release（`istio-1.27.1-linux-amd64.tar.gz`）內附的 chart 安裝同版本 Istio（已寫入 `01-setup-cluster.sh`，下載點不可用時自動切換） |
| istiod 無法排程 | 預設 memory request 2Gi | `ISTIOD_EXTRA_ARGS` 降為 256Mi |

```bash
kubectl describe isvc sklearn-iris -n lab2
kubectl logs -n lab2 -l serving.kserve.io/inferenceservice=sklearn-iris -c kserve-container
kubectl logs -n lab2 -l serving.kserve.io/inferenceservice=sklearn-iris -c storage-initializer   # 模型下載錯誤
```
