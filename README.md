# 糕餅業補助、比賽、展覽與法規

每天早上約 8:17（台灣時間）自動抓取政府公告，更新網頁。

- 手動更新：Actions → 每日更新 → Run workflow
- 調整資料來源：`config.json`
- 調整追蹤的法規：`laws.json`
- 抓取程式：`update.ps1`、`laws.ps1`（須以 UTF-8 with BOM 儲存）
- LINE 通知：`notify.ps1`，金鑰放在 Secrets 的 `LINE_TOKEN`；測試：Actions → 測試 LINE 通知 → Run workflow

截止日、金額與資格由程式擷取，請以原公告為準。法規說明為重點摘要，非法律意見。
