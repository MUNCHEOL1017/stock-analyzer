# 동종업계(피어) 비교·순위 모듈. lib.ps1/analysis.ps1 뒤에 dot-source.
# 피어 스냅샷(최신 연도 핵심 지표)을 캐시하며, 분석 대상의 업종 내 순위를 계산.

function Get-PeerGroups {
    $f = Join-Path $DataDir "peers.json"
    if (Test-Path $f) {
        try { return @(Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return @() }
    }
    return @()
}

function Get-PeerGroupFor {
    param([string]$Market, [string]$Key)
    foreach ($g in (Get-PeerGroups)) {
        if ($g.market -ne $Market) { continue }
        if (@($g.members | Where-Object { $_.key -eq $Key }).Count -gt 0) { return $g }
    }
    # 수동 등록된 피어 그룹이 없으면, DART 업종코드(induty_code) 기반 자동 분류로 폴백 (KR 전용)
    if ($Market -eq 'KR') {
        $auto = Get-AutoPeerGroupFor -CorpCode $Key
        if ($auto) { return $auto }
    }
    return $null
}

# ---------- 업종코드(induty_code) 기반 자동 피어 그룹 (수동 등록이 없는 종목용 폴백) ----------
$Global:IndutyIndexCache = $null
function Get-IndutyIndex {
    if ($null -ne $Global:IndutyIndexCache) { return $Global:IndutyIndexCache }
    $f = Join-Path $DataDir "induty_index.json"
    if (Test-Path $f) {
        try { $Global:IndutyIndexCache = @(Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json) }
        catch { $Global:IndutyIndexCache = @() }
    } else {
        $Global:IndutyIndexCache = @()
    }
    return $Global:IndutyIndexCache
}

function Get-AutoPeerGroupFor {
    # 같은 induty_code(DART 업종코드)를 가진 다른 상장사를 자동으로 피어 그룹으로 구성.
    # induty_index.json에는 매출액 등 규모 정보가 없어 이 단계에서는 "매출액 상위"를 알 수 없다 -
    # 후보 풀을 넉넉히(기본 20개) 가져온 뒤, Build-PeerAnalysis에서 실제 매출액을 조회해 상위 5개사로 추린다.
    param([string]$CorpCode, [int]$MaxMembers = 20)
    $idx = Get-IndutyIndex
    if ($idx.Count -eq 0) { return $null }
    $self = $idx | Where-Object { $_.corp_code -eq $CorpCode } | Select-Object -First 1
    if (-not $self -or -not $self.induty_code) { return $null }
    $peers = @($idx | Where-Object { $_.induty_code -eq $self.induty_code -and $_.corp_code -ne $CorpCode })
    if ($peers.Count -eq 0) { return $null }
    if ($peers.Count -gt $MaxMembers) { $peers = @($peers | Select-Object -First $MaxMembers) }
    $members = @($peers | ForEach-Object { @{ key = $_.corp_code; name = $_.name } })
    return [PSCustomObject]@{
        market  = 'KR'
        sector  = "자동분류(업종코드 $($self.induty_code))"
        members = $members
    }
}

# ---------- 스냅샷 캐시 ----------
function Get-PeerCache {
    $f = Join-Path $DataDir "peer_cache.json"
    if (Test-Path $f) {
        try {
            $obj = Get-Content $f -Raw -Encoding UTF8 | ConvertFrom-Json
            $h = @{}
            foreach ($p in $obj.PSObject.Properties) { $h[$p.Name] = $p.Value }
            return $h
        } catch { return @{} }
    }
    return @{}
}
function Save-PeerCache {
    param($Cache)
    $f = Join-Path $DataDir "peer_cache.json"
    try { $Cache | ConvertTo-Json -Depth 6 | Set-Content -Path $f -Encoding UTF8 } catch {}
}

# ---------- KR 피어 스냅샷 ----------
function Get-KrPeerSnapshot {
    param([string]$CorpCode, [string]$Name)
    $thisYear = (Get-Date).Year
    $years = @()
    foreach ($y in @(($thisYear-1),($thisYear-2),($thisYear-3),($thisYear-4),($thisYear-5))) {
        $m = Get-KrYearMetrics -CorpCode $CorpCode -Year $y
        if ($m) { $years += $m }
        if ($years.Count -ge 3) { break }
    }
    if ($years.Count -eq 0) { return $null }
    $lt = $years[0]
    $pv = if ($years.Count -gt 1) { $years[1] } else { $null }
    $revenues = @($years | ForEach-Object { [PSCustomObject]@{ year = $_.year; revenue = $_.revenue } })

    $stockCode = $null
    try {
        $info = (Get-KrCorpList) | Where-Object { $_.corp_code -eq $CorpCode } | Select-Object -First 1
        if ($info) { $stockCode = $info.stock_code }
    } catch {}
    $price = if ($stockCode) { Get-KrPrice -StockCode $stockCode } else { $null }

    return New-PeerSnapshot -Name $Name -Year $lt.year `
        -Revenue $lt.revenue -RevenuePrev ($(if ($pv) { $pv.revenue } else { $null })) `
        -OpIncome $lt.operatingIncome -NetIncome $lt.ownersNetIncome -Equity $lt.equity -Liabilities $lt.liabilities `
        -Revenues $revenues -Eps $lt.eps -Price $price
}

# ---------- US 피어 스냅샷 (companyconcept - 소용량) ----------
function Get-UsConceptAnnual {
    param([string]$Cik10, [string[]]$Concepts, [string]$Unit = 'USD')
    foreach ($c in $Concepts) {
        $txt = Invoke-CurlText -Url "https://data.sec.gov/api/xbrl/companyconcept/CIK$Cik10/us-gaap/$c.json" -UserAgent $Global:SecUserAgent -Retries 1 -RetryDelaySec 2
        if (-not $txt) { continue }
        try { $obj = ConvertFrom-JsonCaseSensitive -Json $txt } catch { continue }
        $units = $obj['units']
        if (-not $units -or -not $units.ContainsKey($Unit)) { continue }
        $recs = foreach ($u in @($units[$Unit])) {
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
            $annual = @($annual | Where-Object { if ($_.start) { ([datetime]$_.end - [datetime]$_.start).Days -ge 300 } else { $true } })
        }
        if ($annual.Count -eq 0) { continue }
        $grouped = $annual | Group-Object end | ForEach-Object { $_.Group | Sort-Object filed -Descending | Select-Object -First 1 }
        $sorted = @($grouped | Sort-Object end -Descending)
        if ($sorted.Count -gt 0) { return $sorted }
    }
    return @()
}

function Get-UsPeerSnapshot {
    # SEC companyconcept를 지표별로 따로 조회하면 종목 1개당 최대 10회 호출이 필요해 레이트리밋에
    # 취약하다(일부 지표가 조용히 누락됨). 자기 종목 분석(lib.ps1 Get-UsOverview)과 동일하게
    # companyfacts를 1회만 받아 메모리 상에서 Get-UsGaapAnnual로 지표를 뽑는 방식으로 통일한다.
    param([string]$Ticker, [string]$Name)
    $entry = Resolve-UsEntry -Symbol $Ticker
    if (-not $entry) { return $null }
    $cik = $entry.cik10
    $factsText = Invoke-CurlText -Url "https://data.sec.gov/api/xbrl/companyfacts/CIK$($entry.cik10).json" -UserAgent $Global:SecUserAgent -Retries 2 -RetryDelaySec 3
    if (-not $factsText) { return $null }
    try { $facts = ConvertFrom-JsonCaseSensitive -Json $factsText } catch { return $null }

    $revA = Get-UsGaapAnnual $facts @('Revenues','RevenueFromContractWithCustomerExcludingAssessedTax','RevenueFromContractWithCustomerIncludingAssessedTax')
    $opA  = Get-UsGaapAnnual $facts @('OperatingIncomeLoss')
    $niA  = Get-UsGaapAnnual $facts @('NetIncomeLoss')
    $eqA  = Get-UsGaapAnnual $facts @('StockholdersEquity','StockholdersEquityIncludingPortionAttributableToNoncontrollingInterest')
    $liA  = Get-UsGaapAnnual $facts @('Liabilities')
    $epsA = Get-UsGaapAnnual $facts @('EarningsPerShareBasic','EarningsPerShareBasicAndDiluted') 'USD/shares'
    if ($revA.Count -eq 0 -and $opA.Count -eq 0) { return $null }
    function v0($arr) { if ($arr.Count -gt 0) { ToNum $arr[0].val } else { $null } }
    function v1($arr) { if ($arr.Count -gt 1) { ToNum $arr[1].val } else { $null } }
    $yr = if ($revA.Count -gt 0) { ([datetime]$revA[0].end).Year } elseif ($opA.Count -gt 0) { ([datetime]$opA[0].end).Year } else { $null }
    $revenues = @()
    for ($i = 0; $i -lt [Math]::Min(3, $revA.Count); $i++) {
        $revenues += [PSCustomObject]@{ year = ([datetime]$revA[$i].end).Year; revenue = (ToNum $revA[$i].val) }
    }
    $price = Get-UsPrice -Symbol $Ticker
    return New-PeerSnapshot -Name $Name -Year $yr `
        -Revenue (v0 $revA) -RevenuePrev (v1 $revA) `
        -OpIncome (v0 $opA) -NetIncome (v0 $niA) -Equity (v0 $eqA) -Liabilities (v0 $liA) `
        -Revenues $revenues -Eps (v0 $epsA) -Price $price
}

function New-PeerSnapshot {
    param($Name, $Year, $Revenue, $RevenuePrev, $OpIncome, $NetIncome, $Equity, $Liabilities, $Revenues = @(), $Eps, $Price)
    $shares = if ($null -ne $Eps -and $Eps -ne 0 -and $null -ne $NetIncome) { $NetIncome / $Eps } else { $null }
    $per = if ($null -ne $Price -and $null -ne $Eps -and $Eps -gt 0) { $Price / $Eps } else { $null }
    $bps = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $Equity) { $Equity / $shares } else { $null }
    $pbr = if ($null -ne $Price -and $null -ne $bps -and $bps -gt 0) { $Price / $bps } else { $null }
    $marketCap = if ($null -ne $Price -and $null -ne $shares -and $shares -gt 0) { $Price * $shares } else { $null }
    [PSCustomObject]@{
        name            = $Name
        year            = $Year
        revenue         = $Revenue
        revenues        = $Revenues   # 최근 3년 {year, revenue}
        operatingIncome = $OpIncome
        netIncome       = $NetIncome
        opMargin        = Safe-Div $OpIncome $Revenue
        roe             = Safe-Div $NetIncome $Equity
        debtRatio       = Safe-Div $Liabilities $Equity
        revGrowth       = if ($null -ne $Revenue -and $null -ne $RevenuePrev -and $RevenuePrev -gt 0) { $Revenue / $RevenuePrev - 1 } else { $null }
        eps             = $Eps
        price           = $Price
        per             = $per
        pbr             = $pbr
        marketCap       = $marketCap
    }
}

function Get-RevByYear {
    # 스냅샷의 revenues 배열에서 특정 연도 매출을 반환 (없으면 $null)
    param($Revenues, [int]$Year)
    if (-not $Revenues) { return $null }
    $hit = $Revenues | Where-Object { [int]$_.year -eq $Year } | Select-Object -First 1
    if ($hit) { return $hit.revenue }
    return $null
}

function Get-PeerSnapshotCached {
    # 실측 결과, 피어 비교가 느렸던 진짜 원인은 캐시 매커니즘 자체가 아니라 "재무데이터가 아예 없는
    # (상장폐지/미제출 등) 업종코드 색인 속 죽은 종목"이었다 - 이런 종목은 5개 후보연도 x CFS/OFS를
    # 전부 실패할 때까지 시도하느라 건당 10초 넘게 걸리는데, 실패 결과를 캐시하지 않아서 그 종목이
    # 다른 종목의 피어로 나올 때마다 매번 처음부터 다시 실패했다. 실패도 캐시하되(24시간, 성공보다
    # 짧게 - 다음 분기엔 데이터가 올라올 수도 있으니), 조회 자체를 건너뛰어 낭비를 없앤다.
    param([string]$Market, [string]$Key, [string]$Name, $Cache)
    $ck = "$Market`:$Key"
    if ($Cache.ContainsKey($ck)) {
        $c = $Cache[$ck]
        try {
            $age = (Get-Date) - [datetime]$c.cachedAt
            $ttlDays = if ($c.failed) { 1 } else { 7 }
            if ($age.TotalDays -lt $ttlDays) { if ($c.failed) { return $null } else { return $c } }
        } catch {}
    }
    $snap = if ($Market -eq 'KR') { Get-KrPeerSnapshot -CorpCode $Key -Name $Name } else { Get-UsPeerSnapshot -Ticker $Key -Name $Name }
    if ($snap) {
        $snap | Add-Member -NotePropertyName cachedAt -NotePropertyValue ((Get-Date).ToString('o')) -Force
        $Cache[$ck] = $snap
    } else {
        $Cache[$ck] = [PSCustomObject]@{ failed = $true; cachedAt = (Get-Date).ToString('o') }
    }
    return $snap
}

# ---------- 스크리너 ----------
# "이미 아는 종목만 딥다이브 가능"하던 구조를 보완: 지금까지 동종업계 비교 과정에서 누적된
# peer_cache.json(수백 개 종목의 PER/PBR/ROE/부채비율 스냅샷)을 조건으로 필터링해 후보를 찾아준다.
# 전체 상장사 실시간 스크리닝은 아니고 "그동안 분석/비교에 등장했던 종목들 중에서" 찾는 것이라는
# 한계는 있지만, 매번 개별 종목을 알고 검색해야 하던 것과 달리 조건만으로 후보를 발견할 수 있다.
function Search-Screener {
    param([Nullable[double]]$MinRoe, [Nullable[double]]$MaxPer, [Nullable[double]]$MaxDebtRatio, [Nullable[double]]$MinOpMargin, [int]$Limit = 50)
    $cache = Get-PeerCache
    $results = @()
    foreach ($key in $cache.Keys) {
        if ($key -notlike 'KR:*') { continue }
        $c = $cache[$key]
        if ($null -ne $MinRoe -and ($null -eq $c.roe -or $c.roe -lt $MinRoe)) { continue }
        if ($null -ne $MaxPer -and ($null -eq $c.per -or $c.per -le 0 -or $c.per -gt $MaxPer)) { continue }
        if ($null -ne $MaxDebtRatio -and ($null -eq $c.debtRatio -or $c.debtRatio -gt $MaxDebtRatio)) { continue }
        if ($null -ne $MinOpMargin -and ($null -eq $c.opMargin -or $c.opMargin -lt $MinOpMargin)) { continue }
        $corpCode = $key -replace '^KR:', ''
        $results += [PSCustomObject]@{
            corpCode = $corpCode; name = $c.name; per = $c.per; pbr = $c.pbr; roe = $c.roe
            debtRatio = $c.debtRatio; opMargin = $c.opMargin; revGrowth = $c.revGrowth; marketCap = $c.marketCap
        }
    }
    $sorted = @($results | Sort-Object -Property @{Expression = { if ($null -eq $_.roe) { [double]::MinValue } else { $_.roe } }; Descending = $true})
    return @{
        totalCandidates = $cache.Keys.Count
        matched = $sorted.Count
        results = @($sorted | Select-Object -First $Limit)
    }
}

# ---------- 순위 계산 ----------
function Rank-Among {
    # $Value 가 $All(숫자 배열) 중 몇 위인지. Higher=$true면 클수록 1위.
    param($Value, [double[]]$All, [bool]$Higher)
    if ($null -eq $Value) { return $null }
    $valid = @($All | Where-Object { $_ -ne $null })
    if ($valid.Count -eq 0) { return $null }
    $better = 0
    foreach ($x in $valid) {
        if ($Higher) { if ($x -gt $Value) { $better++ } }
        else { if ($x -lt $Value) { $better++ } }
    }
    return ($better + 1)
}

function Build-PeerAnalysis {
    param([string]$Market, [string]$SelfKey, $SelfDerived, $SelfValuation)
    $group = Get-PeerGroupFor -Market $Market -Key $SelfKey
    if (-not $group) {
        return [PSCustomObject]@{ available = $false; reason = "이 종목에 대한 내장 동종업계 피어 그룹이 없습니다." }
    }

    # 자기 스냅샷은 이미 계산된 지표에서 구성
    $lt = $SelfDerived[0]
    $pv = if ($SelfDerived.Count -gt 1) { $SelfDerived[1] } else { $null }
    $selfRevenues = @($SelfDerived | ForEach-Object { [PSCustomObject]@{ year = $_.year; revenue = $_.revenue } })
    $selfPrice = if ($SelfValuation) { $SelfValuation.price } else { $null }
    $selfShares = if ($SelfValuation) { $SelfValuation.shares } else { $null }
    $selfMarketCap = if ($null -ne $selfPrice -and $null -ne $selfShares -and $selfShares -gt 0) { $selfPrice * $selfShares } else { $null }
    $selfSnap = [PSCustomObject]@{
        name            = "(분석대상)"
        year            = $lt.year
        revenue         = $lt.revenue
        revenues        = $selfRevenues
        operatingIncome = $lt.operatingIncome
        netIncome       = $lt.ownersNetIncome
        opMargin        = $lt.opMargin
        roe             = $lt.roe
        debtRatio       = $lt.debtRatio
        revGrowth       = if ($pv -and $null -ne $lt.revenue -and $null -ne $pv.revenue -and $pv.revenue -gt 0) { $lt.revenue / $pv.revenue - 1 } else { $null }
        eps             = $lt.eps
        price           = $selfPrice
        per             = if ($SelfValuation) { $SelfValuation.per } else { $null }
        pbr             = if ($SelfValuation) { $SelfValuation.pbr } else { $null }
        marketCap       = $selfMarketCap
        isSelf          = $true
    }

    $swPeer = [System.Diagnostics.Stopwatch]::StartNew()
    $cache = Get-PeerCache
    try { Write-StartupLog "    [피어타이밍] Get-PeerCache 로드 : $($swPeer.ElapsedMilliseconds)ms (후보 $($group.members.Count)개, 캐시 $($cache.Keys.Count)건)" } catch {}
    $snapshots = @()
    foreach ($m in $group.members) {
        if ($m.key -eq $SelfKey) { continue }
        $swOne = [System.Diagnostics.Stopwatch]::StartNew()
        $s = Get-PeerSnapshotCached -Market $Market -Key $m.key -Name $m.name -Cache $cache
        try { Write-StartupLog "    [피어타이밍] $($m.name)($($m.key)) : $($swOne.ElapsedMilliseconds)ms (누적 $($swPeer.ElapsedMilliseconds)ms)" } catch {}
        if ($s) {
            $snapshots += [PSCustomObject]@{
                name = $s.name; year = $s.year; revenue = $s.revenue; revenues = $s.revenues
                operatingIncome = $s.operatingIncome; netIncome = $s.netIncome
                opMargin = $s.opMargin; roe = $s.roe; debtRatio = $s.debtRatio; revGrowth = $s.revGrowth
                eps = $s.eps; price = $s.price; per = $s.per; pbr = $s.pbr; marketCap = $s.marketCap
                isSelf = $false
            }
        }
    }
    Save-PeerCache -Cache $cache
    try { Write-StartupLog "    [피어타이밍] Save-PeerCache 포함 전체 : $($swPeer.ElapsedMilliseconds)ms" } catch {}

    # 3년 매출 비교용 표시 연도 (분석대상 기준, 오래된->최신)
    $displayYears = @($SelfDerived | ForEach-Object { [int]$_.year })
    [array]::Reverse($displayYears)
    if ($displayYears.Count -gt 3) { $displayYears = $displayYears[($displayYears.Count-3)..($displayYears.Count-1)] }

    $all = @($selfSnap) + $snapshots
    $total = $all.Count

    function ColVals($prop) { @($all | ForEach-Object { $_.$prop } | Where-Object { $_ -ne $null } | ForEach-Object { [double]$_ }) }
    $opVals = ColVals 'opMargin'; $roeVals = ColVals 'roe'; $debtVals = ColVals 'debtRatio'; $growVals = ColVals 'revGrowth'

    $ranks = [PSCustomObject]@{
        opMargin  = Rank-Among $selfSnap.opMargin  $opVals   $true
        roe       = Rank-Among $selfSnap.roe       $roeVals  $true
        debtRatio = Rank-Among $selfSnap.debtRatio $debtVals $false
        revGrowth = Rank-Among $selfSnap.revGrowth $growVals $true
    }

    # 종합 순위: 4개 지표 순위의 평균(낮을수록 상위)
    $rvals = @($ranks.opMargin, $ranks.roe, $ranks.debtRatio, $ranks.revGrowth | Where-Object { $_ -ne $null })
    $overallRank = if ($rvals.Count -gt 0) { [math]::Round((($rvals | Measure-Object -Average).Average), 1) } else { $null }
    $selfSnap | Add-Member -NotePropertyName compositeRank -NotePropertyValue $overallRank -Force

    # 전체(자기 포함) 각 사에 대해서도 동일한 방식으로 종합순위 계산 -> 순위별 정렬에 사용
    foreach ($row in $all) {
        if ($row.isSelf) { continue }
        $rOp = Rank-Among $row.opMargin $opVals $true
        $rRoe = Rank-Among $row.roe $roeVals $true
        $rDebt = Rank-Among $row.debtRatio $debtVals $false
        $rGrow = Rank-Among $row.revGrowth $growVals $true
        $rv = @($rOp, $rRoe, $rDebt, $rGrow | Where-Object { $_ -ne $null })
        $cr = if ($rv.Count -gt 0) { [math]::Round((($rv | Measure-Object -Average).Average), 1) } else { $null }
        $row | Add-Member -NotePropertyName compositeRank -NotePropertyValue $cr -Force
    }

    # 매출액 기준 정렬(내림차순, null은 마지막) 후 분석대상 + 매출 상위 4개사만 표시 (총 5개)
    $sortedAll = @($all | Sort-Object -Property @{Expression = { if ($null -eq $_.revenue) { [double]::MinValue } else { [double]$_.revenue } }; Descending = $true})
    $displayRows = @($sortedAll | Select-Object -First 5)
    if (-not ($displayRows | Where-Object { $_.isSelf })) {
        # 분석대상이 매출 상위 5위 밖이면 마지막 자리를 자기 자신으로 교체(항상 본인은 표시)
        $displayRows = @($displayRows | Select-Object -First 4) + $selfSnap
    }

    return [PSCustomObject]@{
        available    = $true
        sector       = $group.sector
        peerCount    = $total
        self         = $selfSnap
        peers        = $snapshots
        displayRows  = $displayRows
        ranks        = $ranks
        overallRank  = $overallRank
        displayYears = $displayYears
    }
}
