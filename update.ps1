# 每日抓取：政府補助、比賽獎金、展覽。結果寫入 data.json 與 data.js（網頁讀 data.js）。
# 本檔須以 UTF-8 with BOM 儲存，Windows PowerShell 5.1 才能正確讀中文。
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
Add-Type -AssemblyName System.Web

$root  = $PSScriptRoot
$utf8  = New-Object Text.UTF8Encoding $false
$cfg   = [IO.File]::ReadAllText("$root\config.json", $utf8) | ConvertFrom-Json
$today = (Get-Date).Date
$now   = Get-Date

# ---------- 分類與相關度規則 ----------
$reFood    = '糕餅|烘焙|食品|伴手禮|麵包|蛋糕|甜點|月餅|鳳梨酥|米食|米穀粉|國產雜糧|農產加工|餐飲'
$reBiz     = '中小企業|中小型|小型企業|中小製造|服務業|觀光工廠|店家|參展|工商展覽|智慧製造|數位轉型|托育|僱用|微型企業'
$reGrant   = '補助|獎助|獎勵|貸款|補貼|SBIR|SIIR|徵案|申請須知|深度輔導'
$reContest = '比賽|競賽|大賽|評選|評鑑|徵選|選拔|獎金|徵件|大賞|甄選|甄審'
$reExpo    = '展覽|參展|展會|徵展|商展|食品展|烘焙展|博覽會|美食展|伴手禮展|設備展'
$reResult  = '入選名單|核定名單|錄取|結果|得獎|獲獎|頒獎|揭曉|圓滿|落幕|奪|摘金|榮獲|榮奪|勇奪|摘下|獲選'
$reDrop    = '徵才|職缺|天然災害|反傾銷|公示送達|聽證|公聽會|招標|停水|品種權|標售|會議紀錄|執行率|維護通知|年鑑|研討會論文|職場霸凌|職場案件|歷史區|公協會|馬拉松|旅展|上架|檔期|預告|檢驗方法'
$reAction  = '報名|徵件|徵展|徵選|徵求|招募|受理|申請|開放|即日起|截止'   # 新聞類要有「可以參加」的字眼才收
$reOther   = '醫療|照護|護理|陶瓷|農機|農民|有機|原子能|傳統市集|市集品牌|攤|商圈|志工|公寓|老人|身心障礙|文學|漁|運動產業|半導體|機械|橡塑膠|無人機|苗木|車用|能源|大南方|農村|花卉'
$reSchool  = '學生|高中|高職|科大|大學|師生|國中|技藝競賽|學術科'
$cities    = '臺北市','台北市','新北','臺中','台中','臺南','台南','高雄','基隆','新竹','苗栗','彰化','南投','雲林','嘉義','屏東','宜蘭','花蓮','臺東','台東','澎湖','金門','連江'

# 市府網站偶爾會傳到一半就停住。Invoke-WebRequest 的逾時管不到這種情況，
# 所以自己設定讀取逾時，最多試 5 次；被拒絕（4xx）就不重試。
# 整個網站都連不上時，之後同網站的網頁只試 1 次，免得拖很久。
# GitHub 主機上另有 Git 附的 curl（加密連線方式不同），連線被切斷時改用它試一次。
$big5 = [Text.Encoding]::GetEncoding(950)
$deadHosts = @{}; $altHosts = @{}; $altCurl = "$env:ProgramFiles\Git\mingw64\bin\curl.exe"
function Get-PageAlt([string]$url) {
  if (-not (Test-Path $altCurl)) { return $null }
  $tmp = [IO.Path]::GetTempFileName()
  try {
    $env:CURL_SSL_BACKEND = 'openssl'
    & $altCurl -s -f -L --compressed --max-time 30 -A 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' -o $tmp ([uri]$url).AbsoluteUri
    if ($LASTEXITCODE -eq 0 -and (Get-Item $tmp).Length) { return $utf8.GetString([IO.File]::ReadAllBytes($tmp)).TrimStart([char]0xFEFF) }
  } finally { Remove-Item $tmp -Force }
  $null
}
function Get-Page([string]$url, [Text.Encoding]$enc = $utf8) {
  $site = ([uri]$url).Host
  if ($altHosts[$site]) { $alt = Get-PageAlt $url; if ($alt) { return $alt } }
  $max = if ($deadHosts[$site]) { 1 } else { 5 }
  for ($try = 1; ; $try++) {
    $resp = $null
    try {
      $req = [Net.HttpWebRequest]::Create($url)
      $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
      $req.Accept = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8'
      $req.AutomaticDecompression = 'GZip, Deflate'
      $req.CookieContainer = New-Object Net.CookieContainer
      $req.Timeout = 20000; $req.ReadWriteTimeout = 15000
      $resp = $req.GetResponse()
      $ms = New-Object IO.MemoryStream
      $resp.GetResponseStream().CopyTo($ms)
      $deadHosts.Remove($site)
      return $enc.GetString($ms.ToArray()).TrimStart([char]0xFEFF)
    } catch {
      $inner = $_.Exception; while ($inner.InnerException) { $inner = $inner.InnerException }
      $code = 0
      if ($_.Exception.InnerException -is [Net.WebException] -and $_.Exception.InnerException.Response) { $code = [int]$_.Exception.InnerException.Response.StatusCode }
      if ($req) { $req.Abort() }
      if ($code -ge 400 -and $code -lt 500) { throw $inner.Message }
      if ($try -ge $max) {
        if (-not $deadHosts[$site]) {
          $alt = Get-PageAlt $url
          if ($alt) { $altHosts[$site] = 1; Write-Host "[改用備用連線] $site"; return $alt }
        }
        $deadHosts[$site] = 1
        throw $inner.Message
      }
      Start-Sleep (2 * $try)
    } finally { if ($resp) { $resp.Close() } }
  }
}
function ConvertTo-Plain([string]$html) {
  $t = [regex]::Replace($html, '(?s)<!--.*?-->', ' ')
  $t = [regex]::Replace($t, '(?is)<(script|style|noscript).*?</\1>', ' ')
  $t = [regex]::Replace($t, '(?i)<br\s*/?>|</(p|li|tr|div|h\d)>', "`n")
  $t = [regex]::Replace($t, '<[^>]+>', ' ')
  $t = [Web.HttpUtility]::HtmlDecode($t)
  $t = [regex]::Replace($t, '[ \t　  ﻿]+', ' ')
  ([regex]::Replace($t, '\s*\n\s*', "`n")).Trim()
}

# 民國或西元年都轉成 yyyy-MM-dd；無效日期回傳 $null
function ConvertTo-IsoDate([string]$y, [string]$m, [string]$d) {
  try {
    $yy = [int]$y; if ($yy -lt 1000) { $yy += 1911 }
    if ($yy -lt 2000 -or $yy -gt 2100) { return $null }
    (New-Object DateTime $yy, ([int]$m), ([int]$d)).ToString('yyyy-MM-dd')
  } catch { $null }
}

# 從公告內文找申請／報名截止日
function Find-Deadline([string]$text, [string]$posted) {
  if (-not $text) { return $null }
  $re = '(?:(\d{2,4})\s*[年/.\-]\s*)?(\d{1,2})\s*[月/.\-]\s*(\d{1,2})\s*日?'
  $found = @()
  $baseYear = if ($posted) { [int]$posted.Substring(0, 4) } else { $today.Year }
  $prevYear = $null
  foreach ($m in [regex]::Matches($text, $re)) {
    $y = $m.Groups[1].Value
    if ($y) { $prevYear = $y } elseif ($m.Value -notmatch '月') { continue }
    $yearUsed = if ($y) { $y } elseif ($prevYear) { $prevYear } else { "$baseYear" }
    $iso = ConvertTo-IsoDate $yearUsed $m.Groups[2].Value $m.Groups[3].Value
    if (-not $iso) { continue }
    $s = [Math]::Max(0, $m.Index - 45)
    $before = $text.Substring($s, $m.Index - $s)
    $cut = $before.LastIndexOfAny([char[]]"。；`n"); if ($cut -ge 0) { $before = $before.Substring($cut + 1) }
    $e = $m.Index + $m.Length
    $after = $text.Substring($e, [Math]::Min(22, $text.Length - $e))
    $cut = $after.IndexOfAny([char[]]"。；，,`n"); if ($cut -ge 0) { $after = $after.Substring(0, $cut) }
    $about = ($before + $after) -match '受理|申請|報名|收件|徵件|徵案|截止|即日起|公告日起|開放|投件|送件'
    $isEnd = ($before -match '(至|到|迄|~|～|－|–|—|截止日?期?[:：]?|於)\s*(民國)?\s*$') -or ($after -match '^\s*(\([^)]*\)|（[^）]*）)?[^前止]{0,12}(止|前|截止)')
    if ($after -match '^\s*(\([^)]*\)|（[^）]*）)?\s*(起|至|到|~|～|－|–|—)') { continue }   # 這是區間的開始日
    $notApply = $before -match '辦理時間|執行期[間限]|計畫期[間程]|活動(時間|日期)|展出|暫停|施工'
    if ($about -and $isEnd -and -not $notApply) { $found += $iso }
  }
  if ($found.Count) { $found[0] } else { $null }
}

function Find-Amount([string]$text) {
  $num = '((?:[\d,.]+\s*(?:億|萬|千)\s*元?)|(?:[一二三四五六七八九十百]+\s*(?:億|萬)\s*元))'
  $m = [regex]::Match($text, "總獎金[^。；\n\d]{0,14}$num")
  if ($m.Success) { return '總獎金 ' + ($m.Groups[1].Value -replace '\s+', '') }
  $m = [regex]::Match($text, "(?:最高|上限)[^。；\n\d]{0,20}$num")
  if (-not $m.Success) { $m = [regex]::Match($text, "$num\s*(?:為)?(?:上限|為限)") }
  if ($m.Success) { return '最高 ' + ($m.Groups[1].Value -replace '\s+', '') }
  $null
}

function Find-Eligibility([string]$text) {
  $m = [regex]::Match($text, '(?:補助對象|申請資格|申請對象|參賽資格|報名資格|參加資格|適用對象|獎勵對象)\s*[:：]\s*([^\n]{6,160})(?:\n([^\n]{6,160}))?')
  if (-not $m.Success) { return $null }
  $v = $m.Groups[1].Value.Trim()
  if ($v -match '(下列|如下|條件|以下)[^。]{0,8}$') { $v = $m.Groups[2].Value.Trim() }
  if ($v) { $v -replace '^\s*[\(（][一1][\)）]\s*', '' } else { $null }
}
# 附件是長篇文件：去掉目錄，把被換行切斷的句子接回來，再找資格那一段
function Join-DocLines([string]$text) {
  $lines = $text -split "`n" | Where-Object { $_ -notmatch '\.{4,}|…{2,}' -and $_ -notmatch '^\s*\d{0,3}\s*$' }
  [regex]::Replace(($lines -join "`n"), '\s*\n\s*(?![（(]?[一二三四五六七八九十\d]+[）)、.．]|[壹貳參肆伍陸柒捌玖拾]+、|➢|●|※)', '')
}
function Find-DocEligibility([string]$doc) {
  $m = [regex]::Match($doc, '(?:申請資格|參選資格|參賽資格|報名資格|補助對象|申請對象)\s*[:：]?\s*\n\s*([^\n]{10,200})')
  if (-not $m.Success) { return $null }
  $v = ($m.Groups[1].Value -replace '^\s*[（(]?[一1][）)、.．]\s*', '').Trim()
  if ($v.Length -gt 110) { $v = $v.Substring(0, 110) + '…' }
  $v
}
# 從資格文字挑出能和店家條件比對的項目；挑不出來就不判斷
function Find-Need([string]$who, $src) {
  $need = [ordered]@{}; if (-not $who) { return $need }
  if ($src.local -and $who -match '(登記|所在地|設籍)[^。；\n]{0,14}(本市|桃園市)') { $need.city = $cfg.homeCity + '市' }
  if ($who -match '(?<!\d)(\d{2})\s*歲?(?:以上)?\s*(?:至|到|~|～|-|－)\s*(\d{2})\s*歲') { $need.age = @([int]$Matches[1], [int]$Matches[2]) }
  if ($who -match '(設立|成立|登記)[^。；\n]{0,10}(未滿|未逾|不超過)\s*(\d{1,2})\s*年') { $need.maxYears = [int]$Matches[3] }
  if ($who -match '中小企業認定標準|中小企業') { $need.sme = $true }
  if ($who -match '實體(店面|門市)') { $need.store = $true }
  $need
}
function New-Item2($src, $title, $url, $date, $text) {
  [pscustomobject]@{ title = ([Web.HttpUtility]::HtmlDecode($title) -replace '\s+', ' ').Trim(); url = $url; date = $date; text = $text; src = $src }
}

# ---------- 各類來源的讀法 ----------
function Read-Source($src) {
  if ($src.type -eq 'gnews') {
    $u = 'https://news.google.com/rss/search?q=' + [uri]::EscapeDataString($src.query) + '&hl=zh-TW&gl=TW&ceid=TW:zh-Hant'
    try { $raw = Get-Page $u } catch { Start-Sleep 30; $raw = Get-Page $u }
    foreach ($i in @(([xml]$raw).rss.channel.item)) {
      if (-not $i) { continue }
      $pub = [string]$i.source.'#text'
      $t = [string]$i.title
      if ($pub -and $t.EndsWith(" - $pub")) { $t = $t.Substring(0, $t.Length - $pub.Length - 3) }
      $t = $t -replace '^【創業資金來源[^】]*】', '' -replace '^找補助 - 中小企業減碳服務站\s*', '' -replace '\s*-\s*業務消息$', ''
      $o = New-Item2 $src $t ([string]$i.link) ([datetime]::Parse($i.pubDate).ToString('yyyy-MM-dd')) ''
      $o | Add-Member publisher $pub
      $o | Add-Member official ([string]$i.source.url -match '\.gov\.tw')
      $o
    }
    Start-Sleep 5
    return
  }
  $raw = if ($src.type -eq 'roc') { Get-Page $src.url $big5 } else { Get-Page $src.url }
  $base = [uri]$src.url
  switch ($src.type) {
    'rss' {
      foreach ($m in [regex]::Matches($raw, '(?s)<item[ >].*?</item>')) {
        $get = { param($n) $v = [regex]::Match($m.Value, "(?s)<$n>(.*?)</$n>").Groups[1].Value; if ($v -match '(?s)^\s*<!\[CDATA\[(.*)\]\]>\s*$') { $Matches[1] } else { [Web.HttpUtility]::HtmlDecode($v) } }
        $link = (& $get 'link').Trim(); if ($link -notmatch '^https?://') { $link = "https://$link" }
        $date = $null
        $pd = (& $get 'pubDate')
        if ($pd -match '(\d{1,2}) ([A-Z][a-z]{2}) (\d{4})') { $date = [datetime]::ParseExact("$($Matches[1].PadLeft(2,'0')) $($Matches[2]) $($Matches[3])", 'dd MMM yyyy', [Globalization.CultureInfo]::InvariantCulture).ToString('yyyy-MM-dd') }
        New-Item2 $src (& $get 'title') $link $date (ConvertTo-Plain (& $get 'description'))
      }
    }
    'tycg' {
      foreach ($m in [regex]::Matches($raw, '(?s)<span>(\d{3})-(\d\d)-(\d\d)</span></td><td[^>]*data-title="(?:主題|標題)"[^>]*><span><a href="([^"]+)"[^>]*>(.*?)</a>')) {
        $g = $m.Groups
        New-Item2 $src (ConvertTo-Plain $g[5].Value) ([uri]::new($base, [Web.HttpUtility]::HtmlDecode($g[4].Value)).AbsoluteUri) (ConvertTo-IsoDate $g[1].Value $g[2].Value $g[3].Value) $null
      }
    }
    'sbir' {
      foreach ($m in [regex]::Matches($raw, '(?s)data-title="發佈日期">\s*(\d{4}-\d\d-\d\d)\s*</td>.*?<a href="([^"]+)"[^>]*>(.*?)</a>')) {
        $g = $m.Groups
        $path = ([Web.HttpUtility]::HtmlDecode($g[2].Value) -replace '&page=\d+', '')
        New-Item2 $src (ConvertTo-Plain $g[3].Value) ([uri]::new($base, $path).AbsoluteUri) $g[1].Value $null
      }
    }
    'afa' {
      foreach ($m in [regex]::Matches($raw, '(?s)<a class="agricultural-news" href="([^"]+)" title="([^"]+)".*?<span>(\d{3})-(\d\d)-(\d\d)')) {
        $g = $m.Groups
        New-Item2 $src $g[2].Value ([Web.HttpUtility]::HtmlDecode($g[1].Value)) (ConvertTo-IsoDate $g[3].Value $g[4].Value $g[5].Value) $null
      }
    }
    'guild' {
      foreach ($m in [regex]::Matches($raw, '(?s)<span[^>]*>(\d{4})-(\d\d)-(\d\d)</span>\s*<p[^>]*><a href="(bulletin_detail[^"]+)">(.*?)</a>')) {
        $g = $m.Groups
        New-Item2 $src ((ConvertTo-Plain $g[5].Value) -replace '^轉發\s*[:：]\s*', '') ([uri]::new($base, $g[4].Value).AbsoluteUri) "$($g[1].Value)-$($g[2].Value)-$($g[3].Value)" $null
      }
    }
    'roc' {
      # 糕餅公會全聯會：沒有公告日期，頁面是 Big5 編碼
      foreach ($m in ([regex]::Matches($raw, "(?s)<a href='\?Ipg=32&showPg=(\d+)[^']*'[^>]*>(.*?)</a>") | Select-Object -First 30)) {
        New-Item2 $src ((ConvertTo-Plain $m.Groups[2].Value) -replace '^【轉知】\s*', '' -replace '\s*[(（][^()（）]*(公會|協會|總會|學會|研究所|商業會|事務所|局|署|部)[)）]\s*$', '') "$($src.url)&showPg=$($m.Groups[1].Value)" $null $null
      }
    }
    'tibs' {
      $seen = @{}
      $clean = [regex]::Replace($raw, '(?s)<!--.*?-->', ' ')
      foreach ($m in [regex]::Matches($clean, '(?s)<a [^>]*href="(event\w+\.asp)"[^>]*>(.*?)</a>')) {
        $t = ConvertTo-Plain $m.Groups[2].Value
        if ($t -notmatch '賽|獎' -or $seen[$m.Groups[1].Value]) { continue }
        $seen[$m.Groups[1].Value] = 1
        New-Item2 $src $t ([uri]::new($base, $m.Groups[1].Value).AbsoluteUri) $null $null
      }
    }
  }
}

function Get-Kind($title, $srcKind) {
  if ($srcKind) { return $srcKind }
  if ($title -match $reGrant)   { return '補助' }
  if ($title -match '計畫' -and $title -match '徵件|徵選' -and $title -notmatch '賽|評選|評鑑|大賞|獎金') { return '補助' }
  if ($title -match $reContest) { return '比賽' }
  if ($title -match $reExpo)    { return '展覽' }
  $null
}

function Get-Relevance($it, $kind) {
  $t = $it.title; $body = [string]$it.text
  $score = 0; $why = @()
  if ($t -match $reFood)        { $score += 4; $why += '食品烘焙' }
  elseif ($body -match '糕餅|烘焙|伴手禮|食品業|食品製造') { $score += 2; $why += '內文提到食品烘焙' }
  if ($t -match $cfg.homeCity -or $it.src.local)  { $score += 3; $why += $cfg.homeCity }
  if ($t -match $reBiz)         { $score += 2; $why += '中小企業／店家' }
  elseif ($body -match '中小企業|商業服務業|服務業') { $score += 1; $why += '中小企業可看' }
  if ($t -match 'SBIR|SIIR')    { $score += 2 }
  if ($it.src.guild)            { $score += 2; $why += '糕餅公會公告' }
  if ($t -match $reOther)       { $score -= 4 }
  if ($t -match '說明會|工作坊|課程|座談') { $score -= 1 }
  if ($t -notmatch $cfg.homeCity -and -not $it.src.local) {
    foreach ($c in $cities) { if ($t.Contains($c) -and $t -notmatch '國際') { $score -= 4; break } }
  }
  [pscustomobject]@{ score = $score; why = @($why | Select-Object -Unique) }
}

. "$PSScriptRoot\laws.ps1"
. "$PSScriptRoot\attach.ps1"
. "$PSScriptRoot\refine.ps1"

# ---------- 讀上次結果 ----------
$old = @{}; $firstRun = $true; $oldStatus = @{}
if (Test-Path "$root\data.json") {
  $prev = [IO.File]::ReadAllText("$root\data.json", $utf8) | ConvertFrom-Json
  foreach ($i in $prev.items) { $old[$i.url] = $i }
  foreach ($s in $prev.sources) { $oldStatus[$s.id] = $s }
  $firstRun = $false
}

$items = [ordered]@{}; $titles = @{}; $status = @(); $fetches = 0
foreach ($src in $cfg.sources) {
  $st = [ordered]@{ id = $src.id; name = $src.name; ok = $true; read = 0; kept = 0; error = $null; lastOk = $now.ToString('s') }
  try {
    $list = @(Read-Source $src)
    $st.read = $list.Count
    if ($list.Count -eq 0 -and $src.type -ne 'gnews') { throw '頁面可讀取，但找不到任何公告，網站可能改版了' }
    foreach ($it in $list) {
      if ($it.title.Length -lt 8 -or $it.url -notmatch '^https?://') { continue }
      $kind = Get-Kind $it.title $src.kind
      if (-not $kind -or $it.title -match $reDrop) { continue }
      $isShop = $kind -eq '店家報導'
      if ($isShop -and ([datetime]$it.date).AddYears(2) -lt $today) { continue }
      if (-not $isShop) {
        if ($it.title -match $reSchool) { continue }
        if ($it.title -match '說明會|工作坊|座談') {
          # 標題列出的場次都過了就不收
          $days = @([regex]::Matches($it.title, '(?<![\d/])(\d{1,2})/(\d{1,2})(?![\d/])') | ForEach-Object { ConvertTo-IsoDate "$(([datetime]$it.date).Year)" $_.Groups[1].Value $_.Groups[2].Value })
          if ($days.Count -and -not @($days | Where-Object { $_ -ge $today.ToString('yyyy-MM-dd') }).Count) { continue }
        }
        if ($src.type -eq 'gnews' -and -not $it.official -and $it.title -notmatch $reAction) { continue }
        if ($it.date -and ([datetime]$it.date).AddDays($cfg.keepDaysWithoutDeadline) -lt $today -and -not (Find-Deadline ($it.title + "`n" + $it.text) $it.date)) { continue }
        if ($it.title -match $reResult) { continue }
      }
      $key = ($it.title -replace '[\s\p{P}\p{S}]', '')
      if ($titles[$key]) { continue }

      $prevItem = $old[$it.url]
      $deadline = $null; $amount = $null; $who = $null; $html = $null; $attach = $null; $need = $null
      if ($null -eq $it.text) {
        # 需要開公告內頁才知道截止日；之前讀過就沿用
        if ($prevItem -and $prevItem.detailRead -and $null -ne $prevItem.attach) {
          $deadline = $prevItem.deadline; $amount = $prevItem.amount; $who = $prevItem.eligibility
          $it.text = [string]$prevItem.summary; $detail = $true
        } elseif ((Get-Relevance $it $kind).score -ge 1 -and $fetches -lt $cfg.detailFetchLimit) {
          $fetches++; $detail = $false
          try {
            Start-Sleep -Milliseconds 700
            $h = if ($src.type -eq 'roc') { Get-Page $it.url $big5 } else { Get-Page $it.url }
            $html = $h
            $ix = $h.IndexOf('class="essay"'); if ($ix -gt 0) { $h = '<div ' + $h.Substring($ix) }
            $p = ConvertTo-Plain $h
            # 公會網頁的內文夾在選單後面
            if ($src.type -eq 'roc') { $ix = $p.IndexOf('ALL :'); if ($ix -ge 0) { $p = [regex]::Replace($p.Substring($ix), '^ALL : \d+\s*(\d+\s+)*', '') -replace '(?s)\s*住址：330045.*$', '' } }
            if ($src.type -eq 'guild') { $p = ($p -replace '(文字介紹)+.*', ''); $ix = $p.LastIndexOf($it.title); if ($ix -ge 0) { $p = $p.Substring($ix) } }
            $it.text = $p; $detail = $true
          } catch { $it.text = '' }
        } else { $it.text = ''; $detail = $false }
      } else { $detail = $true }
      if (-not ($prevItem -and $prevItem.detailRead -and $deadline)) {
        if (-not $deadline) { $deadline = Find-Deadline ($it.title + "`n" + $it.text) $it.date }
        if (-not $amount)   { $amount = Find-Amount ($it.title + "`n" + $it.text) }
        if (-not $who)      { $who = Find-Eligibility $it.text }
      }
      $rel = Get-Relevance $it $kind
      if (-not $isShop -and $rel.score -lt 2) { continue }
      # 公會轉知的公告沒有日期，找不到截止日就無法判斷是否過期，不收
      if ($src.type -eq 'roc' -and -not $deadline) { continue }
      # 網頁沒寫清楚的，再讀附件補上（只讀政府網站的簡章、須知、要點）
      if ($prevItem -and $null -ne $prevItem.attach) {
        $attach = [bool]$prevItem.attach; $need = $prevItem.need
        if (-not $deadline) { $deadline = $prevItem.deadline }; if (-not $amount) { $amount = $prevItem.amount }; if (-not $who) { $who = $prevItem.eligibility }
      } elseif ($kind -in '補助', '比賽' -and $src.type -ne 'gnews' -and ([uri]$it.url).Host -match '\.gov\.tw$') {
        $attach = $false
        if ((-not $deadline -or -not $amount -or -not $who) -and -not ($deadline -and [datetime]$deadline -lt $today) -and ($html -or $fetches -lt $cfg.detailFetchLimit)) {
          try {
            if (-not $html) { $fetches++; $html = Get-Page $it.url }
            $doc = Join-DocLines (Read-Attachments $html $it.url)
            if ($doc) {
              if (-not $deadline) { $deadline = Find-Deadline $doc $it.date; if ($deadline) { $attach = $true } }
              if (-not $amount)   { $amount = Find-Amount $doc; if ($amount) { $attach = $true } }
              if (-not $who)      { $who = Find-DocEligibility $doc; if ($who) { $attach = $true } }
            }
          } catch { Write-Host "[附件略過] $($it.title)：$($_.Exception.Message)"; $attach = $null }
        }
      } else { $attach = $false }
      if ($null -eq $need) { $need = Find-Need $who $src }
      # 補助對象只限商圈組織等，店家不能自己申請
      if ($who -match '商圈組織|學校|農民團體|公所|公協會為限') { $rel.score = [Math]::Min($rel.score, 2) }

      $sum = if ($src.type -in 'sbir', 'tibs', 'guild') { '' } else { [string]$it.text -replace '\s+', ' ' }
      if ($sum.Length -gt 180) { $sum = $sum.Substring(0, 180) + '…' }
      $titles[$key] = 1
      $items[$it.url] = [ordered]@{
        title = $it.title; url = $it.url; kind = $kind
        source = $(if ($it.publisher) { $it.publisher } else { $src.name }); sourceId = $src.id
        official = $(if ($src.type -eq 'gnews') { [bool]$it.official } else { $src.type -notin 'tibs', 'guild', 'roc' })
        viaNews = ($src.type -eq 'gnews')
        date = $it.date; deadline = $deadline; start = $null; end = $null
        amount = $amount; eligibility = $who; summary = $sum
        score = $rel.score; why = $rel.why; detailRead = $detail; attach = $attach; need = $need
        firstSeen = $(if ($prevItem) { $prevItem.firstSeen } else { $today.ToString('yyyy-MM-dd') })
        baseline = $(if ($prevItem) { [bool]$prevItem.baseline } else { $firstRun })
      }
      $st.kept++
    }
  } catch {
    $st.ok = $false; $st.error = $_.Exception.Message
    $st.lastOk = if ($oldStatus[$src.id]) { $oldStatus[$src.id].lastOk } else { $null }
  }
  $status += [pscustomobject]$st
  Write-Output ("{0} {1}：讀到 {2} 則，留下 {3} 則 {4}" -f $(if ($st.ok) { '[OK]' } else { '[失敗]' }), $src.name, $st.read, $st.kept, $st.error)
}

# 固定追蹤的展覽
foreach ($p in $cfg.pinned) {
  if ([datetime]$p.end -lt $today) { continue }
  $items["$($p.url)#pinned"] = [ordered]@{
    title = $p.title; url = $p.url; kind = '展覽'; source = $p.source; sourceId = 'pinned'; official = $false; viaNews = $false
    date = $null; deadline = $null; start = $p.start; end = $p.end; amount = $null; eligibility = $null; summary = ''
    score = 6; why = @('食品烘焙'); detailRead = $true; firstSeen = $today.ToString('yyyy-MM-dd'); baseline = $true
  }
}

# 已從列表頁掉出去、但還沒截止的舊公告要保留
foreach ($u in $old.Keys) {
  $o = $old[$u]
  if ($items.Contains($u) -or $o.sourceId -eq 'pinned') { continue }
  if ($titles[($o.title -replace '[\s\p{P}\p{S}]', '')]) { continue }
  $ref = if ($o.deadline) { [datetime]$o.deadline } elseif ($o.date) { ([datetime]$o.date).AddDays($cfg.keepDaysWithoutDeadline) } else { ([datetime]$o.firstSeen).AddDays($cfg.keepDaysWithoutDeadline) }
  if ($ref.AddDays(14) -ge $today) { $items[$u] = $o }
}

# 合併同一計畫的多則公告，並套用人工核對過的資料
$final = @(Merge-Related @($items.Values))
$final = @(Add-Facts $final | Where-Object { -not $_.deadline -or [datetime]$_.deadline -ge $today.AddDays(-180) })   # 截止超過半年的舊案不列

$prevLaws = if ($firstRun) { @() } else { $prev.laws }
$laws = @(Update-Laws $prevLaws)
try { $lawNews = @(Read-LawNews) } catch { Write-Output "[失敗] 法規消息：$($_.Exception.Message)"; $lawNews = if ($firstRun) { @() } else { @($prev.lawNews) } }
Write-Output ("法規：{0} 條，{1} 條讀取成功；法規消息 {2} 則" -f $laws.Count, @($laws | Where-Object ok).Count, $lawNews.Count)

$okCount = @($status | Where-Object { $_.ok }).Count
if ($okCount -eq 0) { Write-Output '所有來源都失敗（可能沒有網路），保留上次的資料。'; exit 1 }

$data = [ordered]@{ shop = $cfg.shop; updated = $now.ToString('s'); items = $final; sources = $status; laws = $laws; lawNews = $lawNews
  contests = @(Read-List 'contests.json'); checks = @(Read-List 'checks.json') }
$json = $data | ConvertTo-Json -Depth 6
[IO.File]::WriteAllText("$root\data.json", $json, $utf8)
[IO.File]::WriteAllText("$root\data.js", "window.RADAR_DATA = $json;", $utf8)
Write-Output "完成：共 $($final.Count) 則，$okCount/$($status.Count) 個來源成功。"
