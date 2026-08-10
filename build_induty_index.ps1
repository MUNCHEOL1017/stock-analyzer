# 업종코드(induty_code) 인덱스 1회성 구축 스크립트 (RunspacePool 병렬 처리).
# 상장사 전체(corpcode.json)를 순회하며 DART company.json에서 업종코드를 받아 data/induty_index.json에 저장한다.
# 진행 중 중단되어도 재실행 시 이미 처리한 기업은 건너뛰고 이어서 진행한다.
#
# 주의: 최상위 스크립트에서 "$x = @(파이프라인 | ConvertFrom-Json)" 형태로 쓰면 PowerShell 5.1에서
# 배열이 한 번 더 감싸지는 문제가 있어(.Count가 1로 나옴), 파이프라인 결과를 먼저 변수에 담은 뒤
# 그 변수를 @()로 감싸는 방식을 사용한다.

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$DataDir = Join-Path $ScriptDir "data"
. (Join-Path $ScriptDir "config.local.ps1")

$corpCodeFile = Join-Path $DataDir "corpcode.json"
$corpListRaw = Get-Content $corpCodeFile -Raw -Encoding UTF8 | ConvertFrom-Json
$corpList = @($corpListRaw)
Write-Host "대상 상장사 수: $($corpList.Count)"

$outFile = Join-Path $DataDir "induty_index.json"
$results = [System.Collections.Concurrent.ConcurrentBag[object]]::new()
$done = @{}
if (Test-Path $outFile) {
    try {
        $existingRaw = Get-Content $outFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $existing = @($existingRaw)
        foreach ($r in $existing) { $results.Add($r); $done[$r.corp_code] = $true }
    } catch {}
}
Write-Host "이미 처리됨: $($done.Count)건"

$todo = @($corpList | Where-Object { -not $done.ContainsKey($_.corp_code) })
Write-Host "처리 대상: $($todo.Count)건"

$apiKey = $Global:DartApiKey
$maxThreads = 20
$pool = [runspacefactory]::CreateRunspacePool(1, $maxThreads)
$pool.Open()

$scriptBlock = {
    param($corpCode, $corpName, $stockCode, $apiKey)
    try {
        $url = "https://opendart.fss.or.kr/api/company.json?crtfc_key=$apiKey&corp_code=$corpCode"
        $res = Invoke-RestMethod -Uri $url -TimeoutSec 15
        if ($res.status -eq '000' -and $res.induty_code) {
            return [PSCustomObject]@{ corp_code = $corpCode; name = $corpName; stock_code = $stockCode; induty_code = $res.induty_code }
        }
    } catch {}
    return $null
}

$jobs = @()
foreach ($c in $todo) {
    $ps = [powershell]::Create()
    $ps.RunspacePool = $pool
    [void]$ps.AddScript($scriptBlock).AddArgument($c.corp_code).AddArgument($c.corp_name).AddArgument($c.stock_code).AddArgument($apiKey)
    $jobs += [PSCustomObject]@{ Pipe = $ps; Handle = $ps.BeginInvoke() }
}

Write-Host "작업 $($jobs.Count)건 제출 완료. 완료 대기 중..."
$i = 0
foreach ($j in $jobs) {
    $out = $j.Pipe.EndInvoke($j.Handle)
    $j.Pipe.Dispose()
    if ($out) { $results.Add($out) }
    $i++
    if ($i % 100 -eq 0) {
        $resultsArr = @($results)
        $resultsArr | ConvertTo-Json -Depth 4 | Set-Content -Path $outFile -Encoding UTF8
        Write-Host "진행: $i / $($jobs.Count) (누적 $($resultsArr.Count)건)"
    }
}
$pool.Close()
$pool.Dispose()

$finalArr = @($results)
$finalArr | ConvertTo-Json -Depth 4 | Set-Content -Path $outFile -Encoding UTF8
Write-Host "완료: 총 $($finalArr.Count)건 저장 -> $outFile"
