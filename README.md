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
  04-sklearn-iris-autoscale.yaml  # Step 4 Autoscaling：concurrency target 1，0–5 replicas
test-data/
  iris-input.json                 # V1 request body
  iris-input-v2.json              # V2 (Open Inference Protocol) request body
scripts/
  common.sh                       # 共用變數、port-forward、等待 rollout
  00-install-tools.sh             # docker / kind / kubectl / helm / hey
  01-setup-cluster.sh             # kind cluster + KServe（serverless）
  02-deploy-and-infer.sh          # 部署 + V1/V2 推論
  03-canary.sh                    # Canary 80/20 + 每個 revision 的請求數統計 + promote
  04-autoscale.sh                 # hey 負載測試 + replica 數量紀錄
  05-argocd.sh                    # Bonus：Argo CD 同步 InferenceService
  99-cleanup.sh                   # 刪除 kind cluster
tools/loadgen.py                  # hey 的 Python 替代品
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
./scripts/04-autoscale.sh          # DURATION=60s CONCURRENCY=20
# 另開一個 terminal 截圖用：kubectl get pods -n lab2 -w
```

`sklearn-iris-autoscale` 設定 `scaleMetric: concurrency`、`scaleTarget: 1`、`minReplicas: 0`、`maxReplicas: 5`。
腳本以 `hey -z 60s -c 20` 產生負載，每 3 秒紀錄 Knative KPA 的 DESIRED / ACTUAL 與 Running pod 數，
負載結束後再觀察 90 秒的 scale-down（最後 scale to zero）。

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

### 1. KServe Deployment（READY=True）
![isvc ready](screenshots/01-isvc-ready.png)

### 2. Model Inference（V1 / V2 protocol）
![inference](screenshots/02-inference-v1-v2.png)

### 3. Canary Deployment（各版本請求數）
![canary](screenshots/03-canary-split.png)

### 4. Autoscaling（負載測試期間 replica 變化）
![autoscale](screenshots/04-autoscale.png)

### Bonus：Argo CD
![argocd](screenshots/05-argocd-synced.png)

完整文字輸出見 [`results/`](results/)。

## Troubleshooting

```bash
kubectl describe isvc sklearn-iris -n lab2
kubectl logs -n lab2 -l serving.kserve.io/inferenceservice=sklearn-iris -c kserve-container
kubectl logs -n lab2 -l serving.kserve.io/inferenceservice=sklearn-iris -c storage-initializer   # 模型下載錯誤
```
