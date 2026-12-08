# Screenshots

| 檔名 | 內容 |
|---|---|
| `01-isvc-ready.png` | `kubectl get isvc -n lab2`：sklearn-iris `READY=True` |
| `02-inference-v1-v2.png` | V1 `:predict` 與 V2 `/infer` 的預測結果 |
| `03-canary-split.png` | `kubectl get isvc`（PREV 80 / LATEST 20）與每個 revision 的請求數統計 |
| `04-autoscale.png` | 負載測試期間 replica 數量變化（DESIRED / ACTUAL / RUNNING） |
| `05-argocd-synced.png` | （Bonus）Argo CD Application `Synced / Healthy` 與 InferenceService |
