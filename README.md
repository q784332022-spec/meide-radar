# 糕餅業補助、比賽、展覽與法規

每天早上約 8:17（台灣時間）自動抓取政府公告，更新網頁。

- 手動更新：Actions → 每日更新 → Run workflow
- 調整資料來源：`config.json`
- 調整追蹤的法規：`laws.json`
- 抓取程式：`update.ps1`、`laws.ps1`（須以 UTF-8 with BOM 儲存）
- LINE 通知：`notify.ps1`，金鑰放在 Secrets 的 `LINE_TOKEN`；測試：Actions → 測試 LINE 通知 → Run workflow

截止日、金額與資格由程式擷取，請以原公告為準。法規說明為重點摘要，非法律意見。

## 要手動維護的資料

- `facts.json`：人工核對過的資格、金額與截止日，會蓋過程式自動讀到的內容。
- `contests.json`：每年固定的比賽與輔導，每年報名結束後更新日期。
- `checks.json`：自我檢查表。
- `laws.json`：追蹤的法規與重點摘要。法規有異動時，網頁會提示摘要可能過時。