# 투자가치 점수 엔진: 5개 영역·16개 지표 가중치 평가 (첨부 보고서 방법론 그대로)
# 입력: 연도별 정규화 raw 레코드 배열(최신이 [0]), 현재가, 시장('KR'/'US')
# 출력: 점수/등급/영역별 지표표/해설이 담긴 구조화 객체

# ---------- 평가 기준표 (100/80/60/40 임계값, 그 외 20점) ----------
$Global:CriteriaTable = @(
    @{ cat='현금흐름 건전성'; key='ocfToNi';    name='OCF/당기순이익 (이익의 질)'; higher=$true;  t=@(1.2,1.0,0.8,0.5);     fmt='x';   desc='1.0배 이상이면 이익이 실제 현금창출로 뒷받침됨'
       posTpl='이익의 질이 우수합니다. 영업현금흐름(OCF)이 순이익의 {0}로, 장부상 이익이 실제 현금창출로 뒷받침됩니다.'
       neuTpl='이익의 질은 보통 수준입니다. OCF가 순이익의 {0}로, 이익이 현금창출로 어느 정도는 뒷받침되고 있습니다.'
       negTpl='이익의 질이 다소 낮습니다. OCF가 순이익의 {0}에 그쳐, 장부상 이익 대비 실제 현금창출이 부족할 수 있습니다.' }
    @{ cat='현금흐름 건전성'; key='fcfMargin';  name='FCF마진 (FCF/매출액)';       higher=$true;  t=@(0.10,0.05,0,-0.05);   fmt='pct'; desc='잉여현금흐름의 매출 대비 비율'
       posTpl='잉여현금흐름(FCF) 마진이 {0}로 우수해, 매출 대비 현금창출 여력이 충분합니다.'
       neuTpl='FCF마진이 {0}로 보통 수준이며, 투자 지출 후에도 어느 정도 현금이 남는 편입니다.'
       negTpl='FCF마진이 {0}로 부진해, 투자 재원의 상당 부분을 외부 자금에 의존할 수 있습니다.' }
    @{ cat='현금흐름 건전성'; key='capexToOcf'; name='CAPEX/OCF (재투자율)';        higher=$false; t=@(0.5,0.7,0.9,1.1);     fmt='pct'; desc='낮을수록 영업현금으로 투자 충당 여력 큼'
       posTpl='CAPEX/OCF가 {0}로 낮아, 영업현금만으로 설비투자를 충분히 감당하고 있습니다.'
       neuTpl='CAPEX/OCF가 {0}로 보통 수준이며, 영업현금으로 투자 지출 대부분을 충당하고 있습니다.'
       negTpl='CAPEX/OCF가 {0}로 높아, 영업현금만으로는 투자 지출을 감당하기 부담스러운 수준입니다.' }
    @{ cat='현금흐름 건전성'; key='ocfToDebt';  name='OCF/부채총계';               higher=$true;  t=@(0.5,0.3,0.15,0.05);   fmt='pct'; desc='영업현금흐름 대비 부채 상환여력'
       posTpl='OCF/부채총계가 {0}로 우수해, 영업현금만으로 부채 상환 여력이 충분합니다.'
       neuTpl='OCF/부채총계가 {0}로 보통 수준이며, 부채 상환에 필요한 현금창출력은 갖추고 있습니다.'
       negTpl='OCF/부채총계가 {0}로 낮아, 영업현금 대비 부채 상환 부담이 큰 편입니다.' }
    @{ cat='현금흐름 건전성'; key='fcfToDiv';   name='FCF/배당금지급 배수';        higher=$true;  t=@(2,1.5,1,0.5);         fmt='x';   desc='잉여현금으로 배당을 감당할 수 있는 정도'
       posTpl='FCF가 배당금의 {0}에 달해, 배당 재원이 매우 안정적입니다.'
       neuTpl='FCF가 배당금의 {0} 수준으로, 배당을 감당할 현금여력은 보통입니다.'
       negTpl='FCF가 배당금의 {0}에 그쳐, 배당 재원의 지속가능성에 유의할 필요가 있습니다.' }
    @{ cat='재무안정성';     key='debtRatio';   name='부채비율';                   higher=$false; t=@(0.5,1.0,1.5,2.0);     fmt='pct'; desc='부채총계/자본총계, 낮을수록 안전'
       posTpl='부채비율 {0}로 재무 건전성이 최상위권이며, 자기자본이 부채보다 많습니다.'
       neuTpl='부채비율 {0}로 보통 수준이며, 재무 레버리지가 관리 가능한 범위입니다.'
       negTpl='부채비율 {0}로 높은 편이어서, 재무 레버리지 부담에 유의할 필요가 있습니다.' }
    @{ cat='재무안정성';     key='currentRatio';name='유동비율';                   higher=$true;  t=@(2,1.5,1,0.8);         fmt='pct'; desc='유동자산/유동부채, 단기지급능력'
       posTpl='유동비율 {0}로 우수해, 단기 지급능력에 여유가 있습니다.'
       neuTpl='유동비율 {0}로 보통 수준이며, 단기 지급능력은 무난합니다.'
       negTpl='유동비율 {0}로 낮아, 단기 지급능력에 다소 여유가 부족합니다.' }
    @{ cat='재무안정성';     key='equityRatio'; name='자기자본비율';               higher=$true;  t=@(0.6,0.4,0.25,0.15);   fmt='pct'; desc='자본총계/자산총계'
       posTpl='자기자본비율 {0}로 우수해, 자본구조가 매우 안정적입니다.'
       neuTpl='자기자본비율 {0}로 보통 수준이며, 자본구조는 무난한 편입니다.'
       negTpl='자기자본비율 {0}로 낮아, 타인자본 의존도가 높은 편입니다.' }
    @{ cat='재무안정성';     key='interestCov'; name='이자보상배율';               higher=$true;  t=@(10,5,3,1);            fmt='x';   desc='영업이익/이자비용, 1배 미만은 이자도 못 갚는 상태'
       posTpl='이자보상배율이 {0}로 영업이익으로 이자비용을 여유롭게 감당해, 채무불이행 위험이 사실상 없습니다.'
       neuTpl='이자보상배율이 {0}로 보통 수준이며, 이자비용 감당에는 무리가 없는 편입니다.'
       negTpl='이자보상배율이 {0}로 낮아, 이자비용 부담에 유의할 필요가 있습니다.' }
    @{ cat='수익성';         key='opMargin';    name='영업이익률';                 higher=$true;  t=@(0.15,0.10,0.05,0);    fmt='pct'; desc='영업이익/매출액'
       posTpl='영업이익률 {0}로 우수한 수익성을 보이고 있습니다.'
       neuTpl='영업이익률 {0}로 보통 수준의 수익성을 보이고 있습니다.'
       negTpl='영업이익률 {0}로 낮은 편이어서, 본업 수익성 개선이 필요합니다.' }
    @{ cat='수익성';         key='roe';         name='ROE';                        higher=$true;  t=@(0.15,0.10,0.05,0);    fmt='pct'; desc='지배주주순이익/자본총계'
       posTpl='ROE {0}로 최상위권 수준의 자기자본 수익성을 보이고 있습니다.'
       neuTpl='ROE {0}로 보통 수준이며, 자기자본 수익성은 무난한 편입니다.'
       negTpl='ROE {0}로 최상위권(15% 이상)에는 못 미쳐 자기자본 수익성은 개선 여지가 있습니다.' }
    @{ cat='수익성';         key='roa';         name='ROA';                        higher=$true;  t=@(0.08,0.05,0.02,0);    fmt='pct'; desc='당기순이익/자산총계'
       posTpl='ROA {0}로 총자산 대비 수익성이 우수합니다.'
       neuTpl='ROA {0}로 총자산 대비 수익성은 보통 수준입니다.'
       negTpl='ROA {0}로 총자산 대비 수익성이 낮은 편입니다.' }
    @{ cat='성장성';         key='revCagr';     name='매출액 CAGR(2개년)';         higher=$true;  t=@(0.10,0.05,0,-0.05);   fmt='pct'; desc='최근 3개년 매출액 연평균성장률'
       posTpl='매출액이 최근 연평균 {0} 성장해 외형 성장세가 뚜렷합니다.'
       neuTpl='매출액이 최근 연평균 {0} 성장해 보통 수준의 성장세를 보이고 있습니다.'
       negTpl='매출액이 최근 연평균 {0}로 성장이 정체되거나 감소하는 모습입니다.' }
    @{ cat='성장성';         key='ocfCagr';     name='OCF CAGR(2개년)';            higher=$true;  t=@(0.15,0.05,0,-0.10);   fmt='pct'; desc='최근 3개년 영업현금흐름 연평균성장률'
       posTpl='영업현금흐름도 연평균 {0} 성장해 이익 성장의 질이 양호합니다.'
       neuTpl='영업현금흐름은 연평균 {0}로 보통 수준의 성장세를 보이고 있습니다.'
       negTpl='영업현금흐름이 연평균 {0}로 부진해, 이익 성장의 질에 유의할 필요가 있습니다.' }
    @{ cat='밸류에이션';     key='per';         name='PER';                        higher=$false; t=@(10,15,20,30);         fmt='x';   desc='낮을수록 저평가(참고용, 업종별 상이)'
       posTpl='PER {0}로 이익 대비 밸류에이션 부담이 낮은 편입니다.'
       neuTpl='PER {0}로 밸류에이션 부담은 보통 수준입니다.'
       negTpl='PER {0}로 저평가 기준(10~15배)을 크게 웃돌아, 현재 이익 대비 주가 부담이 큽니다.' }
    @{ cat='밸류에이션';     key='pbr';         name='PBR';                        higher=$false; t=@(1,2,3,5);             fmt='x';   desc='낮을수록 저평가(참고용, 업종별 상이)'
       posTpl='PBR {0}로 순자산 대비 주가 부담이 낮은 편입니다.'
       neuTpl='PBR {0}로 순자산 대비 주가 부담은 보통 수준입니다.'
       negTpl='PBR {0}로 순자산 대비 주가가 높아 밸류에이션 조정 리스크가 있습니다.' }
    @{ cat='밸류에이션';     key='psr';         name='PSR';                        higher=$false; t=@(1,2,4,6);             fmt='x';   desc='시가총액/매출액, 낮을수록 저평가(적자 기업에도 적용 가능, 업종별 상이)'
       posTpl='PSR {0}로 매출액 대비 시가총액 부담이 낮은 편입니다.'
       neuTpl='PSR {0}로 매출액 대비 밸류에이션 부담은 보통 수준입니다.'
       negTpl='PSR {0}로 매출액 대비 시가총액이 높아, 이익이 아직 본격화되지 않은 성장주 특유의 밸류에이션 부담이 있습니다.' }
)

$Global:CategoryWeights = [ordered]@{
    '현금흐름 건전성' = 0.30
    '재무안정성'      = 0.25
    '수익성'          = 0.20
    '성장성'          = 0.15
    '밸류에이션'      = 0.10
}

function Score-Value {
    param($Val, $Thresholds, [bool]$Higher)
    if ($null -eq $Val) { return $null }
    $t = $Thresholds
    if ($Higher) {
        if ($Val -ge $t[0]) { 100 } elseif ($Val -ge $t[1]) { 80 } elseif ($Val -ge $t[2]) { 60 } elseif ($Val -ge $t[3]) { 40 } else { 20 }
    } else {
        if ($Val -le $t[0]) { 100 } elseif ($Val -le $t[1]) { 80 } elseif ($Val -le $t[2]) { 60 } elseif ($Val -le $t[3]) { 40 } else { 20 }
    }
}

function Safe-Div {
    param($A, $B)
    if ($null -eq $A -or $null -eq $B -or $B -eq 0) { return $null }
    return $A / $B
}

# 연도별 파생 지표 계산 (raw 레코드 -> 비율 포함 객체). price/eps/shares는 최신연도 밸류에이션에만 사용.
function Compute-YearDerived {
    param($R)
    $fcf = if ($null -ne $R.ocf -and $null -ne $R.capex) { $R.ocf - $R.capex } else { $null }
    $netCash = $null
    if ($null -ne $R.cashEquiv) {
        $liq = $R.cashEquiv + (v $R.shortTermFin)
        $netCash = $liq - (v $R.borrowings)
    }
    # EBITDA = 영업이익 + 감가상각비/무형자산상각비(있을 때만 계산; 없으면 EV/EBITDA는 표시하지 않음)
    $ebitda = if ($null -ne $R.operatingIncome -and $null -ne $R.depreciationAmortization) { $R.operatingIncome + $R.depreciationAmortization } else { $null }
    # 유보율(한국식) = (자본잉여금+이익잉여금)/자본금. 자본금이 있어야 계산 가능(미국 종목은 자본금 데이터가 없어 항상 null).
    $retentionRatio = if ($null -ne $R.commonStock -and $R.commonStock -gt 0 -and ($null -ne $R.capitalSurplus -or $null -ne $R.retainedEarnings)) {
        ((v $R.capitalSurplus) + (v $R.retainedEarnings)) / $R.commonStock
    } else { $null }
    [PSCustomObject]@{
        year            = $R.year
        periodEndDate   = $R.periodEndDate
        ebitda          = $ebitda
        retentionRatio  = $retentionRatio
        revenue         = $R.revenue
        grossProfit     = $R.grossProfit
        operatingIncome = $R.operatingIncome
        pretaxIncome    = $R.pretaxIncome
        netIncome       = $R.netIncome
        ownersNetIncome = $R.ownersNetIncome
        ocf             = $R.ocf
        icf             = $R.icf
        fcfFinancing    = $R.fcfFinancing
        capex           = $R.capex
        fcf             = $fcf
        dividendsPaid   = $R.dividendsPaid
        interestExpense = $R.interestExpense
        treasuryStockPurchased = $R.treasuryStockPurchased
        treasuryStockBalance   = $R.treasuryStockBalance
        assets          = $R.assets
        liabilities     = $R.liabilities
        equity          = $R.equity
        currentAssets   = $R.currentAssets
        currentLiab     = $R.currentLiab
        endCash         = $R.endCash
        netCash         = $netCash
        eps             = $R.eps
        # 비율
        grossMargin     = Safe-Div $R.grossProfit $R.revenue
        opMargin        = Safe-Div $R.operatingIncome $R.revenue
        netMargin       = Safe-Div $R.netIncome $R.revenue
        roe             = Safe-Div $R.ownersNetIncome $R.equity
        roa             = Safe-Div $R.netIncome $R.assets
        debtRatio       = Safe-Div $R.liabilities $R.equity
        currentRatio    = Safe-Div $R.currentAssets $R.currentLiab
        equityRatio     = Safe-Div $R.equity $R.assets
        interestCov     = Safe-Div $R.operatingIncome $R.interestExpense
        ocfToNi         = Safe-Div $R.ocf $R.netIncome
        fcfMargin       = Safe-Div $fcf $R.revenue
        capexToOcf      = Safe-Div $R.capex $R.ocf
        ocfToDebt       = Safe-Div $R.ocf $R.liabilities
        fcfToDiv        = if ($null -ne $fcf -and $null -ne $R.dividendsPaid -and $R.dividendsPaid -gt 0) { $fcf / $R.dividendsPaid } else { $null }
        # DART 자체 산출 지표(국내 종목만 제공; fnlttSinglAcntAll에는 없어 별도 계산 없이 그대로 사용)
        sgaRatio        = $R.sgaRatio
        roaOperating    = $R.roaOperating
    }
}

# null 안전 숫자 헬퍼
function v($x) { if ($null -eq $x) { 0 } else { $x } }

function Compute-Cagr {
    param($Latest, $Oldest, [int]$Periods)
    if ($null -eq $Latest -or $null -eq $Oldest -or $Oldest -le 0 -or $Periods -lt 1) { return $null }
    if ($Latest -le 0) { return $null }
    return [math]::Pow($Latest / $Oldest, 1.0 / $Periods) - 1
}

function Build-FullAnalysis {
    param(
        $RawYears,        # 최신이 [0], raw 레코드 배열
        $Price,           # 현재가 (없으면 $null)
        [string]$Market   # 'KR' | 'US'
    )

    $derived = @($RawYears | ForEach-Object { Compute-YearDerived $_ })
    $latest = $derived[0]
    $oldest = $derived[-1]
    $periods = $derived.Count - 1
    if ($periods -lt 1) { $periods = 1 }

    # 밸류에이션 (최신 연도)
    $eps = $latest.eps
    $shares = if ($null -ne $eps -and $eps -ne 0 -and $null -ne $latest.ownersNetIncome) { $latest.ownersNetIncome / $eps } else { $null }
    $per = if ($null -ne $Price -and $null -ne $eps -and $eps -gt 0) { $Price / $eps } else { $null }
    $bps = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $latest.equity) { $latest.equity / $shares } else { $null }
    $pbr = if ($null -ne $Price -and $null -ne $bps -and $bps -gt 0) { $Price / $bps } else { $null }
    $psr = if ($null -ne $Price -and $null -ne $shares -and $shares -gt 0 -and $null -ne $latest.revenue -and $latest.revenue -gt 0) { ($Price * $shares) / $latest.revenue } else { $null }
    $dps = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $latest.dividendsPaid) { $latest.dividendsPaid / $shares } else { $null }
    $divYield = if ($null -ne $dps -and $null -ne $Price -and $Price -gt 0) { $dps / $Price } else { $null }
    $payout = if ($null -ne $latest.dividendsPaid -and $null -ne $latest.netIncome -and $latest.netIncome -gt 0) { $latest.dividendsPaid / $latest.netIncome } else { $null }
    # EV/EBITDA = (시가총액 - 순현금) / EBITDA. 순현금이 마이너스(순차입)면 EV가 시가총액보다 커짐.
    $ev = if ($null -ne $Price -and $null -ne $shares -and $shares -gt 0) { ($Price * $shares) - (v $latest.netCash) } else { $null }
    $evEbitda = if ($null -ne $ev -and $null -ne $latest.ebitda -and $latest.ebitda -gt 0) { $ev / $latest.ebitda } else { $null }

    # 은행/증권 등은 예금·고객예수금 등을 부채로 잡아 부채비율이 항상 극단적으로 높게 나오는데,
    # 이건 부실이 아니라 업종 자체의 재무구조 특성이라 일반 제조업 기준(낮을수록 좋음)으로 채점하면
    # 불공정하다. 유동비율이 이미 못 쓰는 것과 동일한 신호(유동/비유동 구분이 없는 재무제표)로
    # 감지해, 그런 경우엔 부채비율도 점수 산정에서 제외한다(원본 수치는 표에 그대로 계속 보여줌).
    $noClassifiedBS = ($null -eq $latest.currentAssets -and $null -eq $latest.currentLiab)

    # 지표값 집합 (점수 산정용, 최신연도)
    $vals = @{
        ocfToNi     = $latest.ocfToNi
        fcfMargin   = $latest.fcfMargin
        capexToOcf  = $latest.capexToOcf
        ocfToDebt   = $latest.ocfToDebt
        fcfToDiv    = $latest.fcfToDiv
        debtRatio   = if ($noClassifiedBS) { $null } else { $latest.debtRatio }
        currentRatio= $latest.currentRatio
        # 자기자본비율도 부채비율과 동일한 문제(은행은 예금이 부채라 자본비율이 구조적으로 낮게 나옴) - 함께 제외
        equityRatio = if ($noClassifiedBS) { $null } else { $latest.equityRatio }
        interestCov = $latest.interestCov
        opMargin    = $latest.opMargin
        roe         = $latest.roe
        roa         = $latest.roa
        revCagr     = Compute-Cagr $latest.revenue $oldest.revenue $periods
        ocfCagr     = Compute-Cagr $latest.ocf $oldest.ocf $periods
        per         = $per
        pbr         = $pbr
        psr         = $psr
    }

    # 지표별 점수. 계산 불가 항목은 사유(note)를 남기고, 부정 신호는 최저점(20)으로 반영.
    $noDividend = ($null -eq $latest.dividendsPaid -or $latest.dividendsPaid -le 0)
    $indicators = @()
    foreach ($crit in $Global:CriteriaTable) {
        $val = $vals[$crit.key]
        $score = Score-Value $val $crit.t $crit.higher
        $note = ''
        if ($null -eq $score) {
            switch ($crit.key) {
                'fcfToDiv' {
                    if ($noDividend) { $note = '무배당 (해당 없음)' } else { $note = 'FCF 데이터 없음' }
                }
                'revCagr' {
                    if ($null -ne $latest.revenue -and $latest.revenue -le 0) { $score = 20; $note = '매출 급감' }
                    elseif ($null -eq $latest.revenue) { $note = '매출액 데이터 없음(증권사 등 일부 금융업은 단일 매출액 계정이 없음)' }
                    else { $note = '직전연도 데이터 부족' }
                }
                'ocfCagr' {
                    # 최근 영업현금흐름이 적자면 성장성 최저로 반영
                    if ($null -ne $latest.ocf -and $latest.ocf -le 0) { $score = 20; $note = '영업현금흐름 적자 전환' }
                    elseif ($null -ne $oldest.ocf -and $oldest.ocf -le 0) { $note = '기준연도 적자로 산출 불가' }
                    else { $note = '직전연도 데이터 부족' }
                }
                'per' { if ($null -eq $Price) { $note = '현재가 조회 실패' } elseif ($null -eq $eps -or $eps -le 0) { $score = 20; $note = '적자(EPS 0 이하)' } else { $note = 'EPS 데이터 없음' } }
                'pbr' { if ($null -eq $Price) { $note = '현재가 조회 실패' } else { $note = '순자산 데이터 없음' } }
                'psr' { if ($null -eq $Price) { $note = '현재가 조회 실패' } else { $note = '매출액 데이터 없음' } }
                'interestCov' { $note = '이자비용 정보 없음' }
                'currentRatio' { $note = '유동/비유동 구분 없는 업종(은행 등 금융업) 또는 데이터 없음' }
                'debtRatio' {
                    if ($noClassifiedBS) { $note = '은행 등 금융업은 예금 등을 부채로 계상해 일반 기준으로 채점하지 않음(재무제표상 실제 부채비율은 아래 표 참고)' }
                    else { $note = '데이터 없음' }
                }
                'equityRatio' {
                    if ($noClassifiedBS) { $note = '은행 등 금융업은 예금 등을 부채로 계상해 자기자본비율이 구조적으로 낮게 나와 일반 기준으로 채점하지 않음(실제 수치는 아래 표 참고)' }
                    else { $note = '데이터 없음' }
                }
                default { $note = '데이터 없음' }
            }
        }
        $indicators += [PSCustomObject]@{
            category = $crit.cat
            key      = $crit.key
            name     = $crit.name
            value    = $val
            fmt      = $crit.fmt
            score    = $score
            desc     = $crit.desc
            note     = $note
        }
    }

    # 영역별 평균 점수 (null 지표는 제외)
    $categoryScores = [ordered]@{}
    foreach ($cat in $Global:CategoryWeights.Keys) {
        $catScores = @($indicators | Where-Object { $_.category -eq $cat -and $null -ne $_.score } | ForEach-Object { $_.score })
        if ($catScores.Count -gt 0) {
            $categoryScores[$cat] = [math]::Round((($catScores | Measure-Object -Average).Average), 1)
        } else {
            $categoryScores[$cat] = $null
        }
    }

    # 가중 총점 (점수 있는 영역만 가중치 재정규화)
    $availWeight = 0.0
    $weightedSum = 0.0
    foreach ($cat in $Global:CategoryWeights.Keys) {
        if ($null -ne $categoryScores[$cat]) {
            $w = $Global:CategoryWeights[$cat]
            $availWeight += $w
            $weightedSum += $w * $categoryScores[$cat]
        }
    }
    $total = if ($availWeight -gt 0) { [math]::Round($weightedSum / $availWeight, 1) } else { $null }

    $grade =
        if ($null -eq $total) { "평가불가" }
        elseif ($total -ge 85) { "A (매우우수)" }
        elseif ($total -ge 70) { "B (우수)" }
        elseif ($total -ge 55) { "C (보통)" }
        elseif ($total -ge 40) { "D (주의)" }
        else { "F (위험)" }

    # 종합 가중치 테이블 (표시용)
    $scoreTable = @()
    foreach ($cat in $Global:CategoryWeights.Keys) {
        $w = $Global:CategoryWeights[$cat]
        $cs = $categoryScores[$cat]
        $scoreTable += [PSCustomObject]@{
            category = $cat
            weight   = $w
            score    = $cs
            weighted = if ($null -ne $cs) { [math]::Round($w * $cs, 1) } else { $null }
        }
    }

    # 밸류에이션 파생 묶음
    $valuation = [PSCustomObject]@{
        price     = $Price
        eps       = $eps
        per       = $per
        pbr       = $pbr
        psr       = $psr
        bps       = $bps
        dps       = $dps
        divYield  = $divYield
        payout    = $payout
        shares    = $shares
        ev        = $ev
        ebitda    = $latest.ebitda
        evEbitda  = $evEbitda
        retentionRatio = $latest.retentionRatio
        # 네이버 증권 보완 데이터(업종평균 PER/52주 최고·최저/목표주가 등)는 Get-KrOverview에서 채움(KR 전용)
        sameIndustryPer = $null
        week52High      = $null
        week52Low       = $null
        foreignHoldRate = $null
        targetPrice     = $null
        opinionScore    = $null
    }

    # 3년 동향 분석
    $trend = Build-TrendAnalysis -Derived $derived -Market $Market

    # 해설 생성 (동향 반영)
    $narr = Build-Narrative -Derived $derived -Vals $vals -Valuation $valuation -CategoryScores $categoryScores -Total $total -Grade $grade -Market $Market -Trend $trend

    return [PSCustomObject]@{
        market         = $Market
        total          = $total
        grade          = $grade
        scoreTable     = $scoreTable
        categoryScores = $categoryScores
        indicators     = $indicators
        derived        = $derived
        valuation      = $valuation
        trend          = $trend
        peer           = $null   # 동종업계 순위는 overview에서 채움
        valuationTrend = $null   # 다년도 PER/PBR 추이는 overview에서 채움
        riskEvents     = $null   # 지배구조 리스크 이벤트(있으면)는 overview(KR)에서 채움
        narrative      = $narr
    }
}

function Build-ValuationTrend {
    # 과거 각 사업연도 말 시점의 주가를 이용해 연도별 PER/PBR/PSR을 근사 계산하고,
    # "이익은 줄었는데 밸류에이션 배수는 계속 오르는" 것 같은 다년도 밸류에이션 추이를 판단한다.
    # 사업연도 말일을 12/31로 근사하므로(일부 미국 기업은 실제 결산월이 다를 수 있음) 참고용 근사치다.
    param($Derived, [object[]]$PriceHistory)
    if (-not $PriceHistory -or $PriceHistory.Count -eq 0) { return $null }
    $sortedPrices = @($PriceHistory | Sort-Object date)

    function FindPriceNear($targetDate) {
        $before = @($sortedPrices | Where-Object { $_.date -le $targetDate })
        if ($before.Count -gt 0) { return $before[-1].close }
        $after = @($sortedPrices | Where-Object { $_.date -gt $targetDate })
        if ($after.Count -gt 0) { return $after[0].close }
        return $null
    }

    $rows = @()
    foreach ($d in $Derived) {
        if ($null -eq $d.periodEndDate -or $null -eq $d.eps -or $d.eps -eq 0) { continue }
        $price = FindPriceNear $d.periodEndDate
        if ($null -eq $price) { continue }
        $shares = if ($null -ne $d.ownersNetIncome) { $d.ownersNetIncome / $d.eps } else { $null }
        $per = if ($d.eps -gt 0) { $price / $d.eps } else { $null }
        $bps = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $d.equity) { $d.equity / $shares } else { $null }
        $pbr = if ($null -ne $bps -and $bps -gt 0) { $price / $bps } else { $null }
        $psr = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $d.revenue -and $d.revenue -gt 0) { ($price * $shares) / $d.revenue } else { $null }
        $evEbitda = if ($null -ne $shares -and $shares -gt 0 -and $null -ne $d.ebitda -and $d.ebitda -gt 0) { (($price * $shares) - (v $d.netCash)) / $d.ebitda } else { $null }
        $rows += [PSCustomObject]@{ year = $d.year; price = $price; per = $per; pbr = $pbr; psr = $psr; evEbitda = $evEbitda }
    }
    $rows = @($rows | Sort-Object year)
    if ($rows.Count -lt 2) { return [PSCustomObject]@{ available = $false; rows = $rows; summary = $null } }

    function IsMonotonicUp($vals) {
        $v = @($vals | Where-Object { $null -ne $_ })
        if ($v.Count -lt 2) { return $false }
        for ($i = 1; $i -lt $v.Count; $i++) { if ($v[$i] -le $v[$i - 1]) { return $false } }
        return $true
    }
    $perVals = @($rows | ForEach-Object { $_.per })
    $pbrVals = @($rows | ForEach-Object { $_.pbr })
    $eeVals = @($rows | ForEach-Object { $_.evEbitda })
    $perUp = IsMonotonicUp $perVals
    $pbrUp = IsMonotonicUp $pbrVals
    $eeUp = IsMonotonicUp $eeVals

    $sortedByYear = @($Derived | Sort-Object year)
    $latestD = $sortedByYear[-1]
    $oldestD = $sortedByYear[0]
    $profitDeclined = ($null -ne $latestD.operatingIncome -and $null -ne $oldestD.operatingIncome -and $latestD.operatingIncome -lt $oldestD.operatingIncome)

    $summary = $null
    if (($perUp -or $pbrUp -or $eeUp) -and $profitDeclined) {
        $perStr = ($rows | ForEach-Object { if ($null -ne $_.per) { "$([math]::Round($_.per, 1))배" } else { 'N/A' } }) -join '→'
        $summary = "PER이 $perStr 로 계속 높아지는 동안 영업이익은 오히려 줄어, 주가가 실적보다 먼저(더 빠르게) 오른 것일 수 있어 밸류에이션 부담에 유의할 필요가 있습니다."
        if ($eeUp) {
            $eeStr = ($rows | ForEach-Object { if ($null -ne $_.evEbitda) { "$([math]::Round($_.evEbitda, 2))배" } else { 'N/A' } }) -join '→'
            $summary += " EV/EBITDA도 $eeStr 로 계속 높아지고 있어, 현금창출력 대비 기업가치 부담도 함께 커지고 있습니다."
        }
    } elseif ($perUp -or $pbrUp -or $eeUp) {
        $summary = "최근 수년간 PER·PBR·EV/EBITDA 등 밸류에이션 배수가 꾸준히 높아지며 부담이 커지고 있습니다."
    }

    return [PSCustomObject]@{ available = $true; rows = $rows; perUp = $perUp; pbrUp = $pbrUp; eeUp = $eeUp; profitDeclined = $profitDeclined; summary = $summary }
}

function Add-ValuationTrendNarrative {
    # overview에서 다년도 밸류에이션 추이 계산 결과를 narrative에 반영 (in-place)
    # "이익은 정체/역성장인데 배수만 오른" 조합은 재무비율 중에서도 우선순위가 높은 경고 신호라 negatives 맨 앞에 둔다.
    param($Analysis, $ValTrend)
    if (-not $ValTrend -or -not $ValTrend.available -or -not $ValTrend.summary) { return }
    $catGroup = $Analysis.narrative.byCategory | Where-Object { $_.category -eq '밸류에이션' } | Select-Object -First 1
    if ($ValTrend.profitDeclined -and ($ValTrend.perUp -or $ValTrend.pbrUp)) {
        $Analysis.narrative.negatives = @($ValTrend.summary) + @($Analysis.narrative.negatives)
        if ($catGroup) { $catGroup.negatives = @($ValTrend.summary) + @($catGroup.negatives) }
    } else {
        $Analysis.narrative.neutrals += $ValTrend.summary
        if ($catGroup) { $catGroup.neutrals += $ValTrend.summary }
    }
}

function Add-NaverExtraNarrative {
    # 네이버 증권 보완 데이터(업종평균 PER, 애널리스트 평균 목표주가)를 narrative에 반영 (in-place)
    param($Analysis, $Extra)
    if (-not $Extra) { return }
    $valCat = $Analysis.narrative.byCategory | Where-Object { $_.category -eq '밸류에이션' } | Select-Object -First 1
    $per = $Analysis.valuation.per
    $price = $Analysis.valuation.price

    # 업종평균 PER 대비 비교 - 절대적인 PER 임계값이 아니라 "동종업계 내에서" 비싼지 싼지를 보여줌
    if ($null -ne $per -and $null -ne $Extra.sameIndustryPer -and $Extra.sameIndustryPer -gt 0) {
        $gapPct = ($per - $Extra.sameIndustryPer) / $Extra.sameIndustryPer
        $perStr = "$([math]::Round($per, 2))배"
        $indStr = "$([math]::Round($Extra.sameIndustryPer, 2))배"
        if ($gapPct -le -0.15) {
            $line = "PER ${perStr}로 업종평균(${indStr}) 대비 낮아, 동종업계 내에서는 저평가된 편입니다."
            $Analysis.narrative.positives += $line
            if ($valCat) { $valCat.positives += $line }
        } elseif ($gapPct -ge 0.15) {
            $line = "PER ${perStr}로 업종평균(${indStr}) 대비 높아, 동종업계 내에서는 밸류에이션 부담이 있는 편입니다."
            $Analysis.narrative.negatives += $line
            if ($valCat) { $valCat.negatives += $line }
        } else {
            $line = "PER ${perStr}로 업종평균(${indStr})과 비슷한 수준입니다."
            $Analysis.narrative.neutrals += $line
            if ($valCat) { $valCat.neutrals += $line }
        }
    }

    # 애널리스트 평균 목표주가 대비 현재가 괴리율
    if ($null -ne $Extra.targetPrice -and $Extra.targetPrice -gt 0 -and $null -ne $price -and $price -gt 0) {
        $upside = ($Extra.targetPrice - $price) / $price
        $upsideStr = "$([math]::Round([math]::Abs($upside) * 100, 1))%"
        $tpStr = "$('{0:N0}' -f [math]::Round($Extra.targetPrice))원"
        if ($upside -ge 0.15) {
            $line = "증권사 평균 목표주가는 ${tpStr}으로 현재가보다 약 ${upsideStr} 높아, 애널리스트들은 추가 상승 여력이 있다고 평가하고 있습니다."
            $Analysis.narrative.positives += $line
            if ($valCat) { $valCat.positives += $line }
        } elseif ($upside -le -0.15) {
            $line = "증권사 평균 목표주가는 ${tpStr}으로 현재가보다 약 ${upsideStr} 낮아, 현재 주가가 이미 애널리스트 눈높이를 넘어선 상태입니다."
            $Analysis.narrative.negatives += $line
            if ($valCat) { $valCat.negatives += $line }
        } else {
            $line = "증권사 평균 목표주가는 ${tpStr}으로 현재가와 큰 차이가 없는 수준입니다."
            $Analysis.narrative.neutrals += $line
            if ($valCat) { $valCat.neutrals += $line }
        }
    }
}

function Add-RiskEventNarrative {
    # 지배구조/중대 리스크 공시(합병 등)가 실제 큰 주가 충격을 동반했을 때, 이를 종합의견 최상단에 노출한다.
    # 재무비율은 점진적이고 예측 가능한 변화인 반면, 이런 이벤트는 불연속적이고 예측 불가능한 리스크라
    # "숫자가 나쁜 것"보다 "숫자의 신뢰성 자체가 흔들리는 것"이 더 위험하다는 판단 하에 최우선 순위로 다룬다.
    param($Analysis, $RiskEvents, $KeyIssues)
    if (-not $RiskEvents -or $RiskEvents.Count -eq 0) { return }

    $riskCat = [PSCustomObject]@{ category = '⚠️ 주요 리스크 이벤트(최우선 확인)'; score = $null; weight = $null; positives = @(); neutrals = @(); negatives = @() }
    $lines = @()
    foreach ($e in $RiskEvents) {
        $dropStr = "$([math]::Round([math]::Abs($e.dropPct) * 100, 1))%"
        $dateStr = "$($e.date.Substring(0,4))-$($e.date.Substring(4,2))-$($e.date.Substring(6,2))"
        $line = "[$dateStr] '$($e.title)' 공시 이후 주가가 약 ${dropStr} 급락했습니다. $($e.reason) 재무제표의 변화는 점진적이고 예측 가능하지만, 이런 이벤트는 불연속적이고 예측이 어려워 시장이 '신뢰의 문제'로 받아들였을 가능성이 있습니다. 사안이 해결(예: 주주총회 의결)되기 전까지는 다른 지표보다 이 리스크를 최우선으로 확인하고 매수 판단은 보류하는 것을 권장합니다."
        $lines += $line
        $riskCat.negatives += $line
    }
    $Analysis.narrative.negatives = @($lines) + @($Analysis.narrative.negatives)
    $Analysis.narrative.byCategory = @($riskCat) + @($Analysis.narrative.byCategory)

    # 리스크 이벤트와 시기가 겹치는 배당 관련 공시가 있으면, 배당성향 상승을 곧이곧대로 "지속가능한 주주환원 강화"로 해석하지 않도록 경고
    if ($KeyIssues) {
        $divIssues = @($KeyIssues | Where-Object { $_.label -like '*배당*' })
        foreach ($e in $RiskEvents) {
            try { $eDate = [datetime]::ParseExact($e.date, 'yyyyMMdd', $null) } catch { continue }
            $nearDiv = @($divIssues | Where-Object {
                try { $dDate = [datetime]::ParseExact($_.date, 'yyyyMMdd', $null); [math]::Abs(($dDate - $eDate).TotalDays) -le 90 } catch { $false }
            })
            if ($nearDiv.Count -gt 0) {
                $line = "최근 배당 관련 공시가 위 리스크 이벤트와 시기적으로 가까워, 주주 반발을 무마하기 위한 일회성 성격일 가능성이 있습니다. 배당성향 상승을 지속가능한 주주환원 정책 강화로 곧이곧대로 해석하기보다는, 리스크 이벤트가 해소된 이후에도 배당 기조가 유지되는지 다음 분기 이후 확인하는 것이 좋습니다."
                $Analysis.narrative.neutrals = @($line) + @($Analysis.narrative.neutrals)
                $shareholderCat = $Analysis.narrative.byCategory | Where-Object { $_.category -eq '주주환원' } | Select-Object -First 1
                if ($shareholderCat) { $shareholderCat.neutrals += $line }
                break
            }
        }
    }
}

function Build-TrendAnalysis {
    param($Derived, [string]$Market)
    # $Derived: 최신이 [0]. 오래된->최신 방향성 평가.
    if ($Derived.Count -lt 2) {
        return [PSCustomObject]@{ available = $false; items = @(); summary = "연도별 데이터가 부족해 추세를 평가할 수 없습니다." }
    }
    $lt = $Derived[0]
    $od = $Derived[-1]
    $n = $Derived.Count - 1

    # 평가 대상: label, 최신값, 과거값, higherBetter, unit
    $specs = @(
        @{ label='매출액';            cur=$lt.revenue;   old=$od.revenue;   hb=$true;  unit='amount' }
        @{ label='영업이익률';        cur=$lt.opMargin;  old=$od.opMargin;  hb=$true;  unit='pct' }
        @{ label='ROE';               cur=$lt.roe;       old=$od.roe;       hb=$true;  unit='pct' }
        @{ label='영업현금흐름(OCF)'; cur=$lt.ocf;       old=$od.ocf;       hb=$true;  unit='amount' }
        @{ label='부채비율';          cur=$lt.debtRatio; old=$od.debtRatio; hb=$false; unit='pct' }
    )
    $items = @()
    foreach ($s in $specs) {
        if ($null -eq $s.cur -or $null -eq $s.old) { continue }
        $diff = $s.cur - $s.old
        $eps = [math]::Abs($s.old) * 0.03
        $dir = if ([math]::Abs($diff) -le $eps) { 'flat' } elseif ($diff -gt 0) { 'up' } else { 'down' }
        $good = if ($dir -eq 'flat') { 'flat' } elseif (($dir -eq 'up') -eq $s.hb) { 'good' } else { 'bad' }
        $items += [PSCustomObject]@{ label = $s.label; direction = $dir; assessment = $good; latest = $s.cur; oldest = $s.old; unit = $s.unit }
    }

    $goodN = @($items | Where-Object { $_.assessment -eq 'good' }).Count
    $badN = @($items | Where-Object { $_.assessment -eq 'bad' }).Count
    $overall =
        if ($goodN -ge 3 -and $badN -le 1) { '개선세' }
        elseif ($badN -ge 3 -and $goodN -le 1) { '악화세' }
        else { '혼조' }

    # CAGR 요약
    $revCagr = Compute-Cagr $lt.revenue $od.revenue $n
    $ocfCagr = Compute-Cagr $lt.ocf $od.ocf $n
    $parts = @()
    $yspan = "$($od.year)~$($lt.year)"
    if ($null -ne $revCagr) { $parts += "매출은 $yspan 연평균 $(Fmt-Pct $revCagr) $(if($revCagr -ge 0){'성장'}else{'감소'})" }
    if ($null -ne $lt.opMargin -and $null -ne $od.opMargin) {
        $dm = ($lt.opMargin - $od.opMargin) * 100
        $parts += "영업이익률은 $(Fmt-Pct $od.opMargin)→$(Fmt-Pct $lt.opMargin)로 $([math]::Abs([math]::Round($dm,1)))%p $(if($dm -ge 0){'개선'}else{'악화'})"
    }
    if ($null -ne $lt.debtRatio -and $null -ne $od.debtRatio) {
        $parts += "부채비율은 $(Fmt-Pct $od.debtRatio)→$(Fmt-Pct $lt.debtRatio)로 $(if($lt.debtRatio -le $od.debtRatio){'개선'}else{'상승'})"
    }
    $summary = "최근 $($n+1)개 사업연도 기준 재무 흐름은 '$overall'입니다. " + ($parts -join ', ') + "."

    return [PSCustomObject]@{
        available = $true
        overall   = $overall
        items     = $items
        revCagr   = $revCagr
        ocfCagr   = $ocfCagr
        summary   = $summary
    }
}

function Build-Narrative {
    param($Derived, $Vals, $Valuation, $CategoryScores, $Total, $Grade, [string]$Market, $Trend = $null)

    $latest = $Derived[0]
    $pos = @()
    $neu = @()
    $neg = @()

    # 카테고리(현금흐름/재무안정성/수익성/성장성/밸류에이션)별로도 묶어서 제공 (화면에서 영역별로 이해하기 쉽게 표시)
    $catOrder = @($Global:CategoryWeights.Keys)
    $catItems = [ordered]@{}
    foreach ($c in $catOrder) { $catItems[$c] = [ordered]@{ positives = @(); neutrals = @(); negatives = @() } }

    # 16개 지표 전 항목을 순회하며 점수 구간(우수/보통/부족)별 해설 문장을 생성
    # (매출액/영업이익 등 원본 수치가 아니라, 이미 계산된 비율지표에 대한 정성적 해설)
    foreach ($crit in $Global:CriteriaTable) {
        $val = $Vals[$crit.key]
        if ($null -eq $val) { continue }
        $score = Score-Value $val $crit.t $crit.higher
        $vStr = Fmt-IndVal $val $crit.fmt
        $sentence =
            if ($score -ge 80) { $crit.posTpl -f $vStr }
            elseif ($score -eq 60) { $crit.neuTpl -f $vStr }
            else { $crit.negTpl -f $vStr }
        if ($score -ge 80) { $pos += $sentence; $catItems[$crit.cat].positives += $sentence }
        elseif ($score -eq 60) { $neu += $sentence; $catItems[$crit.cat].neutrals += $sentence }
        else { $neg += $sentence; $catItems[$crit.cat].negatives += $sentence }
    }

    # 당기순이익 적자는 비율지표만으로는 드러나지 않을 수 있어 별도 표시
    if ($null -ne $latest.netIncome -and $latest.netIncome -le 0) {
        $line = "당기순이익이 적자여서 수익성에 주의가 필요합니다."
        $neg += $line
        $catItems['수익성'].negatives += $line
    }

    # 영업이익·순이익이 다년도에 걸쳐 꾸준히 흑자였는지(수익 안정성) - 비율지표만으로는 드러나지 않는 실제 흑자/적자 이력을 확인
    $profitYears = @($Derived | Where-Object { $null -ne $_.operatingIncome -and $null -ne $_.netIncome })
    if ($profitYears.Count -ge 2) {
        $lossYears = @($profitYears | Where-Object { $_.operatingIncome -le 0 -or $_.netIncome -le 0 })
        if ($lossYears.Count -eq 0) {
            $yearsStr = (($profitYears | ForEach-Object { $_.year }) | Sort-Object) -join ', '
            $line = "최근 $($profitYears.Count)개년(${yearsStr}) 모두 영업이익·순이익 흑자를 유지해 수익구조가 안정적입니다."
            $pos += $line; $catItems['수익성'].positives += $line
        } else {
            $lossYearsStr = (($lossYears | ForEach-Object { $_.year }) | Sort-Object) -join ', '
            $line = "최근 $($profitYears.Count)개년 중 ${lossYearsStr}년에 영업이익 또는 순이익 적자가 있어 수익 안정성에 주의가 필요합니다."
            $neg += $line; $catItems['수익성'].negatives += $line
        }
    }

    # 매출은 늘지만 영업이익률(마진)은 하락하는 "성장의 질 저하" 패턴 - 외형 성장과 수익성을 별도로 대조해야 드러남
    if ($Derived.Count -ge 2) {
        $ltM = $Derived[0]; $odM = $Derived[-1]
        if ($null -ne $ltM.revenue -and $null -ne $odM.revenue -and $ltM.revenue -gt $odM.revenue -and
            $null -ne $ltM.opMargin -and $null -ne $odM.opMargin -and $ltM.opMargin -lt $odM.opMargin) {
            $marginDropPt = [math]::Round(($odM.opMargin - $ltM.opMargin) * 100, 1)
            $line = "매출액은 $($odM.year)년 대비 $($ltM.year)년까지 늘었지만, 영업이익률은 $(Fmt-Pct $odM.opMargin)에서 $(Fmt-Pct $ltM.opMargin)로 ${marginDropPt}%p 하락해 외형 성장에 비해 수익성(마진)이 눌리고 있습니다."
            $neg += $line; $catItems['수익성'].negatives += $line
        }
    }

    # 영업이익 연속 역성장(전년 대비) 카운트 - CAGR(2개 연도 비교)만으로는 "몇 년 연속"인지 드러나지 않아 별도 확인
    if ($Derived.Count -ge 2) {
        $descByYear = @($Derived | Sort-Object year -Descending)
        $declineStreak = 0
        for ($i = 0; $i -lt $descByYear.Count - 1; $i++) {
            $cur = $descByYear[$i].operatingIncome; $prev = $descByYear[$i + 1].operatingIncome
            if ($null -eq $cur -or $null -eq $prev -or $prev -eq 0) { break }
            if ($cur -lt $prev) { $declineStreak++ } else { break }
        }
        if ($declineStreak -ge 2) {
            $line = "영업이익이 최근 ${declineStreak}년 연속 감소하고 있어 이익 모멘텀 저하에 유의할 필요가 있습니다."
            $neg += $line; $catItems['성장성'].negatives += $line
        }
    }

    # 유보율(=(자본잉여금+이익잉여금)/자본금, 한국식 관례) - 자본금 대비 내부에 쌓인 유보금 두께를 보여줌
    if ($null -ne $latest.retentionRatio) {
        $rrStr = Fmt-Pct $latest.retentionRatio
        if ($latest.retentionRatio -ge 10) {
            $line = "유보율이 ${rrStr}로 매우 높아, 자본금 대비 내부에 쌓인 유보금(이익잉여금 등)이 두터운 안정적인 재무구조입니다."
            $pos += $line; $catItems['재무안정성'].positives += $line
        } elseif ($latest.retentionRatio -ge 3) {
            $line = "유보율이 ${rrStr}로 양호한 수준이며, 내부 유보금을 어느 정도 확보하고 있습니다."
            $neu += $line; $catItems['재무안정성'].neutrals += $line
        } else {
            $line = "유보율이 ${rrStr}로 낮은 편이어서, 향후 대규모 투자나 손실 발생 시 증자·차입에 의존할 가능성에 유의할 필요가 있습니다."
            $neg += $line; $catItems['재무안정성'].negatives += $line
        }
    }

    # 판관비율(판매비와관리비/매출액, DART 자체 산출) - 낮을수록 영업 효율이 좋음
    if ($null -ne $latest.sgaRatio) {
        $sgaStr = Fmt-Pct $latest.sgaRatio
        if ($latest.sgaRatio -le 0.15) {
            $line = "판관비율이 ${sgaStr}로 낮아, 매출 대비 판매관리비 부담이 적고 영업 효율성이 우수합니다."
            $pos += $line; $catItems['수익성'].positives += $line
        } elseif ($latest.sgaRatio -le 0.25) {
            $line = "판관비율이 ${sgaStr}로 보통 수준이며, 판매관리비 부담이 무난한 편입니다."
            $neu += $line; $catItems['수익성'].neutrals += $line
        } else {
            $line = "판관비율이 ${sgaStr}로 높은 편이어서, 매출 대비 판매관리비 부담에 유의할 필요가 있습니다."
            $neg += $line; $catItems['수익성'].negatives += $line
        }
    }

    # 총자산영업이익률(영업이익/총자산, DART 자체 산출) - 총자산을 얼마나 효율적으로 굴려 영업이익을 냈는지
    if ($null -ne $latest.roaOperating) {
        $roaOpStr = Fmt-Pct $latest.roaOperating
        if ($latest.roaOperating -ge 0.08) {
            $line = "총자산영업이익률이 ${roaOpStr}로 우수해, 보유 자산을 효율적으로 활용해 영업이익을 창출하고 있습니다."
            $pos += $line; $catItems['수익성'].positives += $line
        } elseif ($latest.roaOperating -ge 0.03) {
            $line = "총자산영업이익률이 ${roaOpStr}로 보통 수준이며, 자산 대비 영업수익성은 무난한 편입니다."
            $neu += $line; $catItems['수익성'].neutrals += $line
        } else {
            $line = "총자산영업이익률이 ${roaOpStr}로 낮은 편이어서, 자산 대비 영업이익 창출력 개선이 필요합니다."
            $neg += $line; $catItems['수익성'].negatives += $line
        }
    }

    # EV/EBITDA(현금창출력 대비 기업가치) - PER/PBR과 달리 부채·현금까지 반영한 밸류에이션 배수
    if ($null -ne $Valuation.evEbitda) {
        $eeStr = "$([math]::Round($Valuation.evEbitda, 2))배"
        if ($Valuation.evEbitda -le 8) {
            $line = "EV/EBITDA가 ${eeStr}로 낮아, 현금창출력 대비 기업가치 부담이 크지 않은 편입니다."
            $pos += $line; $catItems['밸류에이션'].positives += $line
        } elseif ($Valuation.evEbitda -le 12) {
            $line = "EV/EBITDA가 ${eeStr}로 보통 수준이며, 현금창출력 대비 기업가치 부담은 무난한 편입니다."
            $neu += $line; $catItems['밸류에이션'].neutrals += $line
        } else {
            $line = "EV/EBITDA가 ${eeStr}로 높아, 현금창출력 대비 기업가치가 비싸게 형성되어 있습니다."
            $neg += $line; $catItems['밸류에이션'].negatives += $line
        }
    }

    # 동향(추세) 반영 - 성장성 카테고리에 포함
    if ($Trend -and $Trend.available) {
        if ($Trend.overall -eq '개선세') {
            $line = "최근 3년 재무 흐름이 뚜렷한 '개선세'입니다. $($Trend.summary)"
            $pos += $line; $catItems['성장성'].positives += $line
        } elseif ($Trend.overall -eq '악화세') {
            $line = "최근 3년 재무 흐름이 '악화세'입니다. $($Trend.summary)"
            $neg += $line; $catItems['성장성'].negatives += $line
        }
    }

    $categoryBreakdown = @($catOrder | ForEach-Object {
        [PSCustomObject]@{
            category  = $_
            score     = $CategoryScores[$_]
            weight    = $Global:CategoryWeights[$_]
            positives = @($catItems[$_].positives)
            neutrals  = @($catItems[$_].neutrals)
            negatives = @($catItems[$_].negatives)
        }
    })

    # 주주환원(배당 연속성·증액, 자사주 매입/보유 이력) - 기존 5개 가중 영역에 속하지 않는 참고용 의사(疑似) 카테고리
    # (동종업계 비교와 동일하게 score/weight는 null로 두고 참고 항목으로만 표시)
    $shareholderCat = [PSCustomObject]@{ category = '주주환원'; score = $null; weight = $null; positives = @(); neutrals = @(); negatives = @() }

    $divYears = @($Derived | Where-Object { $null -ne $_.dividendsPaid })
    if ($divYears.Count -gt 0) {
        $payingYears = @($divYears | Where-Object { $_.dividendsPaid -gt 0 })
        if ($divYears.Count -ge 2 -and $payingYears.Count -eq $divYears.Count) {
            $orderedDiv = @($divYears | Sort-Object year)
            $nonDecreasing = $true
            for ($i = 1; $i -lt $orderedDiv.Count; $i++) { if ($orderedDiv[$i].dividendsPaid -lt $orderedDiv[$i - 1].dividendsPaid) { $nonDecreasing = $false } }
            $line = "최근 확인 가능한 $($divYears.Count)개년 연속으로 배당을 지급했습니다."
            if ($nonDecreasing) { $line += " 그 사이 배당금도 늘거나 유지되어 배당 정책이 안정적입니다." }
            else { $line += " 다만 배당금이 줄어든 해가 있어 배당 지속성에는 유의할 필요가 있습니다." }
            $pos += $line; $shareholderCat.positives += $line
        } elseif ($divYears.Count -eq 1) {
            if ($payingYears.Count -eq 1) {
                $line = "최근 사업연도에 배당을 지급했으나, 다년도 데이터가 부족해 연속 지급 여부는 판단하기 어렵습니다."
                $neu += $line; $shareholderCat.neutrals += $line
            } else {
                $line = "최근 배당을 지급하지 않는 무배당 종목입니다."
                $neu += $line; $shareholderCat.neutrals += $line
            }
        } elseif ($payingYears.Count -gt 0) {
            $line = "최근 $($divYears.Count)개년 중 $($payingYears.Count)개년만 배당을 지급해 배당 지급이 일정하지 않습니다."
            $neu += $line; $shareholderCat.neutrals += $line
        } else {
            $line = "최근 배당을 지급하지 않는 무배당 종목입니다."
            $neu += $line; $shareholderCat.neutrals += $line
        }

        if ($null -ne $Valuation.payout) {
            $payoutPct = Fmt-Pct $Valuation.payout
            if ($Valuation.payout -le 0.6) {
                $line = "배당성향이 ${payoutPct}로 이익 대비 배당 부담이 크지 않아 지속가능한 수준입니다."
                $pos += $line; $shareholderCat.positives += $line
            } elseif ($Valuation.payout -le 1.0) {
                $line = "배당성향이 ${payoutPct}로 다소 높은 편이나 이익 범위 내에서 지급되고 있습니다."
                $neu += $line; $shareholderCat.neutrals += $line
            } else {
                $line = "배당성향이 ${payoutPct}로 순이익을 초과해 지급하고 있어 배당의 지속가능성에 유의가 필요합니다."
                $neg += $line; $shareholderCat.negatives += $line
            }
        }
    }

    $buybackYears = @($Derived | Where-Object { ($null -ne $_.treasuryStockPurchased -and $_.treasuryStockPurchased -gt 0) -or ($null -ne $_.treasuryStockBalance -and $_.treasuryStockBalance -gt 0) })
    if ($buybackYears.Count -gt 0) {
        $buybackYearsStr = (($buybackYears | ForEach-Object { $_.year }) | Sort-Object -Unique) -join ', '
        $line = "최근 재무제표 기준 ${buybackYearsStr}년에 자사주 매입·보유 이력이 확인되어 주주환원 의지가 있는 것으로 해석됩니다."
        $pos += $line; $shareholderCat.positives += $line
    } else {
        $line = "자사주 매입·소각 이력은 확인되지 않았습니다."
        $neu += $line; $shareholderCat.neutrals += $line
    }

    if ($shareholderCat.positives.Count -gt 0 -or $shareholderCat.neutrals.Count -gt 0 -or $shareholderCat.negatives.Count -gt 0) {
        $categoryBreakdown += $shareholderCat
    }

    # 요약
    $cfScore = $CategoryScores['현금흐름 건전성']
    $stScore = $CategoryScores['재무안정성']
    $valScore = $CategoryScores['밸류에이션']
    $summaryParts = @()
    if (($null -ne $cfScore -and $cfScore -ge 80) -and ($null -ne $stScore -and $stScore -ge 80)) {
        $summaryParts += "현금흐름·재무건전성 측면에서 최상위권의 우량 기업입니다."
    } elseif (($null -ne $cfScore -and $cfScore -lt 55) -or ($null -ne $stScore -and $stScore -lt 55)) {
        $summaryParts += "현금창출력 또는 재무안정성에 취약한 부분이 있어 주의가 필요합니다."
    } else {
        $summaryParts += "재무 전반은 무난한 수준입니다."
    }
    # 현재 주가의 저평가/적정/고평가 판단 (EPS·PER·PBR·PSR 기준)
    $perCrit = $Global:CriteriaTable | Where-Object { $_.key -eq 'per' } | Select-Object -First 1
    $pbrCrit = $Global:CriteriaTable | Where-Object { $_.key -eq 'pbr' } | Select-Object -First 1
    $psrCrit = $Global:CriteriaTable | Where-Object { $_.key -eq 'psr' } | Select-Object -First 1
    $perScoreV = if ($null -ne $Valuation.per) { Score-Value $Valuation.per $perCrit.t $perCrit.higher } else { $null }
    $pbrScoreV = if ($null -ne $Valuation.pbr) { Score-Value $Valuation.pbr $pbrCrit.t $pbrCrit.higher } else { $null }
    $psrScoreV = if ($null -ne $Valuation.psr) { Score-Value $Valuation.psr $psrCrit.t $psrCrit.higher } else { $null }
    $valJudgeScores = @($perScoreV, $pbrScoreV, $psrScoreV | Where-Object { $null -ne $_ })
    if ($valJudgeScores.Count -gt 0 -and $null -ne $Valuation.price) {
        $avgValScore = ($valJudgeScores | Measure-Object -Average).Average
        $verdict =
            if ($avgValScore -ge 80) { '저평가' }
            elseif ($avgValScore -ge 60) { '적정 수준' }
            elseif ($avgValScore -ge 40) { '다소 고평가' }
            else { '고평가' }
        $basisParts = @()
        if ($null -ne $Valuation.eps) {
            $epsStr = if ($Market -eq 'KR') { "{0:N0}원" -f $Valuation.eps } else { "`${0:N2}" -f $Valuation.eps }
            $basisParts += "EPS $epsStr"
        }
        if ($null -ne $Valuation.per) { $basisParts += "PER $([math]::Round($Valuation.per,1))배" }
        if ($null -ne $Valuation.pbr) { $basisParts += "PBR $([math]::Round($Valuation.pbr,2))배" }
        if ($null -ne $Valuation.psr) { $basisParts += "PSR $([math]::Round($Valuation.psr,2))배" }
        $basisStr = $basisParts -join '·'
        $summaryParts += "현재 주가는 $basisStr 기준으로 볼 때 '$verdict' 구간으로 판단됩니다."
    }
    if ($null -ne $valScore -and $valScore -lt 40) {
        $summaryParts += "밸류에이션 부담이 있는 만큼, 신규 매수 시점은 가격 메리트를 함께 고려할 필요가 있습니다."
    } elseif ($null -ne $valScore -and $valScore -ge 80) {
        $summaryParts += "밸류에이션 부담이 낮은 편이어서 가격 매력이 있습니다."
    }
    if ($Trend -and $Trend.available) {
        $summaryParts += "재무 추세는 '$($Trend.overall)'입니다."
    }

    return [PSCustomObject]@{
        positives = $pos
        neutrals  = $neu
        negatives = $neg
        byCategory = $categoryBreakdown
        summary   = ($summaryParts -join " ")
    }
}

function Add-PeerNarrative {
    # overview에서 피어 분석 결과를 narrative에 반영 (in-place)
    param($Analysis, $Peer)
    if (-not $Peer -or -not $Peer.available) { return }
    $total = $Peer.peerCount
    $r = $Peer.ranks
    $sector = $Peer.sector

    # byCategory에 동종업계 비교용 의사(疑似) 카테고리 추가 (화면에서 영역별 상세와 함께 보여주기 위함)
    $peerCat = [PSCustomObject]@{ category = '동종업계 비교'; score = $null; weight = $null; positives = @(); neutrals = @(); negatives = @() }

    # 종합 위치
    if ($null -ne $Peer.overallRank) {
        $rankPos = [math]::Round($Peer.overallRank)
        $tier =
            if ($Peer.overallRank -le ($total * 0.34)) { '상위권' }
            elseif ($Peer.overallRank -le ($total * 0.67)) { '중위권' }
            else { '하위권' }
        $line = "동종업계('$sector', 비교대상 ${total}개사) 내에서 4개 핵심지표 평균 순위 약 ${rankPos}위로 $tier 입니다."
        if ($tier -eq '상위권') { $Analysis.narrative.positives += $line; $peerCat.positives += $line }
        elseif ($tier -eq '하위권') { $Analysis.narrative.negatives += $line; $peerCat.negatives += $line }
        else { $Analysis.narrative.summary = $Analysis.narrative.summary + " " + $line; $peerCat.neutrals += $line }
    }

    # 개별 지표에서 1위이거나 꼴찌인 항목 강조 (해당 카테고리에도 함께 반영)
    $labelMap = @{ opMargin='영업이익률'; roe='ROE'; debtRatio='부채비율(낮을수록 우수)'; revGrowth='매출성장률' }
    $catMap   = @{ opMargin='수익성'; roe='수익성'; debtRatio='재무안정성'; revGrowth='성장성' }
    foreach ($k in @('opMargin','roe','debtRatio','revGrowth')) {
        $rank = $r.$k
        if ($null -eq $rank) { continue }
        $catGroup = $Analysis.narrative.byCategory | Where-Object { $_.category -eq $catMap[$k] } | Select-Object -First 1
        if ($rank -eq 1) {
            $line = "$($labelMap[$k]) 지표는 동종업계 ${total}개사 중 1위입니다."
            $Analysis.narrative.positives += $line
            if ($catGroup) { $catGroup.positives += $line }
        } elseif ($rank -eq $total -and $total -ge 3) {
            $line = "$($labelMap[$k]) 지표는 동종업계 ${total}개사 중 최하위입니다."
            $Analysis.narrative.negatives += $line
            if ($catGroup) { $catGroup.negatives += $line }
        }
    }

    if ($peerCat.positives.Count -gt 0 -or $peerCat.neutrals.Count -gt 0 -or $peerCat.negatives.Count -gt 0) {
        $Analysis.narrative.byCategory += $peerCat
    }
}

# ---------- 표시용 포맷 ----------
function Fmt-Amt {
    param($Value, [string]$Market)
    if ($null -eq $Value) { return "N/A" }
    if ($Market -eq 'KR') {
        return ("{0:N0}억원" -f [math]::Round($Value / 100000000))
    } else {
        return ("{0:N0}백만달러" -f [math]::Round($Value / 1000000))
    }
}
function Fmt-Pct {
    param($Value)
    if ($null -eq $Value) { return "N/A" }
    return ("{0:N1}%" -f ($Value * 100))
}
function Fmt-X {
    param($Value)
    if ($null -eq $Value) { return "N/A" }
    return ("{0:N2}배" -f $Value)
}
function Fmt-IndVal {
    param($Value, [string]$Fmt)
    if ($Fmt -eq 'x') { return Fmt-X $Value }
    return Fmt-Pct $Value
}
