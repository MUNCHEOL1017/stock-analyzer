# CB 작전주 메커니즘 대시보드 — 사용자가 지정한 관심종목 목록에 대해 CB(전환사채) 발행이력과
# 상한가 발생이력을 시계열로 대조하고, 이동평균선·거래량·최신 주가를 함께 보여준다.
# server.ps1 에서 lib.ps1/chart.ps1 뒤에 dot-source 하여 사용.
#
# 주의: 이건 "이 종목이 시세조종이다"라고 단정하는 도구가 아니라, 공개된 공시·시세 데이터를
# 시간순으로 나란히 놓아 사용자가 직접 판단할 수 있게 돕는 참고 자료입니다.

# 관심종목 목록은 data/cb_scheme_watchlist.json에 영구 저장하고(수동 추가/삭제 + 빈발 CB 발행사 자동
# 편입을 반영해야 해서 하드코딩 배열로는 부족함), 파일이 아직 없는 첫 실행에서만 아래 시드로 초기화한다.
# corp_code/stock_code는 find_company 조사로 사전에 확인해둔 값(사용자가 준 42개 종목명 기준).
$Global:CbSchemeWatchlistFile = Join-Path $DataDir "cb_scheme_watchlist.json"
$Global:CbSchemeWatchlistSeed = @(
    @{ name = '포톤';           corpCode = '01047707'; stockCode = '208710' }
    @{ name = '이루온';         corpCode = '00390514'; stockCode = '065440' }
    @{ name = 'NE능률';         corpCode = '00363927'; stockCode = '053290' }
    @{ name = 'RF머트리얼즈';   corpCode = '01343665'; stockCode = '327260' }
    @{ name = '큐로홀딩스';     corpCode = '00296324'; stockCode = '051780' }
    @{ name = '주성코퍼레이션'; corpCode = '00753643'; stockCode = '109070' }
    @{ name = '중앙에너비스';   corpCode = '00149770'; stockCode = '000440' }
    @{ name = '피델릭스';       corpCode = '00189538'; stockCode = '032580' }
    @{ name = '주연테크';       corpCode = '00269241'; stockCode = '044380' }
    @{ name = '차백신연구소(현 아리바이오LAB)'; corpCode = '01141599'; stockCode = '261780' }
    @{ name = '상지건설';       corpCode = '00232007'; stockCode = '042940' }
    @{ name = '나노엔텍';       corpCode = '00230425'; stockCode = '039860' }
    @{ name = '정원엔시스';     corpCode = '00147772'; stockCode = '045510' }
    @{ name = '에이프로젠바이오로직스'; corpCode = '00101044'; stockCode = '003060' }
    @{ name = '남화토건';       corpCode = '00108001'; stockCode = '091590' }
    @{ name = '엑세스바이오';   corpCode = '00956028'; stockCode = '950130' }
    @{ name = '계양전기';       corpCode = '00102618'; stockCode = '012200' }
    @{ name = '화신정공';       corpCode = '00825223'; stockCode = '126640' }
    @{ name = '에이프로젠';     corpCode = '00152385'; stockCode = '007460' }
    @{ name = '한솔테크닉스';   corpCode = '00157399'; stockCode = '004710' }
    @{ name = '케이피엠테크';   corpCode = '00206686'; stockCode = '042040' }
    @{ name = '에이엔피';       corpCode = '00143314'; stockCode = '015260' }
    @{ name = '얼라인드';       corpCode = '01073678'; stockCode = '238120' }
    @{ name = '케일럼';         corpCode = '00961507'; stockCode = '258610' }
    @{ name = '남선알미늄(우선주 포함)'; corpCode = '00107224'; stockCode = '008350' }
    @{ name = '흥아해운';       corpCode = '00167208'; stockCode = '003280' }
    @{ name = '부국철강';       corpCode = '00123781'; stockCode = '026940' }
    @{ name = '빅텍';           corpCode = '00385363'; stockCode = '065450' }
    @{ name = '에이루트(루트k 추정①)'; corpCode = '00608839'; stockCode = '096690' }
    @{ name = '루트락(루트k 추정②)';   corpCode = '01262023'; stockCode = '253610' }
    @{ name = '씨티알모빌리티'; corpCode = '00450010'; stockCode = '308170' }
    @{ name = '소프트센(우선주 포함)'; corpCode = '00204226'; stockCode = '032680' }
    @{ name = '자이글';         corpCode = '01020524'; stockCode = '234920' }
    @{ name = '한국팩키지';     corpCode = '00198192'; stockCode = '037230' }
    @{ name = '일신바이오';     corpCode = '00385415'; stockCode = '068330' }
    @{ name = '파인텍';         corpCode = '00820352'; stockCode = '131760' }
    @{ name = '케이엠제약';     corpCode = '01095704'; stockCode = '225430' }
    @{ name = 'JW신약';         corpCode = '00110431'; stockCode = '067290' }
    @{ name = '금호전기';       corpCode = '00106395'; stockCode = '001210' }
    @{ name = '사토시홀딩스';   corpCode = '01075126'; stockCode = '223310' }
)
# 미확인(DART에서 정확히 일치하는 상장사를 찾지 못함): 하이온엑스, 콜마바이오텍

function Save-CbSchemeWatchlist {
    param([object[]]$List)
    try { $List | ConvertTo-Json -Depth 5 | Set-Content -Path $Global:CbSchemeWatchlistFile -Encoding UTF8 } catch {}
}

function Get-CbSchemeWatchlist {
    # 파일이 없으면(첫 실행) 시드 목록으로 초기화해서 저장해두고 그걸 반환.
    if (-not (Test-Path $Global:CbSchemeWatchlistFile)) {
        $seeded = @($Global:CbSchemeWatchlistSeed | ForEach-Object {
            [PSCustomObject]@{ name = $_.name; corpCode = $_.corpCode; stockCode = $_.stockCode; source = 'seed'; addedAt = (Get-Date).ToString('o') }
        })
        Save-CbSchemeWatchlist -List $seeded
        return $seeded
    }
    try {
        # "$x = @(파이프라인 | ConvertFrom-Json)"을 한 줄로 쓰면 배열이 한 번 더 감싸져 .Count가
        # 틀어지는 문제가 실제로 재현됨(2026-08-09, 이 프로젝트에서 반복된 PowerShell 5.1 특성).
        # Get-Content 결과를 변수에 먼저 담고, 그 문자열을 ConvertFrom-Json에 넘긴 뒤 @()로 감싼다.
        $jsonText = Get-Content $Global:CbSchemeWatchlistFile -Raw -Encoding UTF8
        $parsed = $jsonText | ConvertFrom-Json
        $raw = @($parsed)
        if ($raw.Count -gt 0) { return $raw }
    } catch {}
    return @($Global:CbSchemeWatchlistSeed | ForEach-Object {
        [PSCustomObject]@{ name = $_.name; corpCode = $_.corpCode; stockCode = $_.stockCode; source = 'seed'; addedAt = (Get-Date).ToString('o') }
    })
}

function Add-CbSchemeWatchlistEntry {
    param([string]$Name, [string]$CorpCode, [string]$StockCode, [string]$Source = 'manual')
    if (-not $Name -or -not $CorpCode -or -not $StockCode) {
        return [PSCustomObject]@{ ok = $false; error = '종목명/corp_code/종목코드가 모두 필요합니다.' }
    }
    $list = @(Get-CbSchemeWatchlist)
    if (@($list | Where-Object { $_.corpCode -eq $CorpCode }).Count -gt 0) {
        return [PSCustomObject]@{ ok = $false; error = '이미 관심종목에 있는 회사입니다.' }
    }
    $list += [PSCustomObject]@{ name = $Name; corpCode = $CorpCode; stockCode = $StockCode; source = $Source; addedAt = (Get-Date).ToString('o') }
    Save-CbSchemeWatchlist -List $list
    return [PSCustomObject]@{ ok = $true; count = $list.Count }
}

function Remove-CbSchemeWatchlistEntry {
    param([string]$CorpCode)
    $list = @(Get-CbSchemeWatchlist)
    $filtered = @($list | Where-Object { $_.corpCode -ne $CorpCode })
    Save-CbSchemeWatchlist -List $filtered
    return [PSCustomObject]@{ ok = $true; count = $filtered.Count; removed = ($filtered.Count -lt $list.Count) }
}

function Update-CbSchemeWatchlistAutoEntries {
    # 최근 180일간 시장 전체에서 CB(전환사채)를 3회 이상 발행한 기업을 찾아 관심종목에 자동 편입한다.
    # 2회 기준으로 처음 돌려봤더니 47개사가 걸려 관심종목이 82개까지 불어나 대시보드 새로고침이
    # 너무 느려졌다(2026-08-09 실측). 6개월에 2번은 흔한 자금조달이라 "자주"라 보기 애매하지만,
    # 3번 이상은 뚜렷한 반복 패턴이라 3회로 올림 — 필요하면 이 숫자만 조정하면 됨.
    # 이미 목록에 있는 회사는 건드리지 않고(수동으로 지운 종목을 자동으로 되살리지 않음), 새로 발견된
    # "빈발 발행사"만 source='auto-frequent'로 추가한다. 시장 전체를 훑는 무거운 작업이라 24시간 캐시.
    param([switch]$Force)
    $ttlHours = if ($Force) { 0 } else { 24 }
    return Get-CachedResult -SubDir 'cb_scheme_auto_scan' -Key 'frequent_issuers_180d' -TtlHours $ttlHours -Fetch {
        # DART list.json은 corp_code 없이(시장 전체) 검색할 때 한 번에 최대 3개월(90일)까지만 허용한다
        # (status=100 "검색기간은 3개월만 가능합니다"). 180일을 보려면 90일씩 2번 나눠서 돌려야 한다.
        $end = Get-Date
        $all = @()
        for ($chunk = 0; $chunk -lt 2; $chunk++) {
            $chunkEnd = $end.AddDays(-90 * $chunk)
            $chunkBegin = $chunkEnd.AddDays(-89)
            for ($page = 1; $page -le 20; $page++) {
                $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&bgn_de=$($chunkBegin.ToString('yyyyMMdd'))&end_de=$($chunkEnd.ToString('yyyyMMdd'))&pblntf_ty=B&page_no=$page&page_count=100"
                try { $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15 } catch { break }
                if ($res.status -ne '000' -or -not $res.list) { break }
                $all += $res.list
                if ($page -ge [int]$res.total_page) { break }
            }
        }
        $cb = @($all | Where-Object { $_.report_nm -match '전환사채권발행결정' -and $_.report_nm -notmatch '^\[기재정정\]' })
        $grouped = @($cb | Group-Object corp_code | Where-Object { $_.Count -ge 3 })

        $watchlist = @(Get-CbSchemeWatchlist)
        $existingCodes = @($watchlist | ForEach-Object { $_.corpCode })
        $added = @()
        foreach ($g in $grouped) {
            $first = $g.Group[0]
            if (-not $first.stock_code) { continue }
            if ($existingCodes -contains $first.corp_code) { continue }
            $watchlist += [PSCustomObject]@{ name = $first.corp_name; corpCode = $first.corp_code; stockCode = $first.stock_code; source = 'auto-frequent'; addedAt = (Get-Date).ToString('o') }
            $added += "$($first.corp_name)($($g.Count)회)"
            $existingCodes += $first.corp_code
        }
        if ($added.Count -gt 0) { Save-CbSchemeWatchlist -List $watchlist }

        return @{
            scannedAt          = (Get-Date).ToString('o')
            windowDays         = 180
            totalCbFilingsSeen = $cb.Count
            frequentIssuerCount = $grouped.Count
            addedCount         = $added.Count
            addedNames         = @($added)
        }
    }
}

function Get-CbSchemeHistory {
    # cb_monitor.ps1의 이번 달 검색과 달리, 특정 corp_code 하나를 긴 기간(기본 900일)으로 조회.
    # 정정공시([기재정정])는 원공시와 같은 사건이라 날짜 중복을 피하려고 원공시만 센다.
    param([string]$CorpCode, [int]$LookbackDays = 900)
    return Get-CachedResult -SubDir 'cb_scheme_history' -Key "${CorpCode}_${LookbackDays}" -TtlHours 12 -Fetch {
        $end = Get-Date
        $begin = $end.AddDays(-$LookbackDays)
        $all = @()
        for ($page = 1; $page -le 5; $page++) {
            $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&corp_code=$CorpCode&bgn_de=$($begin.ToString('yyyyMMdd'))&end_de=$($end.ToString('yyyyMMdd'))&pblntf_ty=B&page_no=$page&page_count=100"
            try { $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15 } catch { break }
            if ($res.status -ne '000' -or -not $res.list) { break }
            $all += $res.list
            if ($page -ge [int]$res.total_page) { break }
        }
        $cb = $all | Where-Object { $_.report_nm -match '전환사채권발행결정' -and $_.report_nm -notmatch '^\[기재정정\]' }
        $dedup = $cb | Group-Object rcept_dt | ForEach-Object { $_.Group | Select-Object -First 1 }
        return @($dedup | Sort-Object rcept_dt | ForEach-Object { [PSCustomObject]@{ date = $_.rcept_dt; reportNm = $_.report_nm; rceptNo = $_.rcept_no } })
    }
}

function Get-CbSchemeNewsSummary {
    # 네이버 뉴스 검색 결과 페이지에서 기사 제목+스니펫(검색엔진이 뽑아준 핵심 문장)을 그대로 가져온다.
    # AI가 새로 요약하는 게 아니라 검색 결과 발췌이지만, 클릭 없이도 최근 관련 기사를 훑어볼 수 있다.
    # 네이버 검색 HTML은 "sds-comps-text-type-headline1"(제목)/"-body1"(스니펫) 클래스를 쓰며, 검색어와
    # 일치하는 부분은 <mark>로 감싸져 있어 그대로 두면 태그가 섞여 나오므로 제거해야 한다.
    param([string]$StockName)
    return Get-CachedResult -SubDir 'cb_scheme_news' -Key ($StockName -replace '[^\w가-힣]', '_') -TtlHours 6 -Fetch {
        $ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36"
        $q = "$StockName 전환사채"
        $url = "https://search.naver.com/search.naver?where=news&query=$([System.Uri]::EscapeDataString($q))&sort=1"
        try {
            $res = Invoke-WebRequest -Uri $url -UserAgent $ua -TimeoutSec 10 -UseBasicParsing
            $html = $res.Content
        } catch { return @() }

        function _clean($t) {
            return ($t -replace '</?mark>', '' -replace '&amp;', '&' -replace '&lt;', '<' -replace '&gt;', '>' -replace '&quot;', '"' -replace '&#39;', "'").Trim()
        }

        $titles = [regex]::Matches($html, 'sds-comps-text-type-headline1">(.*?)</span>')
        $bodies = [regex]::Matches($html, 'sds-comps-text-type-body1">(.*?)</span>')
        $hrefs  = [regex]::Matches($html, 'href="([^"]+)"[^>]*data-heatmap-target="\.tit"')
        $count = [Math]::Min([Math]::Min($titles.Count, $bodies.Count), $hrefs.Count)

        $items = @()
        for ($i = 0; $i -lt [Math]::Min($count, 3); $i++) {
            $items += [PSCustomObject]@{
                title   = _clean $titles[$i].Groups[1].Value
                snippet = _clean $bodies[$i].Groups[1].Value
                url     = $hrefs[$i].Groups[1].Value
            }
        }
        return @($items)
    }
}

function Get-CbSchemeLimitUpDays {
    # 한국 증시 일일 상하한은 ±30%. 종가 기준 등락률 29% 이상이면 상한가(근접 포함)로 간주한다
    # (반올림·거래정지 이력 등으로 정확히 30.00%이 안 찍히는 경우가 있어 여유를 둠).
    # 2026-08-10: 실제 10건 사례를 분석해 확인한 전조증상 근거 수치를 각 상한가 항목에 함께 붙인다 —
    #   - gapPct: 당일 시가가 전일 종가 대비 얼마나 갭업 출발했는지(동시호가부터 매수가 몰렸는지)
    #   - volRatio1d/volRatio2d: 상한가 1일 전/2일 전 거래량이 20일 평균 대비 몇 배였는지
    #     ("거래량이 상한가보다 1~3일 먼저 튄다"는 관찰의 근거 수치)
    #   - daysAboveMa20Before: 상한가 전 10거래일 중 종가가 MA20 위였던 날 수(단기 상승추세 사전 형성)
    #   - consecutiveStreak: 바로 전 거래일도 상한가였다면 몇 연속째인지(따라잡기 매수 패턴)
    param([object[]]$Prices, [double[]]$Ma20 = $null)
    $result = @()
    $prevLimitUpIdx = -999
    for ($i = 1; $i -lt $Prices.Count; $i++) {
        $prev = $Prices[$i - 1].close
        $cur = $Prices[$i].close
        if ($prev -le 0) { continue }
        $chg = ($cur - $prev) / $prev
        if ($chg -ge 0.29) {
            $gapPct = $null
            if ($Prices[$i].open -and $prev -gt 0) { $gapPct = [math]::Round((($Prices[$i].open - $prev) / $prev) * 100, 1) }

            $volRatio1d = $null
            if ($i - 1 -ge 19) {
                $avg1 = (($Prices[($i - 20)..($i - 1)] | Measure-Object -Property volume -Average).Average)
                if ($avg1 -gt 0) { $volRatio1d = [math]::Round($Prices[$i - 1].volume / $avg1, 2) }
            }
            $volRatio2d = $null
            if ($i - 2 -ge 19) {
                $avg2 = (($Prices[($i - 21)..($i - 2)] | Measure-Object -Property volume -Average).Average)
                if ($avg2 -gt 0) { $volRatio2d = [math]::Round($Prices[$i - 2].volume / $avg2, 2) }
            }

            $daysAboveMa20Before = 0
            if ($Ma20) {
                for ($k = 1; $k -le 10; $k++) {
                    $j = $i - $k
                    if ($j -lt 0 -or -not $Ma20[$j]) { continue }
                    if ($Prices[$j].close -gt $Ma20[$j]) { $daysAboveMa20Before++ }
                }
            }

            $streak = 1
            if ($i -eq $prevLimitUpIdx + 1 -and $result.Count -gt 0) { $streak = $result[-1].consecutiveStreak + 1 }
            $prevLimitUpIdx = $i

            $result += [PSCustomObject]@{
                date = $Prices[$i].date.ToString('yyyyMMdd'); changePct = [math]::Round($chg * 100, 1); close = $cur
                gapPct = $gapPct; volRatio1d = $volRatio1d; volRatio2d = $volRatio2d
                daysAboveMa20Before = $daysAboveMa20Before; consecutiveStreak = $streak
            }
        }
    }
    return @($result)
}

function ConvertTo-CbSchemeDate {
    # yyyyMMdd 문자열을 안전하게 [datetime]으로 변환. 형식이 안 맞으면(빈 값, 캐시 손상 등) $null 반환 —
    # 42종목을 한 번에 처리하는 배치라 항목 하나의 이상한 날짜값 때문에 ParseExact가 예외를 던져 전체가
    # 죽는 일이 실제로 있었음(2026-08-09). 이후로는 항상 이 함수를 거쳐 예외 대신 스킵되게 한다.
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text) -or $Text.Length -ne 8) { return $null }
    $out = [datetime]::MinValue
    $ok = [datetime]::TryParseExact($Text, 'yyyyMMdd', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$out)
    if ($ok) { return $out }
    return $null
}

function Get-CbSchemeLinkage {
    # "CB 발행 -> 그 뒤 상한가 러시"라는 전형적 절차를 데이터로 눈에 보이게: 각 CB 발행일 기준
    # 0~60일 이내에 발생한 상한가 일수를 센다. 이 값이 클수록 "CB 발행 직후 급등"이 반복됐다는 뜻.
    # $Prices가 주어지면 "거래량 급증 시작점"도 함께 찾는다 — CB 발행일부터 마지막 연계 상한가일까지
    # 구간에서 거래량이 직전 20일 평균 대비 2배 이상으로 처음 뛴 날짜. "본격적으로 매수세가 붙기
    # 시작한 지점"을 짚어줘서, CB 발행 -> 거래량 급증 -> 상한가로 이어지는 절차를 시각적으로 보여준다.
    param([object[]]$CbHistory, [object[]]$LimitUpDays, [object[]]$Prices = @())
    $dateIndex = @{}
    for ($i = 0; $i -lt $Prices.Count; $i++) { $dateIndex[$Prices[$i].date.ToString('yyyyMMdd')] = $i }

    $linked = @()
    foreach ($cb in $CbHistory) {
        $cbDate = ConvertTo-CbSchemeDate -Text $cb.date
        if (-not $cbDate) { continue }
        $after = @($LimitUpDays | Where-Object {
            $d = ConvertTo-CbSchemeDate -Text $_.date
            $d -and ($d - $cbDate).TotalDays -ge 0 -and ($d - $cbDate).TotalDays -le 60
        } | Sort-Object date)
        if ($after.Count -gt 0) {
            $surgeDate = $null
            $cbIdx = $dateIndex[$cb.date]
            $lastLimitUpIdx = $dateIndex[$after[-1].date]
            if ($null -ne $cbIdx -and $null -ne $lastLimitUpIdx) {
                for ($i = [math]::Max($cbIdx, 19); $i -le $lastLimitUpIdx; $i++) {
                    $window = $Prices[($i - 19)..$i]
                    $avg = (($window | Measure-Object -Property volume -Average).Average)
                    if ($avg -gt 0 -and $Prices[$i].volume -ge ($avg * 2.0)) {
                        $surgeDate = $Prices[$i].date.ToString('yyyyMMdd')
                        break
                    }
                }
            }
            $linked += [PSCustomObject]@{ cbDate = $cb.date; limitUpsWithin60d = $after.Count; limitUpDates = @($after.date); volumeSurgeDate = $surgeDate }
        }
    }
    return @($linked)
}

function Get-CbSchemeSurgeStartBefore {
    # CB 발행일이든 상한가일이든, "그 사건이 나기 전"에 거래량이 이상하게 튀기 시작한 지점을 찾는다.
    # Get-CbSchemeLinkage의 volumeSurgeDate는 "CB 발행일 ~ 그 뒤 연계된 마지막 상한가"라는 넓은 구간
    # 안에서만 찾는데(2026-08-09 구현), 사용자가 "CB 발행 전에도, 상한가 발생 전에도 변동이 있었는지"를
    # 각 사건마다 개별적으로 보고 싶어해서(2026-08-10) 사건 하나하나를 기준으로 직전 $LookbackDays
    # 거래일만 좁게 훑는 버전을 별도로 둔다. 사건 당일 거래량이 직전 20일 평균 대비 2배 이상으로 처음
    # 튄 날짜를 반환하며, 못 찾으면(원래 조용했다가 사건 당일 갑자기 튄 경우 등) $null.
    param([object[]]$Prices, [hashtable]$DateIndex, [string]$EventDate, [int]$LookbackDays = 20)
    $eventIdx = $DateIndex[$EventDate]
    if ($null -eq $eventIdx) { return $null }
    $startIdx = [math]::Max(19, $eventIdx - $LookbackDays)
    for ($i = $startIdx; $i -lt $eventIdx; $i++) {
        $window = $Prices[($i - 19)..$i]
        $avg = (($window | Measure-Object -Property volume -Average).Average)
        if ($avg -gt 0 -and $Prices[$i].volume -ge ($avg * 2.0)) {
            return $Prices[$i].date.ToString('yyyyMMdd')
        }
    }
    return $null
}

function Get-CbCandleMetrics {
    # 캔들 하나(시가/고가/저가/종가)에서 몸통/위꼬리/아래꼬리 크기를 계산 — 아래 패턴 판정 함수들의 기본 단위.
    param($Candle)
    $isBullish = $Candle.close -gt $Candle.open
    $bodyTop = [math]::Max($Candle.open, $Candle.close)
    $bodyBottom = [math]::Min($Candle.open, $Candle.close)
    $bodySize = $bodyTop - $bodyBottom
    $range = $Candle.high - $Candle.low
    return [PSCustomObject]@{
        isBullish   = $isBullish
        bodyTop     = $bodyTop
        bodyBottom  = $bodyBottom
        bodySize    = $bodySize
        range       = if ($range -gt 0) { $range } else { 0.0001 }
        upperShadow = $Candle.high - $bodyTop
        lowerShadow = $bodyBottom - $Candle.low
    }
}

function Get-CbSchemeCandlePatterns {
    # 사용자가 제시한 캔들패턴표(교수형/유성형/상승·하락샅바/장대양봉·음봉/보합형/상승·하락잉태형/
    # 상승·하락장악형/상승·하락반격형/관통형/먹구름형/샛별형/석별형/십자샛별/적삼병/흑삼병)를 실제
    # OHLC 규칙으로 판정한다(2026-08-10). 매수/매도 판단에 쓰이는 지표라 신뢰도 높은 정의만 반영했고,
    # 600거래일 전체를 훑으면 캔들이 너무 많아 신호로서 의미가 옅어지므로 최근 $LookbackDays(기본
    # 90거래일)만 스캔한다. strong=$true는 그래프에 마커로도 표시되는 "핵심" 패턴(장악형/샛별·석별형/
    # 삼병형), 나머지는 상세 목록에서만 보여주는 보조 패턴.
    param([object[]]$Prices, [int]$LookbackDays = 90)
    $n = $Prices.Count
    if ($n -lt 10) { return @() }
    $startIdx = [math]::Max(2, $n - $LookbackDays)

    $bodyWindow = $Prices[[math]::Max(0, $n - 40)..($n - 1)]
    $avgBody = (($bodyWindow | ForEach-Object { [math]::Abs($_.close - $_.open) } | Measure-Object -Average).Average)
    if (-not $avgBody -or $avgBody -le 0) { $avgBody = 1 }

    $results = @()
    for ($i = $startIdx; $i -lt $n; $i++) {
        # 거래정지 등으로 시고저가 0으로 찍히는 날(종가만 이월)은 캔들 자체가 의미 없으므로 건너뛴다
        # (2026-08-10, 포톤 사례에서 발견).
        if ($Prices[$i].high -le 0 -or $Prices[$i].low -le 0 -or $Prices[$i - 1].high -le 0 -or $Prices[$i - 1].low -le 0) { continue }
        $c = Get-CbCandleMetrics -Candle $Prices[$i]
        $p1 = Get-CbCandleMetrics -Candle $Prices[$i - 1]
        $date = $Prices[$i].date.ToString('yyyyMMdd')

        if ($c.isBullish -and $c.bodySize -ge $avgBody * 1.8) {
            $results += [PSCustomObject]@{ date = $date; pattern = '장대양봉'; signal = 'bullish'; strong = $false; note = '평소보다 훨씬 큰 몸통의 양봉 — 강한 매수세 유입' }
        } elseif ((-not $c.isBullish) -and $c.bodySize -ge $avgBody * 1.8) {
            $results += [PSCustomObject]@{ date = $date; pattern = '장대음봉'; signal = 'bearish'; strong = $false; note = '평소보다 훨씬 큰 몸통의 음봉 — 강한 매도세 유입' }
        }

        if ($c.bodySize -le $c.range * 0.08) {
            $results += [PSCustomObject]@{ date = $date; pattern = '도지(십자형)'; signal = 'neutral'; strong = $false; note = '시가≈종가 — 매수·매도 균형, 추세 전환 가능성' }
        }

        $recentTrendUp = $i -ge 5 -and $Prices[$i].close -gt $Prices[$i - 5].close
        if ($recentTrendUp -and $c.lowerShadow -ge $c.bodySize * 2 -and $c.upperShadow -le $c.bodySize * 0.5 -and $c.bodyBottom -ge ($Prices[$i].low + $c.range * 0.55)) {
            $results += [PSCustomObject]@{ date = $date; pattern = '교수형'; signal = 'bearish'; strong = $false; note = '상승 흐름 중 아래꼬리가 긴 캔들 — 하락 전환 경계 신호' }
        }
        if ($recentTrendUp -and $c.upperShadow -ge $c.bodySize * 2 -and $c.lowerShadow -le $c.bodySize * 0.5 -and $c.bodyTop -le ($Prices[$i].high - $c.range * 0.55)) {
            $results += [PSCustomObject]@{ date = $date; pattern = '유성형'; signal = 'bearish'; strong = $false; note = '상승 흐름 중 위꼬리가 긴 캔들 — 하락 전환 경계 신호' }
        }

        if ($c.isBullish -and $c.lowerShadow -le $c.range * 0.05 -and $c.bodySize -ge $avgBody * 0.8) {
            $results += [PSCustomObject]@{ date = $date; pattern = '상승샅바형'; signal = 'bullish'; strong = $false; note = '저가 부근에서 시작해 강하게 상승 마감' }
        }
        if ((-not $c.isBullish) -and $c.upperShadow -le $c.range * 0.05 -and $c.bodySize -ge $avgBody * 0.8) {
            $results += [PSCustomObject]@{ date = $date; pattern = '하락샅바형'; signal = 'bearish'; strong = $false; note = '고가 부근에서 시작해 강하게 하락 마감' }
        }

        if ($p1.bodySize -gt 0) {
            if ((-not $p1.isBullish) -and $c.isBullish -and $c.bodyTop -le $p1.bodyTop -and $c.bodyBottom -ge $p1.bodyBottom) {
                $results += [PSCustomObject]@{ date = $date; pattern = '상승잉태형'; signal = 'bullish'; strong = $false; note = '전일 음봉 몸통 안에 오늘 양봉이 감싸임 — 하락세 진정, 반등 가능성' }
            }
            if ($p1.isBullish -and (-not $c.isBullish) -and $c.bodyTop -le $p1.bodyTop -and $c.bodyBottom -ge $p1.bodyBottom) {
                $results += [PSCustomObject]@{ date = $date; pattern = '하락잉태형'; signal = 'bearish'; strong = $false; note = '전일 양봉 몸통 안에 오늘 음봉이 감싸임 — 상승세 진정, 조정 가능성' }
            }
            if ((-not $p1.isBullish) -and $c.isBullish -and $c.bodyBottom -le $p1.bodyBottom -and $c.bodyTop -ge $p1.bodyTop) {
                $results += [PSCustomObject]@{ date = $date; pattern = '상승장악형'; signal = 'bullish'; strong = $true; note = '오늘 양봉이 전일 음봉을 완전히 감쌈 — 강한 매수 전환 신호' }
            }
            if ($p1.isBullish -and (-not $c.isBullish) -and $c.bodyBottom -le $p1.bodyBottom -and $c.bodyTop -ge $p1.bodyTop) {
                $results += [PSCustomObject]@{ date = $date; pattern = '하락장악형'; signal = 'bearish'; strong = $true; note = '오늘 음봉이 전일 양봉을 완전히 감쌈 — 강한 매도 전환 신호' }
            }
            $mid1 = ($p1.bodyTop + $p1.bodyBottom) / 2
            if ((-not $p1.isBullish) -and $c.isBullish -and $Prices[$i].open -lt $Prices[$i - 1].low -and $c.bodyTop -gt $mid1 -and $c.bodyTop -lt $p1.bodyTop) {
                $results += [PSCustomObject]@{ date = $date; pattern = '관통형'; signal = 'bullish'; strong = $false; note = '전일 저가 아래로 갭하락 출발했지만 전일 몸통 중간선 위로 반등 마감' }
            }
            if ($p1.isBullish -and (-not $c.isBullish) -and $Prices[$i].open -gt $Prices[$i - 1].high -and $c.bodyBottom -lt $mid1 -and $c.bodyBottom -gt $p1.bodyBottom) {
                $results += [PSCustomObject]@{ date = $date; pattern = '먹구름형'; signal = 'bearish'; strong = $false; note = '전일 고가 위로 갭상승 출발했지만 전일 몸통 중간선 아래로 밀려 마감' }
            }
            if ((-not $p1.isBullish) -and $c.isBullish -and $Prices[$i].open -lt $Prices[$i - 1].close -and [math]::Abs($Prices[$i].close - $Prices[$i - 1].close) -le ($p1.range * 0.05)) {
                $results += [PSCustomObject]@{ date = $date; pattern = '상승반격형'; signal = 'bullish'; strong = $false; note = '갭하락 출발했지만 전일 종가 수준까지 되돌리며 마감' }
            }
            if ($p1.isBullish -and (-not $c.isBullish) -and $Prices[$i].open -gt $Prices[$i - 1].close -and [math]::Abs($Prices[$i].close - $Prices[$i - 1].close) -le ($p1.range * 0.05)) {
                $results += [PSCustomObject]@{ date = $date; pattern = '하락반격형'; signal = 'bearish'; strong = $false; note = '갭상승 출발했지만 전일 종가 수준까지 밀리며 마감' }
            }
        }

        if ($i -ge 2 -and $Prices[$i - 2].high -gt 0 -and $Prices[$i - 2].low -gt 0) {
            $p2 = Get-CbCandleMetrics -Candle $Prices[$i - 2]
            $mid2 = ($p2.bodyTop + $p2.bodyBottom) / 2
            if ((-not $p2.isBullish) -and $p2.bodySize -ge $avgBody -and $p1.bodySize -le ($avgBody * 0.5) -and $c.isBullish -and $c.bodyTop -ge $mid2) {
                $results += [PSCustomObject]@{ date = $date; pattern = if ($p1.bodySize -le $avgBody * 0.15) { '십자샛별' } else { '샛별형' }; signal = 'bullish'; strong = $true; note = '큰 음봉 → 작은 몸통(별) → 큰 양봉 — 대표적 3봉 바닥 반전 패턴' }
            }
            if ($p2.isBullish -and $p2.bodySize -ge $avgBody -and $p1.bodySize -le ($avgBody * 0.5) -and (-not $c.isBullish) -and $c.bodyBottom -le $mid2) {
                $results += [PSCustomObject]@{ date = $date; pattern = '석별형'; signal = 'bearish'; strong = $true; note = '큰 양봉 → 작은 몸통(별) → 큰 음봉 — 대표적 3봉 천정 반전 패턴' }
            }
            if ($p2.isBullish -and $p1.isBullish -and $c.isBullish -and $Prices[$i - 1].close -gt $Prices[$i - 2].close -and $Prices[$i].close -gt $Prices[$i - 1].close -and
                $p2.bodySize -ge $avgBody * 0.5 -and $p1.bodySize -ge $avgBody * 0.5 -and $c.bodySize -ge $avgBody * 0.5) {
                $results += [PSCustomObject]@{ date = $date; pattern = '적삼병'; signal = 'bullish'; strong = $true; note = '3일 연속 상승 마감 양봉 — 강한 상승 모멘텀' }
            }
            if ((-not $p2.isBullish) -and (-not $p1.isBullish) -and (-not $c.isBullish) -and $Prices[$i - 1].close -lt $Prices[$i - 2].close -and $Prices[$i].close -lt $Prices[$i - 1].close -and
                $p2.bodySize -ge $avgBody * 0.5 -and $p1.bodySize -ge $avgBody * 0.5 -and $c.bodySize -ge $avgBody * 0.5) {
                $results += [PSCustomObject]@{ date = $date; pattern = '흑삼병'; signal = 'bearish'; strong = $true; note = '3일 연속 하락 마감 음봉 — 강한 하락 모멘텀' }
            }
        }
    }
    return @($results)
}

function Get-CbSchemeSwingPoints {
    # 전후 $Window 거래일 안에서 고가/저가가 최고·최저인 지점을 스윙 고점/저점으로 표시한다.
    # 이중천정/이중바닥 판정의 재료로만 쓰는 단순 지역극값 탐지(정교한 지그재그 알고리즘은 아님).
    # 거래정지 등으로 시고저 값이 0으로 찍히는 날(종가만 이월)이 실제 데이터에 존재해(2026-08-10,
    # 포톤 사례에서 division-by-zero로 발견) 그런 날은 스윙 후보에서 아예 제외한다 — 0이 최저가로
    # 잘못 인식되면 이중바닥형이 가격 0을 기준으로 판정되는 오류가 생긴다.
    param([object[]]$Prices, [int]$Window = 5)
    $n = $Prices.Count
    $swings = @()
    for ($i = $Window; $i -lt $n - $Window; $i++) {
        if ($Prices[$i].high -le 0 -or $Prices[$i].low -le 0) { continue }
        $slice = @($Prices[($i - $Window)..($i + $Window)] | Where-Object { $_.high -gt 0 -and $_.low -gt 0 })
        $maxHigh = ($slice | Measure-Object -Property high -Maximum).Maximum
        $minLow = ($slice | Measure-Object -Property low -Minimum).Minimum
        if ($Prices[$i].high -eq $maxHigh) {
            $swings += [PSCustomObject]@{ index = $i; date = $Prices[$i].date.ToString('yyyyMMdd'); type = 'high'; price = $Prices[$i].high }
        } elseif ($Prices[$i].low -eq $minLow) {
            $swings += [PSCustomObject]@{ index = $i; date = $Prices[$i].date.ToString('yyyyMMdd'); type = 'low'; price = $Prices[$i].low }
        }
    }
    return @($swings)
}

function Get-CbSchemeDoubleTopBottom {
    # 이중천정형/이중바닥형만 구현한다 — 헤드앤숄더·삼각형·깃발형 등은 추세선 적합이 필요해 자동판별
    # 신뢰도가 떨어지고, 잘못된 신호를 보여주는 게 아예 안 보여주는 것보다 나쁘다고 판단해 뺐다(2026-08-10).
    # 두 고점(또는 저점)이 60거래일 이내·가격차 3% 이내로 비슷하고, 그 사이 반대방향 스윙이 5% 이상
    # 벌어져 있으면 패턴으로 인정한다.
    param([object[]]$Prices, [object[]]$Swings, [int]$MaxGapDays = 60, [int]$MinGapDays = 5)
    $result = @()
    $highs = @($Swings | Where-Object { $_.type -eq 'high' } | Sort-Object index)
    $lows = @($Swings | Where-Object { $_.type -eq 'low' } | Sort-Object index)

    for ($a = 0; $a -lt $highs.Count; $a++) {
        for ($b = $a + 1; $b -lt $highs.Count; $b++) {
            $h1 = $highs[$a]; $h2 = $highs[$b]
            if ($h1.price -le 0 -or $h2.price -le 0) { continue }
            $gapDays = $h2.index - $h1.index
            if ($gapDays -lt $MinGapDays -or $gapDays -gt $MaxGapDays) { continue }
            $priceDiff = [math]::Abs($h1.price - $h2.price) / [math]::Max($h1.price, $h2.price)
            if ($priceDiff -gt 0.03) { continue }
            $between = @($lows | Where-Object { $_.index -gt $h1.index -and $_.index -lt $h2.index })
            if ($between.Count -eq 0) { continue }
            $midLow = $between | Sort-Object price | Select-Object -First 1
            $dropPct = ($h1.price - $midLow.price) / $h1.price
            if ($dropPct -lt 0.05) { continue }
            $result += [PSCustomObject]@{ type = '이중천정형'; signal = 'bearish'; date1 = $h1.date; date2 = $h2.date; neckDate = $midLow.date; price1 = $h1.price; price2 = $h2.price
                note = "두 고점($($h1.date), $($h2.date))이 비슷한 높이 — 상승 저항, 넥라인($($midLow.date)) 이탈 시 추가 하락 경계" }
            break
        }
    }
    for ($a = 0; $a -lt $lows.Count; $a++) {
        for ($b = $a + 1; $b -lt $lows.Count; $b++) {
            $l1 = $lows[$a]; $l2 = $lows[$b]
            if ($l1.price -le 0 -or $l2.price -le 0) { continue }
            $gapDays = $l2.index - $l1.index
            if ($gapDays -lt $MinGapDays -or $gapDays -gt $MaxGapDays) { continue }
            $priceDiff = [math]::Abs($l1.price - $l2.price) / [math]::Max($l1.price, $l2.price)
            if ($priceDiff -gt 0.03) { continue }
            $between = @($highs | Where-Object { $_.index -gt $l1.index -and $_.index -lt $l2.index })
            if ($between.Count -eq 0) { continue }
            $midHigh = $between | Sort-Object price -Descending | Select-Object -First 1
            $risePct = ($midHigh.price - $l1.price) / $l1.price
            if ($risePct -lt 0.05) { continue }
            $result += [PSCustomObject]@{ type = '이중바닥형'; signal = 'bullish'; date1 = $l1.date; date2 = $l2.date; neckDate = $midHigh.date; price1 = $l1.price; price2 = $l2.price
                note = "두 저점($($l1.date), $($l2.date))이 비슷한 높이 — 하락 지지, 넥라인($($midHigh.date)) 돌파 시 추가 상승 기대" }
            break
        }
    }
    return @($result)
}

function Get-CbSchemeFinancialHealthFlag {
    # 상한가·CB 이력이 있는 종목은 재무제표가 부실한 경우가 많다는 사용자 관찰(2026-08-09)을 반영해
    # 최근 1개년 재무제표만 가볍게 확인한다(Get-KrOverview처럼 3~5개년+동종업계 비교까지 하는 무거운
    # 파이프라인을 다시 타면 54종목 기준 새로고침이 20분 넘게 걸려서, 여기서는 Get-KrYearMetrics로
    # 딱 1개년치 재무상태표/손익계산서만 가져온다).
    #   - 자본잠식(자본총계 <= 0): 가장 심각한 신호
    #   - 부채비율 200% 이상(부채/자본)
    #   - 당기순손실(적자)
    param([string]$CorpCode)
    $thisYear = (Get-Date).Year
    $m = $null
    foreach ($y in @(($thisYear - 1), ($thisYear - 2))) {
        $m = Get-KrYearMetrics -CorpCode $CorpCode -Year $y
        if ($m) { break }
    }
    if (-not $m) { return [PSCustomObject]@{ ok = $false; poor = $false; reasons = @() } }

    $reasons = @()
    $poor = $false
    if ($null -ne $m.equity -and $m.equity -le 0) {
        $reasons += "완전자본잠식(자본총계 $([math]::Round($m.equity/100000000,1))억원, $($m.year)년 기준)"
        $poor = $true
    } elseif ($null -ne $m.liabilities -and $null -ne $m.equity -and $m.equity -gt 0) {
        $debtRatio = $m.liabilities / $m.equity
        if ($debtRatio -ge 2.0) {
            $reasons += "부채비율 $([math]::Round($debtRatio*100))%($($m.year)년 기준, 통상 200% 이상이면 재무 위험 신호로 봄)"
            $poor = $true
        }
    }
    if ($null -ne $m.netIncome -and $m.netIncome -lt 0) {
        $reasons += "당기순손실 $([math]::Round($m.netIncome/100000000,1))억원($($m.year)년 기준)"
        $poor = $true
    }

    return [PSCustomObject]@{ ok = $true; poor = $poor; reasons = @($reasons); year = $m.year }
}

function Get-CbSchemePrecursorAlert {
    # 상한가가 나기 "전"에 반복 관찰됐던 전조증상(직전 사례 10건 분석 근거, 2026-08-09)을 최근 며칠에
    # 대해 점검해 지금 그 신호가 나오고 있는 종목을 미리 짚어준다. 상한가가 이미 난 뒤라면(오늘 +29%
    # 이상) "사전" 경보의 의미가 없으므로 대상에서 제외한다.
    #   - 최근 3거래일 내 거래량이 20일 평균 대비 2.5배 이상으로 급증한 날이 있으면 +40점
    #   - 최근 5거래일 중 20일 이동평균선 위에서 유지된 날이 4일 이상이면 +20점(이미 단기 상승추세 형성)
    #   - 최근 60일 내 CB 발행 이력이 있으면 +20점("재료"가 이미 준비돼 있음)
    #   - 최근 종가가 전일 대비 +10% 이상 상승 중이면 +10점
    #   - 최근 1개년 재무제표가 부실(자본잠식/고부채/적자)하면 +20점(2026-08-09 추가 — 상한가·CB
    #     이력이 있는 종목은 펀더멘털이 나쁜 경우가 많다는 관찰 반영. 재무가 나쁠수록 "정상적인 실적
    #     기반 상승"이 아니라 "재료성 급등"일 가능성이 높다고 보기 때문)
    #   - 어제 상한가를 기록했는데 오늘은 아직 아니면 +25점(2026-08-10 추가 — 첫 상한가를 본 후속
    #     투자자들이 다음날 몰리는 "연속 상한가(따라잡기 매수)" 패턴이 실사례에서 반복 확인됨)
    #   - 최근 3거래일 내 상승장악형/샛별형/적삼병 등 "강한" 매수신호 캔들패턴이 나왔으면 +15점
    #     (2026-08-10 추가 — 캔들패턴은 보조 신호라 다른 신호들보다 배점을 낮게 둠)
    # 40점 이상이면 활성 경보로 표시(거래량 급증 신호 하나만으로도 넘도록 설계 — 실측상 가장 일관된 선행지표였음).
    param([object[]]$Prices, [object[]]$CbHistory, $FinancialHealth = $null, [object[]]$CandlePatterns = @())
    $n = $Prices.Count
    if ($n -lt 25) { return [PSCustomObject]@{ active = $false; score = 0; reasons = @(); volumeRatio = $null; daysAboveMa20 = 0 } }
    $lastIdx = $n - 1

    $prevClose = $Prices[$lastIdx - 1].close
    $todayChg = if ($prevClose -gt 0) { ($Prices[$lastIdx].close - $prevClose) / $prevClose } else { 0 }
    if ($todayChg -ge 0.29) {
        return [PSCustomObject]@{ active = $false; score = 0; reasons = @('오늘 이미 상한가 발생 — 사전 경보 대상 아님'); volumeRatio = $null; daysAboveMa20 = 0 }
    }

    $yesterdayLimitUp = $false
    if ($lastIdx -ge 2) {
        $c2 = $Prices[$lastIdx - 2].close
        if ($c2 -gt 0 -and (($Prices[$lastIdx - 1].close - $c2) / $c2) -ge 0.29) { $yesterdayLimitUp = $true }
    }

    $maxRatio = 0.0; $maxRatioDate = $null
    for ($k = 0; $k -le 2; $k++) {
        $i = $lastIdx - $k
        if ($i -lt 19) { continue }
        $window = $Prices[($i - 19)..$i]
        $avg = (($window | Measure-Object -Property volume -Average).Average)
        if ($avg -gt 0) {
            $ratio = $Prices[$i].volume / $avg
            if ($ratio -gt $maxRatio) { $maxRatio = $ratio; $maxRatioDate = $Prices[$i].date.ToString('yyyyMMdd') }
        }
    }

    $ma20 = Compute-SMA -Prices $Prices -Period 20
    $daysAboveMa20 = 0
    for ($k = 0; $k -le 4; $k++) {
        $i = $lastIdx - $k
        if ($i -lt 0 -or -not $ma20[$i]) { continue }
        if ($Prices[$i].close -gt $ma20[$i]) { $daysAboveMa20++ }
    }

    $recentCb = @($CbHistory | Where-Object {
        $d = ConvertTo-CbSchemeDate -Text $_.date
        $d -and ($Prices[$lastIdx].date - $d).TotalDays -ge 0 -and ($Prices[$lastIdx].date - $d).TotalDays -le 60
    })

    $reasons = @()
    $score = 0
    if ($maxRatio -ge 2.5) { $reasons += "최근 거래량이 20일 평균 대비 $([math]::Round($maxRatio,1))배로 급증 ($(if($maxRatioDate){$maxRatioDate.Substring(2,2)+'.'+$maxRatioDate.Substring(4,2)+'.'+$maxRatioDate.Substring(6,2)}))"; $score += 40 }
    if ($daysAboveMa20 -ge 4) { $reasons += "최근 5거래일 중 ${daysAboveMa20}일 20일 이동평균선 위에서 유지 중(단기 상승추세)"; $score += 20 }
    if ($recentCb.Count -gt 0) { $reasons += "최근 60일 내 CB 발행 이력 있음($($recentCb.Count)건)"; $score += 20 }
    if ($todayChg -ge 0.10) { $reasons += "최근 종가가 전일 대비 +$([math]::Round($todayChg*100,1))% 상승 중"; $score += 10 }
    if ($FinancialHealth -and $FinancialHealth.ok -and $FinancialHealth.poor) {
        foreach ($r in $FinancialHealth.reasons) { $reasons += "재무 부실: $r" }
        $score += 20
    }
    if ($yesterdayLimitUp) { $reasons += "전일 상한가 기록 — 연속 상한가(따라잡기 매수) 가능성"; $score += 25 }

    $recentStrongBullishCandle = @($CandlePatterns | Where-Object {
        $_.signal -eq 'bullish' -and $_.strong -and (ConvertTo-CbSchemeDate -Text $_.date) -and
        ($Prices[$lastIdx].date - (ConvertTo-CbSchemeDate -Text $_.date)).TotalDays -ge 0 -and
        ($Prices[$lastIdx].date - (ConvertTo-CbSchemeDate -Text $_.date)).TotalDays -le 3
    })
    if ($recentStrongBullishCandle.Count -gt 0) {
        $names = ($recentStrongBullishCandle | Select-Object -ExpandProperty pattern -Unique) -join ', '
        $reasons += "최근 3거래일 내 매수신호 캔들패턴 발생($names)"
        $score += 15
    }

    return [PSCustomObject]@{
        active        = $score -ge 40
        score         = $score
        reasons       = @($reasons)
        yesterdayLimitUp = $yesterdayLimitUp
        volumeRatio   = if ($maxRatio -gt 0) { [math]::Round($maxRatio, 2) } else { $null }
        volumeRatioDate = $maxRatioDate
        daysAboveMa20 = $daysAboveMa20
    }
}

function Get-CbSchemeStockData {
    # Get-CbSchemeWatchlist가 JSON 파일에서 읽어올 때는 PSCustomObject, 시드 배열 그대로 쓸 때는
    # hashtable이 넘어올 수 있어(둘 다 .name/.corpCode/.stockCode 프로퍼티 접근은 동일하게 동작) 타입을
    # 고정하지 않는다.
    param($Entry)
    # 42종목을 한 배치로 도는 동안 종목 하나에서 난 예외(시세 데이터 이상, 날짜 파싱 실패 등)가 나머지
    # 41종목까지 전부 날려버리지 않도록, 이 함수 전체를 try/catch로 감싸 실패를 ok=false로 흡수한다.
    try {
        $prices = Get-KrDailyPrices -StockCode $Entry.stockCode -Days 600
        if ($prices.Count -eq 0) {
            return [PSCustomObject]@{ name = $Entry.name; corpCode = $Entry.corpCode; stockCode = $Entry.stockCode; ok = $false; error = '시세 데이터를 불러오지 못했습니다.' }
        }
        $ma20 = Compute-SMA -Prices $prices -Period 20
        $ma60 = Compute-SMA -Prices $prices -Period 60
        $lastIdx = $prices.Count - 1
        $last = $prices[$lastIdx]

        $vol20Avg = $null
        if ($lastIdx -ge 19) {
            $window = $prices[($lastIdx - 19)..$lastIdx]
            $vol20Avg = [math]::Round((($window | Measure-Object -Property volume -Average).Average), 0)
        }

        # PowerShell 5.1의 ConvertTo-Json/ConvertFrom-Json은 원소가 1개(또는 0개)인 배열을 캐시에서 다시
        # 읽어올 때 배열이 아닌 단일 객체(또는 $null)로 되돌리는 경우가 있어(cb_monitor.ps1에서도 같은
        # 문제를 겪음), .Count가 조용히 $null이 되어 화면에 "null"이 찍히는 버그가 있었다(2026-08-09).
        # 캐시를 거치는 값은 항상 @()로 다시 감싸 배열임을 강제한다.
        $limitUps = @(Get-CbSchemeLimitUpDays -Prices $prices -Ma20 $ma20)
        $cbHistory = @(Get-CbSchemeHistory -CorpCode $Entry.corpCode)
        $linkage = @(Get-CbSchemeLinkage -CbHistory $cbHistory -LimitUpDays $limitUps -Prices $prices)

        # 각 상한가일/CB 발행일 "직전"에 거래량이 이상 급증하기 시작한 지점을 개별적으로 찾아 붙인다
        # (2026-08-10 — "cb발생 전, 상한가 발생 전 변동도 그래프에 날짜로 표시해줘" 요청 반영).
        $dateIndex = @{}
        for ($i = 0; $i -lt $prices.Count; $i++) { $dateIndex[$prices[$i].date.ToString('yyyyMMdd')] = $i }
        foreach ($d in $limitUps) {
            $d | Add-Member -MemberType NoteProperty -Name 'preSurgeDate' -Value (Get-CbSchemeSurgeStartBefore -Prices $prices -DateIndex $dateIndex -EventDate $d.date) -Force
        }
        foreach ($cb in $cbHistory) {
            $cb | Add-Member -MemberType NoteProperty -Name 'preSurgeDate' -Value (Get-CbSchemeSurgeStartBefore -Prices $prices -DateIndex $dateIndex -EventDate $cb.date) -Force
        }
        $financialHealth = Get-CbSchemeFinancialHealthFlag -CorpCode $Entry.corpCode

        # 캔들패턴(최근 90거래일)과 이중천정/이중바닥형 차트패턴(스윙 고점/저점 기반) — 2026-08-10 추가.
        $candlePatterns = @(Get-CbSchemeCandlePatterns -Prices $prices)
        $swings = @(Get-CbSchemeSwingPoints -Prices $prices)
        $chartPatterns = @(Get-CbSchemeDoubleTopBottom -Prices $prices -Swings $swings)

        $precursor = Get-CbSchemePrecursorAlert -Prices $prices -CbHistory $cbHistory -FinancialHealth $financialHealth -CandlePatterns $candlePatterns

        # CB를 자주 발행한 종목(2회+)만 뉴스 검색까지 돌린다 — 54종목 전체에 붙이면 새로고침이 훨씬
        # 느려지고, 애초에 "왜 자꾸 CB를 발행하는지" 궁금한 대상은 빈발 발행사이지 CB가 없거나 1번뿐인
        # 종목이 아니기 때문. 네이버 검색 스크래핑이라 실패해도(레이아웃 변경 등) 빈 배열로 넘어간다.
        $cbCountForNews = [int]@($cbHistory).Count
        $newsSummary = if ($cbCountForNews -ge 2) { @(Get-CbSchemeNewsSummary -StockName $Entry.name) } else { @() }

        $newsUrl = "https://search.naver.com/search.naver?where=news&query=$([System.Uri]::EscapeDataString("$($Entry.name) 전환사채 상한가"))&sort=1"

        return [PSCustomObject]@{
            name           = $Entry.name; corpCode = $Entry.corpCode; stockCode = $Entry.stockCode; ok = $true
            latestPrice    = $last.close
            latestDate     = $last.date.ToString('yyyyMMdd')
            ma20           = $ma20[$lastIdx]
            ma60           = $ma60[$lastIdx]
            aboveMa20      = if ($ma20[$lastIdx]) { $last.close -gt $ma20[$lastIdx] } else { $null }
            aboveMa60      = if ($ma60[$lastIdx]) { $last.close -gt $ma60[$lastIdx] } else { $null }
            latestVolume   = $last.volume
            avgVolume20    = $vol20Avg
            volumeRatio    = if ($vol20Avg -and $vol20Avg -gt 0) { [math]::Round($last.volume / $vol20Avg, 2) } else { $null }
            limitUpDays    = $limitUps
            limitUpCount   = [int]@($limitUps).Count
            cbHistory      = $cbHistory
            cbCount        = [int]@($cbHistory).Count
            cbLinkage      = $linkage
            cbLinkedCount  = [int](($linkage | Measure-Object -Property limitUpsWithin60d -Sum).Sum)
            precursorAlert = $precursor
            financialHealth = $financialHealth
            candlePatterns = $candlePatterns
            chartPatterns  = $chartPatterns
            newsSummary    = $newsSummary
            newsUrl        = $newsUrl
        }
    } catch {
        return [PSCustomObject]@{ name = $Entry.name; corpCode = $Entry.corpCode; stockCode = $Entry.stockCode; ok = $false; error = "처리 중 오류: $($_.Exception.Message)" }
    }
}

function Get-CbSchemeDashboard {
    param([switch]$Force)
    $ttlHours = if ($Force) { 0 } else { 24 }
    return Get-CachedResult -SubDir 'cb_scheme_dashboard' -Key 'watchlist_v1' -TtlHours $ttlHours -Fetch {
        $watchlist = @(Get-CbSchemeWatchlist)
        $items = @()
        foreach ($entry in $watchlist) {
            try {
                $data = Get-CbSchemeStockData -Entry $entry
                $data | Add-Member -MemberType NoteProperty -Name 'source' -Value $entry.source -Force
                $items += $data
            } catch {
                $items += [PSCustomObject]@{ name = $entry.name; corpCode = $entry.corpCode; stockCode = $entry.stockCode; ok = $false; error = "처리 중 오류: $($_.Exception.Message)"; source = $entry.source }
            }
        }
        # 상한가를 많이 기록한 종목이 맨 위로 오도록 정렬(1순위), 동률이면 CB→상한가 연계가 큰 순(2순위).
        $sorted = @($items | Sort-Object -Property @{Expression = { if ($_.ok) { $_.limitUpCount } else { -1 } }; Descending = $true }, @{Expression = { if ($_.ok) { $_.cbLinkedCount } else { 0 } }; Descending = $true })
        return @{
            generatedAt = (Get-Date).ToString('o')
            count       = $sorted.Count
            items       = $sorted
        }
    }
}

function Get-CbSchemeChartSeries {
    # 대시보드 행을 클릭했을 때 보여줄 시세+거래량 시계열(600거래일). CB/상한가 마커는 이미
    # 대시보드 응답(cbHistory/limitUpDays)에 있으므로 여기서는 그래프를 그릴 원재료만 가볍게 반환한다.
    param([string]$StockCode)
    return Get-CachedResult -SubDir 'cb_scheme_chart' -Key $StockCode -TtlHours 4 -Fetch {
        $prices = Get-KrDailyPrices -StockCode $StockCode -Days 600
        if ($prices.Count -eq 0) { return $null }
        $ma20 = Compute-SMA -Prices $prices -Period 20
        $ma60 = Compute-SMA -Prices $prices -Period 60
        $series = @()
        for ($i = 0; $i -lt $prices.Count; $i++) {
            $series += [PSCustomObject]@{
                date   = $prices[$i].date.ToString('yyyyMMdd')
                close  = $prices[$i].close
                volume = $prices[$i].volume
                ma20   = $ma20[$i]
                ma60   = $ma60[$i]
            }
        }
        return @{ series = $series }
    }
}
