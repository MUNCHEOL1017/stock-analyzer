# 이번 달 CB(전환사채) 발행 현황 모니터.
# DART 주요사항보고서(전환사채권발행결정)를 이번 달 전수 검색해, 원문 XBRL 문서의 자금용도 코드
# (시설자금/영업양수/운영자금/채무상환/타법인증권취득/기타)를 근거로 성장형/방어형을 자동 분류하고
# 전환조건·인수인 정보를 함께 보여준다. server.ps1 에서 dot-source 하여 사용.

function Get-CbFieldFromXml {
    param([string]$Xml, [string]$Acode)
    $m = [regex]::Match($Xml, "ACODE=`"$Acode`"[^>]*>([^<]*)</TE>")
    if ($m.Success) {
        $v = $m.Groups[1].Value.Trim()
        if ($v -eq '-' -or $v -eq '') { return $null }
        return $v
    }
    return $null
}

function Get-CbSubscribersFromXml {
    # 인수인 표는 행(TR) 단위로 인수인명(ISSU_NM)/관계(RLT, 예: 최대주주)/인수금액(ISSU_AMT)이 함께 들어있어
    # 행 블록 단위로 잘라서 짝을 맞춰야 한다(코드별 전체 매치 시 순서가 어긋날 수 있음).
    param([string]$Xml)
    $rows = [regex]::Matches($Xml, '<TR[^>]*>(.*?)</TR>', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    $result = @()
    foreach ($row in $rows) {
        $block = $row.Groups[1].Value
        if ($block -notmatch 'ACODE="ISSU_NM"') { continue }
        $name = Get-CbFieldFromXml -Xml $block -Acode 'ISSU_NM'
        if (-not $name) { continue }
        $rel = Get-CbFieldFromXml -Xml $block -Acode 'RLT'
        $amtText = Get-CbFieldFromXml -Xml $block -Acode 'ISSU_AMT'
        $result += [PSCustomObject]@{ name = $name; relation = $rel; amount = ConvertTo-CbWon $amtText }
    }
    return @($result)
}

function Get-CbFundDetailsFromXml {
    # FND_USE1~3/FND_USE_RD 등은 자금용도를 6개 법정 카테고리(시설자금/운영자금/...)로만 나눈 "숫자" 필드라
    # "운영자금"처럼 넓은 카테고리 안에서는 실제로 뭐에 쓰는지 알 수 없다. 같은 문서 안에 있는
    # FND1_DTL, FND2_DTL... (번호는 회사마다 다르게 매겨짐) 텍스트 필드가 "세부 사용 계획" 서술이라
    # (예: "신약 개발을 위한 연구개발비, 임상자금 및 상업화 비용") 판단보류를 좁히는 데 훨씬 유용하다.
    param([string]$Xml)
    $fndMatches = [regex]::Matches($Xml, 'ACODE="FND\d+_DTL"[^>]*>([^<]*)</TE>')
    $details = @()
    foreach ($m in $fndMatches) {
        $v = $m.Groups[1].Value.Trim()
        if ($v -and $v -ne '-' -and ($details -notcontains $v)) { $details += $v }
    }
    return @($details)
}

function ConvertTo-CbWon {
    param([string]$Text)
    if (-not $Text) { return 0 }
    $clean = $Text -replace ',', ''
    $num = 0.0
    if ([double]::TryParse($clean, [ref]$num)) { return $num }
    return 0
}

function Get-CbClassification {
    # DART 원문의 자금용도 코드 자체가 가장 신뢰도 높은 1차 근거: 채무상환 비중이 크면 방어형,
    # 시설투자/영업양수/타법인증권취득이 절반 이상이면 성장형, 나머지(운영자금 위주 등)는 판단보류.
    param([hashtable]$Amounts)
    $total = 0.0
    foreach ($v in $Amounts.Values) { $total += $v }
    if ($total -le 0) {
        return [PSCustomObject]@{ class = 'unknown'; primary = $null; primaryPct = 0; debtPct = 0 }
    }
    $primaryKey = $null; $primaryVal = -1
    foreach ($k in $Amounts.Keys) {
        if ($Amounts[$k] -gt $primaryVal) { $primaryVal = $Amounts[$k]; $primaryKey = $k }
    }
    $primaryPct = [math]::Round(($primaryVal / $total) * 100)
    $debtPct = [math]::Round((($Amounts['채무상환']) / $total) * 100)
    $growthKeys = @('시설자금', '영업양수', '타법인증권취득')
    if ($debtPct -ge 40) { $cls = 'red' }
    elseif (($growthKeys -contains $primaryKey) -and $primaryPct -ge 50) { $cls = 'green' }
    else { $cls = 'yellow' }
    return [PSCustomObject]@{ class = $cls; primary = $primaryKey; primaryPct = $primaryPct; debtPct = $debtPct }
}

function Get-CbDocumentDetail {
    param([string]$RceptNo)
    # $env:TEMP는 Linux(render.com 컨테이너)에 없어 [System.IO.Path]::GetTempPath()로 통일(2026-08-10, 크로스플랫폼).
    $zipPath = Join-Path ([System.IO.Path]::GetTempPath()) "cbmon_$RceptNo.zip"
    $exDir = Join-Path ([System.IO.Path]::GetTempPath()) "cbmon_ex_$RceptNo"
    try {
        Invoke-WebRequest -Uri "https://opendart.fss.or.kr/api/document.xml?crtfc_key=$Global:DartApiKey&rcept_no=$RceptNo" -OutFile $zipPath -TimeoutSec 20
        if (Test-Path $exDir) { Remove-Item $exDir -Recurse -Force }
        New-Item -ItemType Directory -Path $exDir | Out-Null
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $exDir)
        $xmlFile = Get-ChildItem $exDir -Filter '*.xml' | Select-Object -First 1
        if (-not $xmlFile) { throw "문서 xml 없음" }
        $xml = Get-Content $xmlFile.FullName -Raw -Encoding UTF8

        $amounts = @{
            '시설자금'       = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'FND_USE1')
            '영업양수'       = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'FND_USE_SQ')
            '운영자금'       = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'FND_USE2')
            '채무상환'       = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'FND_USE_RD')
            '타법인증권취득' = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'ANC_ACQ_PRC')
            '기타'           = ConvertTo-CbWon (Get-CbFieldFromXml $xml 'FND_USE3')
        }
        $cls = Get-CbClassification -Amounts $amounts
        $totalAmount = 0.0
        foreach ($v in $amounts.Values) { $totalAmount += $v }

        $redemption = Get-CbFieldFromXml $xml 'RTN_MTH'
        $maturityDate = $null
        if ($redemption -and ($redemption -match '(\d{4}년\s*\d{1,2}월\s*\d{1,2}일)')) { $maturityDate = $Matches[1] }

        # [기재정정] 문서는 "정정대상 공시서류의 최초제출일"을 별도 필드(ACODE 없는 순수 표 셀)로 담고 있음.
        # 이 값으로 "이번 달에 새로 발행된 CB의 정정"인지 "예전에 발행된 CB의 단순 정정"인지 구분한다.
        $originalFilingDate = $null
        $origM = [regex]::Match($xml, '최초제출일[^<]*</TD>\s*<TD[^>]*>([^<]*)</TD>')
        if ($origM.Success -and ($origM.Groups[1].Value -match '(\d{4})년\s*(\d{1,2})월\s*(\d{1,2})일')) {
            $originalFilingDate = "{0}{1:D2}{2:D2}" -f $Matches[1], [int]$Matches[2], [int]$Matches[3]
        }

        return [PSCustomObject]@{
            ok                  = $true
            totalAmount         = $totalAmount
            amounts             = $amounts
            classification      = $cls
            terms               = [PSCustomObject]@{
                conversionPrice = Get-CbFieldFromXml $xml 'EXE_PRC'
                repricingFloor  = Get-CbFieldFromXml $xml 'MIN_PRC'
                couponRate      = Get-CbFieldFromXml $xml 'FRN_NM'
                yieldToMaturity = Get-CbFieldFromXml $xml 'PRFT_RATE'
                maturityDate    = $maturityDate
            }
            subscribers         = Get-CbSubscribersFromXml -Xml $xml
            originalFilingDate  = $originalFilingDate
            fundDetails         = Get-CbFundDetailsFromXml -Xml $xml
        }
    } catch {
        return [PSCustomObject]@{ ok = $false; error = $_.Exception.Message }
    } finally {
        Remove-Item $zipPath -ErrorAction SilentlyContinue
        Remove-Item $exDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Search-CbDisclosuresThisMonth {
    # 여기서는 중복 제거를 하지 않고 이번 달에 걸린 전환사채권발행결정 공시를 전부 반환한다.
    # (한 회사가 같은 달에 서로 다른 CB를 여러 건 발행하는 경우가 실제로 있어, 회사당 1건으로
    #  뭉개면 안 됨 — [기재정정]만 원본과 짝을 맞춰 병합하는 처리는 Get-CbMonitorReport에서 한다.)
    $today = Get-Date
    $begin = Get-Date -Year $today.Year -Month $today.Month -Day 1
    $all = @()
    for ($page = 1; $page -le 10; $page++) {
        $url = "https://opendart.fss.or.kr/api/list.json?crtfc_key=$Global:DartApiKey&bgn_de=$($begin.ToString('yyyyMMdd'))&end_de=$($today.ToString('yyyyMMdd'))&pblntf_ty=B&page_no=$page&page_count=100"
        try { $res = Invoke-RestMethod -Uri $url -Method Get -TimeoutSec 15 } catch { break }
        if ($res.status -ne '000' -or -not $res.list) { break }
        $all += $res.list
        if ($page -ge [int]$res.total_page) { break }
    }
    $cb = $all | Where-Object { $_.report_nm -match '전환사채권발행결정' }
    return @($cb | Sort-Object rcept_dt -Descending)
}

function New-CbResultItem {
    param($Disclosure, $Detail, [string]$CorrectedFromDate = $null)
    if (-not $Detail.ok) {
        return [PSCustomObject]@{
            name           = $Disclosure.corp_name; corpCode = $Disclosure.corp_code; stockCode = $Disclosure.stock_code
            date           = $Disclosure.rcept_dt; error = $Detail.error
            classification = [PSCustomObject]@{ class = 'unknown'; primary = $null; primaryPct = 0; debtPct = 0 }
        }
    }
    # 인수인의 관계(RLT) 필드에 "최대주주"가 포함된 건이 있으면 별도로 표시할 수 있게 플래그+이름을 뽑아둔다.
    # 최대주주가 CB에 직접 참여하는 건 (외부 투자자가 아니라 회사 사정을 가장 잘 아는 대주주가 직접 돈을 넣는
    # 것이므로) 신뢰도가 높은 신호로 취급되는 경우가 많아 자금용도 분류와는 별개로 눈에 띄게 보여줄 가치가 있다.
    $majorShareholders = @(
        $Detail.subscribers | Where-Object { $_.relation -and $_.relation -match '최대주주' } | ForEach-Object { $_.name }
    )
    return [PSCustomObject]@{
        name                      = $Disclosure.corp_name; corpCode = $Disclosure.corp_code; stockCode = $Disclosure.stock_code
        date                      = $Disclosure.rcept_dt; rceptNo = $Disclosure.rcept_no
        totalAmount               = $Detail.totalAmount; amounts = $Detail.amounts
        classification            = $Detail.classification
        terms                     = $Detail.terms; subscribers = $Detail.subscribers
        corrected                 = [bool]$CorrectedFromDate
        majorShareholderParticipated = $majorShareholders.Count -gt 0
        majorShareholderNames     = $majorShareholders
        fundDetails               = $Detail.fundDetails
    }
}

function Get-CbMonitorReport {
    param([switch]$Force)
    $monthKey = (Get-Date).ToString('yyyyMM')
    $ttlHours = if ($Force) { 0 } else { 6 }
    return Get-CachedResult -SubDir 'cb_monitor' -Key $monthKey -TtlHours $ttlHours -Fetch {
        $disclosures = Search-CbDisclosuresThisMonth
        $monthPrefix = (Get-Date).ToString('yyyyMM')

        # 1) 원본(신규) 공시부터 전부 내려받아 rcept_no 기준으로 보관 — 회사당 1건으로 뭉개지 않는다.
        $originals = @($disclosures | Where-Object { $_.report_nm -notmatch '^\[기재정정\]' })
        $corrections = @($disclosures | Where-Object { $_.report_nm -match '^\[기재정정\]' })

        # originalDate: 그 슬롯이 다루는 "진짜 최초 발행일" — 정정으로 덮어써도 절대 바뀌지 않는 고정 키로 써서,
        # 같은 원본을 두 번 이상 정정하는 경우(정정의 정정)에도 같은 슬롯을 계속 찾아 병합할 수 있게 한다.
        # (처음엔 이 값을 매번 덮어쓰는 disclosure.rcept_dt로 매칭했더니, 두 번째 정정이 첫 번째 정정으로
        #  덮어써진 rcept_dt와 더는 일치하지 않아 별도 항목으로 중복 표시되는 버그가 있었다.)
        $byRcept = [ordered]@{}
        foreach ($d in $originals) {
            $detail = Get-CbDocumentDetail -RceptNo $d.rcept_no
            $byRcept[$d.rcept_no] = [PSCustomObject]@{ disclosure = $d; detail = $detail; originalDate = $d.rcept_dt }
        }

        # 2) [기재정정] 공시는 "정정대상 최초제출일"을 확인해:
        #    - 그 날짜가 이번 달이면 -> 이번 달에 새로 발행된 CB의 정정이므로, 같은 회사·같은 최초발행일의
        #      원본을 찾아 정정된 최신 내용으로 교체(중복 표시 방지).
        #    - 그 날짜가 이번 달이 아니면 -> 예전에 발행된 CB를 이번 달에 단순 정정한 것뿐이므로
        #      "이번 달 CB 발행 현황"에는 포함하지 않는다(신규 발행이 아님).
        foreach ($d in $corrections) {
            $detail = Get-CbDocumentDetail -RceptNo $d.rcept_no
            if (-not $detail.ok) { continue }
            $origDate = $detail.originalFilingDate
            if (-not $origDate -or -not $origDate.StartsWith($monthPrefix)) { continue }

            $matchKey = $null
            foreach ($k in $byRcept.Keys) {
                $v = $byRcept[$k]
                if ($v.disclosure.corp_code -eq $d.corp_code -and $v.originalDate -eq $origDate) { $matchKey = $k; break }
            }

            if ($matchKey) {
                $byRcept[$matchKey] = [PSCustomObject]@{ disclosure = $d; detail = $detail; originalDate = $origDate; correctedFromDate = $origDate }
            } else {
                # 페이지네이션 등으로 원본을 못 찾았어도, 이번 달 발행분의 정정인 건 확인됐으니 자체 항목으로 표시.
                $byRcept[$d.rcept_no] = [PSCustomObject]@{ disclosure = $d; detail = $detail; originalDate = $origDate; correctedFromDate = $origDate }
            }
        }

        $results = @($byRcept.Values | ForEach-Object {
            New-CbResultItem -Disclosure $_.disclosure -Detail $_.detail -CorrectedFromDate $_.correctedFromDate
        })

        # 기회형(성장)을 먼저, 방어형을 그 다음, 판단보류/미상은 마지막 — 각 그룹 안에서는 금액 큰 순.
        $order = @{ green = 0; red = 1; yellow = 2; unknown = 3 }
        $sorted = @($results | Sort-Object { $order[$_.classification.class] }, @{Expression = 'totalAmount'; Descending = $true })
        return @{
            month       = $monthKey
            generatedAt = (Get-Date).ToString('o')
            count       = $sorted.Count
            items       = $sorted
        }
    }
}
