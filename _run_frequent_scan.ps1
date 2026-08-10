# 빈발 CB 발행사 자동 스캔을 메인 서버 프로세스와 완전히 분리된 별도 프로세스로 실행한다.
# 이걸 만든 이유: 이 스캔이 시장 전체를 훑느라 3~4분 걸리는데, server.ps1의 요청 처리 루프가
# 단일 스레드라 이 요청 하나가 큐를 막으면 그동안 대시보드 열기 등 다른 모든 요청이 멈춰버렸다
# (2026-08-10, 실사용 중 "클릭해도 안 열린다"는 문제로 발견됨). 이제 API는 이 스크립트를
# Start-Process로 즉시 띄우고 곧바로 응답하며, 스캔은 여기서 조용히 백그라운드로 돈다.
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$StatusPath = Join-Path (Join-Path $ScriptDir "data") "cb_scheme_scan_status.json"

function Write-ScanStatus {
    param([hashtable]$Obj)
    try { $Obj | ConvertTo-Json -Depth 5 | Set-Content -Path $StatusPath -Encoding UTF8 } catch {}
}

Write-ScanStatus @{ running = $true; startedAt = (Get-Date).ToString('o') }

try {
    . (Join-Path $ScriptDir "config.ps1")
    . (Join-Path $ScriptDir "lib.ps1")
    . (Join-Path $ScriptDir "chart.ps1")
    . (Join-Path $ScriptDir "cb_scheme_dashboard.ps1")

    $result = Update-CbSchemeWatchlistAutoEntries -Force

    Write-ScanStatus @{
        running             = $false
        finishedAt          = (Get-Date).ToString('o')
        totalCbFilingsSeen  = $result.totalCbFilingsSeen
        frequentIssuerCount = $result.frequentIssuerCount
        addedCount          = $result.addedCount
        addedNames          = $result.addedNames
    }
} catch {
    Write-ScanStatus @{ running = $false; finishedAt = (Get-Date).ToString('o'); error = $_.Exception.Message }
}
