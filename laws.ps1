# 法規追蹤：每天讀官方頁面的修正日期，與前次不同就標記為「有異動」。由 update.ps1 載入。

function ConvertFrom-RocText([string]$s) {
  if ($s -match '(\d{2,4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})') { ConvertTo-IsoDate $Matches[1] $Matches[2] $Matches[3] }
}

function Read-Law($law) {
  switch ($law.from) {
    'moj' {
      $url = "https://law.moj.gov.tw/LawClass/LawAll.aspx?pcode=$($law.id)"
      $h = Get-Page $url
      $name = [regex]::Match($h, 'id="hlLawName"[^>]*>(.*?)</a>').Groups[1].Value
      $m = [regex]::Match($h, '(?s)<th>(修正日期|發布日期|公發布日|公布日期|廢止日期)：</th>\s*<td>(.*?)</td>')
      $label = $m.Groups[1].Value; $date = ConvertFrom-RocText $m.Groups[2].Value
      $org = '全國法規資料庫'; $pending = $null
    }
    'moenv' {
      $url = "https://oaout.moenv.gov.tw/law/LawContent.aspx?id=$($law.id)"
      $x = (ConvertTo-Plain (Get-Page $url)) -replace '\s+', ' '
      $name = [regex]::Match($x, '法規名稱：\s*(.+?)\s*(?:英\s*)?(?:公發布日|發布日期)：').Groups[1].Value
      $m = [regex]::Match($x, '(廢止日期|修正日期|公發布日)：\s*民國\s*(\d+ 年 \d+ 月 \d+ 日)')
      $m2 = [regex]::Match($x, '(廢止日期|修正日期)：\s*民國\s*(\d+ 年 \d+ 月 \d+ 日)'); if ($m2.Success) { $m = $m2 }
      $label = $m.Groups[1].Value; $date = ConvertFrom-RocText $m.Groups[2].Value
      $pending = ConvertFrom-RocText ([regex]::Match($x, '尚未施行[^：]*施行日期：\s*民國\s*(\d+ 年 \d+ 月 \d+ 日)').Groups[1].Value)
      $org = '環境部'
    }
    'fda' {
      $url = "https://consumer.fda.gov.tw/Law/Detail.aspx?nodeID=518&lawid=$($law.id)"
      $x = (ConvertTo-Plain (Get-Page $url)) -replace '\s+', ' '
      $m = [regex]::Match($x, '(\d{4})/(\d\d)/(\d\d) 法規性質')
      $name = $law.name; $label = '公告日期'; $org = '衛生福利部食品藥物管理署'; $pending = $null
      $date = if ($m.Success) { ConvertTo-IsoDate $m.Groups[1].Value $m.Groups[2].Value $m.Groups[3].Value }
    }
  }
  if (-not $date) { throw '找不到修正日期，頁面可能改版了' }
  if (-not $name) { $name = $law.name }
  @{ url = $url; name = [Web.HttpUtility]::HtmlDecode($name).Trim(); label = $label; date = $date; org = $org; pending = $pending }
}

function Update-Laws($prevLaws) {
  $old = @{}; foreach ($l in @($prevLaws)) { if ($l) { $old[$l.key] = $l } }
  $list = [IO.File]::ReadAllText("$root\laws.json", $utf8) | ConvertFrom-Json
  foreach ($law in $list) {
    $key = if ($law.from -eq 'manual') { "manual:$($law.name)" } else { "$($law.from):$($law.id)" }
    $p = $old[$key]
    $r = [ordered]@{ key = $key; group = $law.group; name = $law.name; note = $law.note; named = [bool]$law.named
      url = $law.url; org = $law.org; label = $null; date = $null; pending = $null; manual = ($law.from -eq 'manual'); ok = $true
      changedOn = $(if ($p) { $p.changedOn } else { $null }); previousDate = $(if ($p) { $p.previousDate } else { $null }) }
    if ($law.from -ne 'manual') {
      try {
        Start-Sleep -Milliseconds 600
        $f = Read-Law $law
        foreach ($k in 'url', 'name', 'label', 'date', 'org', 'pending') { $r[$k] = if ($f[$k]) { [string]$f[$k] } else { $null } }   # 空值要明確寫成 null，否則 JSON 會變成 {}
        if ($p -and $p.date -and $p.date -ne $f.date) { $r.changedOn = $today.ToString('yyyy-MM-dd'); $r.previousDate = $p.date }
      } catch {
        $r.ok = $false
        if ($p) { foreach ($k in 'url', 'name', 'label', 'date', 'org', 'pending') { $r[$k] = $p.$k } }
        if (-not $r.url) { $r.url = switch ($law.from) { 'moj' { "https://law.moj.gov.tw/LawClass/LawAll.aspx?pcode=$($law.id)" } 'moenv' { "https://oaout.moenv.gov.tw/law/LawContent.aspx?id=$($law.id)" } default { "https://consumer.fda.gov.tw/Law/Detail.aspx?nodeID=518&lawid=$($law.id)" } } }
        Write-Host "[失敗] 法規 $($law.name)：$($_.Exception.Message)"
      }
    }
    [pscustomobject]$r
  }
}

# 環境部與食藥署最近發布、預告的法規消息
function Read-LawNews {
  $since = $today.AddDays(-365).ToString('yyyy-MM-dd'); $seen = @{}
  $out = @()
  foreach ($pg in 1..8) {
    $h = Get-Page "https://oaout.moenv.gov.tw/law/?page=$pg"
    foreach ($m in [regex]::Matches($h, '(?s)<td>\s*(\d{3})\.(\d\d)\.(\d\d)</td>\s*<td>\s*<a [^>]*href="([^"]+)"[^>]*>(.*?)</a>')) {
      $g = $m.Groups; $t = ConvertTo-Plain $g[5].Value
      if ($t -notmatch '包裝|容器|塑膠|餐具|吸管|飲料杯|購物|資源循環|資源回收再利用法|事業廢棄物|責任業者|應回收廢棄物|再生資源') { continue }
      if ($t -match '電池|照明|化粧品|車|行動電話|電子電器|輸入輸出|農藥|樹木') { continue }
      $u = [uri]::new([uri]'https://oaout.moenv.gov.tw/law/', [Web.HttpUtility]::HtmlDecode($g[4].Value)).AbsoluteUri
      $out += [pscustomobject]@{ title = $t; url = $u; date = (ConvertTo-IsoDate $g[1].Value $g[2].Value $g[3].Value); org = '環境部'; draft = ($t -match '預告') }
    }
    Start-Sleep -Milliseconds 500
  }
  foreach ($f in 'rssLawFood.ashx', 'rssAnnouncement.ashx') {
    $h = Get-Page "https://www.fda.gov.tw/TC/$f"
    foreach ($i in @(([xml]$h).rss.channel.item)) {
      $t = ([Web.HttpUtility]::HtmlDecode([string]$i.title) -replace '\s+', ' ').Trim()
      if ($t -match '食品原料|農藥|基因改造|動物|檢驗方法|水產|肉類|乳品|藥品|醫療|徵才|罐頭|低酸性|菌株') { continue }
      if ($f -eq 'rssAnnouncement.ashx' -and $t -notmatch '食品|標示|添加物|包裝|餐飲') { continue }
      $d = [datetime]::Parse($i.pubDate).ToString('yyyy-MM-dd')
      $out += [pscustomobject]@{ title = $t; url = ([string]$i.link -replace '^http://', 'https://'); date = $d; org = '食品藥物管理署'; draft = ($t -match '預告|草案') }
    }
  }
  $out | Where-Object { $_.date -ge $since } | Sort-Object date -Descending | Where-Object { if ($seen[$_.title]) { $false } else { $seen[$_.title] = 1; $true } }
}
