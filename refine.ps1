# 整理抓回來的項目：合併同一計畫的公告、套用人工核對過的資料（facts.json）。由 update.ps1 載入。
Add-Type -TypeDefinition @"
public static class CommonText {
  public static int Longest(string a, string b) {
    int best = 0; var prev = new int[b.Length + 1];
    for (int i = 1; i <= a.Length; i++) { var cur = new int[b.Length + 1]; for (int j = 1; j <= b.Length; j++) if (a[i - 1] == b[j - 1]) { cur[j] = prev[j - 1] + 1; if (cur[j] > best) best = cur[j]; } prev = cur; }
    return best;
  }
}
"@

# ConvertFrom-Json 在 PowerShell 5.1 會把整個陣列當成一個物件送出，這裡逐項送出
function Read-List([string]$file) { $x = [IO.File]::ReadAllText("$root\$file", $utf8) | ConvertFrom-Json; foreach ($i in $x) { $i } }

function Get-Core([string]$title) {
  $t = $title -replace '桃園市政府|桃園市|經濟部|農業部|環境部|(中小及新創企業|商業發展|產業發展|國際貿易|農糧)署|經濟發展局|青年事務局|農業局|本局', ''
  $t -replace '\d{2,4}\s*年度?', '' -replace '[\s\p{P}\p{S}\p{Cs}\d]', ''
}
function Get-PlanYear([string]$title) {   # 民國年；標題沒寫就回傳 0
  if ($title -match '(?<!\d)(1[01]\d)\s*年') { return [int]$Matches[1] }
  if ($title -match '(?<!\d)(20[23]\d)(?!\d)') { return [int]$Matches[1] - 1911 }
  0
}

# 同一計畫常有說明會、申請書、要點等好幾則，收在主公告底下
function Merge-Related($list) {
  $today8 = $today.ToString('yyyy-MM-dd')
  # 上次留下來的項目是另一種物件，先統一格式
  $list = @(foreach ($x in $list) { if ($x -is [Collections.IDictionary]) { $x } else { $h = [ordered]@{}; foreach ($p in $x.PSObject.Properties) { $h[$p.Name] = $p.Value }; $h } })
  # 主公告的優先順序：還沒截止、有截止日、官方直接公告、關聯度高
  $order = @($list | Sort-Object @{ e = { if ($_.deadline -and $_.deadline -ge $today8) { 0 } elseif (-not $_.deadline) { 1 } else { 2 } } }, @{ e = { if ($_.viaNews) { 1 } else { 0 } } }, @{ e = { if ($_.title -match '說明會|申請書|要點|附件') { 1 } else { 0 } } }, @{ e = { -$_.score } })
  $main = New-Object Collections.ArrayList
  foreach ($i in $order) {
    $i.related = @(); $host1 = $null
    if ($i.kind -in '補助', '比賽') {
      $core = Get-Core $i.title; $y = Get-PlanYear $i.title
      foreach ($m in $main) {
        if ($m.kind -notin '補助', '比賽') { continue }
        $y2 = Get-PlanYear $m.title
        if ($y -and $y2 -and $y -ne $y2) { continue }                                   # 不同年度是不同案
        if ($i.deadline -and $m.deadline -and $i.deadline -ne $m.deadline) { continue }  # 截止日不同，可能是不同梯次
        if ($m.deadline -and $m.deadline -lt $today8 -and -not $i.deadline -and $y -ne $y2) { continue }
        $c2 = Get-Core $m.title; $n = [CommonText]::Longest($core, $c2)
        if ($n -ge 10 -or ($n -ge 7 -and $n -ge 0.8 * [Math]::Min($core.Length, $c2.Length))) { $host1 = $m; break }
      }
    }
    if ($host1) {
      $host1.related = @($host1.related) + [pscustomobject]@{ title = $i.title; url = $i.url; date = $i.date }
      foreach ($k in 'amount', 'eligibility') { if (-not $host1.$k -and $i.$k) { $host1.$k = $i.$k } }
    } else { [void]$main.Add($i) }
  }
  $main
}

function Add-Facts($list) {
  $facts = @(Read-List 'facts.json')
  foreach ($i in $list) {
    foreach ($k in 'ask', 'tip', 'unsure', 'checked') { $i.$k = $null }
    $f = $facts | Where-Object {
      $i.kind -ne '店家報導' -and $i.title -match $_.match -and
      (-not $_.year -or (Get-PlanYear $i.title) -in 0, $_.year) -and
      (-not $_.before -or -not $i.date -or $i.date -lt $_.before)
    } | Select-Object -First 1
    if ($f) {
      foreach ($k in 'kind', 'amount', 'eligibility', 'need', 'tip', 'unsure', 'checked') { if ($f.$k) { $i.$k = $f.$k } }
      if ($f.ask) { $i.ask = @($f.ask) }
      # 公告若延期，以程式新讀到、較晚的日期為準
      if ($f.deadline -and (-not $i.deadline -or $i.deadline -lt $f.deadline)) { $i.deadline = $f.deadline }
      if ($f.amount -or $f.eligibility) { $i.attach = $false }
    }
    $i
  }
}