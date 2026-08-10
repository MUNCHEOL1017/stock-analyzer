# 스모크 테스트: 이번 세션에서 실제로 겪었던 버그들이 재발하지 않는지 확인.
# 회귀 테스트가 하나도 없어서 매번 여러 종목을 수동으로 curl로 찔러보며 발견했던 문제들을
# 스크립트 하나로 묶었다. 서버가 이미 http://localhost:3477 에 떠 있어야 한다.
# 사용법: powershell -File .\smoke_test.ps1

param([string]$BaseUrl = "http://localhost:3477")

$script:pass = 0
$script:fail = 0

function Test-Case {
    param([string]$Name, [scriptblock]$Check)
    try {
        $ok = & $Check
        if ($ok) {
            Write-Host "  [PASS] $Name" -ForegroundColor Green
            $script:pass++
        } else {
            Write-Host "  [FAIL] $Name" -ForegroundColor Red
            $script:fail++
        }
    } catch {
        Write-Host "  [FAIL] $Name (예외: $($_.Exception.Message))" -ForegroundColor Red
        $script:fail++
    }
}

function Get-Overview {
    param([string]$CorpCode)
    Invoke-RestMethod -Uri "$BaseUrl/api/kr/overview?corp_code=$CorpCode" -TimeoutSec 120
}

Write-Host "===== 스모크 테스트 시작 ($BaseUrl) =====" -ForegroundColor Cyan

Write-Host "`n[삼성전자 00126380] 일반 대형주 - 지표 17개 전부 정상이어야 함"
$d = Get-Overview -CorpCode '00126380'
Test-Case "응답 ok=true" { $d.ok -eq $true }
Test-Case "지표 17개 중 사유 없는 null 없음" {
    $bad = @($d.analysis.indicators | Where-Object { $null -eq $_.value -and -not $_.note })
    $bad.Count -eq 0
}
Test-Case "밸류에이션 업종평균 PER 필드 존재(양수거나 null)" {
    $null -eq $d.analysis.valuation.sameIndustryPer -or $d.analysis.valuation.sameIndustryPer -gt 0
}

Write-Host "`n[카카오뱅크 01133217] 은행 - 순현금은 계산되고, 유동비율은 사유와 함께 N/A여야 함"
$d = Get-Overview -CorpCode '01133217'
Test-Case "순현금(netCash)이 null이 아님" { $null -ne $d.analysis.derived[0].netCash }
Test-Case "유동비율 지표에 사유(note)가 있음" {
    $ind = $d.analysis.indicators | Where-Object { $_.key -eq 'currentRatio' }
    $null -ne $ind.note -and $ind.note -ne ''
}

Write-Host "`n[NH투자증권 00120182] 증권사 - 매출액 없음이 정상, 사유가 있어야 함"
$d = Get-Overview -CorpCode '00120182'
Test-Case "revCagr 지표에 '매출액 데이터 없음' 계열 사유가 있음" {
    $ind = $d.analysis.indicators | Where-Object { $_.key -eq 'revCagr' }
    $ind.note -like '*매출액*'
}
Test-Case "순현금은 정상 계산됨(현금 계정명 이슈와 무관)" { $null -ne $d.analysis.derived[0].netCash }

Write-Host "`n[LG에너지솔루션 01515323] 적자 성장주 - 업종평균 PER 음수 표시 버그 재발 방지"
$d = Get-Overview -CorpCode '01515323'
Test-Case "EPS 음수일 때 PER은 null(프론트에서 '적자' 표시)" {
    $null -eq $d.analysis.valuation.eps -or $d.analysis.valuation.eps -le 0 -eq ($null -eq $d.analysis.valuation.per)
}

Write-Host "`n[우리기술 00231044] 소형주 - 자체 데이터는 완전해야 함(피어 쪽 N/A는 별개)"
$d = Get-Overview -CorpCode '00231044'
Test-Case "응답 ok=true" { $d.ok -eq $true }
Test-Case "자체 재무데이터(연도별) null 없음" {
    $fields = @('revenue','ocf','assets','liabilities','equity','debtRatio','operatingIncome','netIncome','roa')
    $bad = @()
    foreach ($y in $d.analysis.derived) {
        foreach ($f in $fields) { if ($null -eq $y.$f) { $bad += "$($y.year):$f" } }
    }
    $bad.Count -eq 0
}

Write-Host "`n===== 결과: $script:pass 통과 / $script:fail 실패 =====" -ForegroundColor $(if ($script:fail -eq 0) { 'Green' } else { 'Red' })
if ($script:fail -gt 0) { exit 1 }
exit 0
