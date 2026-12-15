# 讀公告附件（PDF、Word、ODT）的文字，用來補截止日、金額與對象。由 update.ps1 載入。
# 只取文字，不執行附件內容；掃描成圖片的 PDF 讀不到字，會回傳空字串。
Add-Type -AssemblyName System.IO.Compression
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.IO; using System.IO.Compression;
using System.Text; using System.Text.RegularExpressions;
public static class PdfText {
  static readonly Encoding L = Encoding.GetEncoding(28591);
  static byte[] Inflate(byte[] b) {
    try { using (var ms = new MemoryStream(b, 2, b.Length - 2)) using (var z = new DeflateStream(ms, CompressionMode.Decompress)) using (var o = new MemoryStream()) {
      var buf = new byte[8192]; int n; try { while ((n = z.Read(buf, 0, buf.Length)) > 0) { o.Write(buf, 0, n); if (o.Length > 20000000) break; } } catch (InvalidDataException) {}
      return o.ToArray(); } } catch { return new byte[0]; }
  }
  class Font { public Dictionary<int, string> Map = new Dictionary<int, string>(); public bool Two; }
  static string Hex(string h) { var s = new StringBuilder(); for (int i = 0; i + 4 <= h.Length; i += 4) s.Append((char)Convert.ToInt32(h.Substring(i, 4), 16)); return s.ToString(); }
  static void ReadMap(string c, Font f) {
    foreach (Match b in Regex.Matches(c, @"beginbfchar(.*?)endbfchar", RegexOptions.Singleline))
      foreach (Match m in Regex.Matches(b.Groups[1].Value, @"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>")) f.Map[Convert.ToInt32(m.Groups[1].Value, 16)] = Hex(m.Groups[2].Value);
    foreach (Match b in Regex.Matches(c, @"beginbfrange(.*?)endbfrange", RegexOptions.Singleline))
      foreach (Match m in Regex.Matches(b.Groups[1].Value, @"<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>\s*(?:<([0-9A-Fa-f]+)>|\[([^\]]*)\])")) {
        int a = Convert.ToInt32(m.Groups[1].Value, 16), z = Convert.ToInt32(m.Groups[2].Value, 16); if (z - a > 65535) continue;
        if (m.Groups[3].Success) { string s = Hex(m.Groups[3].Value); if (s.Length == 0) continue; for (int i = a; i <= z; i++) f.Map[i] = s.Substring(0, s.Length - 1) + (char)(s[s.Length - 1] + i - a); }
        else { int i = a; foreach (Match q in Regex.Matches(m.Groups[4].Value, @"<([0-9A-Fa-f]+)>")) f.Map[i++] = Hex(q.Groups[1].Value); }
      }
  }
  static string Show(string raw, Font f) {
    var s = new StringBuilder(); if (f == null) return "";
    int step = f.Two ? 2 : 1;
    for (int i = 0; i + step <= raw.Length; i += step) { int c = f.Two ? (raw[i] << 8) + raw[i + 1] : raw[i]; string u; if (f.Map.TryGetValue(c, out u)) s.Append(u); else if (!f.Two && c >= 32 && c < 127) s.Append((char)c); }
    return s.ToString();
  }
  static string Lit(string t) {
    var s = new StringBuilder();
    for (int i = 0; i < t.Length; i++) { char c = t[i]; if (c != '\\') { s.Append(c); continue; } if (++i >= t.Length) break; c = t[i];
      if (c >= '0' && c <= '7') { int v = 0, n = 0; while (n < 3 && i < t.Length && t[i] >= '0' && t[i] <= '7') { v = v * 8 + t[i] - '0'; i++; n++; } i--; s.Append((char)(v & 255)); }
      else if (c == 'n') s.Append('\n'); else if (c == 'r') s.Append('\r'); else if (c == 't') s.Append('\t'); else if (c == 'b') s.Append('\b'); else if (c == 'f') s.Append('\f'); else if (c != '\n' && c != '\r') s.Append(c); }
    return s.ToString();
  }
  public static string Read(byte[] data, int maxPages) {
    string all = L.GetString(data); if (!all.StartsWith("%PDF") || all.Contains("/Encrypt")) return "";
    var obj = new Dictionary<int, string>(); var stm = new Dictionary<int, byte[]>();
    foreach (Match m in Regex.Matches(all, @"(?<!\d)(\d+)\s+\d+\s+obj\b")) {
      int id = int.Parse(m.Groups[1].Value), p = m.Index + m.Length, e = all.IndexOf("endobj", p, StringComparison.Ordinal); if (e < 0) e = all.Length;
      int s = all.IndexOf("stream", p, StringComparison.Ordinal);
      if (s < 0 || s > e) { obj[id] = all.Substring(p, e - p); continue; }
      string dict = all.Substring(p, s - p); obj[id] = dict; int q = s + 6; if (q < all.Length && all[q] == '\r') q++; if (q < all.Length && all[q] == '\n') q++;
      int len = -1; var lm = Regex.Match(dict, @"/Length\s+(\d+)(?!\s+\d+\s+R)"); if (lm.Success) len = int.Parse(lm.Groups[1].Value);
      if (len < 0 || q + len > data.Length) { int x = all.IndexOf("endstream", q, StringComparison.Ordinal); if (x < 0) continue; len = x - q; }
      if (dict.Contains("/Subtype/Image") || dict.Contains("/Subtype /Image") || len < 3) continue;
      var b = new byte[len]; Buffer.BlockCopy(data, q, b, 0, len); stm[id] = dict.Contains("FlateDecode") ? Inflate(b) : b;
    }
    foreach (var id in new List<int>(stm.Keys)) { string d = obj[id]; if (!Regex.IsMatch(d, @"/Type\s*/ObjStm")) continue;
      string t = L.GetString(stm[id]); var f = Regex.Match(d, @"/First\s+(\d+)"); var n = Regex.Match(d, @"/N\s+(\d+)"); if (!f.Success || !n.Success) continue;
      int first = int.Parse(f.Groups[1].Value); if (first > t.Length) continue; var h = Regex.Matches(t.Substring(0, first), @"\d+"); int cnt = Math.Min(int.Parse(n.Groups[1].Value), h.Count / 2);
      for (int i = 0; i < cnt; i++) { int a = first + int.Parse(h[2 * i + 1].Value), z = i + 1 < cnt ? first + int.Parse(h[2 * i + 3].Value) : t.Length; if (a < z && z <= t.Length) obj[int.Parse(h[2 * i].Value)] = t.Substring(a, z - a); } }
    var fonts = new Dictionary<int, Font>();
    Func<int, Font> font = id => { Font f; if (fonts.TryGetValue(id, out f)) return f; f = new Font(); fonts[id] = f; string d; if (!obj.TryGetValue(id, out d)) return f;
      f.Two = Regex.IsMatch(d, @"/Subtype\s*/Type0"); var u = Regex.Match(d, @"/ToUnicode\s+(\d+)"); byte[] b; if (u.Success && stm.TryGetValue(int.Parse(u.Groups[1].Value), out b)) ReadMap(L.GetString(b), f); return f; };
    var order = new List<int>(); var seen = new HashSet<int>(); Action<int> walk = null;
    walk = id => { string d; if (!seen.Add(id) || !obj.TryGetValue(id, out d)) return; var k = Regex.Match(d, @"/Kids\s*\[([^\]]*)\]"); if (k.Success) { foreach (Match r in Regex.Matches(k.Groups[1].Value, @"(\d+)\s+\d+\s+R")) walk(int.Parse(r.Groups[1].Value)); } else if (Regex.IsMatch(d, @"/Type\s*/Page\b")) order.Add(id); };
    foreach (var kv in new List<KeyValuePair<int, string>>(obj)) if (Regex.IsMatch(kv.Value, @"/Type\s*/Pages\b") && !kv.Value.Contains("/Parent")) walk(kv.Key);
    var o = new StringBuilder(); int pages = 0;
    foreach (int pg in order) { if (++pages > maxPages) break; string d = obj[pg], res = d;
      for (int hop = 0; hop < 6 && !res.Contains("/Resources"); hop++) { var pr = Regex.Match(res, @"/Parent\s+(\d+)"); if (!pr.Success || !obj.TryGetValue(int.Parse(pr.Groups[1].Value), out res)) { res = ""; break; } }
      var rr = Regex.Match(res, @"/Resources\s+(\d+)\s+\d+\s+R"); if (rr.Success) obj.TryGetValue(int.Parse(rr.Groups[1].Value), out res); if (res == null) res = "";
      string fd = ""; var fr = Regex.Match(res, @"/Font\s+(\d+)\s+\d+\s+R"); if (fr.Success) obj.TryGetValue(int.Parse(fr.Groups[1].Value), out fd); else { var fi = Regex.Match(res, @"/Font\s*<<(.*?)>>", RegexOptions.Singleline); if (fi.Success) fd = fi.Groups[1].Value; }
      var names = new Dictionary<string, int>(); foreach (Match m in Regex.Matches(fd ?? "", @"/([^\s/<>\[\]()]+)\s+(\d+)\s+\d+\s+R")) names[m.Groups[1].Value] = int.Parse(m.Groups[2].Value);
      var cs = new StringBuilder(); var cm = Regex.Match(d, @"/Contents\s*(?:\[([^\]]*)\]|(\d+\s+\d+\s+R))"); string refs = cm.Groups[1].Value + cm.Groups[2].Value;
      foreach (Match r in Regex.Matches(refs, @"(\d+)\s+\d+\s+R")) { byte[] b; if (stm.TryGetValue(int.Parse(r.Groups[1].Value), out b)) cs.Append(L.GetString(b)).Append('\n'); }
      Font cur = null; double ty = 0, last = double.NaN; var args = new List<string>(); var pend = new StringBuilder();
      foreach (Match t in Regex.Matches(cs.ToString(), @"\((?:\\.|[^\\()]|\((?:\\.|[^\\()])*\))*\)|<[0-9A-Fa-f\s]*>|\[|\]|/[^\s/<>\[\]()]+|[-+]?\d*\.?\d+|[A-Za-z'""][A-Za-z0-9*]*", RegexOptions.Singleline)) {
        string v = t.Value; char c = v[0];
        if (c == '(' || c == '<') { string raw; if (c == '(') raw = Lit(v.Substring(1, v.Length - 2)); else { string hx = Regex.Replace(v, @"[<>\s]", ""); if (hx.Length % 2 == 1) hx += "0"; var sb = new StringBuilder(); for (int i = 0; i < hx.Length; i += 2) sb.Append((char)Convert.ToInt32(hx.Substring(i, 2), 16)); raw = sb.ToString(); }
          pend.Append(Show(raw, cur)); continue; }
        if (!char.IsLetter(c) && c != '\'' && c != '"') { args.Add(v); continue; }
        double x; int k = args.Count;
        if (v == "Tj" || v == "TJ" || v == "'" || v == "\"") { if (v.Length == 1) ty -= 12; if (!double.IsNaN(last) && Math.Abs(last - ty) > 3) o.Append('\n'); last = ty; o.Append(pend); }
        pend.Length = 0;
        if (v == "Tf" && k >= 2) { int fid; cur = names.TryGetValue(args[k - 2].TrimStart('/'), out fid) ? font(fid) : null; }
        else if (v == "Tm" && k >= 1 && double.TryParse(args[k - 1], out x)) ty = x;
        else if ((v == "Td" || v == "TD") && k >= 1 && double.TryParse(args[k - 1], out x)) ty += x;
        else if (v == "T*") ty -= 12;
        else if (v == "BT") ty = 0;
        args.Clear(); }
      o.Append('\n'); }
    return o.ToString();
  }
}
'@

# 下載附件；超過 15 MB 或格式不合就放棄
function Get-Attachment([string]$url) {
  $req = [Net.HttpWebRequest]::Create($url); $req.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
  $req.Timeout = 20000; $req.ReadWriteTimeout = 15000
  $resp = $req.GetResponse()
  try {
    if ($resp.ContentLength -gt 15MB) { return $null }
    $ms = New-Object IO.MemoryStream; $in = $resp.GetResponseStream(); $buf = New-Object byte[] 65536
    while (($n = $in.Read($buf, 0, $buf.Length)) -gt 0) { $ms.Write($buf, 0, $n); if ($ms.Length -gt 15MB) { $req.Abort(); return $null } }
    , $ms.ToArray()
  } finally { $resp.Close() }
}

function ConvertFrom-Attachment([byte[]]$b) {
  if (-not $b -or $b.Length -lt 100) { return '' }
  if ($b[0] -eq 0x25 -and $b[1] -eq 0x50) { return [PdfText]::Read($b, 12) }
  if ($b[0] -ne 0x50 -or $b[1] -ne 0x4B) { return '' }
  $zip = New-Object IO.Compression.ZipArchive (New-Object IO.MemoryStream (, $b))
  try {
    $e = $zip.Entries | Where-Object { $_.FullName -in 'word/document.xml', 'content.xml' } | Select-Object -First 1
    if (-not $e -or $e.Length -gt 30MB) { return '' }
    $r = New-Object IO.StreamReader ($e.Open()), ([Text.Encoding]::UTF8); $x = $r.ReadToEnd(); $r.Close()
    $x = [regex]::Replace($x, '</(w:p|text:p|text:h)>', "`n")
    return [Web.HttpUtility]::HtmlDecode([regex]::Replace($x, '<[^>]+>', ''))
  } finally { $zip.Dispose() }
}

# 從公告頁找附件連結：只讀同一個政府網站的檔案；簡章、須知、要點優先，表單與名單不看
function Find-Attachments([string]$html, [string]$pageUrl) {
  $base = [uri]$pageUrl; $seen = @{}; $out = @()
  foreach ($m in [regex]::Matches($html, '(?is)<a\s[^>]*href="([^"]*(?:showPublicAttach|Download\.ashx|wHandNews_File|\.pdf|\.docx|\.odt)[^"]*)"([^>]*)>(.*?)</a>')) {
    try { $u = [uri]::new($base, [Web.HttpUtility]::HtmlDecode($m.Groups[1].Value)) } catch { continue }
    $sameGov = $u.Host -eq $base.Host -or ($u.Host -match '\.tycg\.gov\.tw$' -and $base.Host -match '\.tycg\.gov\.tw$')
    if (-not $sameGov) { continue }
    $title = [regex]::Match($m.Groups[2].Value, 'title="([^"]*)"').Groups[1].Value
    $near = ConvertTo-Plain ($html.Substring([Math]::Max(0, $m.Index - 400), [Math]::Min(400, $m.Index)))
    $name = (ConvertTo-Plain ("$title " + $m.Groups[3].Value)) + ' ' + $near.Substring([Math]::Max(0, $near.Length - 60))
    if ($seen[$u.AbsoluteUri]) { continue }; $seen[$u.AbsoluteUri] = 1
    $rank = 0
    if ($name -match '簡章|須知|要點|辦法|計畫書') { $rank += 4 }
    if ($name -match '申請書|報名表|切結|同意書|名單|簡報|海報|格式|範例|意願書|揭露表|檢核表') { $rank -= 5 }
    if ($name -match '(?i)docx|odt') { $rank += 1 }
    $out += [pscustomobject]@{ url = $u.AbsoluteUri; name = $name; rank = $rank }
  }
  @($out | Where-Object { $_.rank -ge 0 } | Sort-Object rank -Descending)
}
function Read-Attachments([string]$html, [string]$pageUrl) {
  $tries = 0
  foreach ($a in (Find-Attachments $html $pageUrl)) {
    if (++$tries -gt 3) { break }
    try {
      $t = [regex]::Replace((ConvertFrom-Attachment (Get-Attachment $a.url)), '[ \t　]+', ' ')
      $t = [regex]::Replace($t, '(?<=[一-鿿，、：；（）]) (?=[一-鿿，、：；（）\d])', '')
      if ([regex]::Matches($t, '[一-鿿]').Count -gt 200) { return $t }
    } catch { Write-Host "[附件讀取失敗] $($a.url)：$($_.Exception.Message)" }
  }
  ''
}
