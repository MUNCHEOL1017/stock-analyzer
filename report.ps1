# 보고서 생성기: 분석 결과(overview)를 docx / xlsx 바이트 배열로 생성
# 첨부된 '삼성전자_투자가치분석_보고서.docx' 구조를 참고해 동일 수준으로 구성

Add-Type -AssemblyName System.IO.Compression | Out-Null
Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null

# ---------- 공통 포맷 ----------
function XmlEsc {
    param([string]$S)
    if ($null -eq $S) { return '' }
    return ($S -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '"','&quot;')
}

function Rpt-Amt {
    # 금액을 표시 단위(억원/백만달러)의 콤마 숫자 문자열로
    param($V, [string]$Market)
    if ($null -eq $V) { return 'N/A' }
    if ($Market -eq 'KR') { return ('{0:N0}' -f [math]::Round($V / 100000000)) }
    return ('{0:N0}' -f [math]::Round($V / 1000000))
}
function Rpt-Pct { param($V) if ($null -eq $V) { return 'N/A' } ('{0:N1}%' -f ($V * 100)) }
function Rpt-X   { param($V) if ($null -eq $V) { return 'N/A' } ('{0:N2}배' -f $V) }
function Rpt-Num { param($V,[int]$D=0) if ($null -eq $V) { return 'N/A' } ('{0:N'+$D+'}') -f $V }
function Rpt-Score { param($V) if ($null -eq $V) { return 'N/A' } ('{0:N1}' -f $V) }

function Fmt-IndicatorValue {
    param($Ind)
    if ($null -eq $Ind.value) { return 'N/A' }
    switch ($Ind.fmt) {
        'pct' { return Rpt-Pct $Ind.value }
        'x'   { return Rpt-X $Ind.value }
        default { return ('{0:N2}' -f $Ind.value) }
    }
}

# ---------- Office 패키지(zip) ----------
function New-OfficeZip {
    param([hashtable]$Files)
    $ms = New-Object System.IO.MemoryStream
    $zip = New-Object System.IO.Compression.ZipArchive($ms, [System.IO.Compression.ZipArchiveMode]::Create, $true)
    $enc = New-Object System.Text.UTF8Encoding($false)  # BOM 없음
    foreach ($k in $Files.Keys) {
        $entry = $zip.CreateEntry($k, [System.IO.Compression.CompressionLevel]::Optimal)
        $sw = New-Object System.IO.StreamWriter($entry.Open(), $enc)
        $sw.Write($Files[$k]); $sw.Flush(); $sw.Dispose()
    }
    $zip.Dispose()
    $bytes = $ms.ToArray()
    $ms.Dispose()
    return $bytes
}

# ================= DOCX =================

function W-Para {
    param([string]$Text = '', [switch]$Bold, [int]$Size = 20, [string]$Color = '222222', [string]$Align = 'left', [int]$SpaceBefore = 60, [int]$SpaceAfter = 60)
    $rpr = '<w:rPr><w:rFonts w:ascii="Malgun Gothic" w:eastAsia="Malgun Gothic" w:hAnsi="Malgun Gothic"/>'
    if ($Bold) { $rpr += '<w:b/>' }
    $rpr += "<w:color w:val=`"$Color`"/><w:sz w:val=`"$Size`"/></w:rPr>"
    $run = ''
    if ($Text -ne '') { $run = "<w:r>$rpr<w:t xml:space=`"preserve`">$(XmlEsc $Text)</w:t></w:r>" }
    return "<w:p><w:pPr><w:spacing w:before=`"$SpaceBefore`" w:after=`"$SpaceAfter`"/><w:jc w:val=`"$Align`"/></w:pPr>$run</w:p>"
}

function W-Heading {
    param([string]$Text, [int]$Level = 1)
    $size = if ($Level -eq 0) { 36 } elseif ($Level -eq 1) { 26 } else { 22 }
    $color = if ($Level -eq 0) { '1F3864' } else { '2E75B6' }
    return W-Para -Text $Text -Bold -Size $size -Color $color -SpaceBefore 200 -SpaceAfter 80
}

function W-Bullet {
    param([string]$Text)
    $rpr = '<w:rPr><w:rFonts w:ascii="Malgun Gothic" w:eastAsia="Malgun Gothic" w:hAnsi="Malgun Gothic"/><w:color w:val="222222"/><w:sz w:val="20"/></w:rPr>'
    return "<w:p><w:pPr><w:spacing w:before=`"20`" w:after=`"20`"/><w:ind w:left=`"360`" w:hanging=`"360`"/></w:pPr><w:r>$rpr<w:t xml:space=`"preserve`">•  $(XmlEsc $Text)</w:t></w:r></w:p>"
}

function W-Cell {
    param([string]$Text, [int]$Width, [string]$Fill = '', [switch]$Bold, [string]$Color = '222222', [string]$Align = 'left')
    $shd = if ($Fill -ne '') { "<w:shd w:val=`"clear`" w:color=`"auto`" w:fill=`"$Fill`"/>" } else { '' }
    $rpr = '<w:rPr><w:rFonts w:ascii="Malgun Gothic" w:eastAsia="Malgun Gothic" w:hAnsi="Malgun Gothic"/>'
    if ($Bold) { $rpr += '<w:b/>' }
    $rpr += "<w:color w:val=`"$Color`"/><w:sz w:val=`"18`"/></w:rPr>"
    return "<w:tc><w:tcPr><w:tcW w:type=`"dxa`" w:w=`"$Width`"/>$shd<w:vAlign w:val=`"center`"/></w:tcPr><w:p><w:pPr><w:spacing w:before=`"20`" w:after=`"20`"/><w:jc w:val=`"$Align`"/></w:pPr><w:r>$rpr<w:t xml:space=`"preserve`">$(XmlEsc $Text)</w:t></w:r></w:p></w:tc>"
}

function W-Table {
    # $Headers: string[]; $Rows: 각 행은 string[]; $Widths: int[] (dxa)
    param([string[]]$Headers, [object[]]$Rows, [int[]]$Widths, [string]$HeaderFill = '2E75B6', [string]$HeaderColor = 'FFFFFF')
    $grid = '<w:tblGrid>' + (($Widths | ForEach-Object { "<w:gridCol w:w=`"$_`"/>" }) -join '') + '</w:tblGrid>'
    $borders = '<w:tblBorders><w:top w:val="single" w:sz="4" w:color="BFBFBF"/><w:left w:val="single" w:sz="4" w:color="BFBFBF"/><w:bottom w:val="single" w:sz="4" w:color="BFBFBF"/><w:right w:val="single" w:sz="4" w:color="BFBFBF"/><w:insideH w:val="single" w:sz="4" w:color="D9D9D9"/><w:insideV w:val="single" w:sz="4" w:color="D9D9D9"/></w:tblBorders>'
    $tblPr = "<w:tblPr><w:tblW w:type=`"dxa`" w:w=`"$(($Widths | Measure-Object -Sum).Sum)`"/>$borders<w:tblLook w:firstRow=`"1`" w:val=`"04A0`"/></w:tblPr>"
    # header row
    $hcells = ''
    for ($i = 0; $i -lt $Headers.Count; $i++) {
        $align = if ($i -eq 0) { 'left' } else { 'center' }
        $hcells += W-Cell -Text $Headers[$i] -Width $Widths[$i] -Fill $HeaderFill -Bold -Color $HeaderColor -Align $align
    }
    $rowsXml = "<w:tr>$hcells</w:tr>"
    foreach ($row in $Rows) {
        $cells = ''
        for ($i = 0; $i -lt $row.Count; $i++) {
            $align = if ($i -eq 0) { 'left' } else { 'center' }
            $bold = ($i -eq 0)
            $cells += W-Cell -Text ([string]$row[$i]) -Width $Widths[$i] -Bold:$bold -Align $align
        }
        $rowsXml += "<w:tr>$cells</w:tr>"
    }
    return "<w:tbl>$tblPr$grid$rowsXml</w:tbl>" + '<w:p><w:pPr><w:spacing w:before="0" w:after="40"/></w:pPr></w:p>'
}

function New-ReportDocx {
    param($Overview)
    $market = $Overview.market
    $a = $Overview.analysis
    $derivedOldFirst = @($a.derived) ; [array]::Reverse($derivedOldFirst)  # 오래된→최신
    $yrs = @($derivedOldFirst | ForEach-Object { $_.year })
    $unitLabel = if ($market -eq 'KR') { '억원' } else { '백만달러' }
    $curLabel = if ($market -eq 'KR') { '원' } else { 'USD' }
    $today = (Get-Date).ToString('yyyy-MM-dd')

    $body = ''
    # 제목
    $codeStr = if ($Overview.code) { "($($Overview.code))" } else { '' }
    $body += W-Heading -Text "$($Overview.name)$codeStr 현금흐름·재무건전성 기반 투자가치 분석" -Level 0
    $basisSrc = if ($market -eq 'KR') { "DART 사업보고서" } else { "SEC EDGAR (10-K)" }
    $body += W-Para -Text "작성일: $today   |   기준: $($yrs -join '~')년 연결재무제표($basisSrc)" -Size 18 -Color '666666'
    $body += W-Para -Text "본 보고서는 참고용 분석 자료이며 투자 조언이 아닙니다. 투자 판단과 그 결과에 대한 책임은 투자자 본인에게 있습니다." -Size 16 -Color '999999'

    # 종합 결론
    $body += W-Heading -Text "종합 결론" -Level 1
    $scoreRows = @()
    foreach ($r in $a.scoreTable) {
        $scoreRows += ,@($r.category, ('{0:P0}' -f $r.weight), (Rpt-Score $r.score), (Rpt-Score $r.weighted))
    }
    $totalWeighted = ($a.scoreTable | ForEach-Object { $_.weighted } | Where-Object { $_ -ne $null } | Measure-Object -Sum).Sum
    $scoreRows += ,@('합계', '100%', '', (Rpt-Score $a.total))
    $body += W-Table -Headers @('평가 카테고리','가중치','점수(100점)','가중점수') -Rows $scoreRows -Widths @(3400,1600,1900,1900)
    $body += W-Para -Text "총점 $(Rpt-Score $a.total)점 / 100점  →  등급 $($a.grade)" -Bold -Size 24 -Color '1F3864' -SpaceBefore 100
    if ($a.narrative.summary) { $body += W-Para -Text $a.narrative.summary -Size 20 }

    # 투자포인트
    if ($Overview.investmentPoints -and $Overview.investmentPoints.available) {
        $ip = $Overview.investmentPoints
        $body += W-Heading -Text "투자포인트" -Level 1
        if ($ip.headline) { $body += W-Para -Text $ip.headline -Bold -Size 22 -Color '1F3864' }
        foreach ($s in @($ip.strengths)) { $body += W-Bullet -Text $s }
    }

    # 1. 평가 방법론
    $body += W-Heading -Text "1. 평가 방법론" -Level 1
    $body += W-Para -Text "현금흐름표·재무상태표·손익계산서를 기반으로 5개 영역·17개 세부 지표를 100점 만점으로 점수화한 뒤 가중평균하여 종합점수를 산출했습니다. 등급은 A(85점 이상, 매우우수) / B(70~85, 우수) / C(55~70, 보통) / D(40~55, 주의) / F(40 미만, 위험)로 구분합니다." -Size 20
    $methodRows = @(
        ,@('현금흐름 건전성','30%','OCF/순이익, FCF마진, CAPEX/OCF, OCF/부채, FCF배당커버리지')
        ,@('재무안정성','25%','부채비율, 유동비율, 자기자본비율, 이자보상배율')
        ,@('수익성','20%','영업이익률, ROE, ROA')
        ,@('성장성','15%','매출액·OCF의 2개년 CAGR')
        ,@('밸류에이션','10%','PER, PBR, PSR')
    )
    $body += W-Table -Headers @('영역','가중치','핵심 지표') -Rows $methodRows -Widths @(2400,1300,5100)

    # 2. 현금흐름 분석
    $cfScore = $a.categoryScores['현금흐름 건전성']
    $body += W-Heading -Text "2. 현금흐름 분석 ($(Rpt-Score $cfScore)점)" -Level 1
    $cfHeaders = @('구분') + $yrs
    $cfRows = @()
    $cfRows += ,(@("매출액($unitLabel)") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.revenue $market }))
    $cfRows += ,(@("영업활동현금흐름(OCF)") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.ocf $market }))
    $cfRows += ,(@("CAPEX") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.capex $market }))
    $cfRows += ,(@("FCF(OCF-CAPEX)") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.fcf $market }))
    $cfRows += ,(@("FCF마진") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.fcfMargin }))
    $cfRows += ,(@("OCF/순이익(이익의 질)") + ($derivedOldFirst | ForEach-Object { Rpt-X $_.ocfToNi }))
    $cfRows += ,(@("OCF/부채총계") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.ocfToDebt }))
    if ($market -eq 'KR') { $cfRows += ,(@("순현금") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.netCash $market })) }
    $w0 = 2800; $wy = [int]((8400 - $w0) / $yrs.Count)
    $cfWidths = @($w0) + ($yrs | ForEach-Object { $wy })
    $body += W-Table -Headers $cfHeaders -Rows $cfRows -Widths $cfWidths
    $body += W-Para -Text "단위: $unitLabel. 세부 원자료·계산근거는 첨부 엑셀 참조." -Size 15 -Color '999999'
    $body += (Build-SectionNarrative -Section 'cf' -A $a -Market $market | ForEach-Object { W-Para -Text $_ -Size 20 }) -join ''

    # 3. 재무건전성
    $stScore = $a.categoryScores['재무안정성']
    $body += W-Heading -Text "3. 재무건전성 분석 ($(Rpt-Score $stScore)점)" -Level 1
    $stRows = @()
    $stRows += ,(@("부채비율") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.debtRatio }))
    $stRows += ,(@("유동비율") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.currentRatio }))
    $stRows += ,(@("자기자본비율") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.equityRatio }))
    $stRows += ,(@("이자보상배율") + ($derivedOldFirst | ForEach-Object { Rpt-X $_.interestCov }))
    $body += W-Table -Headers $cfHeaders -Rows $stRows -Widths $cfWidths
    $body += (Build-SectionNarrative -Section 'st' -A $a -Market $market | ForEach-Object { W-Para -Text $_ -Size 20 }) -join ''

    # 4. 수익성 및 성장성
    $pScore = $a.categoryScores['수익성']; $gScore = $a.categoryScores['성장성']
    $body += W-Heading -Text "4. 수익성 및 성장성 (수익성 $(Rpt-Score $pScore)점 / 성장성 $(Rpt-Score $gScore)점)" -Level 1
    $prRows = @()
    $prRows += ,(@("매출액") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.revenue $market }))
    $prRows += ,(@("영업이익") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.operatingIncome $market }))
    $prRows += ,(@("경상이익") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.pretaxIncome $market }))
    $prRows += ,(@("당기순이익") + ($derivedOldFirst | ForEach-Object { Rpt-Amt $_.netIncome $market }))
    $prRows += ,(@("순이익률") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.netMargin }))
    $prRows += ,(@("ROE") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.roe }))
    $prRows += ,(@("ROA") + ($derivedOldFirst | ForEach-Object { Rpt-Pct $_.roa }))
    $body += W-Table -Headers $cfHeaders -Rows $prRows -Widths $cfWidths
    $body += (Build-SectionNarrative -Section 'pr' -A $a -Market $market | ForEach-Object { W-Para -Text $_ -Size 20 }) -join ''

    # 5. 밸류에이션
    $vScore = $a.categoryScores['밸류에이션']
    $body += W-Heading -Text "5. 밸류에이션 ($(Rpt-Score $vScore)점)" -Level 1
    $val = $a.valuation
    $priceStr = if ($val.price) { (Rpt-Num $val.price) + $curLabel } else { 'N/A (주가 조회 실패)' }
    $vRows = @(
        ,@("현재 주가", $priceStr, "$today 기준")
        ,@("EPS", (Rpt-Num $val.eps), "주당순이익")
        ,@("PER", (Rpt-X $val.per), "낮을수록 저평가(업종별 상이)")
        ,@("PBR", (Rpt-X $val.pbr), "낮을수록 저평가")
        ,@("PSR", (Rpt-X $val.psr), "시가총액/매출액, 낮을수록 저평가(적자 기업에도 적용 가능)")
        ,@("배당수익률", (Rpt-Pct $val.divYield), "")
        ,@("배당성향", (Rpt-Pct $val.payout), "")
    )
    $body += W-Table -Headers @('구분','값','비고') -Rows $vRows -Widths @(2400,2600,3400)
    $body += (Build-SectionNarrative -Section 'val' -A $a -Market $market | ForEach-Object { W-Para -Text $_ -Size 20 }) -join ''

    # 6. 3년 재무 동향
    if ($a.trend -and $a.trend.available) {
        $body += W-Heading -Text "6. 3년 재무 동향" -Level 1
        $dirWord = @{ up='상승'; down='하락'; flat='유지' }
        $asWord = @{ good='긍정'; bad='부정'; flat='중립' }
        $trendRows = @()
        foreach ($it in $a.trend.items) {
            $trendRows += ,@($it.label, $dirWord[$it.direction], $asWord[$it.assessment])
        }
        $body += W-Table -Headers @('지표','방향','평가') -Rows $trendRows -Widths @(3400,2500,2500)
        $body += W-Para -Text ("전체 추세: " + $a.trend.overall) -Bold -Size 22 -Color '1F3864'
        $body += W-Para -Text $a.trend.summary -Size 20
    }

    # 7. 동종업계 비교
    if ($a.peer -and $a.peer.available) {
        $p = $a.peer
        $body += W-Heading -Text "7. 동종업계 비교 ($($p.sector), $($p.peerCount)개사 중 상위 5개)" -Level 1
        $tier = if ($p.overallRank -le $p.peerCount * 0.34) { '상위권' } elseif ($p.overallRank -le $p.peerCount * 0.67) { '중위권' } else { '하위권' }
        $rankRound = [math]::Round($p.overallRank)
        $body += W-Para -Text "종합 순위: 약 $rankRound위 / $($p.peerCount)개사 ($tier)" -Bold -Size 22 -Color '1F3864'
        $peerRows = @()
        $rowsAll = @($p.displayRows)
        $rankIdx = 0
        foreach ($r in $rowsAll) {
            $rankIdx++
            $nm = if ($r.isSelf) { "$($Overview.name) (분석대상)" } else { $r.name }
            $peerRows += ,@($rankIdx, $nm, (Rpt-Pct $r.opMargin), (Rpt-Pct $r.roe), (Rpt-Pct $r.debtRatio), (Rpt-Pct $r.revGrowth))
        }
        $body += W-Table -Headers @('순위','기업','영업이익률','ROE','부채비율','매출성장') -Rows $peerRows -Widths @(800,2200,1450,1450,1450,1450)
        $body += W-Para -Text ("순위 - 영업이익률 $($p.ranks.opMargin)위 · ROE $($p.ranks.roe)위 · 부채비율 $($p.ranks.debtRatio)위 · 매출성장률 $($p.ranks.revGrowth)위 (부채비율은 낮을수록 우수)") -Size 18 -Color '666666'

        # 밸류에이션 비교 (시가총액 기준 순위)
        $curLabelPeer = if ($market -eq 'KR') { '원' } else { 'USD' }
        $valRowsAll = @($rowsAll | Sort-Object -Property @{Expression = { if ($null -eq $_.marketCap) { [double]::MaxValue } else { -1 * $_.marketCap } }})
        $peerValRows = @()
        $vRankIdx = 0
        foreach ($r in $valRowsAll) {
            $vRankIdx++
            $nm = if ($r.isSelf) { "$($Overview.name) (분석대상)" } else { $r.name }
            $rankNo = if ($null -ne $r.marketCap) { $vRankIdx } else { '-' }
            $priceStr = if ($null -ne $r.price) { (Rpt-Num $r.price) + $curLabelPeer } else { 'N/A' }
            $peerValRows += ,@($rankNo, $nm, $priceStr, (Rpt-Amt $r.marketCap $market), (Rpt-Amt $r.operatingIncome $market), (Rpt-Amt $r.netIncome $market), (Rpt-Num $r.eps), (Rpt-X $r.per), (Rpt-X $r.pbr))
        }
        $body += W-Para -Text "밸류에이션 비교 (시가총액 기준 순위)" -Bold -Size 20 -Color '2E75B6'
        $body += W-Table -Headers @('순위','기업','현재가','시가총액','영업이익','당기순이익','EPS','PER','PBR') -Rows $peerValRows -Widths @(600,1600,1200,1200,1200,1200,1000,1000,1000)

        # 최근 3년 매출 비교 (최신 연도 매출 기준 순위)
        $dispYears = @($p.displayYears)
        if ($dispYears.Count -gt 0) {
            $latestYear = $dispYears[$dispYears.Count - 1]
            $revRowsAll = @($rowsAll | Sort-Object -Property @{Expression = { $v = Get-RevByYear $_.revenues $latestYear; if ($null -eq $v) { [double]::MinValue } else { -1 * $v } }})
            $body += W-Para -Text "최근 $($dispYears.Count)년 매출 비교 (단위: $unitLabel, $latestYear`년 매출 기준 순위)" -Bold -Size 20 -Color '2E75B6'
            $revRows = @()
            $rRankIdx = 0
            foreach ($r in $revRowsAll) {
                $rRankIdx++
                $nm = if ($r.isSelf) { "$($Overview.name) (분석대상)" } else { $r.name }
                $latestVal = Get-RevByYear $r.revenues $latestYear
                $rankNo = if ($null -ne $latestVal) { $rRankIdx } else { '-' }
                $cells = @($rankNo, $nm)
                foreach ($y in $dispYears) { $cells += (Rpt-Amt (Get-RevByYear $r.revenues $y) $market) }
                $revRows += ,$cells
            }
            $yw = [int]((8000 - 3400) / $dispYears.Count)
            $revWidths = @(600,2800) + ($dispYears | ForEach-Object { $yw })
            $body += W-Table -Headers (@('순위','기업') + ($dispYears | ForEach-Object { [string]$_ })) -Rows $revRows -Widths $revWidths
        }
    }

    # 8. 종합 판단 (영역별 상세 설명)
    $body += W-Heading -Text "8. 종합 판단" -Level 1
    foreach ($c in @($a.narrative.byCategory)) {
        $total = @($c.positives).Count + @($c.neutrals).Count + @($c.negatives).Count
        if ($total -eq 0) { continue }
        $scoreStr = if ($null -ne $c.score) { " ($(Rpt-Score $c.score)점)" } else { '' }
        $body += W-Para -Text "$($c.category)$scoreStr" -Bold -Size 22 -Color '2E75B6'
        foreach ($p in @($c.positives)) { $body += W-Bullet -Text "[우수] $p" }
        foreach ($n in @($c.neutrals)) { $body += W-Bullet -Text "[보통] $n" }
        foreach ($g in @($c.negatives)) { $body += W-Bullet -Text "[주의] $g" }
    }
    $body += W-Para -Text "요약" -Bold -Size 22 -Color '2E75B6'
    $body += W-Para -Text ($a.narrative.summary + " 최종 투자 판단은 본인의 투자 목표와 위험 허용도에 맞춰 내리시기 바랍니다.") -Size 20

    # 9. 자료 출처
    $body += W-Heading -Text "9. 자료 출처" -Level 1
    if ($market -eq 'KR') {
        $body += W-Bullet -Text "DART(전자공시시스템) $($Overview.name) 사업보고서 (corp_code $($Overview.corpCode))"
        $body += W-Bullet -Text "주가 정보: 네이버 금융 $today 기준 (실시간 시세는 변동)"
    } else {
        $body += W-Bullet -Text "SEC EDGAR $($Overview.name) 10-K/XBRL companyfacts (CIK $($Overview.corpCode))"
        $body += W-Bullet -Text "주가 정보: Yahoo Finance $today 기준 (실시간 시세는 변동)"
    }

    $documentXml = @"
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:body>
$body
<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1200" w:right="1100" w:bottom="1200" w:left="1100" w:header="720" w:footer="720" w:gutter="0"/></w:sectPr>
</w:body>
</w:document>
"@

    # 한글(HWP)/LibreOffice 등 엄격한 뷰어 호환을 위한 표준 필수 파트 (MS Word는 없어도 자동복구하지만 다른 뷰어는 요구함)
    $stylesXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Malgun Gothic" w:eastAsia="Malgun Gothic" w:hAnsi="Malgun Gothic"/><w:sz w:val="20"/></w:rPr></w:rPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style></w:styles>'
    $settingsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:defaultTabStop w:val="720"/></w:settings>'
    $fontTableXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:fonts xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:font w:name="Malgun Gothic"/></w:fonts>'
    $corePropsXml = "<?xml version=`"1.0`" encoding=`"UTF-8`" standalone=`"yes`"?><cp:coreProperties xmlns:cp=`"http://schemas.openxmlformats.org/package/2006/metadata/core-properties`" xmlns:dc=`"http://purl.org/dc/elements/1.1/`"><dc:title>$(XmlEsc $Overview.name) 투자가치분석 보고서</dc:title><dc:creator>주식분석기</dc:creator></cp:coreProperties>"
    $appPropsXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties"><Application>StockAnalyzer</Application></Properties>'

    $contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/><Override PartName="/word/fontTable.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.fontTable+xml"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/><Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/></Types>'
    $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/></Relationships>'
    $docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/><Relationship Id="rId3" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/fontTable" Target="fontTable.xml"/></Relationships>'

    $files = [ordered]@{
        '[Content_Types].xml'      = $contentTypes
        '_rels/.rels'              = $rels
        'docProps/core.xml'        = $corePropsXml
        'docProps/app.xml'         = $appPropsXml
        'word/document.xml'        = $documentXml
        'word/styles.xml'          = $stylesXml
        'word/settings.xml'        = $settingsXml
        'word/fontTable.xml'       = $fontTableXml
        'word/_rels/document.xml.rels' = $docRels
    }
    return New-OfficeZip -Files $files
}

function Build-SectionNarrative {
    param([string]$Section, $A, [string]$Market)
    $d = $A.derived[0]
    $out = @()
    switch ($Section) {
        'cf' {
            $parts = @()
            if ($null -ne $d.ocf) { $parts += "최근 영업활동현금흐름(OCF)은 $(Rpt-Amt $d.ocf $Market)$(if($Market -eq 'KR'){'억원'}else{'백만달러'})입니다." }
            if ($null -ne $d.ocfToNi) { $parts += "순이익 대비 $(Rpt-X $d.ocfToNi) 수준으로 이익의 질이 $(if($d.ocfToNi -ge 1){'양호'}else{'다소 낮은 편'})합니다." }
            if ($null -ne $d.fcf) {
                if ($d.fcf -gt 0) { $parts += "잉여현금흐름(FCF)이 $(Rpt-Amt $d.fcf $Market)$(if($Market -eq 'KR'){'억원'}else{'백만달러'})로 흑자여서 투자·배당을 자체 현금으로 충당할 수 있는 구조입니다." }
                else { $parts += "잉여현금흐름(FCF)이 마이너스여서 투자 재원 일부를 외부 자금에 의존할 수 있습니다." }
            }
            $out += ($parts -join ' ')
        }
        'st' {
            $parts = @()
            if ($null -ne $d.debtRatio) { $parts += "부채비율 $(Rpt-Pct $d.debtRatio), 유동비율 $(Rpt-Pct $d.currentRatio), 자기자본비율 $(Rpt-Pct $d.equityRatio)로 재무 안정성은 $(if($d.debtRatio -lt 1){'최상위권'}elseif($d.debtRatio -lt 2){'양호한'}else{'주의가 필요한'}) 수준입니다." }
            if ($null -ne $d.interestCov) { $parts += "이자보상배율은 $(Rpt-X $d.interestCov)로 $(if($d.interestCov -ge 5){'영업이익으로 이자비용을 여유롭게 감당합니다'}elseif($d.interestCov -ge 1){'이자 지급 능력은 유지되고 있습니다'}else{'영업이익으로 이자비용조차 감당하지 못하는 상태입니다'})." }
            $out += ($parts -join ' ')
        }
        'pr' {
            $parts = @()
            if ($null -ne $d.opMargin) { $parts += "영업이익률 $(Rpt-Pct $d.opMargin), 순이익률 $(Rpt-Pct $d.netMargin) 수준입니다." }
            if ($null -ne $d.roe) { $parts += "ROE는 $(Rpt-Pct $d.roe)로 $(if($d.roe -ge 0.15){'최상위권'}elseif($d.roe -ge 0.1){'양호한'}else{'개선 여지가 있는'}) 수익성을 보입니다." }
            $rc = ($A.indicators | Where-Object { $_.key -eq 'revCagr' }).value
            $oc = ($A.indicators | Where-Object { $_.key -eq 'ocfCagr' }).value
            if ($null -ne $rc) { $parts += "최근 2개년 매출액은 연평균 $(Rpt-Pct $rc), 영업현금흐름은 연평균 $(Rpt-Pct $oc) 성장했습니다." }
            $out += ($parts -join ' ')
        }
        'val' {
            $v = $A.valuation
            if ($null -eq $v.price) { $out += "현재 주가를 조회하지 못해 PER·PBR·PSR을 계산할 수 없었습니다. 최신 시세를 확인해 주세요." }
            else {
                $parts = @()
                $parts += "현재가 기준 PER $(Rpt-X $v.per), PBR $(Rpt-X $v.pbr), PSR $(Rpt-X $v.psr) 수준입니다."
                if ($null -ne $v.per -and $v.per -gt 30) { $parts += "이익 대비 밸류에이션 부담이 커서, 실적 개선이 상당 부분 주가에 선반영되었을 가능성이 있습니다." }
                elseif ($null -ne $v.per -and $v.per -le 15) { $parts += "이익 대비 밸류에이션 부담은 낮은 편입니다." }
                if ($null -ne $v.psr -and $v.psr -gt 4) { $parts += "매출액 대비로도 PSR이 높은 편이어서, 아직 본격적인 이익 실현 전 성장 기대감이 크게 반영된 주가로 볼 수 있습니다." }
                $out += ($parts -join ' ')
            }
        }
    }
    return $out
}

# ================= XLSX =================

function X-CellRef { param([int]$Col,[int]$Row) $c=''; $n=$Col; while($n -gt 0){ $m=($n-1)%26; $c=[char](65+$m)+$c; $n=[int](($n-1)/26) }; return "$c$Row" }

function X-Sheet {
    # $Rows: 배열의 배열. 각 셀은 문자열 또는 [double]. 숫자는 number, 그 외 inlineStr.
    param([object[]]$Rows)
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>')
    $r = 0
    foreach ($row in $Rows) {
        $r++
        [void]$sb.Append("<row r=`"$r`">")
        $c = 0
        foreach ($cell in $row) {
            $c++
            $ref = X-CellRef $c $r
            if ($cell -is [double] -or $cell -is [int] -or $cell -is [long] -or $cell -is [decimal]) {
                [void]$sb.Append("<c r=`"$ref`"><v>$cell</v></c>")
            } elseif ($null -eq $cell -or $cell -eq '') {
                [void]$sb.Append("<c r=`"$ref`"/>")
            } else {
                [void]$sb.Append("<c r=`"$ref`" t=`"inlineStr`"><is><t xml:space=`"preserve`">$(XmlEsc ([string]$cell))</t></is></c>")
            }
        }
        [void]$sb.Append('</row>')
    }
    [void]$sb.Append('</sheetData></worksheet>')
    return $sb.ToString()
}

function New-ReportXlsx {
    param($Overview)
    $market = $Overview.market
    $a = $Overview.analysis
    $derivedOldFirst = @($a.derived); [array]::Reverse($derivedOldFirst)
    $yrs = @($derivedOldFirst | ForEach-Object { [string]$_.year })
    $unitLabel = if ($market -eq 'KR') { '억원' } else { '백만달러' }
    $divisor = if ($market -eq 'KR') { 100000000 } else { 1000000 }
    function AmtCells($sel) { $derivedOldFirst | ForEach-Object { $val = & $sel $_; if ($null -ne $val) { [math]::Round($val / $divisor) } else { 'N/A' } } }
    function PctCells($sel) { $derivedOldFirst | ForEach-Object { $val = & $sel $_; if ($null -ne $val) { [math]::Round($val * 100, 2) } else { 'N/A' } } }
    function XCells($sel)   { $derivedOldFirst | ForEach-Object { $val = & $sel $_; if ($null -ne $val) { [math]::Round($val, 2) } else { 'N/A' } } }

    # 시트1: 종합평가
    $s1 = @()
    $s1 += ,@("$($Overview.name) 투자가치 종합평가")
    $s1 += ,@("총점", [double]$a.total, "등급", $a.grade)
    $s1 += ,@("")
    $s1 += ,@("영역","가중치","점수(100)","가중점수")
    foreach ($row in $a.scoreTable) {
        $sc = if ($null -ne $row.score) { [double]$row.score } else { 'N/A' }
        $wt = if ($null -ne $row.weighted) { [double]$row.weighted } else { 'N/A' }
        $s1 += ,@($row.category, [double]$row.weight, $sc, $wt)
    }

    # 시트2: 지표별 점수
    $s2 = @()
    $s2 += ,@("영역","지표","값","점수","설명")
    foreach ($ind in $a.indicators) {
        $sc = if ($null -ne $ind.score) { [double]$ind.score } else { 'N/A' }
        $s2 += ,@($ind.category, $ind.name, (Fmt-IndicatorValue $ind), $sc, $ind.desc)
    }

    # 시트3: 재무 원자료 (연도별)
    $s3 = @()
    $s3 += ,(@("구분 (단위: $unitLabel, 비율 %)") + $yrs)
    $s3 += ,(@("매출액") + (AmtCells { param($x) $x.revenue }))
    $s3 += ,(@("매출총이익") + (AmtCells { param($x) $x.grossProfit }))
    $s3 += ,(@("영업이익") + (AmtCells { param($x) $x.operatingIncome }))
    $s3 += ,(@("경상이익") + (AmtCells { param($x) $x.pretaxIncome }))
    $s3 += ,(@("당기순이익") + (AmtCells { param($x) $x.netIncome }))
    $s3 += ,(@("영업활동현금흐름") + (AmtCells { param($x) $x.ocf }))
    $s3 += ,(@("투자활동현금흐름") + (AmtCells { param($x) $x.icf }))
    $s3 += ,(@("CAPEX") + (AmtCells { param($x) $x.capex }))
    $s3 += ,(@("FCF") + (AmtCells { param($x) $x.fcf }))
    $s3 += ,(@("자산총계") + (AmtCells { param($x) $x.assets }))
    $s3 += ,(@("부채총계") + (AmtCells { param($x) $x.liabilities }))
    $s3 += ,(@("자본총계") + (AmtCells { param($x) $x.equity }))
    $s3 += ,(@("부채비율(%)") + (PctCells { param($x) $x.debtRatio }))
    $s3 += ,(@("유동비율(%)") + (PctCells { param($x) $x.currentRatio }))
    $s3 += ,(@("자기자본비율(%)") + (PctCells { param($x) $x.equityRatio }))
    $s3 += ,(@("이자보상배율(배)") + (XCells { param($x) $x.interestCov }))
    $s3 += ,(@("영업이익률(%)") + (PctCells { param($x) $x.opMargin }))
    $s3 += ,(@("ROE(%)") + (PctCells { param($x) $x.roe }))
    $s3 += ,(@("ROA(%)") + (PctCells { param($x) $x.roa }))

    $sheets = @(
        @{ name='종합평가'; xml=(X-Sheet $s1) }
        @{ name='지표별점수'; xml=(X-Sheet $s2) }
        @{ name='재무원자료'; xml=(X-Sheet $s3) }
    )

    $sheetEntries = ''
    $wbSheets = ''
    $wbRels = ''
    $ctOverrides = ''
    for ($i = 0; $i -lt $sheets.Count; $i++) {
        $n = $i + 1
        $sheetEntries += ''  # placeholder
        $wbSheets += "<sheet name=`"$(XmlEsc $sheets[$i].name)`" sheetId=`"$n`" r:id=`"rId$n`"/>"
        $wbRels += "<Relationship Id=`"rId$n`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet`" Target=`"worksheets/sheet$n.xml`"/>"
        $ctOverrides += "<Override PartName=`"/xl/worksheets/sheet$n.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml`"/>"
    }

    $workbookXml = "<?xml version=`"1.0`" encoding=`"UTF-8`" standalone=`"yes`"?><workbook xmlns=`"http://schemas.openxmlformats.org/spreadsheetml/2006/main`" xmlns:r=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships`"><sheets>$wbSheets</sheets></workbook>"
    $workbookRels = "<?xml version=`"1.0`" encoding=`"UTF-8`" standalone=`"yes`"?><Relationships xmlns=`"http://schemas.openxmlformats.org/package/2006/relationships`">$wbRels</Relationships>"
    $contentTypes = "<?xml version=`"1.0`" encoding=`"UTF-8`" standalone=`"yes`"?><Types xmlns=`"http://schemas.openxmlformats.org/package/2006/content-types`"><Default Extension=`"rels`" ContentType=`"application/vnd.openxmlformats-package.relationships+xml`"/><Default Extension=`"xml`" ContentType=`"application/xml`"/><Override PartName=`"/xl/workbook.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml`"/>$ctOverrides</Types>"
    $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'

    $files = [ordered]@{
        '[Content_Types].xml'         = $contentTypes
        '_rels/.rels'                 = $rels
        'xl/workbook.xml'             = $workbookXml
        'xl/_rels/workbook.xml.rels'  = $workbookRels
    }
    for ($i = 0; $i -lt $sheets.Count; $i++) {
        $files["xl/worksheets/sheet$($i+1).xml"] = $sheets[$i].xml
    }
    return New-OfficeZip -Files $files
}
