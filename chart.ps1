# 주가 차트 + 기술적 패턴(휴리스틱) 감지 모듈. lib.ps1 뒤에 dot-source.
# 주의: 아래 패턴 감지는 규칙 기반 근사치이며 오판단 가능성이 있습니다. 투자 조언이 아닙니다.

# ---------- 일별 시세 조회 ----------

function Get-KrDailyPrices {
    # 한 번의 종목 분석 안에서도 차트/위험이벤트감지/밸류에이션추이가 각자 일별시세를 불러오는데,
    # 매번 라이브로 다시 긁으면 느리고 중복이므로 4시간 캐시(당일 시세가 갱신되는 정도의 지연은 허용).
    param([string]$StockCode, [int]$Days = 130)
    if (-not $StockCode) { return @() }
    $result = @(Get-CachedResult -SubDir 'kr_daily_prices' -Key "${StockCode}_${Days}" -TtlHours 4 -Fetch {
        Get-KrDailyPricesRaw -StockCode $StockCode -Days $Days
    })
    if ($result.Count -eq 0) { return @() }
    # JSON 캐시를 거치면 [datetime]이 문자열로 역직렬화되므로(캐시 적중 시) 다시 [datetime]으로 되돌린다.
    foreach ($row in $result) { if ($row.date) { $row.date = [datetime]$row.date } }
    return $result
}

function Get-KrDailyPricesRaw {
    # 네이버 금융 비공식 일별 시세(JS 배열 형태 텍스트). 최신이 마지막(오름차순)으로 정렬해 반환.
    param([string]$StockCode, [int]$Days = 130)
    if (-not $StockCode) { return @() }
    $end = Get-Date
    $begin = $end.AddDays(-[math]::Ceiling($Days * 1.6))  # 주말/휴장 감안 여유
    $url = "https://api.finance.naver.com/siseJson.naver?symbol=$StockCode&requestType=1&startTime=$($begin.ToString('yyyyMMdd'))&endTime=$($end.ToString('yyyyMMdd'))&timeframe=day"
    try {
        # -TimeoutSec 없이 두면 이 호출 하나가 응답 없이 멈출 때(2026-08-10, render.com에서 DART
        # 호출이 무한 대기하며 발견 — 단일 스레드 서버라 그 요청 하나가 전체를 막아버림) 서버 전체가
        # 먹통이 된다. 이 함수는 종목 하나 조회할 때마다 불려서 특히 중요.
        $res = Invoke-WebRequest -Uri $url -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36' } -UseBasicParsing -TimeoutSec 15
        $text = $res.Content
    } catch { return @() }
    $matches = [regex]::Matches($text, '\["(\d{8})",\s*([\d.]+),\s*([\d.]+),\s*([\d.]+),\s*([\d.]+),\s*(\d+)')
    $rows = foreach ($m in $matches) {
        [PSCustomObject]@{
            date   = [datetime]::ParseExact($m.Groups[1].Value, 'yyyyMMdd', $null)
            open   = [double]$m.Groups[2].Value
            high   = [double]$m.Groups[3].Value
            low    = [double]$m.Groups[4].Value
            close  = [double]$m.Groups[5].Value
            volume = [double]$m.Groups[6].Value
        }
    }
    $sorted = @($rows | Sort-Object date)
    if ($sorted.Count -gt $Days) { $sorted = @($sorted[($sorted.Count - $Days)..($sorted.Count - 1)]) }
    return $sorted
}

function Get-UsDailyPrices {
    # Yahoo Finance 차트 엔드포인트(인증 불필요). 최신이 마지막(오름차순)으로 정렬해 반환.
    param([string]$Symbol, [string]$Range = '6mo')
    if (-not $Symbol) { return @() }
    $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0 Safari/537.36'
    foreach ($yhost in @('query1', 'query2')) {
        try {
            $res = Invoke-CurlJson -Url "https://$yhost.finance.yahoo.com/v8/finance/chart/$($Symbol.ToUpper())?range=$Range&interval=1d" -UserAgent $ua
            $result = $res.chart.result[0]
            if (-not $result) { continue }
            $ts = @($result.timestamp)
            $q = $result.indicators.quote[0]
            $opens = @($q.open); $highs = @($q.high); $lows = @($q.low); $closes = @($q.close); $vols = @($q.volume)
            $rows = @()
            for ($i = 0; $i -lt $ts.Count; $i++) {
                if ($null -eq $closes[$i] -or $null -eq $opens[$i]) { continue }
                $rows += [PSCustomObject]@{
                    date   = [DateTimeOffset]::FromUnixTimeSeconds([long]$ts[$i]).UtcDateTime.Date
                    open   = [double]$opens[$i]
                    high   = [double]$highs[$i]
                    low    = [double]$lows[$i]
                    close  = [double]$closes[$i]
                    volume = if ($null -ne $vols[$i]) { [double]$vols[$i] } else { 0 }
                }
            }
            if ($rows.Count -gt 0) { return @($rows | Sort-Object date) }
        } catch {}
    }
    return @()
}

# ---------- 이동평균 ----------
function Compute-SMA {
    param([object[]]$Prices, [int]$Period)
    $out = @()
    for ($i = 0; $i -lt $Prices.Count; $i++) {
        if ($i -lt $Period - 1) { $out += $null; continue }
        $sum = 0.0
        for ($j = $i - $Period + 1; $j -le $i; $j++) { $sum += $Prices[$j].close }
        $out += [math]::Round($sum / $Period, 2)
    }
    return $out
}

# ---------- 스윙 고점/저점 탐지 ----------
function Find-SwingPoints {
    # 좌우 $Window일 동안 최고/최저인 지점을 스윙 고점/저점으로 표시
    param([object[]]$Prices, [int]$Window = 5)
    $n = $Prices.Count
    $swings = @()
    for ($i = $Window; $i -lt $n - $Window; $i++) {
        $lo = $i - $Window; $hi = $i + $Window
        $isHigh = $true; $isLow = $true
        for ($j = $lo; $j -le $hi; $j++) {
            if ($j -eq $i) { continue }
            if ($Prices[$j].high -ge $Prices[$i].high) { $isHigh = $false }
            if ($Prices[$j].low -le $Prices[$i].low) { $isLow = $false }
        }
        if ($isHigh) { $swings += [PSCustomObject]@{ index = $i; date = $Prices[$i].date; price = $Prices[$i].high; type = 'high' } }
        if ($isLow) { $swings += [PSCustomObject]@{ index = $i; date = $Prices[$i].date; price = $Prices[$i].low; type = 'low' } }
    }
    return @($swings | Sort-Object index)
}

# ---------- 패턴 감지 (휴리스틱, 참고용) ----------

function New-ChartPoint {
    # 스윙 포인트를 차트 번호 마커에 대응하는 역할 설명(role)이 붙은 새 객체로 복제.
    # 원본 스윙 객체를 그대로 재사용하면 여러 패턴이 같은 스윙을 참조할 때 role이 서로 덮어써질 수 있어 항상 새로 만든다.
    param($Point, [string]$Role)
    [PSCustomObject]@{ date = $Point.date; price = $Point.price; type = $Point.type; role = $Role }
}

function Detect-DoubleTopBottom {
    # 확정 여부를 이분법으로 자르지 않고, 조건에 얼마나 가까운지를 confidence(0~100)로 항상 계산해 반환
    param([object[]]$Swings, [object[]]$Prices)
    $candidates = @()
    $highs = @($Swings | Where-Object { $_.type -eq 'high' })
    $lows  = @($Swings | Where-Object { $_.type -eq 'low' })

    if ($highs.Count -ge 2) {
        $h1 = $highs[-2]; $h2 = $highs[-1]
        $midLow = @($lows | Where-Object { $_.index -gt $h1.index -and $_.index -lt $h2.index } | Sort-Object price | Select-Object -First 1)
        if ($midLow.Count -gt 0) {
            $diffPct = [math]::Abs($h1.price - $h2.price) / $h1.price
            $dropPct = ($h1.price - $midLow[0].price) / $h1.price
            $heightScore = [math]::Max(0, 100 - ($diffPct / 0.06 * 100))
            $depthScore  = [math]::Min(100, [math]::Max(0, $dropPct / 0.05 * 100))
            $confidence = [math]::Round(($heightScore + $depthScore) / 2, 1)
            $candidates += [PSCustomObject]@{
                type = 'doubleTop'; signal = 'sell'; label = '이중천정(쌍봉)'; confidence = $confidence
                points = @((New-ChartPoint $h1 '첫 번째 고점'), (New-ChartPoint $midLow[0] '넥라인(저점)'), (New-ChartPoint $h2 '두 번째 고점'))
                note = "전고점 부근에서 두 번 저항($([math]::Round($h1.price)) / $([math]::Round($h2.price)))을 받고 되밀리는 쌍봉 형태입니다. 넥라인($([math]::Round($midLow[0].price))) 이탈 시 추가 하락 가능성에 유의하세요."
            }
        }
    }
    if ($lows.Count -ge 2) {
        $l1 = $lows[-2]; $l2 = $lows[-1]
        $midHigh = @($highs | Where-Object { $_.index -gt $l1.index -and $_.index -lt $l2.index } | Sort-Object price -Descending | Select-Object -First 1)
        if ($midHigh.Count -gt 0) {
            $diffPct = [math]::Abs($l1.price - $l2.price) / $l1.price
            $risePct = ($midHigh[0].price - $l1.price) / $l1.price
            $heightScore = [math]::Max(0, 100 - ($diffPct / 0.06 * 100))
            $riseScore   = [math]::Min(100, [math]::Max(0, $risePct / 0.05 * 100))
            $confidence = [math]::Round(($heightScore + $riseScore) / 2, 1)
            $candidates += [PSCustomObject]@{
                type = 'doubleBottom'; signal = 'buy'; label = '이중바닥(쌍바닥)'; confidence = $confidence
                points = @((New-ChartPoint $l1 '첫 번째 저점'), (New-ChartPoint $midHigh[0] '넥라인(고점)'), (New-ChartPoint $l2 '두 번째 저점'))
                note = "동일한 지지선 부근($([math]::Round($l1.price)) / $([math]::Round($l2.price)))에서 두 번 반등한 쌍바닥 형태입니다. 넥라인($([math]::Round($midHigh[0].price))) 돌파 시 추세 전환 가능성이 있습니다."
            }
        }
    }
    return @($candidates)
}

function Detect-HeadAndShoulders {
    param([object[]]$Swings)
    $candidates = @()
    $highs = @($Swings | Where-Object { $_.type -eq 'high' })
    $lows  = @($Swings | Where-Object { $_.type -eq 'low' })

    if ($highs.Count -ge 3) {
        $ls = $highs[-3]; $head = $highs[-2]; $rs = $highs[-1]
        $shoulderDiff = [math]::Abs($ls.price - $rs.price) / $ls.price
        $headAbove = ($head.price - [math]::Max($ls.price, $rs.price)) / $ls.price
        if ($headAbove -gt 0) {
            $shoulderScore = [math]::Max(0, 100 - ($shoulderDiff / 0.12 * 100))
            $headScore = [math]::Min(100, $headAbove / 0.04 * 100)
            $confidence = [math]::Round(($shoulderScore + $headScore) / 2, 1)
            $neckline = @($lows | Where-Object { $_.index -gt $ls.index -and $_.index -lt $rs.index })
            $ordered = @(@($ls, $head, $rs) + $neckline | Sort-Object index)
            $points = @($ordered | ForEach-Object {
                $role = if ($_.index -eq $ls.index) { '왼쪽 어깨' } elseif ($_.index -eq $head.index) { '머리(고점)' } elseif ($_.index -eq $rs.index) { '오른쪽 어깨' } else { '넥라인' }
                New-ChartPoint $_ $role
            })
            $candidates += [PSCustomObject]@{
                type = 'headShoulders'; signal = 'sell'; label = '헤드앤숄더'; confidence = $confidence
                points = $points
                note = "왼쪽 어깨-머리-오른쪽 어깨 형태로 고점을 형성하며 매수세 고갈 신호로 해석됩니다. 목선 이탈 시 하락 지속 가능성에 유의하세요."
            }
        }
    }
    if ($lows.Count -ge 3) {
        $ls = $lows[-3]; $head = $lows[-2]; $rs = $lows[-1]
        $shoulderDiff = [math]::Abs($ls.price - $rs.price) / $ls.price
        $headBelow = ([math]::Min($ls.price, $rs.price) - $head.price) / $ls.price
        if ($headBelow -gt 0) {
            $shoulderScore = [math]::Max(0, 100 - ($shoulderDiff / 0.12 * 100))
            $headScore = [math]::Min(100, $headBelow / 0.04 * 100)
            $confidence = [math]::Round(($shoulderScore + $headScore) / 2, 1)
            $neckline = @($highs | Where-Object { $_.index -gt $ls.index -and $_.index -lt $rs.index })
            $ordered = @(@($ls, $head, $rs) + $neckline | Sort-Object index)
            $points = @($ordered | ForEach-Object {
                $role = if ($_.index -eq $ls.index) { '왼쪽 어깨(저점)' } elseif ($_.index -eq $head.index) { '머리(저점)' } elseif ($_.index -eq $rs.index) { '오른쪽 어깨(저점)' } else { '넥라인' }
                New-ChartPoint $_ $role
            })
            $candidates += [PSCustomObject]@{
                type = 'invHeadShoulders'; signal = 'buy'; label = '역헤드앤숄더'; confidence = $confidence
                points = $points
                note = "왼쪽 어깨-머리-오른쪽 어깨 형태로 저점을 다지며 저점 상승(바닥 탈출) 신호로 해석됩니다. 목선 돌파 시 상승 전환 가능성이 있습니다."
            }
        }
    }
    return @($candidates)
}

function Detect-Triangle {
    # 최근 구간의 스윙고점/저점 기울기를 선형회귀로 근사해 하강/상승/대칭 삼각형 중 가장 근접한 형태 하나를 confidence와 함께 반환
    param([object[]]$Swings, [int]$LookbackBars = 60)
    if ($Swings.Count -eq 0) { return @() }
    $maxIndex = ($Swings | Measure-Object -Property index -Maximum).Maximum
    $recent = @($Swings | Where-Object { $_.index -ge ($maxIndex - $LookbackBars) })
    $highs = @($recent | Where-Object { $_.type -eq 'high' })
    $lows  = @($recent | Where-Object { $_.type -eq 'low' })
    if ($highs.Count -lt 2 -or $lows.Count -lt 2) { return @() }

    function LinRegSlope($pts) {
        $n = $pts.Count
        $sumX = 0.0; $sumY = 0.0; $sumXY = 0.0; $sumXX = 0.0
        for ($i = 0; $i -lt $n; $i++) { $sumX += $i; $sumY += $pts[$i].price; $sumXY += $i * $pts[$i].price; $sumXX += $i * $i }
        $denom = ($n * $sumXX - $sumX * $sumX)
        if ($denom -eq 0) { return 0 }
        $slope = ($n * $sumXY - $sumX * $sumY) / $denom
        return $slope / $pts[0].price
    }
    $highSlope = LinRegSlope $highs
    $lowSlope  = LinRegSlope $lows

    function Norm($v, $scale) { [math]::Max(0, [math]::Min(100, ($v / $scale * 100))) }
    $highDownScore = Norm (-$highSlope) 0.04
    $highFlatScore = [math]::Max(0, 100 - ([math]::Abs($highSlope) / 0.02 * 100))
    $lowUpScore    = Norm $lowSlope 0.04
    $lowFlatScore  = [math]::Max(0, 100 - ([math]::Abs($lowSlope) / 0.02 * 100))

    $options = @(
        [PSCustomObject]@{ type = 'triangleDesc'; signal = 'sell'; label = '하강 삼각형 수렴'; score = ($highDownScore + $lowFlatScore) / 2
            note = '고점은 계속 낮아지는데 저점은 유지되는 하강 삼각형 형태입니다. 하단 지지선 이탈 시 하락 지속 가능성에 유의하세요.' }
        [PSCustomObject]@{ type = 'triangleAsc'; signal = 'buy'; label = '상승 삼각형 수렴'; score = ($lowUpScore + $highFlatScore) / 2
            note = '저점은 계속 높아지는데 고점은 유지되는 상승 삼각형 형태입니다. 상단 저항선 돌파 시 상승 지속 가능성이 있습니다.' }
        [PSCustomObject]@{ type = 'triangleSym'; signal = 'neutral'; label = '대칭 삼각형 수렴'; score = ($highDownScore + $lowUpScore) / 2
            note = '고점은 낮아지고 저점은 높아지며 변동성이 축소되는 대칭 삼각형입니다. 상하단 중 어느 쪽을 돌파하는지에 따라 방향이 결정될 가능성이 큽니다.' }
    )
    $best = $options | Sort-Object score -Descending | Select-Object -First 1
    $orderedPts = @(@($highs) + @($lows) | Sort-Object index)
    $points = @($orderedPts | ForEach-Object { New-ChartPoint $_ $(if ($_.type -eq 'high') { '스윙 고점' } else { '스윙 저점' }) })
    return @([PSCustomObject]@{
        type = $best.type; signal = $best.signal; label = $best.label; confidence = [math]::Round($best.score, 1)
        points = $points; note = $best.note
    })
}

function Detect-SupportResistanceBreak {
    # 최근 구간의 수평 지지/저항선을 찾아, 이미 돌파했으면 높은 confidence로, 아직 돌파 전(접근 중)이면 낮은 confidence로 반환
    param([object[]]$Swings, [object[]]$Prices, [int]$LookbackBars = 90)
    $candidates = @()
    if ($Prices.Count -eq 0) { return @() }
    $maxIndex = ($Prices.Count - 1)
    $lastClose = $Prices[-1].close

    $recentSwings = @($Swings | Where-Object { $_.index -ge ($maxIndex - $LookbackBars) -and $_.index -lt $maxIndex })
    $highs = @($recentSwings | Where-Object { $_.type -eq 'high' })
    $lows  = @($recentSwings | Where-Object { $_.type -eq 'low' })

    if ($highs.Count -ge 2) {
        $ref = ($highs | Sort-Object price -Descending)[0]
        $cluster = @($highs | Where-Object { [math]::Abs($_.price - $ref.price) / $ref.price -le 0.025 })
        if ($cluster.Count -ge 2) {
            $touchScore = [math]::Min(100, $cluster.Count * 35)
            $proxPct = [math]::Abs($lastClose - $ref.price) / $ref.price
            $proxScore = if ($lastClose -gt $ref.price) { 100 } else { [math]::Max(0, 100 - ($proxPct / 0.05 * 100)) }
            $confidence = [math]::Round(($touchScore + $proxScore) / 2, 1)
            $verb = if ($lastClose -gt $ref.price) { '종가 기준으로 상향 돌파했습니다' } else { '향해 접근하고 있습니다(아직 돌파 전)' }
            $candidates += [PSCustomObject]@{
                type = 'resistanceBreak'; signal = 'buy'; label = '저항선 상향 돌파'; confidence = $confidence
                points = @($cluster | ForEach-Object { New-ChartPoint $_ '저항 터치' })
                note = "$([math]::Round($ref.price))원대에서 $($cluster.Count)차례 저항을 받던 구간을 $verb. 거래량이 동반됐는지 함께 확인하는 것이 좋습니다."
            }
        }
    }
    if ($lows.Count -ge 2) {
        $ref = ($lows | Sort-Object price)[0]
        $cluster = @($lows | Where-Object { [math]::Abs($_.price - $ref.price) / $ref.price -le 0.025 })
        if ($cluster.Count -ge 2) {
            $touchScore = [math]::Min(100, $cluster.Count * 35)
            $proxPct = [math]::Abs($lastClose - $ref.price) / $ref.price
            $proxScore = if ($lastClose -lt $ref.price) { 100 } else { [math]::Max(0, 100 - ($proxPct / 0.05 * 100)) }
            $confidence = [math]::Round(($touchScore + $proxScore) / 2, 1)
            $verb = if ($lastClose -lt $ref.price) { '종가 기준으로 하향 이탈했습니다' } else { '향해 접근하고 있습니다(아직 이탈 전)' }
            $candidates += [PSCustomObject]@{
                type = 'supportBreak'; signal = 'sell'; label = '지지선 하향 이탈'; confidence = $confidence
                points = @($cluster | ForEach-Object { New-ChartPoint $_ '지지 터치' })
                note = "$([math]::Round($ref.price))원대에서 $($cluster.Count)차례 지지를 받던 구간을 $verb. 거래량 없는 이탈은 속임수일 수 있어 유의하세요."
            }
        }
    }
    return @($candidates)
}

function Detect-TripleTopBottom {
    # 이중천정/바닥의 확장판: 비슷한 높이의 고점(또는 저점) 3개를 확인하는 삼중천장/삼중바닥
    param([object[]]$Swings)
    $candidates = @()
    $highs = @($Swings | Where-Object { $_.type -eq 'high' })
    $lows  = @($Swings | Where-Object { $_.type -eq 'low' })

    if ($highs.Count -ge 3) {
        $h1 = $highs[-3]; $h2 = $highs[-2]; $h3 = $highs[-1]
        $maxH = [math]::Max($h1.price, [math]::Max($h2.price, $h3.price))
        $minH = [math]::Min($h1.price, [math]::Min($h2.price, $h3.price))
        $troughs = @($lows | Where-Object { $_.index -gt $h1.index -and $_.index -lt $h3.index })
        if ($troughs.Count -ge 2) {
            $diffPct = ($maxH - $minH) / $maxH
            $avgTrough = ($troughs | Measure-Object -Property price -Average).Average
            $dropPct = ($maxH - $avgTrough) / $maxH
            $heightScore = [math]::Max(0, 100 - ($diffPct / 0.05 * 100))
            $depthScore = [math]::Min(100, [math]::Max(0, $dropPct / 0.05 * 100))
            $confidence = [math]::Round(($heightScore + $depthScore) / 2, 1)
            $candidates += [PSCustomObject]@{
                type = 'tripleTop'; signal = 'sell'; label = '삼중천장'; confidence = $confidence
                points = @(
                    (New-ChartPoint $h1 '첫 번째 고점'), (New-ChartPoint $troughs[0] '저점')
                    (New-ChartPoint $h2 '두 번째 고점'), (New-ChartPoint $troughs[-1] '저점')
                    (New-ChartPoint $h3 '세 번째 고점')
                )
                note = "비슷한 높이의 고점을 세 차례($([math]::Round($h1.price))/$([math]::Round($h2.price))/$([math]::Round($h3.price))) 형성하며 저항을 받는 삼중천장 형태입니다. 지지선 이탈 시 하락 지속 가능성에 유의하세요."
            }
        }
    }
    if ($lows.Count -ge 3) {
        $l1 = $lows[-3]; $l2 = $lows[-2]; $l3 = $lows[-1]
        $maxL = [math]::Max($l1.price, [math]::Max($l2.price, $l3.price))
        $minL = [math]::Min($l1.price, [math]::Min($l2.price, $l3.price))
        $peaks = @($highs | Where-Object { $_.index -gt $l1.index -and $_.index -lt $l3.index })
        if ($peaks.Count -ge 2) {
            $diffPct = ($maxL - $minL) / $minL
            $avgPeak = ($peaks | Measure-Object -Property price -Average).Average
            $risePct = ($avgPeak - $minL) / $minL
            $heightScore = [math]::Max(0, 100 - ($diffPct / 0.05 * 100))
            $riseScore = [math]::Min(100, [math]::Max(0, $risePct / 0.05 * 100))
            $confidence = [math]::Round(($heightScore + $riseScore) / 2, 1)
            $candidates += [PSCustomObject]@{
                type = 'tripleBottom'; signal = 'buy'; label = '삼중바닥'; confidence = $confidence
                points = @(
                    (New-ChartPoint $l1 '첫 번째 저점'), (New-ChartPoint $peaks[0] '고점')
                    (New-ChartPoint $l2 '두 번째 저점'), (New-ChartPoint $peaks[-1] '고점')
                    (New-ChartPoint $l3 '세 번째 저점')
                )
                note = "비슷한 높이의 저점을 세 차례($([math]::Round($l1.price))/$([math]::Round($l2.price))/$([math]::Round($l3.price))) 지지받는 삼중바닥 형태입니다. 저항선 돌파 시 상승 전환 가능성이 있습니다."
            }
        }
    }
    return @($candidates)
}

function Detect-NShapeContinuation {
    # N자(계단식) 상승: 전고점을 만든 뒤 이전 저점보다 높은 저점을 찍고 다시 전고점에 접근/돌파하는 추세 지속형 패턴
    param([object[]]$Swings, [object[]]$Prices)
    $highs = @($Swings | Where-Object { $_.type -eq 'high' })
    $lows  = @($Swings | Where-Object { $_.type -eq 'low' })
    if ($highs.Count -lt 1 -or $lows.Count -lt 2) { return @() }
    $h1 = $highs[-1]
    $priorLows = @($lows | Where-Object { $_.index -lt $h1.index })
    $afterLows = @($lows | Where-Object { $_.index -gt $h1.index })
    if ($priorLows.Count -eq 0 -or $afterLows.Count -eq 0) { return @() }
    $l1 = $priorLows[-1]; $l2 = $afterLows[-1]
    if ($l2.price -le $l1.price) { return @() }

    $lastClose = $Prices[-1].close
    $proximityPct = ($lastClose - $h1.price) / $h1.price
    $higherLowPct = ($l2.price - $l1.price) / $l1.price
    $proxScore = if ($lastClose -ge $h1.price) { 100 } else { [math]::Max(0, 100 - ([math]::Abs($proximityPct) / 0.05 * 100)) }
    $hlScore = [math]::Min(100, $higherLowPct / 0.03 * 100)
    $confidence = [math]::Round(($proxScore + $hlScore) / 2, 1)
    $verb = if ($lastClose -ge $h1.price) { '돌파했습니다' } else { '향해 접근하고 있습니다' }
    return @([PSCustomObject]@{
        type = 'nShapeContinuation'; signal = 'buy'; label = 'N자 상승(추세 지속)'; confidence = $confidence
        points = @(
            (New-ChartPoint $l1 '첫 번째 저점'), (New-ChartPoint $h1 '전고점'), (New-ChartPoint $l2 '두 번째 저점(상승)')
        )
        note = "이전 저점($([math]::Round($l1.price)))보다 높은 저점($([math]::Round($l2.price)))을 형성하며 전고점($([math]::Round($h1.price)))을 $verb 저점을 높이며 상승하는 N자(계단식) 패턴은 추세 지속형 매수 신호로 해석됩니다."
    })
}

function Detect-VShapeReversal {
    # V자 반등: 스윙 저점을 중심으로 급락과 급반등이 짧은 기간에 대칭적으로 일어나는 형태.
    # 일반적인 눌림목 수준의 등락과 구분하기 위해 15% 이상의 급격한 등락 + 좁은 기간(±8거래일)을 요구한다.
    param([object[]]$Swings, [object[]]$Prices, [int]$MaxSpan = 8)
    $lows = @($Swings | Where-Object { $_.type -eq 'low' })
    if ($lows.Count -eq 0) { return @() }
    $bottom = $lows[-1]
    $idx = $bottom.index
    $beforeStart = [math]::Max(0, $idx - $MaxSpan)
    $afterEnd = [math]::Min($Prices.Count - 1, $idx + $MaxSpan)
    if ($beforeStart -eq $idx -or $afterEnd -eq $idx) { return @() }
    $preHigh = ($Prices[$beforeStart..$idx] | Measure-Object -Property high -Maximum).Maximum
    $postHigh = ($Prices[$idx..$afterEnd] | Measure-Object -Property high -Maximum).Maximum
    $declinePct = ($preHigh - $bottom.price) / $preHigh
    $reboundPct = ($postHigh - $bottom.price) / $bottom.price
    if ($declinePct -lt 0.15 -or $reboundPct -lt 0.15) { return @() }

    $declineScore = [math]::Min(100, $declinePct / 0.30 * 100)
    $reboundScore = [math]::Min(100, $reboundPct / 0.30 * 100)
    $symmetryPct = 1 - ([math]::Abs($declinePct - $reboundPct) / [math]::Max($declinePct, $reboundPct))
    $symScore = [math]::Max(0, $symmetryPct * 100)
    $confidence = [math]::Round(($declineScore + $reboundScore + $symScore) / 3, 1)

    return @([PSCustomObject]@{
        type = 'vShapeReversal'; signal = 'buy'; label = 'V자 반등'; confidence = $confidence
        points = @(
            [PSCustomObject]@{ date = $Prices[$beforeStart].date; price = $preHigh; type = 'high'; role = '급락 시작' }
            (New-ChartPoint $bottom '바닥')
            [PSCustomObject]@{ date = $Prices[$afterEnd].date; price = $postHigh; type = 'high'; role = '급반등 고점' }
        )
        note = "$([math]::Round($declinePct * 100))% 급락 후 $([math]::Round($reboundPct * 100))% 급반등하며 V자 형태로 저점을 확인한 흐름입니다. 짧은 기간에 방향이 급격히 전환된 만큼 되돌림(눌림목) 여부를 함께 확인하는 것이 좋습니다."
    })
}

function Detect-GapMove {
    # 갭상승 후 눌림 / 갭하락 후 회복: 전일 고가/저가와 겹치지 않는 갭이 최근에 발생했는지, 그 이후 갭을 지켰는지(또는 메웠는지) 확인
    param([object[]]$Prices, [double]$GapThreshold = 0.03, [int]$Lookback = 20)
    if ($Prices.Count -lt 10) { return @() }
    $n = $Prices.Count
    $from = [math]::Max(1, $n - $Lookback)
    for ($i = $n - 1; $i -ge $from; $i--) {
        $prev = $Prices[$i - 1]; $cur = $Prices[$i]
        $gapUpPct = ($cur.low - $prev.high) / $prev.high
        $gapDownPct = ($prev.low - $cur.high) / $prev.low

        if ($gapUpPct -ge $GapThreshold) {
            $afterLow = ($Prices[$i..($n - 1)] | Measure-Object -Property low -Minimum).Minimum
            $held = $afterLow -gt $prev.high
            $lastClose = $Prices[-1].close
            $pullbackPct = ($cur.close - $lastClose) / $cur.close
            $confidence = if ($held) { [math]::Min(95, [math]::Round(60 + ($pullbackPct * 150), 1)) } else { 25 }
            $note = if ($held) { "$($cur.date.ToString('yyyy-MM-dd'))에 $([math]::Round($gapUpPct * 100, 1))% 갭상승한 뒤 갭을 메우지 않고 눌림목을 형성하고 있습니다. 갭 구간이 지지선 역할을 하고 있어 상승 추세가 유지되는 신호로 해석됩니다." }
                    else { "$($cur.date.ToString('yyyy-MM-dd'))에 $([math]::Round($gapUpPct * 100, 1))% 갭상승했으나 이후 갭이 메워지며 지지력이 약해진 모습입니다." }
            return @([PSCustomObject]@{
                type = 'gapUpPullback'; signal = 'buy'; label = '갭상승 후 눌림'; confidence = [math]::Max(20, $confidence)
                points = @(
                    [PSCustomObject]@{ date = $prev.date; price = $prev.close; type = 'high'; role = '갭 발생 전' }
                    [PSCustomObject]@{ date = $cur.date; price = $cur.close; type = 'low'; role = '갭상승' }
                )
                note = $note
            })
        }
        if ($gapDownPct -ge $GapThreshold) {
            $afterHigh = ($Prices[$i..($n - 1)] | Measure-Object -Property high -Maximum).Maximum
            $recovered = $afterHigh -ge $prev.low
            $lastClose = $Prices[-1].close
            $recoverPct = ($lastClose - $cur.close) / $cur.close
            $confidence = if ($recovered) { [math]::Min(95, [math]::Round(60 + ($recoverPct * 150), 1)) } else { 25 }
            $sig = if ($recovered) { 'buy' } else { 'sell' }
            $note = if ($recovered) { "$($cur.date.ToString('yyyy-MM-dd'))에 $([math]::Round($gapDownPct * 100, 1))% 갭하락했으나 이후 갭을 메우며 회복하는 모습입니다. 저가권 매수세 유입으로 해석될 수 있습니다." }
                    else { "$($cur.date.ToString('yyyy-MM-dd'))에 $([math]::Round($gapDownPct * 100, 1))% 갭하락한 뒤 아직 회복하지 못하고 있습니다. 추가 하락 가능성에 유의하세요." }
            return @([PSCustomObject]@{
                type = 'gapDownRecovery'; signal = $sig; label = '갭하락 후 회복'; confidence = [math]::Max(20, $confidence)
                points = @(
                    [PSCustomObject]@{ date = $prev.date; price = $prev.close; type = 'low'; role = '갭 발생 전' }
                    [PSCustomObject]@{ date = $cur.date; price = $cur.close; type = 'high'; role = '갭하락' }
                )
                note = $note
            })
        }
    }
    return @()
}

function Detect-FlagPennant {
    # 깃발형/페넌트형: 급등(또는 급락)한 깃대 구간 이후 좁은 범위에서 통합(횡보)하는지 확인.
    # 통합 구간의 폭이 갈수록 좁아지면 페넌트형(수렴), 일정한 밴드를 유지하면 깃발형으로 구분.
    param([object[]]$Prices, [int]$ConsolidationBars = 7, [int]$FlagpoleLookback = 15)
    if ($Prices.Count -lt ($ConsolidationBars + $FlagpoleLookback + 5)) { return @() }
    $n = $Prices.Count
    $consolStart = $n - $ConsolidationBars
    $consol = $Prices[$consolStart..($n - 1)]
    $consolHigh = ($consol | Measure-Object -Property high -Maximum).Maximum
    $consolLow = ($consol | Measure-Object -Property low -Minimum).Minimum
    $consolRangePct = ($consolHigh - $consolLow) / $consolLow
    if ($consolRangePct -gt 0.10) { return @() }

    $poleStart = [math]::Max(0, $consolStart - $FlagpoleLookback)
    $poleStartPrice = $Prices[$poleStart].close
    $poleEndPrice = $Prices[$consolStart - 1].close
    $polePct = ($poleEndPrice - $poleStartPrice) / $poleStartPrice
    if ([math]::Abs($polePct) -lt 0.15) { return @() }

    $half = [math]::Floor($consol.Count / 2)
    $firstHalf = $consol[0..([math]::Max(0, $half - 1))]
    $secondHalf = $consol[$half..($consol.Count - 1)]
    $firstRange = (($firstHalf | Measure-Object -Property high -Maximum).Maximum) - (($firstHalf | Measure-Object -Property low -Minimum).Minimum)
    $secondRange = (($secondHalf | Measure-Object -Property high -Maximum).Maximum) - (($secondHalf | Measure-Object -Property low -Minimum).Minimum)
    $isPennant = $secondRange -lt ($firstRange * 0.7)
    $label = if ($isPennant) { '페넌트형' } else { '깃발형' }
    $signal = if ($polePct -gt 0) { 'buy' } else { 'sell' }
    $dirWord = if ($polePct -gt 0) { '급등' } else { '급락' }

    $poleScore = [math]::Min(100, [math]::Abs($polePct) / 0.30 * 100)
    $tightScore = [math]::Max(0, 100 - ($consolRangePct / 0.10 * 100))
    $confidence = [math]::Round(($poleScore + $tightScore) / 2, 1)

    return @([PSCustomObject]@{
        type = if ($isPennant) { 'pennant' } else { 'flag' }; signal = $signal; label = $label; confidence = $confidence
        points = @(
            [PSCustomObject]@{ date = $Prices[$poleStart].date; price = $poleStartPrice; type = $(if ($polePct -gt 0) { 'low' } else { 'high' }); role = '깃대 시작' }
            [PSCustomObject]@{ date = $Prices[$consolStart - 1].date; price = $poleEndPrice; type = $(if ($polePct -gt 0) { 'high' } else { 'low' }); role = '깃대 끝(통합 시작)' }
            [PSCustomObject]@{ date = $Prices[-1].date; price = $Prices[-1].close; type = 'low'; role = '통합 구간 현재' }
        )
        note = "직전 $dirWord($([math]::Round([math]::Abs($polePct) * 100))%) 이후 좁은 범위에서 통합(횡보)하는 $label 패턴입니다. 깃대 방향과 같은 쪽으로 돌파 시 추세가 이어질 가능성이 높습니다."
    })
}

function Get-CandleBodyInfo {
    param($Candle)
    $body = [math]::Abs($Candle.close - $Candle.open)
    $range = [math]::Max($Candle.high - $Candle.low, 0.0001)
    $bodyTop = [math]::Max($Candle.open, $Candle.close)
    $bodyBottom = [math]::Min($Candle.open, $Candle.close)
    [PSCustomObject]@{
        body = $body; range = $range; bodyPct = $body / $range
        upperWick = $Candle.high - $bodyTop; lowerWick = $bodyBottom - $Candle.low
        bullish = ($Candle.close -ge $Candle.open)
    }
}

function Get-CandleShapeMetrics {
    # Get-CandleBodyInfo와 별개로 둔다 — 기존 함수는 body/bodyPct 방식으로 Detect-CurrentCandleSignal
    # 전용이라 필드 이름 체계가 다르고, 이미 검증된 그 로직을 건드리고 싶지 않다. 아래
    # Get-CandlePatternHistory는 CB 작전주 대시보드에서 먼저 검증한 것과 동일한 판정 규칙을 쓰므로
    # bodyTop/bodyBottom 체계를 그대로 맞췄다(2026-08-10).
    param($Candle)
    $isBullish = $Candle.close -gt $Candle.open
    $bodyTop = [math]::Max($Candle.open, $Candle.close)
    $bodyBottom = [math]::Min($Candle.open, $Candle.close)
    $bodySize = $bodyTop - $bodyBottom
    $range = $Candle.high - $Candle.low
    return [PSCustomObject]@{
        isBullish = $isBullish; bodyTop = $bodyTop; bodyBottom = $bodyBottom; bodySize = $bodySize
        range = if ($range -gt 0) { $range } else { 0.0001 }
        upperShadow = $Candle.high - $bodyTop; lowerShadow = $bodyBottom - $Candle.low
    }
}

function Get-CandlePatternHistory {
    # Detect-CurrentCandleSignal은 "오늘 캔들 하나"만 보는데, 사용자가 준 캔들패턴표(교수형/유성형/
    # 상승·하락샅바/장대양봉·음봉/상승·하락잉태형/상승·하락장악형/상승·하락반격형/관통형/먹구름형/
    # 샛별형/석별형/십자샛별/적삼병/흑삼병)를 최근 90거래일 전체에서 훑어 이력으로 보여달라는 요청
    # (2026-08-10)이 있어 별도로 만들었다. CB 작전주 대시보드의 Get-CbSchemeCandlePatterns와 판정
    # 규칙은 동일(그쪽에서 먼저 검증됨) — strong=$true는 장악형/샛별·석별형/삼병형(핵심 반전·모멘텀
    # 신호), 나머지는 보조 신호.
    param([object[]]$Prices, [int]$LookbackDays = 90)
    $n = $Prices.Count
    if ($n -lt 10) { return @() }
    $startIdx = [math]::Max(2, $n - $LookbackDays)

    $bodyWindow = $Prices[[math]::Max(0, $n - 40)..($n - 1)]
    $avgBody = (($bodyWindow | ForEach-Object { [math]::Abs($_.close - $_.open) } | Measure-Object -Average).Average)
    if (-not $avgBody -or $avgBody -le 0) { $avgBody = 1 }

    $results = @()
    for ($i = $startIdx; $i -lt $n; $i++) {
        # 거래정지 등으로 시고저가 0으로 찍히는 날(종가만 이월)은 건너뛴다(2026-08-10, 포톤 사례에서
        # division-by-zero로 발견해 CB 대시보드 쪽에서 먼저 고침).
        if ($Prices[$i].high -le 0 -or $Prices[$i].low -le 0 -or $Prices[$i - 1].high -le 0 -or $Prices[$i - 1].low -le 0) { continue }
        $c = Get-CandleShapeMetrics -Candle $Prices[$i]
        $p1 = Get-CandleShapeMetrics -Candle $Prices[$i - 1]
        $date = $Prices[$i].date.ToString('yyyy-MM-dd')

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
            $p2 = Get-CandleShapeMetrics -Candle $Prices[$i - 2]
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

function Detect-CurrentCandleSignal {
    # 스윙 기반 차트 패턴(며칠~몇 주 전 시점 기준)과 달리, "지금 이 순간"의 최신 캔들이 어떤 신호인지
    # 항상 결과를 반환한다. 이름 붙은 패턴이 없으면 오늘 캔들의 기본 성격(양봉/음봉, 몸통 비중)이라도 설명한다.
    param([object[]]$Prices)
    if ($Prices.Count -lt 6) { return $null }
    $c0 = $Prices[-1]
    $c1 = $Prices[-2]
    $c2 = if ($Prices.Count -ge 3) { $Prices[-3] } else { $null }
    $b0 = Get-CandleBodyInfo $c0
    $b1 = Get-CandleBodyInfo $c1

    # 최근 5거래일 기준 직전 추세(망치형/역망치형/유성형/교수형 구분에 필요)
    $trendIdx = [math]::Max(0, $Prices.Count - 6)
    $trendClose = $Prices[$trendIdx].close
    $trendPct = ($c1.close - $trendClose) / $trendClose
    $priorUptrend = $trendPct -gt 0.015
    $priorDowntrend = $trendPct -lt -0.015

    $name = $null; $signal = $null; $note = $null

    if ($b0.bodyPct -le 0.08) {
        $name = '도지(Doji)'; $signal = 'neutral'
        $note = '시가와 종가가 거의 같아 매수·매도 세력이 균형을 이루고 있습니다. 직전 추세 이후 나타나면 추세 전환의 전조일 수 있어 다음 캔들을 확인하는 것이 좋습니다.'
    }
    elseif ($b0.body -gt 0 -and $b0.lowerWick -ge $b0.body * 2 -and $b0.upperWick -le $b0.body * 0.6) {
        if ($priorDowntrend) {
            $name = '망치형(Hammer)'; $signal = 'buy'
            $note = '하락 추세 중 아래꼬리가 길게 나타나 저가권에서 매수세가 유입됐음을 보여줍니다. 다음 캔들이 양봉으로 확인되면 반등 신호로 해석됩니다.'
        } elseif ($priorUptrend) {
            $name = '교수형(Hanging Man)'; $signal = 'sell'
            $note = '상승 추세 중 아래꼬리가 길게 나타나 상단에서 매도 압력이 유입되기 시작했음을 시사합니다. 다음 캔들이 음봉으로 확인되면 하락 반전 신호로 해석됩니다.'
        }
    }
    elseif ($b0.body -gt 0 -and $b0.upperWick -ge $b0.body * 2 -and $b0.lowerWick -le $b0.body * 0.6) {
        if ($priorUptrend) {
            $name = '유성형(Shooting Star)'; $signal = 'sell'
            $note = '상승 추세 중 위꼬리가 길게 나타나 고가권에서 매도세가 강하게 유입됐음을 보여줍니다. 다음 캔들이 음봉으로 확인되면 하락 반전 신호로 해석됩니다.'
        } elseif ($priorDowntrend) {
            $name = '역망치형(Inverted Hammer)'; $signal = 'buy'
            $note = '하락 추세 중 위꼬리가 길게 나타나 저가권에서 매수 시도가 있었음을 보여줍니다. 다음 캔들이 양봉으로 확인되면 반등 신호로 해석되나, 확인 전까지는 신뢰도가 낮습니다.'
        }
    }

    if (-not $name -and $c1) {
        if (-not $b1.bullish -and $b0.bullish -and $c0.close -ge $c1.open -and $c0.open -le $c1.close) {
            $name = '상승장악형(Bullish Engulfing)'; $signal = 'buy'
            $note = '전일 음봉을 오늘 양봉이 완전히 감싸며 마감해 매수세가 매도세를 압도했음을 보여줍니다. 하락 추세 이후라면 반등 신호로 해석됩니다.'
        }
        elseif ($b1.bullish -and -not $b0.bullish -and $c0.close -le $c1.open -and $c0.open -ge $c1.close) {
            $name = '하락장악형(Bearish Engulfing)'; $signal = 'sell'
            $note = '전일 양봉을 오늘 음봉이 완전히 감싸며 마감해 매도세가 매수세를 압도했음을 보여줍니다. 상승 추세 이후라면 하락 반전 신호로 해석됩니다.'
        }
        elseif (-not $b1.bullish -and $b0.bullish -and $c0.open -lt $c1.low) {
            $mid = ($c1.open + $c1.close) / 2
            if ($c0.close -gt $mid -and $c0.close -lt $c1.open) {
                $name = '관통형(Piercing Line)'; $signal = 'buy'
                $note = '전일 저가 아래에서 시작해 전일 몸통 중간선 위로 반등 마감하며 매수세 전환을 보여줍니다. 하락 추세 이후 반등 신호로 해석됩니다.'
            }
        }
        elseif ($b1.bullish -and -not $b0.bullish -and $c0.open -gt $c1.high) {
            $mid = ($c1.open + $c1.close) / 2
            if ($c0.close -lt $mid -and $c0.close -gt $c1.open) {
                $name = '흑운형(Dark Cloud Cover)'; $signal = 'sell'
                $note = '전일 고가 위에서 시작해 전일 몸통 중간선 아래로 하락 마감하며 매도세 전환을 보여줍니다. 상승 추세 이후 하락 신호로 해석됩니다.'
            }
        }
    }

    if (-not $name -and $c2) {
        $b2 = Get-CandleBodyInfo $c2
        $mid2 = ($c2.open + $c2.close) / 2
        if (-not $b2.bullish -and $b2.bodyPct -ge 0.5 -and $b1.bodyPct -le 0.35 -and $b0.bullish -and $b0.bodyPct -ge 0.5 -and $c0.close -gt $mid2) {
            $name = '샛별형(Morning Star)'; $signal = 'buy'
            $note = '장대음봉-작은몸통-장대양봉의 3봉 조합으로, 매도세가 소진되고 매수세가 강하게 복귀했음을 보여주는 대표적 바닥 반전 신호입니다.'
        }
        elseif ($b2.bullish -and $b2.bodyPct -ge 0.5 -and $b1.bodyPct -le 0.35 -and -not $b0.bullish -and $b0.bodyPct -ge 0.5 -and $c0.close -lt $mid2) {
            $name = '석별형(Evening Star)'; $signal = 'sell'
            $note = '장대양봉-작은몸통-장대음봉의 3봉 조합으로, 매수세가 소진되고 매도세가 강하게 유입됐음을 보여주는 대표적 천장 반전 신호입니다.'
        }
    }

    if (-not $name) {
        # 이름 붙은 반전 패턴이 없어도 "신호 없음"으로 끝내지 않고, 직전 추세와 오늘 캔들 방향을 종합해
        # 매수/매도 우위를 판단해 알려준다(근거 있는 추세추종 관점이며, 확정된 반전 신호는 아님을 명시).
        $shapeDesc = if ($b0.bodyPct -ge 0.6) { '몸통이 큰' } elseif ($b0.bodyPct -le 0.25) { '몸통이 작은' } else { '몸통이 중간 크기인' }
        $dirDesc = if ($b0.bullish) { '양봉' } else { '음봉' }
        if ($priorUptrend -and $b0.bullish) {
            $signal = 'buy'; $name = '상승추세 지속'
            $note = "최근 5거래일간 상승 흐름이 이어지는 가운데 오늘도 $shapeDesc $dirDesc(으)로 마감해 매수 우위가 유지되고 있습니다. 이름 붙은 반전 패턴은 아니지만, 추세추종 관점에서는 매수·보유가 유리한 구간입니다."
        } elseif ($priorUptrend -and -not $b0.bullish) {
            $signal = 'buy'; $name = '상승추세 중 조정'
            $note = "최근 5거래일간 상승 흐름이 이어지다 오늘 $shapeDesc $dirDesc(으)로 일시 조정을 보였습니다. 추세 자체가 꺾인 신호는 아니어서 매수 관점을 유지하되, 20일선 등 지지선이 유지되는지 확인하는 것이 좋습니다."
        } elseif ($priorDowntrend -and -not $b0.bullish) {
            $signal = 'sell'; $name = '하락추세 지속'
            $note = "최근 5거래일간 하락 흐름이 이어지는 가운데 오늘도 $shapeDesc $dirDesc(으)로 마감해 매도 우위가 유지되고 있습니다. 이름 붙은 반전 패턴은 아니지만, 추세추종 관점에서는 매도·관망이 유리한 구간입니다."
        } elseif ($priorDowntrend -and $b0.bullish) {
            $signal = 'sell'; $name = '하락추세 중 반등'
            $note = "최근 5거래일간 하락 흐름이 이어지다 오늘 $shapeDesc $dirDesc(으)로 반등했습니다. 추세 전환을 단정하기엔 이르므로 매도·관망 관점을 유지하며 반등이 이어지는지 지켜보는 것이 좋습니다."
        } else {
            $signal = if ($b0.bullish) { 'buy' } else { 'sell' }
            $name = if ($b0.bullish) { '뚜렷한 추세 없이 소폭 반등' } else { '뚜렷한 추세 없이 소폭 조정' }
            $note = "최근 5거래일간 방향성이 뚜렷하지 않은 가운데 오늘은 $shapeDesc $dirDesc(으)로 마감했습니다. 확정적인 매매 신호는 아니므로, 오늘 캔들 방향만 참고하고 다음 캔들로 방향을 재확인하는 것이 좋습니다."
        }
    }

    return [PSCustomObject]@{
        label = $name; signal = $signal; note = $note
        date = $c0.date.ToString('yyyy-MM-dd'); price = $c0.close
    }
}

function Build-ChartPatterns {
    # 확정 기준(confidence>=70)을 넘는 패턴이 있으면 그것들을 모두 반환.
    # 하나도 없으면, 그나마 가장 근접한 형태 1개를 "유사 패턴(참고)"로 낮춰서 안내한다(최소 신뢰도 20 이상일 때만).
    param([object[]]$Prices)
    if ($Prices.Count -lt 30) { return @() }
    $swings = Find-SwingPoints -Prices $Prices -Window 5

    $candidates = @()
    $candidates += Detect-DoubleTopBottom -Swings $swings -Prices $Prices
    $candidates += Detect-HeadAndShoulders -Swings $swings
    $candidates += Detect-Triangle -Swings $swings -LookbackBars 60
    $candidates += Detect-SupportResistanceBreak -Swings $swings -Prices $Prices -LookbackBars 90
    $candidates += Detect-TripleTopBottom -Swings $swings
    $candidates += Detect-NShapeContinuation -Swings $swings -Prices $Prices
    $candidates += Detect-VShapeReversal -Swings $swings -Prices $Prices
    $candidates += Detect-GapMove -Prices $Prices
    $candidates += Detect-FlagPennant -Prices $Prices
    $candidates = @($candidates | Where-Object { $_ -ne $null })
    if ($candidates.Count -eq 0) { return @() }

    $confirmed = @($candidates | Where-Object { $_.confidence -ge 70 } | Sort-Object confidence -Descending)
    if ($confirmed.Count -gt 0) {
        foreach ($c in $confirmed) { $c | Add-Member -NotePropertyName approx -NotePropertyValue $false -Force }
        return @($confirmed)
    }

    $near = @($candidates | Where-Object { $_.confidence -ge 20 } | Sort-Object confidence -Descending)
    if ($near.Count -gt 0) {
        $best = $near[0]
        $best.note = "뚜렷한 정석 형태는 아니지만 " + $best.note + " (유사도 약 $([math]::Round($best.confidence))%로, 확정된 패턴이 아닌 참고 수준입니다.)"
        $best | Add-Member -NotePropertyName approx -NotePropertyValue $true -Force
        return @($best)
    }
    return @()
}

function Build-ChartData {
    param([string]$Market, [string]$Key)
    # 120일선이 화면에 의미 있게 표시되도록 조회 기간을 1년(약 250거래일) 안팎으로 넉넉히 가져온다.
    $prices = if ($Market -eq 'KR') { Get-KrDailyPrices -StockCode $Key -Days 250 } else { Get-UsDailyPrices -Symbol $Key -Range '1y' }
    if ($prices.Count -eq 0) { return @{ ok = $false; error = '일별 시세 데이터를 가져오지 못했습니다.' } }

    $ma20 = Compute-SMA -Prices $prices -Period 20
    $ma60 = Compute-SMA -Prices $prices -Period 60
    $ma120 = Compute-SMA -Prices $prices -Period 120

    $patterns = @()
    try { $patterns = Build-ChartPatterns -Prices $prices } catch { Write-Warning "패턴 감지 실패: $($_.Exception.Message)" }

    $currentSignal = $null
    try { $currentSignal = Detect-CurrentCandleSignal -Prices $prices } catch { Write-Warning "현재 캔들 신호 분석 실패: $($_.Exception.Message)" }

    # 2026-08-10: Detect-CurrentCandleSignal은 "오늘 캔들 하나"만 보는데, 최근 90거래일 전체를 훑어
    # 상승/하락샅바형·잉태형·반격형·적삼병·흑삼병 등 이력까지 보고 싶다는 요청으로 추가.
    $candlePatternHistory = @()
    try { $candlePatternHistory = Get-CandlePatternHistory -Prices $prices } catch { Write-Warning "캔들패턴 이력 분석 실패: $($_.Exception.Message)" }

    $series = @()
    for ($i = 0; $i -lt $prices.Count; $i++) {
        $series += [PSCustomObject]@{
            date = $prices[$i].date.ToString('yyyy-MM-dd')
            open = $prices[$i].open; high = $prices[$i].high; low = $prices[$i].low; close = $prices[$i].close
            volume = $prices[$i].volume
            ma20 = $ma20[$i]; ma60 = $ma60[$i]; ma120 = $ma120[$i]
        }
    }
    $patternsOut = @($patterns | ForEach-Object {
        [PSCustomObject]@{
            type = $_.type; signal = $_.signal; label = $_.label; note = $_.note
            confidence = $_.confidence; approx = [bool]$_.approx
            points = @($_.points | ForEach-Object { [PSCustomObject]@{ date = $_.date.ToString('yyyy-MM-dd'); price = $_.price; type = $_.type; role = $_.role } })
        }
    })

    return @{ ok = $true; series = $series; patterns = $patternsOut; currentSignal = $currentSignal; candlePatternHistory = @($candlePatternHistory) }
}
