# 有重要消息時傳 LINE（官方帳號群發）。金鑰放在 GitHub 的 Secrets：LINE_TOKEN，沒設定就不傳。
# 已通知過的記在 notified.json，同一件事不會重複通知。本檔須以 UTF-8 with BOM 儲存。
#   .\notify.ps1            每日更新後執行
#   .\notify.ps1 -Test      傳一則測試訊息
#   .\notify.ps1 -Failed    更新失敗時執行
#   .\notify.ps1 -DryRun    只顯示內容，不傳也不記錄
param([switch]$Test, [switch]$Failed, [switch]$DryRun, [string]$Api = 'https://api.line.me')
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$root  = $PSScriptRoot
$utf8  = New-Object Text.UTF8Encoding $false
$today = (Get-Date).Date
$token = "$env:LINE_TOKEN".Trim()
$site  = ([IO.File]::ReadAllText("$root\config.json", $utf8) | ConvertFrom-Json).site

if (-not $token -and -not $DryRun) {
  if ($Test) { throw '還沒設定 LINE_TOKEN，請先在 GitHub 的 Settings → Secrets and variables → Actions 新增。' }
  Write-Output '還沒設定 LINE_TOKEN，略過通知。'; exit 0
}

function Send-Line([string]$text) {
  if ($DryRun) { Write-Output $text; return }
  $body = $utf8.GetBytes((@{ messages = @(@{ type = 'text'; text = $text }) } | ConvertTo-Json -Depth 4))
  $key  = [guid]::NewGuid().ToString()   # 重試時用同一個編號，LINE 就不會重複傳
  for ($try = 1; ; $try++) {
    try {
      $null = Invoke-WebRequest "$Api/v2/bot/message/broadcast" -Method Post -Body $body -ContentType 'application/json' -Headers @{ Authorization = "Bearer $token"; 'X-Line-Retry-Key' = $key } -UseBasicParsing -TimeoutSec 30
      Write-Output '已傳送 LINE 通知。'; return
    } catch {
      $code = 0; if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
      if ($code -eq 409) { Write-Output '已傳送 LINE 通知（前一次其實已送達）。'; return }
      if ($code -eq 401) { throw 'LINE 金鑰無效或已更換，請重新產生並更新 LINE_TOKEN。' }
      if ($code -eq 429) { throw 'LINE 暫時不接受傳送，可能是本月免費則數用完了。' }
      if ($try -ge 3 -or ($code -ge 400 -and $code -lt 500)) { throw "LINE 傳送失敗（代碼 $code）：$($_.Exception.Message)" }
      Start-Sleep (5 * $try)
    }
  }
}

if ($Test)   { Send-Line "美德情報：測試成功`n之後有新補助、快截止或法規異動，會在每天早上通知。`n$site"; exit 0 }
if ($Failed) { Send-Line "美德情報：今天更新失敗`n網站顯示的可能是之前的資料，明天早上會再自動更新。`n$site"; exit 0 }

# ---------- 找出還沒通知過的事 ----------
$data = [IO.File]::ReadAllText("$root\data.json", $utf8) | ConvertFrom-Json
$file = "$root\notified.json"
$sent = @{}; $first = -not (Test-Path $file)
if (-not $first) { foreach ($k in @([IO.File]::ReadAllText($file, $utf8) | ConvertFrom-Json)) { foreach ($x in $k) { $sent[$x] = 1 } } }
$mark = New-Object Collections.Generic.List[string]

function Get-Left([string]$d) { [int]([datetime]$d - $today).TotalDays }
function Get-Plain([string]$t) { $t -replace '[\s\p{P}\p{S}\p{Cs}]', '' }
function Format-Day([string]$d) { $x = [datetime]$d; "$($x.Month)/$($x.Day)（$('日一二三四五六'[[int]$x.DayOfWeek])）" }
function Get-Title([string]$t) { ($t -replace '^(【公告】|[\s\p{Cs}\uFE0F\u200D])+', '').Trim() }
function Get-Url([string]$u) { if ($u.Length -le 200) { $u } else { '（連結請到網站看）' } }   # Google 新聞的網址太長
function Get-DeadlineLine($i) {
  if (-not $i.deadline) { if ($i.start) { return "展期 $(Format-Day $i.start) 起" } else { return '截止日待確認' } }
  $n = Get-Left $i.deadline
  "$(Format-Day $i.deadline) 截止，$(if ($n -eq 0) { '就是今天' } else { "剩 $n 天" })"
}
function Format-Item($i) { (@((Get-Title $i.title), (Get-DeadlineLine $i), $(if ($i.amount) { "金額：$($i.amount)" }), (Get-Url $i.url)) | Where-Object { $_ }) -join "`n" }

$new = @(); $soon = @(); $law = @()
foreach ($i in @($data.items)) {
  if ($i.kind -eq '店家報導') { continue }
  $last = if ($i.deadline) { $i.deadline } else { $i.end }
  if ($last -and (Get-Left $last) -lt 0) { continue }
  $isNew = $false; $k = 'new:' + (Get-Plain $i.title)
  if (-not $sent[$k]) { $mark.Add($k); if (-not $first) { $new += $i; $isNew = $true } }
  if ($i.deadline) {
    $n = Get-Left $i.deadline; $hit = $false
    foreach ($step in 14, 3) { $k = "d${step}:$($i.deadline):" + (Get-Plain $i.title); if ($n -le $step -and -not $sent[$k]) { $mark.Add($k); $hit = $true } }
    if ($hit -and -not $isNew) { $soon += $i }
  }
}
# 每年固定的比賽：往年開放月份的前一個月提醒一次
$yearly = @()
foreach ($c in @($data.contests)) {
  if (-not $c) { continue }
  $open = New-Object DateTime $today.Year, $c.openMonth, 1; if ($open -lt $today.AddDays(-27)) { $open = $open.AddYears(1) }
  if (($open - $today).TotalDays -gt 31) { continue }
  $k = "contest:$($c.id):$($open.Year)"
  if (-not $sent[$k]) { $mark.Add($k); if (-not $first) { $yearly += "$($c.name)`n往年 $($c.openMonth) 月開放（$($c.year) 年：$($c.period)）`n$(Get-Url $c.url)" } }
}
$changed = @()
foreach ($l in @($data.laws)) {
  if (-not $l.changedOn) { continue }
  $k = "law:$($l.key):$($l.date)"; $changed += Get-Plain $l.name
  if (-not $sent[$k]) { $mark.Add($k); if (-not $first) { $law += "$($l.name)`n$(Format-Day $l.date) 修正`n$(Get-Url $l.url)" } }
}
# 法規消息：包含預告草案，也補上食藥署讀不到的部分；已列在上面的不重複
foreach ($m in @($data.lawNews)) {
  if (-not $m) { continue }
  $t = Get-Plain $m.title; $k = "news:$($m.date):$t"
  if ($sent[$k]) { continue }
  $mark.Add($k)
  if ($first -or ($changed | Where-Object { $t.Contains($_) })) { continue }
  $law += "$($m.title)`n$(Format-Day $m.date) $(if ($m.draft) { '預告草案' } else { '發布' })`n$(Get-Url $m.url)"
}

# ---------- 組成一則訊息（LINE 上限 5000 字） ----------
function Add-Section([string]$name, $rows) {
  $rows = @($rows); if (-not $rows.Count) { return }
  $script:text += "`n`n■ $name"; $shown = 0
  foreach ($r in $rows) {
    if ($shown -ge 5 -or $script:text.Length + $r.Length -gt 4600) { break }
    $script:text += "`n`n$r"; $shown++
  }
  if ($shown -lt $rows.Count) { $script:text += "`n`n還有 $($rows.Count - $shown) 則，請到網站看" }
}
$text = "美德情報 $($today.Month)/$($today.Day)"
if ($first) { $text += "`nLINE 通知已啟用，之後有新消息才會傳。" }
Add-Section '快截止' @($soon | Sort-Object deadline | ForEach-Object { Format-Item $_ })
Add-Section '新的補助、比賽、展覽' @($new | Sort-Object { if ($_.deadline) { $_.deadline } else { '9' } } | ForEach-Object { Format-Item $_ })
Add-Section '每年固定的比賽快開放了' $yearly
Add-Section '法規異動' $law
$text += "`n`n看全部：$site"

if ($first -or $new.Count -or $soon.Count -or $yearly.Count -or $law.Count) { Send-Line $text } else { Write-Output '沒有新消息，今天不傳通知。' }
# 傳送成功才記錄；失敗會在上面中斷，下次再補傳
if (-not $DryRun -and ($mark.Count -or $first)) {
  $all = @($sent.Keys) + @($mark) | Sort-Object -Unique
  [IO.File]::WriteAllText($file, (ConvertTo-Json @($all)), $utf8)
}
exit 0