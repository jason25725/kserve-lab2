# Screenshots

- `01`–`05`：為了確保可讀性，由 `tools/log2png.py` 將 `results/` 中的實際執行輸出轉成終端機樣式圖片（未修改內容）。
- `05b`、`05c`：Argo CD 網頁介面的瀏覽器實際截圖。

| 檔名 | 內容 | 來源 log |
|---|---|---|
| `01-isvc-ready.png` | `kubectl get isvc`：sklearn-iris `READY=True` | `results/02-deploy-and-infer.log` |
| `02-inference-v1-v2.png` | V1 `:predict` 與 V2 `/infer` 的預測結果 `[1,1]` | `results/02-deploy-and-infer.log` |
| `03-canary-split.png` | `PREV 80 / LATEST 20`，每個 revision 請求數 82 / 18 | `results/03-canary.log` |
| `04-autoscale.png` | 負載測試期間 replica 數量 1 → 5 → 1 | `results/04-autoscale.log` |
| `04b-autoscale-report.png` | 5019 個請求全部 HTTP 200、最終 KPA 狀態 | `results/04-autoscale.log` |
| `05-argocd-synced.png` | （Bonus）Argo CD Application `Synced / Healthy`、isvc `READY=True`、推論 `[1,1]` | `results/05-argocd.log` |
| `05b-argocd-ui.png` | （Bonus）Argo CD 網頁介面：Synced / Healthy 與資源樹（瀏覽器實際截圖） | Argo CD UI |
| `05c-argocd-apps-list.png` | （Bonus）Argo CD 列表檢視：完整 Source（repo + path）、Destination、Healthy / Synced（瀏覽器實際截圖） | Argo CD UI |
| `05c-argocd-apps.png` | （Bonus）Argo CD 卡片檢視：Repository、Path、Status（瀏覽器實際截圖） | Argo CD UI |
