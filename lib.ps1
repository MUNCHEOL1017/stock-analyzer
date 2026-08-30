# 데이터 수집 / 분석 함수 모음. server.ps1 에서 dot-source 하여 사용합니다.

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$DataDir = Join-Path $ScriptDir "data"
if (-not (Test-Path $DataDir)) { New-Item -ItemType Directory -Path $DataDir | Out-Null }
$CacheDir = Join-Path $DataDir "cache"
if (-not (Test-Path $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir | Out-Null }

# ---------- 파일 기반 캐시 (엔트리별 별도 파일 - 하나 갱신할 때 전체를 읽고 쓰지 않도록) ----------
# 외부 API(DART/네이버 등)는 대부분 하루 안에 잘 안 바뀌는데 매 요청마다 라이브로 다시 긁어와 응답이
# 느리고(단일스레드 서버에서 특히 체감이 큼) 비공식 API에 불필요한 부하를 준다. 서브디렉터리별로 TTL을
# 다르게 줘서(재무제표는 길게, 시세성 데이터는 짧게) 캐시 적중 시 네트워크 호출 자체를 건너뛴다.
function Get-CachedResult {
    # -NegativeTtlHours를 지정하면 $Fetch가 null/빈 값을 반환했을 때도 그 "실패"를 캐시한다(더 짧은 TTL로).
    # 안 그러면 상장폐지·미제출 등으로 원천적으로 데이터가 없는 대상을 매번 처음부터 다시 실패할 때까지
    # 재시도하게 되는데, 이게 실제로 피어 비교/투자포인트 생성 구간을 몇 초~십수 초씩 잡아먹던 원인이었다.
    param([string]$SubDir, [string]$Key, [double]$TtlHours, [scriptblock]$Fetch, [Nullable[double]]$NegativeTtlHours = $null)
    $dir = Join-Path $CacheDir $SubDir
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $safeKey = ($Key -replace '[^\w\-]', '_')
    $f = Join-Path $dir "$safeKey.json"
    if (Test-Path $f) {
        try {
            $c = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
            $age = (Get-Date) - [datetime]$c.cachedAt
            if ($c.negative) {
                if ($null -ne $NegativeTtlHours -and $age.TotalHours -lt $NegativeTtlHours) { return $null }
            } elseif ($age.TotalHours -lt $TtlHours) {
                return $c.data
            }
        } catch {}
    }
    $data = & $Fetch
    try {
        if ($data) {
            [PSCustomObject]@{ cachedAt = (Get-Date).ToString('o'); data = $data } |
                ConvertTo-Json -Depth 12 | Set-Content -Path $f -Encoding UTF8
        } elseif ($null -ne $NegativeTtlHours) {
            [PSCustomObject]@{ cachedAt = (Get-Date).ToString('o'); negative = $true } |
                ConvertTo-Json -Depth 3 | Set-Content -Path $f -Encoding UTF8
        }
    } catch {}
    return $data
}

# ---------- 공통 유틸 ----------

# Windows에선 curl.exe(내장), Linux 컨테이너에선 curl(확장자 없음)이라 실행 파일 이름이 다르다.
# render.com 배포(Docker/Linux) 대응으로 2026-08-10 추가 — 한 번만 찾아서 재사용.
$script:CurlExeName = if (Get-Command 'curl.exe' -ErrorAction SilentlyContinue) { 'curl.exe' } else { 'curl' }

function Invoke-CurlJson {
    param([string]$Url, [string]$UserAgent, [int]$Retries = 0, [int]$RetryDelaySec = 3)
    for ($attempt = 0; $attempt -le $Retries; $attempt++) {
        $tmp = [System.IO.Path]::GetTempFileName()
        try {
            & $script:CurlExeName -s -A $UserAgent -o $tmp $Url
            if (Test-Path $tmp) {
                $content = Get-Content -Raw -Path $tmp -Encoding UTF8
                if (-not [string]::IsNullOrWhiteSpace($content) -and $content -notmatch '<html') {
                    return $content | ConvertFrom-Json
                }
                if ($content -match '<html') { Write-Warning "SEC 응답이 HTML(오류/제한)입니다: $Url" }
            }
        } catch {
            Write-Warning "Invoke-CurlJson 실패: $($_.Exception.Message)"
        } finally {
            Remove-Item $tmp -ErrorAction SilentlyContinue
        }
        if ($attempt -lt $Retries) { Start-Sleep -Seconds $RetryDelaySec }
    }
    return $null
}

# System.Web.Extensions(JavaScriptSerializer)는 .NET Framework 전용이라 PowerShell Core(Linux
# 컨테이너/render.com)에는 아예 없다. Windows PS5.1에서만 로드를 시도하고, PS Core에서는 아래
# ConvertFrom-JsonCaseSensitive가 대신 -AsHashtable(PS6+ 내장, 대소문자 구분)을 쓴다(2026-08-10).
if ($PSVersionTable.PSVersion.Major -lt 6) {
    Add-Type -AssemblyName System.Web.Extensions -ErrorAction SilentlyContinue
}

function ConvertFrom-JsonCaseSensitive {
    # PS5.1의 ConvertFrom-Json은 키를 대소문자 구분 없이 처리해 SEC XBRL(예: Decimal/decimal)에서 실패함.
    # Windows PS5.1: JavaScriptSerializer(대소문자 구분 Dictionary)로 우회.
    # PowerShell Core(6+, Linux 포함): ConvertFrom-Json -AsHashtable가 PS5.1엔 없는 파라미터라 이걸
    # 대신 쓴다 — 역시 대소문자 구분 Hashtable을 반환해 동일한 문제를 해결함.
    param([string]$Json)
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return $Json | ConvertFrom-Json -AsHashtable
    }
    $ser = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $ser.MaxJsonLength = [int]::MaxValue
    $ser.RecursionLimit = 1000
    return $ser.DeserializeObject($Json)
}

function Invoke-CurlText {
    # 원문 문자열 반환(오류/제한 감지 + 재시도). SEC용 대소문자 구분 파싱에 사용.
    # -AllowHtml: 응답 자체가 정상적으로 HTML인 경우(예: 10-K 문서). 이때는 '<html' 여부가 아니라
    #             SEC 차단 페이지 특유의 문구로만 오류를 판별한다 (일반 '<html' 매칭은 오탐 발생).
    param([string]$Url, [string]$UserAgent, [int]$Retries = 0, [int]$RetryDelaySec = 3, [switch]$AllowHtml)
    for ($attempt = 0; $attempt -le $Retries; $attempt++) {
        $tmp = [System.IO.Path]::GetTempFileName()
        try {
            & $script:CurlExeName -s -A $UserAgent -o $tmp $Url
            if (Test-Path $tmp) {
                $content = Get-Content -Raw -Path $tmp -Encoding UTF8
                $isBlocked = if ($AllowHtml) {
                    $content -match 'Request Rate Threshold Exceeded' -or $content -match 'Undeclared Automated Tool' -or $content -match 'SEC.gov \| '
                } else {
                    $content -match '<html'
                }
                if (-not [string]::IsNullOrWhiteSpace($content) -and -not $isBlocked) {
                    return $content
                }
                if ($isBlocked) { Write-Warning "SEC 응답이 차단/제한 페이지입니다: $Url" }
            }
        } catch {
            Write-Warning "Invoke-CurlText 실패: $($_.Exception.Message)"
        } finally {
            Remove-Item $tmp -ErrorAction SilentlyContinue
        }
        if ($attempt -lt $Retries) { Start-Sleep -Seconds $RetryDelaySec }
    }
    return $null
}

function ToNum($v) {
    if ($null -eq $v) { return $null }
    if ($v -is [string]) {
        if ($v.Trim() -eq "") { return $null }
        $n = 0.0
        if ([double]::TryParse($v.Trim(), [ref]$n)) { return $n }
        return $null
    }
    return [double]$v
}

function Format-Eok($wonValue) {
    # 원 단위 -> 억원 단위 문자열
    if ($null -eq $wonValue) { return "N/A" }
    $eok = [math]::Round($wonValue / 100000000, 1)
    return "{0:N1}억원" -f $eok
}

function Format-UsdBn($usdValue) {
    if ($null -eq $usdValue) { return "N/A" }
    $bn = [math]::Round($usdValue / 1000000000, 2)
    return "{0:N2}십억달러" -f $bn
}

# ---------- 현재 주가 조회 ----------

function Get-KrPrice {
    # 현재가는 "실시간"이어야 하는 값이라 아주 짧게만(5분) 캐시한다 - 오래 캐시하면 오해를 줄 수 있지만,
    # 이 앱은 틱 단위 매매용이 아니라 펀더멘털 분석용이라 5분 정도의 지연은 실질적으로 문제 없고,
    # 같은 종목을 한 요청 안에서 여러 번(본분석+피어 스냅샷) 조회하는 중복 호출을 없애준다.
    param([string]$StockCode)
    if (-not $StockCode) { return $null }
    return Get-CachedResult -SubDir 'kr_price' -Key $StockCode -TtlHours 0.0834 -Fetch {
        Get-KrPriceRaw -StockCode $StockCode
    }
}

function Get-KrPriceRaw {
    # 네이버 금융 비공식 API. 실패 시 $null.
    param([string]$StockCode)
    if (-not $StockCode) { return $null }
    try {
        $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
        $res = Invoke-CurlJson -Url "https://polling.finance.naver.com/api/realtime/domestic/stock/$StockCode" -UserAgent $ua
        if ($res -and $res.datas -and $res.datas.Count -gt 0) {
            $raw = $res.datas[0].closePrice
            if ($raw) { return [double]($raw -replace ',', '') }
        }
    } catch {}
    return $null
}

function Get-NaverStockExtra {
    # 목표주가/업종평균 PER 등은 하루 안에도 자주 바뀌진 않으므로 12시간 캐시.
    param([string]$StockCode)
    if (-not $StockCode) { return $null }
    return Get-CachedResult -SubDir 'naver_extra' -Key $StockCode -TtlHours 12 -Fetch {
        Get-NaverStockExtraRaw -StockCode $StockCode
    }
}

function Get-NaverStockExtraRaw {
    # 네이버 증권 비공식 API. 업종평균 PER, 52주 최고/최저, 애널리스트 목표주가/컨센서스 등
    # 자체 계산 재무데이터(DART)에는 없는 '시장 심리/외부 평가' 지표를 보완용으로 가져옴. 실패해도 전체 분석에는 영향 없음.
    param([string]$StockCode)
    if (-not $StockCode) { return $null }
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
    $result = [PSCustomObject]@{
        sameIndustryPer = $null
        week52High      = $null
        week52Low       = $null
        foreignHoldRate = $null
        targetPrice     = $null
        opinionScore    = $null
    }
    try {
        $detail = Invoke-CurlJson -Url "https://stock.naver.com/api/domestic/detail/$StockCode/detail" -UserAgent $ua
        if ($detail) {
            if ($detail.sameIndustryPer) { $result.sameIndustryPer = [double]$detail.sameIndustryPer }
            if ($detail.week52HighPrice) { $result.week52High = [double]$detail.week52HighPrice }
            if ($detail.week52LowPrice)  { $result.week52Low  = [double]$detail.week52LowPrice }
            if ($detail.frgnHoldRate)    { $result.foreignHoldRate = [double]$detail.frgnHoldRate }
        }
    } catch {}
    try {
        $consensus = Invoke-CurlJson -Url "https://stock.naver.com/api/domestic/detail/$StockCode/consensus" -UserAgent $ua
        if ($consensus) {
            if ($consensus.targetPrice) { $result.targetPrice = [double]$consensus.targetPrice }
            if ($consensus.opinion)     { $result.opinionScore = [double]$consensus.opinion }
        }
    } catch {}
    if ($null -eq $result.sameIndustryPer -and $null -eq $result.week52High -and $null -eq $result.targetPrice) { return $null }
    return $result
}

function Get-UsPrice {
    # Yahoo Finance 차트 엔드포인트(인증 불필요). 실패 시 $null.
    param([string]$Symbol)
    if (-not $Symbol) { return $null }
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
    foreach ($yhost in @('query1','query2')) {
        try {
            $res = Invoke-CurlJson -Url "https://$yhost.finance.yahoo.com/v8/finance/chart/$($Symbol.ToUpper())" -UserAgent $ua
            $price = $res.chart.result[0].meta.regularMarketPrice
            if ($null -ne $price) { return [double]$price }
        } catch {}
    }
    return $null
}

function Get-UsdKrwRate {
    # Yahoo Finance 차트(KRW=X, 인증 불필요). 30분 캐시. 실패 시 $null.
    if ($Global:UsdKrwCache -and ((Get-Date) - $Global:UsdKrwCache.time).TotalMinutes -lt 30) {
        return $Global:UsdKrwCache.rate
    }
    $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
    foreach ($yhost in @('query1', 'query2')) {
        try {
            $res = Invoke-CurlJson -Url "https://$yhost.finance.yahoo.com/v8/finance/chart/KRW=X" -UserAgent $ua
            $rate = $res.chart.result[0].meta.regularMarketPrice
            if ($null -ne $rate) {
                $Global:UsdKrwCache = @{ rate = [double]$rate; time = Get-Date }
                return [double]$rate
            }
        } catch {}
    }
    return $null
}

# ---------- 한국 기업코드 캐시 (DART) ----------

$Global:KrCorpListCache = $null
function Get-KrCorpList {
    # 약 4천 건짜리 JSON이라 매 호출마다 디스크에서 다시 읽고 파싱하면 비용이 크다(피어 분석에서
    # 회사당 1회씩, 즉 요청 하나에 20번 넘게 호출될 수 있음) - 프로세스 생존 동안은 메모리에 담아 재사용.
    if ($null -ne $Global:KrCorpListCache) { return $Global:KrCorpListCache }
    $cacheFile = Join-Path $DataDir "corpcode.json"
    if (Test-Path $cacheFile) {
        $age = (Get-Date) - (Get-Item $cacheFile).LastWriteTime
        if ($age.TotalDays -lt 30) {
            $Global:KrCorpListCache = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
            return $Global:KrCorpListCache
        }
    }
    # $env:TEMP는 Linux(render.com 컨테이너)에 없어 [System.IO.Path]::GetTempPath()로 통일(2026-08-10, 크로스플랫폼).
    $zipPath = Join-Path ([System.IO.Path]::GetTempPath()) ("corpCode_{0}.zip" -f (Get-Random))
    $extractDir = Join-Path ([System.IO.Path]::GetTempPath()) ("corpCodeExtract_{0}" -f (Get-Random))
    try {
        # -TimeoutSec 없으면 응답 없는 연결에 단일 스레드 서버 전체가 멈춤(2026-08-10, render.com 배포 후
        # 이 호출이 응답 없이 걸려 헬스체크까지 타임아웃되는 걸 실제로 발견 — DART API가 render.com의
        # 미국 리전 IP를 느리게 처리하거나 막을 가능성이 있어 보임, 아래 재시도 로직과 별개로 최소한
        # 서버 전체가 멈추는 것만은 반드시 막아야 함).
        Invoke-WebRequest -Uri "https://opendart.fss.or.kr/api/corpCode.xml?crtfc_key=$Global:DartApiKey" -OutFile $zipPath -TimeoutSec 20
        New-Item -ItemType Directory -Path $extractDir | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extractDir)
        [xml]$xml = Get-Content (Join-Path $extractDir "CORPCODE.xml") -Encoding UTF8
        $list = $xml.result.list | Where-Object { $_.stock_code -and $_.stock_code.Trim() -ne "" } | ForEach-Object {
            [PSCustomObject]@{ corp_code = $_.corp_code; corp_name = $_.corp_name; stock_code = $_.stock_code }
        }
        $list | ConvertTo-Json -Depth 3 | Set-Content -Path $cacheFile -Encoding UTF8
        $Global:KrCorpListCache = $list
        return $list
    } catch {
        Write-Warning "DART 기업코드 다운로드 실패: $($_.Exception.Message)"
        if (Test-Path $cacheFile) {
            $Global:KrCorpListCache = Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
            return $Global:KrCorpListCache
        }
        return @()
    } finally {
        Remove-Item $zipPath -ErrorAction SilentlyContinue
        Remove-Item $extractDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# ---------- 미국 티커 (SEC 전체 목록 + 내장 시드) ----------

function Get-UsSeedList {
    # 주요 종목 내장 시드 (한글 별칭 포함). SEC 전체 목록을 못 받아도 항상 사용 가능.
    $seedFile = Join-Path $DataDir "us_tickers_seed.json"
    if (Test-Path $seedFile) {
        try { return @(Get-Content $seedFile -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return @() }
    }
    return @()
}

function Get-UsTickerList {
    # SEC 전체 상장사 목록(www.sec.gov). 성공 시 30일 캐시. 실패 시 빈 배열(검색은 시드로 폴백).
    $cacheFile = Join-Path $DataDir "us_tickers.json"
    if (Test-Path $cacheFile) {
        $age = (Get-Date) - (Get-Item $cacheFile).LastWriteTime
        if ($age.TotalDays -lt 30) {
            return Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json
        }
    }
    # 네거티브 캐시: 최근 실패했으면 10분간 www.sec.gov 재호출을 생략(과도한 요청/지연 방지)
    if ($Global:UsListFailAt -and ((Get-Date) - $Global:UsListFailAt).TotalMinutes -lt 10) {
        return @()
    }
    $raw = Invoke-CurlJson -Url "https://www.sec.gov/files/company_tickers.json" -UserAgent $Global:SecUserAgent
    if (-not $raw) {
        $Global:UsListFailAt = Get-Date
        if (Test-Path $cacheFile) { return Get-Content $cacheFile -Raw -Encoding UTF8 | ConvertFrom-Json }
        return @()
    }
    $list = foreach ($p in $raw.PSObject.Properties) {
        [PSCustomObject]@{
            cik10  = "{0:D10}" -f [int]$p.Value.cik_str
            ticker = $p.Value.ticker
            title  = $p.Value.title
        }
    }
    $list | ConvertTo-Json -Depth 3 | Set-Content -Path $cacheFile -Encoding UTF8
    return $list
}

function Resolve-UsEntry {
    # 티커로 종목 정보(cik10/ticker/title) 조회. 전체 목록 우선, 없으면 시드에서.
    param([string]$Symbol)
    $sym = $Symbol.ToUpper()
    $full = Get-UsTickerList
    $hit = $full | Where-Object { $_.ticker -eq $sym } | Select-Object -First 1
    if ($hit) { return $hit }
    $seed = Get-UsSeedList
    $hit = $seed | Where-Object { $_.ticker -eq $sym } | Select-Object -First 1
    if ($hit) { return [PSCustomObject]@{ cik10 = $hit.cik10; ticker = $hit.ticker; title = $hit.title } }
    return $null
}

# ---------- 검색 ----------

function Search-Stocks {
    param([string]$Query)
    $q = $Query.Trim()
    $result = [ordered]@{ kr = @(); us = @(); usUnavailable = $false }
    if ($q -eq "") { return $result }

    $krList = Get-KrCorpList
    $krMatches = @($krList | Where-Object { $_.corp_name -like "*$q*" -or $_.stock_code -eq $q } | Select-Object -First 10)
    $result.kr = $krMatches

    $qUpper = $q.ToUpper()
    $seen = @{}
    $usMatches = @()

    # 1) 내장 시드(한글 별칭 포함) 우선 매칭 — 항상 사용 가능
    foreach ($s in (Get-UsSeedList)) {
        $aliasHit = $false
        if ($s.aliases) { $aliasHit = @($s.aliases | Where-Object { $_ -like "*$q*" }).Count -gt 0 }
        if ($s.ticker -eq $qUpper -or $s.title -like "*$q*" -or $aliasHit) {
            if (-not $seen.ContainsKey($s.ticker)) {
                $usMatches += [PSCustomObject]@{ cik10 = $s.cik10; ticker = $s.ticker; title = $s.title }
                $seen[$s.ticker] = $true
            }
        }
    }

    # 2) SEC 전체 목록 매칭(있을 때)
    $usList = Get-UsTickerList
    if ($usList -and $usList.Count -gt 0) {
        foreach ($u in ($usList | Where-Object { $_.ticker -eq $qUpper -or $_.title -like "*$q*" } | Select-Object -First 10)) {
            if (-not $seen.ContainsKey($u.ticker)) {
                $usMatches += [PSCustomObject]@{ cik10 = $u.cik10; ticker = $u.ticker; title = $u.title }
                $seen[$u.ticker] = $true
            }
        }
    } elseif ($usMatches.Count -eq 0) {
        # 전체 목록도 없고 시드 매칭도 없을 때만 '일시적으로 사용 불가' 안내
        $result.usUnavailable = $true
    }

    $result.us = @($usMatches | Select-Object -First 10)
    return $result
}

# ---------- 한국 종목: 재무데이터 ----------

function Get-DartFinancials {
    # $ReprtCode: 11011=사업보고서(연간), 11012=반기보고서, 11013=1분기보고서, 11014=3분기보고서
    param([string]$CorpCode, [int]$Year, [string]$FsDiv, [string]$ReprtCode = '11011')
    $url = "https://opendart.fss.or.kr/api/fnlttSinglAcntAll.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bsns_year=$Year&reprt_code=$ReprtCode&fs_div=$FsDiv"
    try {
        $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15
        if ($res.status -eq '000' -and $res.list -and $res.list.Count -gt 0) { return $res.list }
        return $null
    } catch {
        return $null
    }
}

function Get-KrProfitabilityIndicators {
    # 재무제표 확정 연도 데이터라 Get-KrYearMetrics와 동일하게 72시간 캐시.
    param([string]$CorpCode, [int]$Year, [string]$ReprtCode = '11011')
    return Get-CachedResult -SubDir 'dart_indicators' -Key "${CorpCode}_${Year}_${ReprtCode}" -TtlHours 72 -NegativeTtlHours 24 -Fetch {
        Get-KrProfitabilityIndicatorsRaw -CorpCode $CorpCode -Year $Year -ReprtCode $ReprtCode
    }
}

function Get-KrProfitabilityIndicatorsRaw {
    # DART가 자체 계산해 제공하는 수익성지표(fnlttSinglIndx, idx_cl_code=M210000)에서
    # 판관비율/총자산영업이익률만 뽑아옴. fnlttSinglAcntAll에는 없는 지표라 별도 API 호출이 필요.
    param([string]$CorpCode, [int]$Year, [string]$ReprtCode = '11011')
    $url = "https://opendart.fss.or.kr/api/fnlttSinglIndx.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bsns_year=$Year&reprt_code=$ReprtCode&idx_cl_code=M210000"
    try {
        $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15
        if ($res.status -ne '000' -or -not $res.list) { return $null }
        $sga = $res.list | Where-Object { $_.idx_code -eq 'M211800' } | Select-Object -First 1
        $roaOp = $res.list | Where-Object { $_.idx_code -eq 'M212000' } | Select-Object -First 1
        return [PSCustomObject]@{
            sgaRatio     = if ($sga -and $sga.idx_val -ne $null -and $sga.idx_val -ne '') { [double]$sga.idx_val / 100.0 } else { $null }
            roaOperating = if ($roaOp -and $roaOp.idx_val -ne $null -and $roaOp.idx_val -ne '') { [double]$roaOp.idx_val / 100.0 } else { $null }
        }
    } catch {
        return $null
    }
}

function Find-Account {
    # $SjDiv 는 문자열 또는 문자열 배열(여러 구분 동시 조회). 손익은 IS·CIS 모두 봐야 함.
    param($Items, [string[]]$SjDiv, [string[]]$AccountIds, [string[]]$NameContains = @())
    $candidates = $Items | Where-Object { $SjDiv -contains $_.sj_div -and $AccountIds -contains $_.account_id }
    if (-not $candidates -and $NameContains.Count -gt 0) {
        $candidates = $Items | Where-Object {
            $row = $_
            $SjDiv -contains $row.sj_div -and (($NameContains | Where-Object { $row.account_nm -like "*$_*" }).Count -gt 0)
        }
    }
    $item = $candidates | Select-Object -First 1
    if ($item) { return ToNum $item.thstrm_amount }
    return $null
}

$Global:AccountGapLogPath = Join-Path $DataDir "account_gaps.log"
function Write-AccountGapLog {
    # 은행/증권 등 특정 업종에서만 계정명이 달라 못 찾는 문제(이번 세션에 반복된 유형)를,
    # 새 종목을 수동으로 테스트해봐야만 알 수 있는 게 아니라 로그로 미리 드러나게 한다.
    param([string]$CorpCode, [string]$Field)
    try {
        $line = "$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss')) corp_code=$CorpCode field=$Field"
        Add-Content -Path $Global:AccountGapLogPath -Value $line -Encoding UTF8
    } catch {}
}

function Find-AccountLogged {
    # Find-Account를 감싸서, 못 찾았을 때(=null) 계정명 힌트를 남긴다. 은행/증권처럼 계정 구조가
    # 아예 달라 늘 null인 경우까지 매번 로그를 남기면 노이즈가 되므로, 이 세션에서 실제로 문제였던
    # 핵심 필드(매출액/현금성자산 등)에만 선별적으로 붙인다.
    param($Items, [string[]]$SjDiv, [string[]]$AccountIds, [string[]]$NameContains = @(), [string]$CorpCode, [string]$Field)
    $result = Find-Account $Items $SjDiv $AccountIds $NameContains
    if ($null -eq $result) { Write-AccountGapLog -CorpCode $CorpCode -Field $Field }
    return $result
}

function Find-AccountAddAmounts {
    # 분기/반기 보고서 전용: 당기누적(thstrm_add_amount)과 전기누적(frmtrm_add_amount)을 함께 반환 (전년동기 비교용)
    param($Items, [string[]]$SjDiv, [string[]]$AccountIds)
    $item = $Items | Where-Object { $SjDiv -contains $_.sj_div -and $AccountIds -contains $_.account_id } | Select-Object -First 1
    if ($item) {
        return [PSCustomObject]@{ cur = ToNum $item.thstrm_add_amount; prior = ToNum $item.frmtrm_add_amount }
    }
    return $null
}

function Get-KrYearMetrics {
    # 재무제표 확정 연도 데이터는 짧은 시간 안에 잘 안 바뀌므로 72시간 캐시(같은 종목 재조회 시 DART 호출을 건너뜀).
    # 회사가 기재정정을 내는 경우는 드물게 있지만, 그마저도 3일 안에는 대체로 반영됨.
    param([string]$CorpCode, [int]$Year)
    $data = Get-CachedResult -SubDir 'dart_year' -Key "${CorpCode}_${Year}" -TtlHours 72 -NegativeTtlHours 24 -Fetch {
        Get-KrYearMetricsRaw -CorpCode $CorpCode -Year $Year
    }
    # JSON 캐시를 거치면 [datetime]이 문자열로 역직렬화되므로(캐시 적중 시), 날짜 연산을 쓰는
    # 다운스트림(Build-ValuationTrend 등)이 깨지지 않도록 다시 [datetime]으로 되돌린다.
    if ($data -and $data.periodEndDate) { $data.periodEndDate = [datetime]$data.periodEndDate }
    return $data
}

function Get-KrYearMetricsRaw {
    # 정규화 raw 레코드 반환 (analysis.ps1 엔진 입력 스키마)
    param([string]$CorpCode, [int]$Year)
    $items = Get-DartFinancials -CorpCode $CorpCode -Year $Year -FsDiv 'CFS'
    $fsUsed = 'CFS'
    if (-not $items) {
        $items = Get-DartFinancials -CorpCode $CorpCode -Year $Year -FsDiv 'OFS'
        $fsUsed = 'OFS'
    }
    if (-not $items) { return $null }

    $assets      = Find-AccountLogged $items 'BS' @('ifrs-full_Assets') @() -CorpCode $CorpCode -Field 'assets'
    $liabilities = Find-AccountLogged $items 'BS' @('ifrs-full_Liabilities') @() -CorpCode $CorpCode -Field 'liabilities'
    $equity      = Find-AccountLogged $items 'BS' @('ifrs-full_Equity') @() -CorpCode $CorpCode -Field 'equity'
    $ownersEquity= Find-Account $items 'BS' @('ifrs-full_EquityAttributableToOwnersOfParent')
    $curAssets   = Find-Account $items 'BS' @('ifrs-full_CurrentAssets')
    $curLiab     = Find-Account $items 'BS' @('ifrs-full_CurrentLiabilities')
    # 은행/금융지주 등은 '현금및현금성자산' 대신 예치금과 합쳐 별도 계정(dart_CashAndDuefromBanks, '현금및예치금' 계열)으로 표시하는 경우가 많아 보조 계정ID/계정명으로 매칭
    $cashEquiv   = Find-AccountLogged $items 'BS' @('ifrs-full_CashAndCashEquivalents', 'dart_CashAndDuefromBanks') @('현금및현금성자산','현금및예치금','현금 및 예치금','현금 및 상각후원가측정예치금') -CorpCode $CorpCode -Field 'cashEquiv'
    $shortTermFin= Find-Account $items 'BS' @('ifrs-full_ShorttermDepositsNotClassifiedAsCashEquivalents')
    # 유보율(=(자본잉여금+이익잉여금)/자본금) 계산용 - 재무상태표(자본) 항목
    $commonStock      = Find-Account $items 'BS' @('ifrs-full_IssuedCapital') @('자본금')
    $capitalSurplus   = Find-Account $items 'BS' @('ifrs-full_SharePremium') @('자본잉여금')
    $retainedEarnings = Find-Account $items 'BS' @('ifrs-full_RetainedEarnings') @('이익잉여금')
    # 차입금 합계 (계정명 기반)
    $borrowings = 0.0
    $hasBorrow = $false
    foreach ($it in ($items | Where-Object { $_.sj_div -eq 'BS' -and ($_.account_nm -like '*차입금*' -or $_.account_nm -like '*사채*') })) {
        $b = ToNum $it.thstrm_amount
        if ($null -ne $b) { $borrowings += $b; $hasBorrow = $true }
    }
    if (-not $hasBorrow) { $borrowings = $null }

    # 손익 계정은 별도 손익계산서(IS) 또는 포괄손익계산서(CIS)에 실릴 수 있어 둘 다 조회
    $IsCis = @('IS','CIS')
    $revenue     = Find-AccountLogged $items $IsCis @('ifrs-full_Revenue') @('매출액','수익(매출액)','영업수익') -CorpCode $CorpCode -Field 'revenue'
    $costOfSales = Find-Account $items $IsCis @('ifrs-full_CostOfSales')
    $grossProfit = Find-Account $items $IsCis @('ifrs-full_GrossProfit')
    if ($null -eq $grossProfit -and $null -ne $revenue -and $null -ne $costOfSales) { $grossProfit = $revenue - $costOfSales }
    $opIncome    = Find-AccountLogged $items $IsCis @('dart_OperatingIncomeLoss','ifrs-full_ProfitLossFromOperatingActivities') @('영업이익') -CorpCode $CorpCode -Field 'operatingIncome'
    $pretaxIncome = Find-Account $items $IsCis @('ifrs-full_ProfitLossBeforeTax') @('법인세비용차감전순이익', '법인세차감전순이익', '경상이익')
    $netIncome   = Find-AccountLogged $items $IsCis @('ifrs-full_ProfitLoss') @('당기순이익') -CorpCode $CorpCode -Field 'netIncome'
    $ownersNI    = Find-Account $items $IsCis @('ifrs-full_ProfitLossAttributableToOwnersOfParent')
    if ($null -eq $ownersNI) { $ownersNI = $netIncome }
    $eps         = Find-Account $items $IsCis @('ifrs-full_BasicEarningsLossPerShare','ifrs-full_BasicAndDilutedEarningsLossPerShare','ifrs-full_DilutedEarningsLossPerShare') @('주당이익','주당순이익')
    $financeCost = Find-Account $items $IsCis @('ifrs-full_FinanceCosts') @('금융비용','이자비용')

    # EBITDA(=영업이익+감가상각비+무형자산상각비) 계산용 - 영업활동현금흐름 조정 항목에 보통 별도로 표시됨
    $depre = Find-Account $items 'CF' @('ifrs-full_DepreciationExpense') @('감가상각비','유형자산감가상각비')
    $amort = Find-Account $items 'CF' @('ifrs-full_AmortisationExpense') @('무형자산상각비','상각비')
    $depAmort = $null
    if ($null -ne $depre -or $null -ne $amort) {
        $depAmort = 0.0
        if ($null -ne $depre) { $depAmort += [math]::Abs($depre) }
        if ($null -ne $amort) { $depAmort += [math]::Abs($amort) }
    }

    $ocf = Find-Account $items 'CF' @('ifrs-full_CashFlowsFromUsedInOperatingActivities')
    $icf = Find-Account $items 'CF' @('ifrs-full_CashFlowsFromUsedInInvestingActivities')
    $fcfFin = Find-Account $items 'CF' @('ifrs-full_CashFlowsFromUsedInFinancingActivities')
    $endCash = Find-Account $items 'CF' @('dart_CashAndCashEquivalentsAtEndOfPeriodCf')
    $capexPPE = Find-Account $items 'CF' @('ifrs-full_PurchaseOfPropertyPlantAndEquipmentClassifiedAsInvestingActivities')
    $capexInt = Find-Account $items 'CF' @('ifrs-full_PurchaseOfIntangibleAssetsClassifiedAsInvestingActivities')
    $capex = $null
    if ($null -ne $capexPPE -or $null -ne $capexInt) {
        $capex = 0.0
        if ($null -ne $capexPPE) { $capex += $capexPPE }
        if ($null -ne $capexInt) { $capex += $capexInt }
    }
    $dividends = Find-Account $items 'CF' @('ifrs-full_DividendsPaidClassifiedAsFinancingActivities') @('배당금의지급','배당금지급')
    if ($null -ne $dividends) { $dividends = [math]::Abs($dividends) }
    # 자사주 매입(현금흐름표 재무활동) 및 보유 잔액(재무상태표) - 주주환원 이력 판단용
    $treasuryPurchase = Find-Account $items 'CF' @('ifrs-full_PaymentsForRepurchaseOfEquityClassifiedAsFinancingActivities') @('자기주식의 취득','자기주식의취득','자기주식취득')
    if ($null -ne $treasuryPurchase) { $treasuryPurchase = [math]::Abs($treasuryPurchase) }
    $treasuryBalance = Find-Account $items 'BS' @('ifrs-full_TreasuryShares') @('자기주식')
    if ($null -ne $treasuryBalance) { $treasuryBalance = [math]::Abs($treasuryBalance) }
    # 이자비용: 현금흐름표의 '이자의 지급'이 우선, 없으면 손익계산서의 금융비용으로 대체
    $interestPaid = Find-Account $items 'CF' @('ifrs-full_InterestPaidClassifiedAsOperatingActivities') @('이자의 지급','이자지급')
    if ($null -eq $interestPaid) { $interestPaid = $financeCost }
    if ($null -ne $interestPaid) { $interestPaid = [math]::Abs($interestPaid) }

    [PSCustomObject]@{
        year            = $Year
        # 한국 상장사는 대부분 결산월이 12월이라 사업연도 말일을 12/31로 근사한다(과거 연도별 밸류에이션 추이 계산용).
        periodEndDate   = [datetime]::new($Year, 12, 31)
        fsUsed          = $fsUsed
        assets          = $assets
        liabilities     = $liabilities
        equity          = $equity
        ownersEquity    = $ownersEquity
        currentAssets   = $curAssets
        currentLiab     = $curLiab
        cashEquiv       = $cashEquiv
        shortTermFin    = $shortTermFin
        borrowings      = $borrowings
        commonStock     = $commonStock
        capitalSurplus  = $capitalSurplus
        retainedEarnings = $retainedEarnings
        depreciationAmortization = $depAmort
        revenue         = $revenue
        grossProfit     = $grossProfit
        operatingIncome = $opIncome
        pretaxIncome    = $pretaxIncome
        netIncome       = $netIncome
        ownersNetIncome = $ownersNI
        ocf             = $ocf
        icf             = $icf
        fcfFinancing    = $fcfFin
        capex           = $capex
        dividendsPaid   = $dividends
        interestExpense = $interestPaid
        endCash         = $endCash
        eps             = $eps
        treasuryStockPurchased = $treasuryPurchase
        treasuryStockBalance   = $treasuryBalance
        # 판관비율/총자산영업이익률(DART 자체 산출)은 여기서 매년 조회하면 API 호출이 3배로 늘어 응답이 느려지므로
        # 자리만 비워두고, Get-KrOverview에서 최신 연도 1건만 별도로 채운다.
        sgaRatio        = $null
        roaOperating    = $null
    }
}

function Get-KrDisclosures {
    param([string]$CorpCode)
    return @(Get-CachedResult -SubDir 'kr_disclosures' -Key $CorpCode -TtlHours 6 -Fetch {
        Get-KrDisclosuresRaw -CorpCode $CorpCode
    })
}

function Get-KrDisclosuresRaw {
    param([string]$CorpCode)
    $end = Get-Date
    $begin = $end.AddDays(-120)
    $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bgn_de=$($begin.ToString('yyyyMMdd'))&end_de=$($end.ToString('yyyyMMdd'))&page_count=20"
    try {
        $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15
        if ($res.status -ne '000' -or -not $res.list) { return @() }
        return $res.list | Sort-Object rcept_dt -Descending | Select-Object -First 15 | ForEach-Object {
            [PSCustomObject]@{
                date  = $_.rcept_dt
                title = $_.report_nm
                flag  = $_.rm
                url   = "https://dart.fss.or.kr/dsaf001/main.do?rcpNo=$($_.rcept_no)"
            }
        }
    } catch {
        return @()
    }
}

function Get-KrOverview {
    param([string]$CorpCode)

    $thisYear = (Get-Date).Year
    $candidateYears = @(($thisYear - 1), ($thisYear - 2), ($thisYear - 3), ($thisYear - 4), ($thisYear - 5))
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    function _t($label) { try { Write-StartupLog "  [타이밍] $label : $($sw.ElapsedMilliseconds)ms" } catch {} }

    $rawYears = @()
    foreach ($y in $candidateYears) {
        $m = Get-KrYearMetrics -CorpCode $CorpCode -Year $y
        if ($m) { $rawYears += $m }
        if ($rawYears.Count -ge 3) { break }
    }
    _t "연도별 재무데이터(3개년)"

    if ($rawYears.Count -eq 0) {
        return @{ ok = $false; error = "재무데이터를 찾을 수 없습니다. (최근 사업보고서 미제출 또는 corp_code 오류)" }
    }

    # 판관비율/총자산영업이익률(DART 자체 산출 지표)은 최신 연도 1건만 조회 - 연도별로 조회하면 API 호출이 3배로 늘어 응답이 느려짐
    try {
        $profRatios = Get-KrProfitabilityIndicators -CorpCode $CorpCode -Year $rawYears[0].year
        if ($profRatios) {
            $rawYears[0].sgaRatio = $profRatios.sgaRatio
            $rawYears[0].roaOperating = $profRatios.roaOperating
        }
    } catch { Write-Warning "판관비율/총자산영업이익률 조회 실패: $($_.Exception.Message)" }
    _t "판관비율/총자산영업이익률"

    $krList = Get-KrCorpList
    _t "기업코드 목록"
    $info = $krList | Where-Object { $_.corp_code -eq $CorpCode } | Select-Object -First 1
    $name = if ($info) { $info.corp_name } else { $CorpCode }
    $code = if ($info) { $info.stock_code } else { "" }

    $price = Get-KrPrice -StockCode $code
    _t "현재가"
    $disclosures = Get-KrDisclosures -CorpCode $CorpCode
    $disclosures = Tag-KrIssues -Disclosures $disclosures
    _t "공시목록"
    $analysis = Build-FullAnalysis -RawYears $rawYears -Price $price -Market 'KR'
    _t "분석엔진(Build-FullAnalysis)"

    # 네이버 증권 보완 데이터(업종평균 PER/52주 최고·최저/외국인보유율/애널리스트 목표주가)
    try {
        $naverExtra = Get-NaverStockExtra -StockCode $code
        if ($naverExtra) {
            $analysis.valuation.sameIndustryPer = $naverExtra.sameIndustryPer
            $analysis.valuation.week52High = $naverExtra.week52High
            $analysis.valuation.week52Low = $naverExtra.week52Low
            $analysis.valuation.foreignHoldRate = $naverExtra.foreignHoldRate
            $analysis.valuation.targetPrice = $naverExtra.targetPrice
            $analysis.valuation.opinionScore = $naverExtra.opinionScore
            Add-NaverExtraNarrative -Analysis $analysis -Extra $naverExtra
        }
    } catch { Write-Warning "네이버 증권 보완 데이터 조회 실패: $($_.Exception.Message)" }
    _t "네이버 보완데이터"

    # 동종업계 순위 (있으면) 계산 후 종합의견에 반영
    try {
        $peer = Build-PeerAnalysis -Market 'KR' -SelfKey $CorpCode -SelfDerived $analysis.derived -SelfValuation $analysis.valuation
        $analysis.peer = $peer
        Add-PeerNarrative -Analysis $analysis -Peer $peer
    } catch { Write-Warning "피어 분석 실패(KR): $($_.Exception.Message)" }
    _t "피어 분석"

    # 다년도 밸류에이션(PER/PBR) 추이 - 과거 사업연도 말 주가를 조회해 "이익은 줄었는데 배수는 계속 오르는지" 판단
    try {
        $priceHist = Get-KrDailyPrices -StockCode $code -Days 900
        $valTrend = Build-ValuationTrend -Derived $analysis.derived -PriceHistory $priceHist
        if ($valTrend) {
            $analysis.valuationTrend = $valTrend
            Add-ValuationTrendNarrative -Analysis $analysis -ValTrend $valTrend
        }
    } catch { Write-Warning "밸류에이션 추이 계산 실패(KR): $($_.Exception.Message)" }
    _t "밸류에이션 추이"

    $profile = $null
    try { $profile = Build-KrCompanyProfile -CorpCode $CorpCode -Name $name } catch { Write-Warning "기업개요 실패(KR): $($_.Exception.Message)" }
    _t "기업개요"

    $keyIssuesKr = @()
    try { $keyIssuesKr = Get-KrKeyIssues -CorpCode $CorpCode } catch { Write-Warning "1년 이슈 조회 실패(KR): $($_.Exception.Message)" }
    _t "1년 이슈"

    # 합병 등 지배구조 리스크 공시가 실제 큰 주가 충격을 동반했는지 확인해, 있으면 종합의견 최상단에 노출
    try {
        $riskEvents = Get-KrDisclosureRiskEvents -StockCode $code -KeyIssues $keyIssuesKr
        if ($riskEvents.Count -gt 0) {
            $analysis.riskEvents = $riskEvents
            Add-RiskEventNarrative -Analysis $analysis -RiskEvents $riskEvents -KeyIssues $keyIssuesKr
        }
    } catch { Write-Warning "리스크 이벤트 분석 실패(KR): $($_.Exception.Message)" }
    _t "리스크 이벤트"

    $investmentPoints = $null
    try { $investmentPoints = Build-KrInvestmentPoints -Profile $profile -CorpCode $CorpCode -Analysis $analysis } catch { Write-Warning "투자포인트 생성 실패(KR): $($_.Exception.Message)" }
    _t "투자포인트"

    return @{
        ok = $true
        market = "KR"
        name = $name
        code = $code
        corpCode = $CorpCode
        priceInfo = @{ price = $price; currency = "원"; asOf = (Get-Date).ToString('yyyy-MM-dd') }
        disclosures = $disclosures
        analysis = $analysis
        profile = $profile
        keyIssues = $keyIssuesKr
        investmentPoints = $investmentPoints
    }
}

# ---------- 미국 종목: 재무데이터 (SEC EDGAR) ----------

function Get-UsGaapAnnual {
    # $Facts 는 ConvertFrom-JsonCaseSensitive 결과(중첩 Dictionary). us-gaap 태그의 연간 값을 반환.
    # $Unit: 'USD'(금액) 또는 'USD/shares'(EPS) 등 units 하위 키.
    param($Facts, [string[]]$TagCandidates, [string]$Unit = 'USD')
    $factsRoot = $Facts['facts']
    if (-not $factsRoot) { return @() }
    $gaap = $factsRoot['us-gaap']
    if (-not $gaap) { return @() }

    $best = @()
    $bestEnd = $null
    foreach ($tag in $TagCandidates) {
        if (-not $gaap.ContainsKey($tag)) { continue }
        $units = $gaap[$tag]['units']
        if (-not $units -or -not $units.ContainsKey($Unit)) { continue }
        $usd = @($units[$Unit])
        if ($usd.Count -eq 0) { continue }

        # 각 사실(dictionary)을 필요한 필드만 담은 PSCustomObject로 변환 (하위 코드 호환)
        # JavaScriptSerializer의 Dictionary는 없는 키 인덱싱 시 예외 -> ContainsKey로 안전 접근
        $recs = foreach ($u in $usd) {
            [PSCustomObject]@{
                end   = if ($u.ContainsKey('end'))   { $u['end'] }   else { $null }
                val   = if ($u.ContainsKey('val'))   { $u['val'] }   else { $null }
                start = if ($u.ContainsKey('start')) { $u['start'] } else { $null }
                filed = if ($u.ContainsKey('filed')) { $u['filed'] } else { $null }
                form  = if ($u.ContainsKey('form'))  { $u['form'] }  else { $null }
            }
        }

        $annual = @($recs | Where-Object { $_.form -eq '10-K' })
        if ($annual.Count -eq 0) { $annual = @($recs) }

        $hasStart = @($annual | Where-Object { $_.start })
        if ($hasStart.Count -gt 0) {
            $annual = @($annual | Where-Object {
                if ($_.start) {
                    ([datetime]$_.end - [datetime]$_.start).Days -ge 300
                } else { $true }
            })
        }
        if ($annual.Count -eq 0) { continue }

        $grouped = $annual | Group-Object end | ForEach-Object {
            $_.Group | Sort-Object filed -Descending | Select-Object -First 1
        }
        $sorted = @($grouped | Sort-Object end -Descending)
        if ($sorted.Count -eq 0) { continue }

        # 여러 후보 태그 중 '가장 최근 데이터'를 가진 것을 선택 (태그 변경 이력 대응)
        $thisEnd = [datetime]$sorted[0].end
        if ($null -eq $bestEnd -or $thisEnd -gt $bestEnd) {
            $best = $sorted
            $bestEnd = $thisEnd
        }
    }
    return $best
}

function Get-UsOverview {
    param([string]$Symbol)

    $entry = Resolve-UsEntry -Symbol $Symbol
    if (-not $entry) {
        return @{ ok = $false; error = "티커를 찾을 수 없습니다: $Symbol (미국 종목은 티커 또는 영문/한글 종목명으로 검색하세요)" }
    }

    $factsText = Invoke-CurlText -Url "https://data.sec.gov/api/xbrl/companyfacts/CIK$($entry.cik10).json" -UserAgent $Global:SecUserAgent -Retries 2 -RetryDelaySec 3
    if (-not $factsText) {
        return @{ ok = $false; error = "SEC EDGAR가 일시적으로 요청을 제한하고 있어 $($entry.ticker)($($entry.title))의 재무데이터를 받지 못했습니다. 10~15초 후 다시 시도해 주세요. (SEC 공정접근정책상 짧은 시간 내 반복 요청 시 일시 차단됩니다)" }
    }
    try {
        $facts = ConvertFrom-JsonCaseSensitive -Json $factsText
    } catch {
        return @{ ok = $false; error = "SEC 재무데이터 파싱 실패: $($_.Exception.Message)" }
    }

    $assetsA      = Get-UsGaapAnnual $facts @('Assets')
    $liabA        = Get-UsGaapAnnual $facts @('Liabilities')
    $equityA      = Get-UsGaapAnnual $facts @('StockholdersEquity','StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest')
    $curAssetsA   = Get-UsGaapAnnual $facts @('AssetsCurrent')
    $curLiabA     = Get-UsGaapAnnual $facts @('LiabilitiesCurrent')
    $revenueA     = Get-UsGaapAnnual $facts @('Revenues','RevenueFromContractWithCustomerExcludingAssessedTax','RevenueFromContractWithCustomerIncludingAssessedTax')
    $grossA       = Get-UsGaapAnnual $facts @('GrossProfit')
    $opIncomeA    = Get-UsGaapAnnual $facts @('OperatingIncomeLoss')
    $pretaxA      = Get-UsGaapAnnual $facts @('IncomeLossFromContinuingOperationsBeforeIncomeTaxesExtraordinaryItemsNoncontrollingInterest','IncomeLossFromContinuingOperationsBeforeIncomeTaxesMinorityInterestAndIncomeLossFromEquityMethodInvestments')
    $netIncomeA   = Get-UsGaapAnnual $facts @('NetIncomeLoss')
    $ocfA         = Get-UsGaapAnnual $facts @('NetCashProvidedByUsedInOperatingActivities','NetCashProvidedByUsedInOperatingActivitiesContinuingOperations')
    $icfA         = Get-UsGaapAnnual $facts @('NetCashProvidedByUsedInInvestingActivities','NetCashProvidedByUsedInInvestingActivitiesContinuingOperations')
    $fcfA         = Get-UsGaapAnnual $facts @('NetCashProvidedByUsedInFinancingActivities','NetCashProvidedByUsedInFinancingActivitiesContinuingOperations')
    $capexA       = Get-UsGaapAnnual $facts @('PaymentsToAcquirePropertyPlantAndEquipment','PaymentsToAcquireProductiveAssets')
    $divA         = Get-UsGaapAnnual $facts @('PaymentsOfDividendsCommonStock','PaymentsOfDividends')
    $buybackA     = Get-UsGaapAnnual $facts @('PaymentsForRepurchaseOfCommonStock','PaymentsForRepurchaseOfEquity')
    $treasuryBalA = Get-UsGaapAnnual $facts @('TreasuryStockValue','TreasuryStockCommonValue')
    $interestA    = Get-UsGaapAnnual $facts @('InterestExpense','InterestExpenseDebt','InterestPaidNet')
    $cashA        = Get-UsGaapAnnual $facts @('CashAndCashEquivalentsAtCarryingValue')
    $epsA         = Get-UsGaapAnnual $facts @('EarningsPerShareBasic','EarningsPerShareBasicAndDiluted','EarningsPerShareDiluted') 'USD/shares'
    $depAmortA    = Get-UsGaapAnnual $facts @('DepreciationDepletionAndAmortization','DepreciationAmortizationAndAccretionNet','DepreciationAndAmortization')

    function ValAt($arr, $idx) { if ($arr.Count -gt $idx) { return ToNum $arr[$idx].val } else { return $null } }
    # 연도(end) 기준 정렬 매칭: assets 기준 연도에 맞춰 각 지표에서 같은 end를 찾아옴
    function ValByEnd($arr, $end) {
        if (-not $end) { return $null }
        $hit = $arr | Where-Object { $_.end -eq $end } | Select-Object -First 1
        if ($hit) { return ToNum $hit.val }
        return $null
    }

    $rawYears = @()
    for ($i = 0; $i -lt 3; $i++) {
        if ($assetsA.Count -le $i) { break }
        $yearEnd = $assetsA[$i].end
        if (-not $yearEnd) { continue }
        $capexRaw = ValByEnd $capexA $yearEnd
        $divRaw = ValByEnd $divA $yearEnd
        $intRaw = ValByEnd $interestA $yearEnd
        $buybackRaw = ValByEnd $buybackA $yearEnd
        $treasuryBalRaw = ValByEnd $treasuryBalA $yearEnd
        $depAmortRaw = ValByEnd $depAmortA $yearEnd
        $rawYears += [PSCustomObject]@{
            year            = ([datetime]$yearEnd).Year
            periodEndDate   = [datetime]$yearEnd
            fsUsed          = '10-K'
            assets          = ValAt $assetsA $i
            liabilities     = ValByEnd $liabA $yearEnd
            equity          = ValByEnd $equityA $yearEnd
            ownersEquity    = $null
            currentAssets   = ValByEnd $curAssetsA $yearEnd
            currentLiab     = ValByEnd $curLiabA $yearEnd
            cashEquiv       = ValByEnd $cashA $yearEnd
            shortTermFin    = $null
            borrowings      = $null
            revenue         = ValByEnd $revenueA $yearEnd
            grossProfit     = ValByEnd $grossA $yearEnd
            operatingIncome = ValByEnd $opIncomeA $yearEnd
            pretaxIncome    = ValByEnd $pretaxA $yearEnd
            netIncome       = ValByEnd $netIncomeA $yearEnd
            ownersNetIncome = ValByEnd $netIncomeA $yearEnd
            ocf             = ValByEnd $ocfA $yearEnd
            icf             = ValByEnd $icfA $yearEnd
            fcfFinancing    = ValByEnd $fcfA $yearEnd
            capex           = if ($null -ne $capexRaw) { [math]::Abs($capexRaw) } else { $null }
            dividendsPaid   = if ($null -ne $divRaw) { [math]::Abs($divRaw) } else { $null }
            interestExpense = if ($null -ne $intRaw) { [math]::Abs($intRaw) } else { $null }
            endCash         = ValByEnd $cashA $yearEnd
            eps             = ValByEnd $epsA $yearEnd
            treasuryStockPurchased = if ($null -ne $buybackRaw) { [math]::Abs($buybackRaw) } else { $null }
            treasuryStockBalance   = if ($null -ne $treasuryBalRaw) { [math]::Abs($treasuryBalRaw) } else { $null }
            depreciationAmortization = if ($null -ne $depAmortRaw) { [math]::Abs($depAmortRaw) } else { $null }
        }
    }

    if ($rawYears.Count -eq 0) {
        return @{ ok = $false; error = "SEC XBRL 데이터에서 재무 항목을 찾지 못했습니다." }
    }

    $disclosures = @()
    $keyIssuesUs = @()
    $subText = Invoke-CurlText -Url "https://data.sec.gov/submissions/CIK$($entry.cik10).json" -UserAgent $Global:SecUserAgent -Retries 1 -RetryDelaySec 2
    if ($subText) {
        try {
            $submissions = ConvertFrom-JsonCaseSensitive -Json $subText
            $rec = $submissions['filings']['recent']
            if ($rec) {
                $forms = @($rec['form']); $dates = @($rec['filingDate']); $accs = @($rec['accessionNumber'])
                $docs = @($rec['primaryDocument']); $descs = @($rec['primaryDocDescription'])
                $majorForms = @('10-K','10-Q','8-K')
                $count = [Math]::Min($forms.Count, 300)
                $picked = @()
                $oneYearAgo = (Get-Date).AddDays(-365)
                for ($i = 0; $i -lt $count -and $picked.Count -lt 15; $i++) {
                    if ($majorForms -contains $forms[$i]) {
                        $accNoDash = $accs[$i] -replace '-', ''
                        $picked += [PSCustomObject]@{
                            date  = $dates[$i]
                            title = "$($forms[$i]) $($descs[$i])"
                            flag  = $forms[$i]
                            url   = "https://www.sec.gov/Archives/edgar/data/$([int]$entry.cik10)/$accNoDash/$($docs[$i])"
                        }
                    }
                }
                $disclosures = $picked
                # 최근 1년 주가 영향 이슈(8-K/10-Q)만 별도로 사유와 함께 추출
                for ($i = 0; $i -lt $count -and $keyIssuesUs.Count -lt 10; $i++) {
                    if ($forms[$i] -ne '8-K' -and $forms[$i] -ne '10-Q') { continue }
                    try { if ([datetime]$dates[$i] -lt $oneYearAgo) { continue } } catch { continue }
                    $accNoDash = $accs[$i] -replace '-', ''
                    $keyIssuesUs += [PSCustomObject]@{
                        date      = $dates[$i]
                        title     = "$($forms[$i]) $($descs[$i])"
                        label     = $forms[$i]
                        reason    = Get-UsIssueReason -Form $forms[$i]
                        direction = 'neutral'
                        url       = "https://www.sec.gov/Archives/edgar/data/$([int]$entry.cik10)/$accNoDash/$($docs[$i])"
                    }
                }
            }
        } catch { Write-Warning "submissions 파싱 실패: $($_.Exception.Message)" }
    }
    $disclosures = Tag-UsIssues -Disclosures $disclosures

    $price = Get-UsPrice -Symbol $entry.ticker
    $krwRate = Get-UsdKrwRate
    $analysis = Build-FullAnalysis -RawYears $rawYears -Price $price -Market 'US'

    # 동종업계 순위 (있으면) 계산 후 종합의견에 반영
    try {
        $peer = Build-PeerAnalysis -Market 'US' -SelfKey $entry.ticker -SelfDerived $analysis.derived -SelfValuation $analysis.valuation
        $analysis.peer = $peer
        Add-PeerNarrative -Analysis $analysis -Peer $peer
    } catch { Write-Warning "피어 분석 실패(US): $($_.Exception.Message)" }

    # 다년도 밸류에이션(PER/PBR) 추이 - 과거 회계연도 말 주가를 조회해 "이익은 줄었는데 배수는 계속 오르는지" 판단
    try {
        $priceHist = Get-UsDailyPrices -Symbol $entry.ticker -Range '3y'
        $valTrend = Build-ValuationTrend -Derived $analysis.derived -PriceHistory $priceHist
        if ($valTrend) {
            $analysis.valuationTrend = $valTrend
            Add-ValuationTrendNarrative -Analysis $analysis -ValTrend $valTrend
        }
    } catch { Write-Warning "밸류에이션 추이 계산 실패(US): $($_.Exception.Message)" }

    $profile = $null
    try { $profile = Build-UsCompanyProfile -Ticker $entry.ticker -Name $entry.title -Entry $entry } catch { Write-Warning "기업개요 실패(US): $($_.Exception.Message)" }

    $investmentPoints = $null
    try { $investmentPoints = Build-UsInvestmentPoints -Profile $profile -Analysis $analysis } catch { Write-Warning "투자포인트 생성 실패(US): $($_.Exception.Message)" }

    return @{
        ok = $true
        market = "US"
        name = $entry.title
        code = $entry.ticker
        corpCode = $entry.cik10
        investmentPoints = $investmentPoints
        priceInfo = @{ price = $price; currency = "USD"; asOf = (Get-Date).ToString('yyyy-MM-dd'); krwRate = $krwRate }
        disclosures = $disclosures
        analysis = $analysis
        profile = $profile
        keyIssues = $keyIssuesUs
    }
}
