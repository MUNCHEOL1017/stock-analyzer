# 기업 개요 요약 모듈: 사업보고서(KR)/10-K(US) 원문에서 사업개요·주요고객·특허 언급을 추출.
# lib.ps1/analysis.ps1 뒤에 dot-source.

$Global:BusinessCacheDir = Join-Path $DataDir "business_cache"
if (-not (Test-Path $Global:BusinessCacheDir)) { New-Item -ItemType Directory -Path $Global:BusinessCacheDir | Out-Null }

function Get-BusinessCache {
    param([string]$Market, [string]$Key)
    $f = Join-Path $Global:BusinessCacheDir "$Market`_$Key.json"
    if (Test-Path $f) {
        $age = (Get-Date) - (Get-Item $f).LastWriteTime
        if ($age.TotalDays -lt 180) {
            try { return Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
        }
    }
    return $null
}
function Save-BusinessCache {
    param([string]$Market, [string]$Key, $Obj)
    $f = Join-Path $Global:BusinessCacheDir "$Market`_$Key.json"
    try { $Obj | ConvertTo-Json -Depth 6 | Set-Content -Path $f -Encoding UTF8 } catch {}
}

# ---------- 공통: 문단 추출 & 키워드 발췌 ----------
function Extract-Paragraphs {
    # DART/일반 태그 문자열에서 <TABLE...>...</TABLE-GROUP|TABLE> 블록을 제거하고 <P>...</P> 문단만 뽑아 정리된 텍스트 배열 반환
    param([string]$Xml)
    $noTableGroups = [regex]::Replace($Xml, '(?s)<TABLE-GROUP.*?</TABLE-GROUP>', ' ')
    $noTables = [regex]::Replace($noTableGroups, '(?s)<TABLE(?!-GROUP)[^>]*>.*?</TABLE>', ' ')
    $pMatches = [regex]::Matches($noTables, '(?s)<P[^>]*>(.*?)</P>')
    $paras = foreach ($m in $pMatches) {
        $t = [regex]::Replace($m.Groups[1].Value, '<[^>]+>', '')
        $t = $t -replace '&amp;','&' -replace '&lt;','<' -replace '&gt;','>' -replace '&quot;','"' -replace '&nbsp;',' '
        $t = ($t -replace '\s+', ' ').Trim()
        if ($t) { $t }
    }
    return @($paras)
}

function Split-Sentences {
    param([string]$Text)
    # 한국어/영어 문장 종결부호 기준 분리
    $parts = [regex]::Split($Text, '(?<=[다함음.!?])\s+(?=[가-힣A-Z0-9])')
    return @($parts | Where-Object { $_.Trim() -ne '' })
}

function Find-KeywordSentences {
    param([string[]]$Sentences, [string[]]$Keywords, [int]$Max = 5)
    $found = @()
    $seen = @{}
    foreach ($s in $Sentences) {
        foreach ($kw in $Keywords) {
            if ($s -like "*$kw*") {
                $clean = $s.Trim()
                if ($clean.Length -gt 220) { $clean = $clean.Substring(0,220) + '…' }
                if (-not $seen.ContainsKey($clean)) {
                    $found += $clean
                    $seen[$clean] = $true
                }
                break
            }
        }
        if ($found.Count -ge $Max) { break }
    }
    return $found
}

function Remove-NavParagraphs {
    # DART 문서 내부 상호참조("☞ ... 참고하시기 바랍니다") 등 요약에 불필요한 문장 제거
    param([string[]]$Paragraphs)
    return @($Paragraphs | Where-Object {
        $_ -notmatch '☞' -and $_ -notmatch '참고하시기 바랍니다' -and $_ -notmatch '^\s*\d+\.\s*$'
    })
}

function Join-ParagraphsWithBudget {
    # 문단 배열을 문장 중간에서 자르지 않고 글자수 예산 내에서 이어붙임
    param([string[]]$Paragraphs, [int]$MaxChars = 1000)
    $out = @()
    $total = 0
    foreach ($p in $Paragraphs) {
        if ($total -gt 0 -and ($total + $p.Length) -gt $MaxChars) { break }
        $out += $p
        $total += $p.Length
    }
    if ($out.Count -eq 0 -and $Paragraphs.Count -gt 0) { $out = @($Paragraphs[0]) }
    return @($out)
}

function Extract-CustomerNames {
    # "주요 매출처는 A, B, C 등..." 형태에서 실제 거래처명 목록만 추출 (한국어 사업보고서 전용 패턴)
    param([string]$Text)
    $names = @()
    $seen = @{}
    $matches = [regex]::Matches($Text, '(?:매출처|고객사|주요\s*고객|거래처)(?:는|은)\s*([^등.]{2,150}?)\s*등')
    foreach ($m in $matches) {
        $list = $m.Groups[1].Value -split '[,·、]'
        foreach ($n in $list) {
            $clean = $n.Trim()
            if ($clean.Length -ge 2 -and $clean.Length -le 40 -and -not $seen.ContainsKey($clean)) {
                $names += $clean
                $seen[$clean] = $true
            }
        }
    }
    return @($names | Select-Object -First 15)
}

function Get-CustomerNamesFromHomepage {
    # 사업보고서에 "매출처는 A, B, C 등" 같은 문장이 없으면(제조업 대기업 등은 보안상 잘 안 씀)
    # 회사 홈페이지의 "고객사/파트너사" 섹션에 로고 이미지로만 나열된 경우가 많다. <img alt="..."> 값이
    # 접근성/SEO 목적으로 거의 항상 회사명 그대로 들어가므로, 그걸 최대한 활용한다.
    # 다만 홈페이지 구조가 회사마다 천차만별이고 JS로 렌더링되는 곳도 많아 못 찾는 경우가 흔하다(최선 노력).
    param([string]$Url)
    if (-not $Url) { return @() }
    $fullUrl = if ($Url -match '^https?://') { $Url } else { "https://$Url" }
    try {
        $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
        $res = Invoke-WebRequest -Uri $fullUrl -UserAgent $ua -TimeoutSec 8 -MaximumRedirection 3 -UseBasicParsing -ErrorAction Stop
        $html = $res.Content
    } catch { return @() }

    # 홈페이지에 "고객사/파트너사" 같은 섹션이 있다는 신호가 전혀 없으면 무관한 이미지(로고/아이콘/배너)를
    # 잘못 고를 위험이 커서, 관련 키워드가 근처(±800자)에 있는 <img alt> 만 후보로 인정한다.
    $keywords = @('고객사', '파트너사', '파트너 ', 'Partners', 'PARTNERS', 'Client', 'CLIENT', '함께하는', '레퍼런스', 'Reference')
    $keywordPositions = @()
    foreach ($kw in $keywords) {
        $km = [regex]::Matches($html, [regex]::Escape($kw))
        foreach ($m in $km) { $keywordPositions += $m.Index }
    }
    if ($keywordPositions.Count -eq 0) { return @() }

    $blacklist = @('로고','logo','아이콘','icon','배너','banner','메인','main','이미지','image','버튼','button',
                   'arrow','close','menu','icon-','ico_','bg_','bullet','dot','check','search','top','bottom')
    $names = @()
    $seen = @{}
    $imgMatches = [regex]::Matches($html, '<img[^>]*alt="([^"]{2,20})"[^>]*>')
    foreach ($m in $imgMatches) {
        $idx = $m.Index
        $near = $false
        foreach ($kp in $keywordPositions) { if ([Math]::Abs($idx - $kp) -le 800) { $near = $true; break } }
        if (-not $near) { continue }
        $alt = $m.Groups[1].Value.Trim()
        if (-not $alt -or $seen.ContainsKey($alt)) { continue }
        $isJunk = $false
        foreach ($b in $blacklist) { if ($alt -like "*$b*") { $isJunk = $true; break } }
        if ($isJunk) { continue }
        $names += $alt
        $seen[$alt] = $true
        if ($names.Count -ge 15) { break }
    }
    return @($names)
}

# ---------- 한국(DART) ----------
function Get-KrCompanyBasic {
    param([string]$CorpCode)
    try {
        $res = Invoke-RestMethod -Uri "https://opendart.fss.or.kr/api/company.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode" -TimeoutSec 15
        if ($res.status -eq '000') { return $res }
    } catch {}
    return $null
}

function Get-KrBusinessReportRceptNo {
    # 최신 사업보고서 접수번호는 새 보고서가 제출되기 전까지 안 바뀌므로 24시간 캐시.
    param([string]$CorpCode)
    return Get-CachedResult -SubDir 'kr_rceptno' -Key $CorpCode -TtlHours 24 -NegativeTtlHours 24 -Fetch {
        Get-KrBusinessReportRceptNoRaw -CorpCode $CorpCode
    }
}

function Get-KrBusinessReportRceptNoRaw {
    param([string]$CorpCode)
    $end = Get-Date
    $begin = $end.AddDays(-500)
    $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bgn_de=$($begin.ToString('yyyyMMdd'))&end_de=$($end.ToString('yyyyMMdd'))&pblntf_detail_ty=A001&page_count=5"
    try {
        $res = Invoke-RestMethod -Uri $url -TimeoutSec 15
        if ($res.status -eq '000' -and $res.list -and $res.list.Count -gt 0) {
            $latest = $res.list | Sort-Object rcept_dt -Descending | Select-Object -First 1
            return $latest.rcept_no
        }
    } catch {}
    return $null
}

function Get-KrBusinessSectionText {
    # 이 함수가 사실상 전체 파이프라인에서 가장 느린 단일 구간이었다(사업보고서 원문 zip 다운로드+압축
    # 해제+정규식 파싱을 매 요청마다 라이브로 수행). 접수번호(RceptNo)가 같으면 문서 내용은 절대 안
    # 바뀌므로(제출된 공시는 불변) 30일 캐시 - 사실상 다음 사업보고서가 나올 때까지 재사용해도 안전하다.
    param([string]$RceptNo)
    return Get-CachedResult -SubDir 'kr_business_section' -Key $RceptNo -TtlHours 720 -Fetch {
        Get-KrBusinessSectionTextRaw -RceptNo $RceptNo
    }
}

function Get-KrBusinessSectionTextRaw {
    # 사업보고서 원문(document.xml zip)을 받아 'II. 사업의 내용' 섹션 본문(문단)을 반환
    param([string]$RceptNo)
    # $env:TEMP는 Linux(render.com 컨테이너)에 없어 [System.IO.Path]::GetTempPath()로 통일(2026-08-10, 크로스플랫폼).
    $zipPath = Join-Path ([System.IO.Path]::GetTempPath()) ("dartdoc_{0}.zip" -f (Get-Random))
    $extractDir = Join-Path ([System.IO.Path]::GetTempPath()) ("dartdoc_ex_{0}" -f (Get-Random))
    try {
        # -TimeoutSec 없으면 응답 없는 연결에 단일 스레드 서버 전체가 멈출 수 있음(2026-08-10, render.com에서 발견).
        Invoke-WebRequest -Uri "https://opendart.fss.or.kr/api/document.xml?crtfc_key=$Global:DartApiKey&rcept_no=$RceptNo" -OutFile $zipPath -TimeoutSec 20
        New-Item -ItemType Directory -Path $extractDir | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)
        # 가장 큰 xml 파일이 통합 본문
        $mainFile = Get-ChildItem $extractDir -Filter '*.xml' | Sort-Object Length -Descending | Select-Object -First 1
        if (-not $mainFile) { return $null }
        $xml = Get-Content $mainFile.FullName -Raw -Encoding UTF8

        # 'II. 사업의 내용' ~ 'III.' 직전까지 구간 추출
        $m = [regex]::Match($xml, '(?s)<TITLE[^>]*>\s*II\.\s*사업의\s*내용\s*</TITLE>(.*?)<TITLE[^>]*>\s*III\.')
        if (-not $m.Success) { return $null }
        $sectionXml = $m.Groups[1].Value

        # '1. 사업의 개요' 서브섹션(개요 문단)
        $ov = [regex]::Match($sectionXml, '(?s)<TITLE[^>]*>\s*1\.\s*사업의\s*개요\s*</TITLE>(.*?)<TITLE[^>]*>\s*2\.')
        $overviewParas = if ($ov.Success) { Extract-Paragraphs -Xml $ov.Groups[1].Value } else { @() }

        $allParas = Extract-Paragraphs -Xml $sectionXml
        return [PSCustomObject]@{ overviewParas = $overviewParas; allParas = $allParas }
    } catch {
        Write-Warning "DART 원문 파싱 실패: $($_.Exception.Message)"
        return $null
    } finally {
        Remove-Item $zipPath -ErrorAction SilentlyContinue
        Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Build-KrCompanyProfile {
    param([string]$CorpCode, [string]$Name)

    $cached = Get-BusinessCache -Market 'KR' -Key $CorpCode
    if ($cached) { return $cached }

    $basic = Get-KrCompanyBasic -CorpCode $CorpCode
    $founded = $null; $yearsInBusiness = $null; $ceo = $null; $homepage = $null; $address = $null
    if ($basic) {
        if ($basic.est_dt -and $basic.est_dt.Length -eq 8) {
            $founded = "$($basic.est_dt.Substring(0,4))-$($basic.est_dt.Substring(4,2))-$($basic.est_dt.Substring(6,2))"
            $yearsInBusiness = (Get-Date).Year - [int]$basic.est_dt.Substring(0,4)
        }
        $ceo = $basic.ceo_nm
        $homepage = $basic.hm_url
        $address = $basic.adres
    }

    $rcept = Get-KrBusinessReportRceptNo -CorpCode $CorpCode
    $overviewParas = @(); $customerNames = @(); $customerNotes = @(); $patents = @(); $advantages = @(); $sourceNote = $null
    if ($rcept) {
        $sec = Get-KrBusinessSectionText -RceptNo $rcept
        if ($sec) {
            $cleanOverview = Remove-NavParagraphs -Paragraphs $sec.overviewParas
            $overviewParas = Join-ParagraphsWithBudget -Paragraphs $cleanOverview -MaxChars 1000

            $allText = ($sec.allParas -join ' ')
            $customerNames = Extract-CustomerNames -Text $allText

            $sentences = Split-Sentences -Text $allText
            $custSentences = Find-KeywordSentences -Sentences $sentences -Keywords @('매출처','주요 고객','거래처') -Max 5
            # 이름 목록 추출에 이미 쓰인 나열형 문장(콤마 3개 이상)은 중복이므로 컨텍스트 문장에서 제외
            $customerNotes = @($custSentences | Where-Object { ([regex]::Matches($_, ',')).Count -lt 3 } | Select-Object -First 3)

            $patents = Find-KeywordSentences -Sentences $sentences -Keywords @('특허') -Max 5

            # 경쟁우위/핵심기술/시장지위 관련 문장 발췌 (사업보고서 원문 기반 정성적 강점)
            $advantages = Find-KeywordSentences -Sentences $sentences -Keywords @(
                '경쟁우위', '경쟁력', '독점적', '독점 공급', '시장점유율', '점유율 1위', '점유율 2위', '점유율 3위',
                '기술력', '기술 경쟁력', '핵심 기술', '원천기술', '노하우', '차별화',
                '국내 최초', '국내 유일', '세계 최초', '세계 유일', '업계 유일', '업계 최초',
                '시장 1위', '시장 선도', '선도적', '선도 기업', '독보적'
            ) -Max 6
        }
        $sourceNote = "DART 사업보고서 (rcept_no $rcept) 원문 발췌"
    }

    # 사업보고서에 매출처 관련 문장이 전혀 없으면(제조업 대기업 등 보안상 미기재가 흔함) 회사 홈페이지의
    # "고객사/파트너사" 섹션 로고를 최선 노력으로 대신 찾아본다. 그것도 못 찾으면(홈페이지 없음/JS 렌더링/
    # 구조 안 맞음 등, 실제로 자주 있음) 최소한 뉴스 검색 링크라도 남겨서 사용자가 직접 확인할 수 있게 한다.
    $customerSource = if ($customerNames.Count -gt 0 -or $customerNotes.Count -gt 0) { 'dart' } else { $null }
    if (-not $customerSource -and $homepage) {
        $fromHomepage = Get-CustomerNamesFromHomepage -Url $homepage
        if ($fromHomepage.Count -gt 0) {
            $customerNames = $fromHomepage
            $customerSource = 'homepage'
        }
    }
    $customerSearchUrl = $null
    if (-not $customerSource -and $Name) {
        $q = [System.Uri]::EscapeDataString("$Name 주요 매출처")
        $customerSearchUrl = "https://search.naver.com/search.naver?where=news&query=$q&sort=1"
    }

    $profile = [PSCustomObject]@{
        ok                 = $true
        founded            = $founded
        yearsInBusiness    = $yearsInBusiness
        ceo                = $ceo
        homepage           = $homepage
        address            = $address
        overview           = @($overviewParas)
        customerNames      = @($customerNames)
        customerNotes      = @($customerNotes)
        customerSource     = $customerSource
        customerSearchUrl  = $customerSearchUrl
        patents            = @($patents)
        advantages         = @($advantages)
        sourceNote         = $sourceNote
    }
    Save-BusinessCache -Market 'KR' -Key $CorpCode -Obj $profile
    return $profile
}

# ---------- 미국(SEC 10-K) ----------
function Get-UsLatest10KUrl {
    param($Entry)  # Resolve-UsEntry 결과 (cik10, ticker)
    $subText = Invoke-CurlText -Url "https://data.sec.gov/submissions/CIK$($Entry.cik10).json" -UserAgent $Global:SecUserAgent -Retries 1 -RetryDelaySec 2
    if (-not $subText) { return $null }
    try {
        $sub = ConvertFrom-JsonCaseSensitive -Json $subText
        $rec = $sub['filings']['recent']
        $forms = @($rec['form']); $accs = @($rec['accessionNumber']); $docs = @($rec['primaryDocument'])
        for ($i = 0; $i -lt $forms.Count; $i++) {
            if ($forms[$i] -eq '10-K') {
                $accNoDash = $accs[$i] -replace '-', ''
                return "https://www.sec.gov/Archives/edgar/data/$([int]$Entry.cik10)/$accNoDash/$($docs[$i])"
            }
        }
    } catch {}
    return $null
}

function Extract-CustomerNamesEn {
    # 10-K 영문 텍스트에서 "OOO accounted for X% of revenue" 형태의 명시적 고객 집중도 문구를 추출
    param([string]$Text)
    $names = @()
    $seen = @{}
    $matches = [regex]::Matches($Text, "([A-Z][A-Za-z&.,'\-]{2,40}(?:\s+[A-Z][A-Za-z&.,'\-]{1,40}){0,3})\s+(?:accounted for|represented)\s+(?:approximately\s+)?(\d{1,2}(?:\.\d+)?%)")
    foreach ($m in $matches) {
        $entry = "$($m.Groups[1].Value.Trim()) ($($m.Groups[2].Value) of revenue)"
        if (-not $seen.ContainsKey($entry)) { $names += $entry; $seen[$entry] = $true }
    }
    return @($names | Select-Object -First 10)
}

function Build-UsCompanyProfile {
    param([string]$Ticker, [string]$Name, $Entry)

    $cached = Get-BusinessCache -Market 'US' -Key $Ticker
    if ($cached) { return $cached }

    $overviewParas = @(); $customerNames = @(); $customerNotes = @(); $patents = @(); $advantages = @(); $sourceNote = $null
    $docUrl = Get-UsLatest10KUrl -Entry $Entry
    if ($docUrl) {
        # www.sec.gov/Archives는 브라우저 UA를 차단하고 SEC 선언형식 UA만 허용
        $html = Invoke-CurlText -Url $docUrl -UserAgent $Global:SecUserAgent -Retries 1 -RetryDelaySec 2 -AllowHtml
        if ($html) {
            # <script>/<style> 제거 후 태그 제거, Item 1. Business ~ Item 1A. 구간 추출
            $clean = [regex]::Replace($html, '(?is)<script.*?</script>', ' ')
            $clean = [regex]::Replace($clean, '(?is)<style.*?</style>', ' ')
            $textAll = [regex]::Replace($clean, '<[^>]+>', ' ')
            $textAll = $textAll -replace '&amp;','&' -replace '&lt;','<' -replace '&gt;','>' -replace '&nbsp;',' ' -replace '&#\d+;',' '
            $textAll = ($textAll -replace '\s+', ' ').Trim()

            # 목차(ToC)에도 'Item 1. Business' 줄이 나오므로, 여러 매칭 중 가장 긴 본문을 채택
            $matches = [regex]::Matches($textAll, '(?i)Item\s*1\.?\s*Business\s*(.*?)\s*Item\s*1A\.?\s*Risk\s*Factors')
            $best = $null
            foreach ($mm in $matches) {
                if (-not $best -or $mm.Groups[1].Value.Length -gt $best.Groups[1].Value.Length) { $best = $mm }
            }
            $bizText = if ($best -and $best.Groups[1].Value.Length -gt 200) { $best.Groups[1].Value } else { $null }
            if ($bizText) {
                # 문장 경계에서 자르기 (중간에서 끊기지 않도록)
                $bizSentences = Split-Sentences -Text $bizText
                $overviewParas = Join-ParagraphsWithBudget -Paragraphs $bizSentences -MaxChars 1000
            }
            $scanText = if ($bizText) { $best.Groups[1].Value } else { $textAll }
            $customerNames = Extract-CustomerNamesEn -Text $scanText
            $sentences = Split-Sentences -Text $scanText
            $custSentences = Find-KeywordSentences -Sentences $sentences -Keywords @('customer','Customer') -Max 5
            $customerNotes = @($custSentences | Select-Object -First 3)
            $patents = Find-KeywordSentences -Sentences $sentences -Keywords @('patent','Patent') -Max 5

            # 경쟁우위/핵심기술/시장지위 관련 문장 발췌 (10-K 원문 기반 정성적 강점)
            $advantages = Find-KeywordSentences -Sentences $sentences -Keywords @(
                'competitive advantage', 'competitive strength', 'market leader', 'market leadership',
                'leading provider', 'leading manufacturer', 'proprietary', 'differentiate', 'differentiation',
                'well-positioned', 'largest', 'first-mover', 'unique position', 'industry-leading'
            ) -Max 6
        }
        $sourceNote = "SEC EDGAR 10-K 원문 발췌 ($docUrl)"
    }

    $profile = [PSCustomObject]@{
        ok              = $true
        founded         = $null
        yearsInBusiness = $null
        ceo             = $null
        homepage        = $null
        address         = $null
        overview        = @($overviewParas)
        customerNames   = @($customerNames)
        customerNotes   = @($customerNotes)
        patents         = @($patents)
        advantages      = @($advantages)
        sourceNote      = $sourceNote
    }
    Save-BusinessCache -Market 'US' -Key $Ticker -Obj $profile
    return $profile
}

# ---------- 최근 주가 영향 이슈 (사유 포함) ----------
# 순서 중요: 더 구체적인 키워드를 먼저 검사해야 함(예: '자기주식처분'을 '자사주'보다 먼저)
$Global:KrIssueRules = @(
    @{ kw='유상증자'; label='유상증자'; reason='신주를 추가로 발행해 자금을 조달하는 결정입니다. 발행 주식 수가 늘어 기존 주주의 지분 가치가 희석(dilution)될 수 있어 통상 단기적으로 주가에 부담 요인이 됩니다.'; dir='down' }
    @{ kw='무상증자'; label='무상증자'; reason='주주에게 신주를 무상으로 배정하는 결정입니다. 유통 주식 수가 늘어 거래 유동성이 커지고, 시장에서는 통상 긍정적 신호로 받아들이는 경우가 많습니다.'; dir='up' }
    @{ kw='자기주식처분'; label='자사주 처분'; reason='보유 중인 자사주를 시장에 매도하는 결정입니다. 유통 물량이 늘어나 단기적으로 주가에 하방 압력으로 작용할 수 있습니다.'; dir='down' }
    @{ kw='자기주식취득'; label='자사주 취득'; reason='회사가 자기 주식을 사들이는 결정입니다. 유통 물량이 줄고 주당가치 개선 효과가 있어 통상 주가 부양 신호로 해석됩니다.'; dir='up' }
    @{ kw='자사주'; label='자사주 관련'; reason='자사주 취득·처분·신탁 관련 결정으로, 유통주식 수 변화를 통해 주가에 직접적인 영향을 줄 수 있습니다.'; dir='neutral' }
    @{ kw='자기주식'; label='자사주 관련'; reason='자사주 관련 결정으로, 유통주식 수 변화를 통해 주가에 직접적인 영향을 줄 수 있습니다.'; dir='neutral' }
    @{ kw='단일판매'; label='대규모 공급계약'; reason='매출액 대비 비중이 큰 단일 판매·공급계약 체결 소식입니다. 매출 확대 기대감으로 주가에 긍정적으로 작용하는 경우가 많습니다.'; dir='up' }
    @{ kw='공급계약'; label='공급계약'; reason='주요 공급·수주 계약 체결/해지 소식으로, 향후 매출에 미치는 영향에 따라 주가가 반응할 수 있습니다.'; dir='neutral' }
    @{ kw='현물배당'; label='현물배당'; reason='현금이 아닌 자산(주식 등)으로 배당하는 결정입니다. 통상적인 현금배당 확대와는 성격이 달라, 다른 현안(주주 반발 무마 등)과 맞물려 결정된 것은 아닌지 배경을 함께 확인할 필요가 있습니다.'; dir='neutral' }
    @{ kw='배당'; label='배당 관련'; reason='배당 정책 변경 공시입니다. 배당 확대는 통상 주주환원 강화로 긍정적으로 해석되지만, 다른 현안과 시기가 겹친다면 배경을 함께 확인하는 것이 좋습니다.'; dir='up' }
    @{ kw='합병'; label='합병'; reason='회사의 지배구조·사업구조가 바뀌는 중대 사안입니다. 합병 비율과 목적에 따라 주가에 큰 변동성을 유발할 수 있습니다.'; dir='neutral' }
    @{ kw='분할'; label='분할'; reason='회사를 둘 이상으로 나누는 결정으로, 신설·존속 법인의 가치 배분에 대한 시장 재평가가 이루어져 주가 변동성이 커질 수 있습니다.'; dir='neutral' }
    @{ kw='영업정지'; label='영업정지'; reason='핵심 사업의 운영이 중단되는 사안으로, 매출 차질 우려로 주가에 부정적 영향을 줄 수 있습니다.'; dir='down' }
    @{ kw='소송'; label='소송'; reason='법적 분쟁 관련 공시입니다. 결과에 따라 배상금·사업 리스크가 발생할 수 있어 불확실성이 커지면 주가에 부정적으로 작용하는 경우가 많습니다.'; dir='down' }
    @{ kw='잠정실적'; label='잠정 실적'; reason='분기·연간 잠정 실적이 공개되는 시점입니다. 시장 기대치 대비 서프라이즈 또는 쇼크 여부에 따라 주가가 크게 움직이는 대표적 이벤트입니다.'; dir='neutral' }
    @{ kw='영업(잠정)실적'; label='잠정 실적'; reason='분기·연간 잠정 실적이 공개되는 시점입니다. 시장 기대치 대비 서프라이즈 또는 쇼크 여부에 따라 주가가 크게 움직이는 대표적 이벤트입니다.'; dir='neutral' }
    @{ kw='실적'; label='실적 관련'; reason='실적(매출·이익) 관련 공시로, 시장 기대치와의 괴리에 따라 주가가 민감하게 반응할 수 있습니다.'; dir='neutral' }
    @{ kw='신규시설투자'; label='신규 시설투자'; reason='대규모 설비투자 결정입니다. 장기 성장 기대감과 단기 비용 부담이 공존해 시장 반응이 갈릴 수 있습니다.'; dir='neutral' }
    @{ kw='유형자산'; label='유형자산 취득/처분'; reason='공장·설비 등 유형자산을 사고파는 결정으로, 사업 확장 또는 구조조정 신호로 해석되어 주가에 영향을 줄 수 있습니다.'; dir='neutral' }
    @{ kw='타법인'; label='타법인 지분 취득/처분'; reason='다른 회사의 지분을 사고파는 결정입니다. 사업 다각화나 계열 구조조정 신호로 해석되어 주가에 영향을 줄 수 있습니다.'; dir='neutral' }
    @{ kw='상장폐지'; label='상장폐지'; reason='상장 유지 요건을 충족하지 못했을 때의 조치로, 주가에 매우 큰 하락 압력을 줄 수 있는 중대 이슈입니다.'; dir='down' }
    @{ kw='관리종목'; label='관리종목 지정'; reason='투자자 보호를 위해 부실 위험이 있는 종목에 지정하는 조치로, 상장폐지 우려가 부각되며 주가에 부정적으로 작용합니다.'; dir='down' }
    @{ kw='감사보고서'; label='감사(의견) 보고서'; reason='외부감사인의 재무제표 적정성 의견이 공개됩니다. "한정"·"부적정"·"의견거절" 등 비적정 의견이 나오면 주가에 큰 악재가 됩니다.'; dir='neutral' }
    @{ kw='전환사채'; label='전환사채(CB) 발행'; reason='향후 주식으로 전환될 수 있는 채권 발행 결정입니다. 전환 시 지분 희석 우려가 있어 주가에 부담 요인이 되는 경우가 많습니다.'; dir='down' }
    @{ kw='신주인수권'; label='신주인수권(BW) 발행'; reason='향후 주식을 인수할 수 있는 권리가 부여된 채권 발행으로, 잠재적 지분 희석 우려로 주가에 부담이 될 수 있습니다.'; dir='down' }
    @{ kw='주요사항보고서'; label='주요사항보고'; reason='회사의 재무·경영에 중대한 영향을 줄 수 있는 사안을 알리는 공시로, 구체적 내용에 따라 주가에 영향을 줄 수 있습니다.'; dir='neutral' }
)
function Get-KrIssueReason {
    param([string]$Title)
    foreach ($rule in $Global:KrIssueRules) {
        if ($Title -like "*$($rule.kw)*") { return $rule }
    }
    return $null
}
function Tag-KrIssues {
    param($Disclosures)
    foreach ($d in $Disclosures) {
        $rule = Get-KrIssueReason -Title $d.title
        $d | Add-Member -NotePropertyName isIssue -NotePropertyValue ($null -ne $rule) -Force
        $d | Add-Member -NotePropertyName issueLabel -NotePropertyValue $(if ($rule) { $rule.label } else { $null }) -Force
        $d | Add-Member -NotePropertyName issueReason -NotePropertyValue $(if ($rule) { $rule.reason } else { $null }) -Force
    }
    return $Disclosures
}

function Get-KrKeyIssues {
    # DART 공시 목록 API를 4개 카테고리(B/C/I/A)만큼 호출해 비용이 커서 6시간 캐시.
    # 새 공시는 대부분 당일~다음날 반영되면 충분하고, 과거 공시는 어차피 안 바뀜.
    param([string]$CorpCode)
    return @(Get-CachedResult -SubDir 'kr_key_issues' -Key $CorpCode -TtlHours 6 -Fetch {
        Get-KrKeyIssuesRaw -CorpCode $CorpCode
    })
}

function Get-KrKeyIssuesRaw {
    # 최근 1년, 노이즈가 적은 카테고리(B 주요사항보고/C 발행공시/I 거래소공시/A 정기공시)만 조회해
    # 주가 영향 키워드에 해당하는 공시만 사유와 함께 반환
    param([string]$CorpCode)
    $end = Get-Date
    $begin = $end.AddDays(-365)
    $all = @()
    foreach ($ty in @('B','C','I','A')) {
        $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bgn_de=$($begin.ToString('yyyyMMdd'))&end_de=$($end.ToString('yyyyMMdd'))&page_count=100&pblntf_ty=$ty"
        try {
            $res = Invoke-RestMethod -Uri $url -TimeoutSec 15
            if ($res.status -eq '000' -and $res.list) { $all += $res.list }
        } catch {}
    }
    $seen = @{}
    $tagged = @()
    foreach ($item in $all) {
        if ($seen.ContainsKey($item.rcept_no)) { continue }
        $seen[$item.rcept_no] = $true
        $rule = Get-KrIssueReason -Title $item.report_nm
        if ($rule) {
            $tagged += [PSCustomObject]@{
                date      = $item.rcept_dt
                title     = $item.report_nm
                label     = $rule.label
                reason    = $rule.reason
                direction = $(if ($rule.dir) { $rule.dir } else { 'neutral' })
                url       = "https://dart.fss.or.kr/dsaf001/main.do?rcpNo=$($item.rcept_no)"
            }
        }
    }
    return @($tagged | Sort-Object date -Descending | Select-Object -First 10)
}

function Get-KrDisclosureRiskEvents {
    # 최근 1년 이슈 중 지배구조/중대 리스크 성격의 공시(합병·분할·상장폐지·소송 등)가 실제로 큰 주가 충격을
    # 동반했는지 확인한다. 키워드만으로는 과탐지(false positive)가 많으므로, 공시 직후 실제 주가 하락폭을
    # 함께 확인해 "확정된" 위험 이벤트만 골라낸다. 재무제표의 점진적 추세와 달리 이런 이벤트는 불연속적이고
    # 예측 불가능한 리스크라 종합의견에서 최우선으로 노출한다.
    param([string]$StockCode, [object[]]$KeyIssues)
    if (-not $StockCode -or -not $KeyIssues -or $KeyIssues.Count -eq 0) { return @() }
    $highImpactLabels = @('합병', '분할', '상장폐지', '관리종목 지정', '소송', '영업정지', '감사(의견) 보고서')
    $candidates = @($KeyIssues | Where-Object { $highImpactLabels -contains $_.label })
    if ($candidates.Count -eq 0) { return @() }

    $prices = Get-KrDailyPrices -StockCode $StockCode -Days 400
    if ($prices.Count -eq 0) { return @() }
    $sortedPrices = @($prices | Sort-Object date)

    $events = @()
    foreach ($c in $candidates) {
        try { $issueDate = [datetime]::ParseExact($c.date, 'yyyyMMdd', $null) } catch { continue }
        $before = @($sortedPrices | Where-Object { $_.date -le $issueDate })
        if ($before.Count -eq 0) { continue }
        $baseClose = $before[-1].close
        $afterWindow = @($sortedPrices | Where-Object { $_.date -gt $issueDate -and $_.date -le $issueDate.AddDays(15) })
        if ($afterWindow.Count -eq 0) { continue }
        $minAfter = ($afterWindow | Measure-Object -Property close -Minimum).Minimum
        if ($baseClose -le 0) { continue }
        $dropPct = ($minAfter - $baseClose) / $baseClose
        if ($dropPct -le -0.12) {
            $events += [PSCustomObject]@{
                date = $c.date; title = $c.title; label = $c.label; reason = $c.reason
                dropPct = $dropPct; url = $c.url
            }
        }
    }
    return @($events | Sort-Object date -Descending)
}

$Global:UsIssueRules = @{
    '8-K'  = '회사에 중대한 사건(경영진 변경, 인수합병, 계약 체결/해지, 파산, 자산 매각 등)이 발생했을 때 SEC에 의무 제출하는 신고서입니다. 사유에 따라 주가에 즉각적인 영향을 줄 수 있습니다.'
    '10-Q' = '분기 실적이 공개되는 시점입니다. 시장 기대치 대비 실적에 따라 주가 변동성이 커질 수 있습니다.'
    '10-K' = '연간 사업보고서로, 1년간의 재무 실적과 리스크 요인이 총정리되어 공개되는 시점입니다.'
}
function Get-UsIssueReason {
    param([string]$Form)
    if ($Global:UsIssueRules.ContainsKey($Form)) { return $Global:UsIssueRules[$Form] }
    return $null
}
function Tag-UsIssues {
    param($Disclosures)
    foreach ($d in $Disclosures) {
        $isIssue = ($d.flag -eq '8-K' -or $d.flag -eq '10-Q')
        $d | Add-Member -NotePropertyName isIssue -NotePropertyValue $isIssue -Force
        $d | Add-Member -NotePropertyName issueLabel -NotePropertyValue $d.flag -Force
        $d | Add-Member -NotePropertyName issueReason -NotePropertyValue (Get-UsIssueReason -Form $d.flag) -Force
    }
    return $Disclosures
}

# ---------- 투자포인트 (HTS 스타일 요약): 회사개요 + 최근 분기 실적 YoY + 테마 헤드라인 ----------

$Global:ThemeKeywords = @(
    @{ kw='데이터센터'; label='데이터센터向 수요 확대' }
    @{ kw='HVDC'; label='HVDC(초고압직류송전) 관련 수요 확대' }
    @{ kw='초고압'; label='초고압 전력기기 수요 확대' }
    @{ kw='해저케이블'; label='해저케이블 수주 확대' }
    @{ kw='인공지능'; label='AI 관련 수요 확대' }
    @{ kw='전기차'; label='전기차向 수요 확대' }
    @{ kw='2차전지'; label='2차전지 관련 수요 확대' }
    @{ kw='신재생'; label='신재생에너지 확대' }
    @{ kw='반도체'; label='반도체 업황 변화' }
    @{ kw='송배전'; label='송·배전망 투자 확대' }
    @{ kw='K-방산'; label='방산 수출 확대' }
    @{ kw='방위산업'; label='방산 수요 확대' }
)

function Find-ThemeLabel {
    param([string]$Text)
    foreach ($t in $Global:ThemeKeywords) {
        if ($Text -like "*$($t.kw)*") { return $t.label }
    }
    return $null
}

function Describe-YoyGrowth {
    # 전년동기 대비 증감을 서술. 흑자/적자 전환, 적자폭 확대/축소까지 처리.
    param($Cur, $Prior, [string]$Label)
    if ($null -eq $Cur -or $null -eq $Prior) { return $null }
    if ($Prior -eq 0) { return $null }
    if ($Prior -gt 0 -and $Cur -le 0) { return "${Label}은 적자전환" }
    if ($Prior -le 0 -and $Cur -gt 0) { return "${Label}은 흑자전환" }
    if ($Prior -lt 0 -and $Cur -lt 0) {
        $pct = [math]::Round((([math]::Abs($Cur) / [math]::Abs($Prior)) - 1) * 100, 1)
        if ($pct -ge 0) { return "${Label}은 적자폭 확대" } else { return "${Label}은 적자폭 축소" }
    }
    $pct = [math]::Round((($Cur / $Prior) - 1) * 100, 1)
    $dir = if ($pct -ge 0) { "증가" } else { "감소" }
    return "${Label}은 $([math]::Abs($pct))% $dir"
}

function Get-YoyStat {
    # 카드형 표시용 구조화 데이터: {label, display, direction(up/down/flat)}
    # direction 기준: 증가/흑자전환/적자폭축소 = up(호전), 감소/적자전환/적자폭확대 = down(악화)
    param($Cur, $Prior, [string]$Label)
    if ($null -eq $Cur -or $null -eq $Prior -or $Prior -eq 0) { return $null }

    if ($Prior -gt 0 -and $Cur -le 0) {
        return [PSCustomObject]@{ label = $Label; display = '적자전환'; direction = 'down' }
    }
    if ($Prior -le 0 -and $Cur -gt 0) {
        return [PSCustomObject]@{ label = $Label; display = '흑자전환'; direction = 'up' }
    }
    if ($Prior -lt 0 -and $Cur -lt 0) {
        $pct = [math]::Round((([math]::Abs($Cur) / [math]::Abs($Prior)) - 1) * 100, 1)
        if ($pct -ge 0) { return [PSCustomObject]@{ label = $Label; display = "적자폭 확대 ($pct%)"; direction = 'down' } }
        else { return [PSCustomObject]@{ label = $Label; display = "적자폭 축소 ($([math]::Abs($pct))%)"; direction = 'up' } }
    }
    $pct = [math]::Round((($Cur / $Prior) - 1) * 100, 1)
    $dir = if ($pct -ge 0) { 'up' } else { 'down' }
    $sign = if ($pct -ge 0) { '+' } else { '' }
    return [PSCustomObject]@{ label = $Label; display = "$sign$pct%"; direction = $dir }
}

function Get-KrLatestQuarterMetrics {
    # 최대 6개 후보(연도x보고서종류) x CFS/OFS까지 최대 12번 DART를 호출해가며 맞는 걸 찾는 함수라
    # 이게 투자포인트 생성 구간의 숨은 병목이었다(피어 분석 병목을 고치고 나서야 드러남). 분기 실적은
    # 하루 안에 안 바뀌므로 12시간 캐시.
    param([string]$CorpCode)
    return Get-CachedResult -SubDir 'kr_quarter' -Key $CorpCode -TtlHours 12 -NegativeTtlHours 12 -Fetch {
        Get-KrLatestQuarterMetricsRaw -CorpCode $CorpCode
    }
}

function Get-KrLatestQuarterMetricsRaw {
    param([string]$CorpCode)
    $thisYear = (Get-Date).Year
    $candidates = @(
        @{ year = $thisYear;       code = '11014'; label = "${thisYear}년 3분기 누적" }
        @{ year = $thisYear;       code = '11012'; label = "${thisYear}년 상반기" }
        @{ year = $thisYear;       code = '11013'; label = "${thisYear}년 1분기" }
        @{ year = ($thisYear - 1); code = '11014'; label = "$($thisYear - 1)년 3분기 누적" }
        @{ year = ($thisYear - 1); code = '11012'; label = "$($thisYear - 1)년 상반기" }
        @{ year = ($thisYear - 1); code = '11013'; label = "$($thisYear - 1)년 1분기" }
    )
    foreach ($c in $candidates) {
        $items = Get-DartFinancials -CorpCode $CorpCode -Year $c.year -FsDiv 'CFS' -ReprtCode $c.code
        if (-not $items) { $items = Get-DartFinancials -CorpCode $CorpCode -Year $c.year -FsDiv 'OFS' -ReprtCode $c.code }
        if (-not $items) { continue }

        $IsCis = @('IS', 'CIS')
        $rev = Find-AccountAddAmounts $items $IsCis @('ifrs-full_Revenue')
        if (-not $rev -or $null -eq $rev.cur) { continue }
        $op = Find-AccountAddAmounts $items $IsCis @('dart_OperatingIncomeLoss', 'ifrs-full_ProfitLossFromOperatingActivities')
        $ni = Find-AccountAddAmounts $items $IsCis @('ifrs-full_ProfitLoss')

        return [PSCustomObject]@{
            label          = $c.label
            revenue        = $rev.cur
            revenuePrior   = $rev.prior
            opIncome       = if ($op) { $op.cur } else { $null }
            opIncomePrior  = if ($op) { $op.prior } else { $null }
            netIncome      = if ($ni) { $ni.cur } else { $null }
            netIncomePrior = if ($ni) { $ni.prior } else { $null }
        }
    }
    return $null
}

function Build-InvestmentStrengths {
    # 매출액/영업이익 등 숫자 지표는 다른 카드(현금흐름/수익성/지표별 점수)에서 확인 가능하므로,
    # 여기서는 숫자 재무수치를 반복하지 않고 정성적인 경쟁력 요소만 나열한다.
    param($Profile, $Analysis)
    $strengths = @()

    if ($Profile) {
        if ($null -ne $Profile.yearsInBusiness -and $Profile.yearsInBusiness -ge 5) {
            $strengths += "업력 $($Profile.yearsInBusiness)년의 사업 노하우와 안정적인 기반을 보유하고 있습니다."
        }
        if ($Profile.patents -and $Profile.patents.Count -gt 0) {
            $strengths += "핵심 기술 특허 등 지식재산권을 보유해 기술 경쟁력을 갖추고 있습니다."
        }
        if ($Profile.customerNames -and $Profile.customerNames.Count -gt 0) {
            $names = ($Profile.customerNames | Select-Object -First 3) -join ', '
            $strengths += "$names 등 우량 거래처를 확보해 매출처가 다변화되어 있습니다."
        }
        $overviewText = if ($Profile.overview) { ($Profile.overview -join ' ') } else { '' }
        $theme = Find-ThemeLabel -Text $overviewText
        if ($theme) { $strengths += "$theme 등 성장 테마를 보유하고 있습니다." }

        if ($Profile.advantages -and $Profile.advantages.Count -gt 0) {
            $strengths += @($Profile.advantages)
        }
    }

    if ($Analysis -and $Analysis.peer -and $Analysis.peer.available) {
        $p = $Analysis.peer
        if ($p.overallRank -le $p.peerCount * 0.34) {
            $strengths += "동종업계 $($p.sector) $($p.peerCount)개사 중 종합 순위 상위권(약 $([math]::Round($p.overallRank))위)에 속해 경쟁 우위를 갖추고 있습니다."
        }
    }

    if ($Analysis -and $Analysis.trend -and $Analysis.trend.available -and $Analysis.trend.overall -eq '개선세') {
        $strengths += "최근 3개년 주요 재무지표가 뚜렷한 개선세를 보이고 있습니다."
    }

    return @($strengths)
}

function Build-KrInvestmentPoints {
    param($Profile, $CorpCode, $Analysis)

    $quarter = Get-KrLatestQuarterMetrics -CorpCode $CorpCode
    $overviewText = if ($Profile -and $Profile.overview) { ($Profile.overview -join ' ') } else { '' }
    $theme = Find-ThemeLabel -Text $overviewText

    $improving = $null
    if ($quarter) {
        if ($null -ne $quarter.opIncome -and $null -ne $quarter.opIncomePrior) {
            $improving = $quarter.opIncome -gt $quarter.opIncomePrior
        } elseif ($null -ne $quarter.revenue -and $null -ne $quarter.revenuePrior) {
            $improving = $quarter.revenue -gt $quarter.revenuePrior
        }
    }

    $headline =
        if ($theme -and $improving -eq $true) { "$theme 로 실적 개선" }
        elseif ($theme -and $improving -eq $false) { "$theme 속 실적 둔화" }
        elseif ($theme) { $theme }
        elseif ($improving -eq $true) { "$($quarter.label) 실적 개선" }
        elseif ($improving -eq $false) { "$($quarter.label) 실적 둔화" }
        else { "최근 실적 동향" }

    $strengths = Build-InvestmentStrengths -Profile $Profile -Analysis $Analysis

    return [PSCustomObject]@{
        available = ($null -ne $quarter -or $overviewText -ne '' -or $strengths.Count -gt 0)
        headline  = $headline
        strengths = @($strengths)
    }
}

function Build-UsInvestmentPoints {
    param($Profile, $Analysis)

    $overviewText = if ($Profile -and $Profile.overview) { ($Profile.overview -join ' ') } else { '' }
    $theme = Find-ThemeLabel -Text $overviewText
    $trend = $Analysis.trend

    $improving = $null
    if ($trend -and $trend.available) { $improving = ($trend.overall -eq '개선세') }

    $headline =
        if ($theme -and $improving -eq $true) { "$theme 로 실적 개선" }
        elseif ($theme -and $improving -eq $false) { "$theme 속 실적 둔화" }
        elseif ($theme) { $theme }
        elseif ($trend -and $trend.available) { "최근 3개년 실적 $($trend.overall)" }
        else { "최근 실적 동향" }

    $strengths = Build-InvestmentStrengths -Profile $Profile -Analysis $Analysis

    return [PSCustomObject]@{
        available = ($null -ne $trend -and $trend.available) -or ($overviewText -ne '') -or ($strengths.Count -gt 0)
        headline  = $headline
        strengths = @($strengths)
    }
}
