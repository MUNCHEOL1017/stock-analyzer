# 주식분석기 로컬 웹서버
# 실행: 이 파일을 마우스 우클릭 -> PowerShell로 실행 (또는 powershell -File server.ps1)

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$LogPath = Join-Path $ScriptDir "server_startup.log"
$LockPath = Join-Path $ScriptDir "server.lock"

# render.com(Docker/Linux) 배포 대응(2026-08-10): Windows PS5.1은 powershell.exe + -ExecutionPolicy +
# -WindowStyle Hidden을 쓰지만, PowerShell Core(pwsh)는 실행 파일명이 다르고 -ExecutionPolicy/
# -WindowStyle 파라미터 자체가 없다(Linux엔 창 개념이 없음). 백그라운드 스캔 프로세스를 띄우는
# server.ps1 안의 Start-Process 호출이 이 값들을 참조해 플랫폼에 맞게 분기한다.
$script:IsCorePwsh = $PSVersionTable.PSVersion.Major -ge 6
$script:PwshExeName = if ($script:IsCorePwsh) { 'pwsh' } else { 'powershell.exe' }

function Write-StartupLog {
    # 부팅 직후 등 재현하기 어려운 시점의 시작 실패를 나중에 진단할 수 있도록 항상 로그를 남긴다.
    param([string]$Message)
    try { Add-Content -Path $LogPath -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message" -Encoding UTF8 } catch {}
}

Write-StartupLog "===== 서버 시작 시도 (PID $PID) ====="

try {
    . (Join-Path $ScriptDir "config.ps1")
    . (Join-Path $ScriptDir "lib.ps1")
    . (Join-Path $ScriptDir "analysis.ps1")
    . (Join-Path $ScriptDir "peers.ps1")
    . (Join-Path $ScriptDir "company_info.ps1")
    . (Join-Path $ScriptDir "report.ps1")
    . (Join-Path $ScriptDir "chart.ps1")
    . (Join-Path $ScriptDir "cb_monitor.ps1")
    . (Join-Path $ScriptDir "cb_scheme_dashboard.ps1")
    Write-StartupLog "모듈 로드 완료"
} catch {
    Write-StartupLog "모듈 로드 실패: $($_.Exception.Message)"
    Write-Host "서버 모듈을 불러오는 중 오류가 발생했습니다:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Write-Host "이 창을 닫지 말고 위 오류 메시지를 확인해주세요." -ForegroundColor Yellow
    exit 1
}

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$mimeTypes = @{
    '.html' = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.json' = 'application/json; charset=utf-8'
    '.ico'  = 'image/x-icon'
}

function Parse-QueryString {
    # .NET Framework의 HttpListenerRequest.QueryString은 시스템 기본 코드페이지로 디코딩되어
    # 한글 등 비ASCII 쿼리값이 깨지므로, URL 쿼리를 직접 UTF-8 기준으로 파싱한다.
    param([string]$Query)
    $result = @{}
    if ([string]::IsNullOrEmpty($Query)) { return $result }
    $q = $Query.TrimStart('?')
    foreach ($pair in $q -split '&') {
        if ($pair -eq '') { continue }
        $kv = $pair -split '=', 2
        $key = [System.Uri]::UnescapeDataString(($kv[0] -replace '\+', ' '))
        $val = if ($kv.Count -gt 1) { [System.Uri]::UnescapeDataString(($kv[1] -replace '\+', ' ')) } else { '' }
        $result[$key] = $val
    }
    return $result
}

function Send-Json {
    param($Context, $Object, [int]$StatusCode = 200)
    $json = $Object | ConvertTo-Json -Depth 10 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $isHead = $Context.Request.HttpMethod -eq 'HEAD'
    $Context.Response.StatusCode = $StatusCode
    $Context.Response.ContentType = 'application/json; charset=utf-8'
    $Context.Response.ContentLength64 = $bytes.Length
    if (-not $isHead) { $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
    $Context.Response.OutputStream.Close()
}

function Send-File {
    param($Context, [string]$FilePath)
    $ext = [System.IO.Path]::GetExtension($FilePath)
    $mime = if ($mimeTypes[$ext]) { $mimeTypes[$ext] } else { 'application/octet-stream' }
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    $isHead = $Context.Request.HttpMethod -eq 'HEAD'
    $Context.Response.StatusCode = 200
    $Context.Response.ContentType = $mime
    # app.js/style.css를 자주 수정하는데 브라우저가 이전 버전을 캐시해서 변경 사항이 반영 안 된 것처럼 보이는
    # 문제가 반복됐다. 정적 파일은 항상 최신본을 받도록 캐시를 금지한다.
    $Context.Response.Headers.Add("Cache-Control", "no-store, no-cache, must-revalidate")
    $Context.Response.ContentLength64 = $bytes.Length
    if (-not $isHead) { $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
    $Context.Response.OutputStream.Close()
}

function Send-IndexHtml {
    # Cache-Control: no-store 헤더를 이미 보내고 있지만(Send-File), 브라우저/프록시가 이를
    # 무시하고 app.js·style.css를 오래된 버전으로 캐시해 변경사항이 반영 안 되는 문제가 실제로
    # 발생했다(2026-08-10). 파일 수정시각 기반 버전 쿼리스트링을 붙이면 파일이 바뀔 때마다 URL
    # 자체가 달라져서, 캐시 헤더를 무시하는 상황에서도 항상 최신 파일을 받게 된다(수동 버전 관리 불필요).
    param($Context, [string]$FilePath)
    $html = Get-Content -Path $FilePath -Raw -Encoding UTF8
    $jsVer = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $ScriptDir "app.js")).Ticks
    $cssVer = [System.IO.File]::GetLastWriteTimeUtc((Join-Path $ScriptDir "style.css")).Ticks
    $html = $html -replace '(src="app\.js)(")', "`$1?v=$jsVer`$2"
    $html = $html -replace '(href="style\.css)(")', "`$1?v=$cssVer`$2"
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
    $isHead = $Context.Request.HttpMethod -eq 'HEAD'
    $Context.Response.StatusCode = 200
    $Context.Response.ContentType = 'text/html; charset=utf-8'
    $Context.Response.Headers.Add("Cache-Control", "no-store, no-cache, must-revalidate")
    $Context.Response.ContentLength64 = $bytes.Length
    if (-not $isHead) { $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length) }
    $Context.Response.OutputStream.Close()
}

function Send-Download {
    param($Context, [byte[]]$Bytes, [string]$FileName, [string]$Mime)
    $encoded = [System.Uri]::EscapeDataString($FileName)
    $Context.Response.StatusCode = 200
    $Context.Response.ContentType = $Mime
    $Context.Response.AddHeader("Content-Disposition", "attachment; filename*=UTF-8''$encoded")
    $Context.Response.ContentLength64 = $Bytes.Length
    $Context.Response.OutputStream.Write($Bytes, 0, $Bytes.Length)
    $Context.Response.OutputStream.Close()
}

# 이전 실행이 비정상 종료(창을 그냥 닫거나 강제 종료)되어 포트를 계속 점유하는 문제가
# "포트가 OS에 의해 예약됨" 오류로 반복 발생했다. 시작 전에 이전 실행이 남긴 잠금 파일(PID 기록)을 확인해
# 그 프로세스가 아직 살아있으면 종료한다. WMI(Get-CimInstance/Win32_Process)로 전체 프로세스를 스캔하는
# 방식은 최초 연결 오버헤드가 커서(실측 6초 이상) PC 부팅 직후처럼 시스템이 바쁠 때 지연이 누적될 수 있어,
# 훨씬 가벼운 Get-Process + 잠금 파일 방식으로 교체함.
try {
    if (Test-Path $LockPath) {
        $oldPidText = (Get-Content $LockPath -Raw -ErrorAction SilentlyContinue)
        if ($oldPidText -match '^\s*(\d+)\s*$') {
            $oldPidNum = [int]$Matches[1]
            $oldProc = Get-Process -Id $oldPidNum -ErrorAction SilentlyContinue
            if ($oldProc -and $oldProc.Id -ne $PID -and $oldProc.ProcessName -like 'powershell*') {
                Write-Host "이전 서버 프로세스(PID $oldPidNum)가 남아있어 자동으로 종료합니다..." -ForegroundColor Yellow
                Write-StartupLog "이전 프로세스 종료: PID $oldPidNum"
                Stop-Process -Id $oldPidNum -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 2
            }
        }
    }
    Set-Content -Path $LockPath -Value $PID -Encoding ASCII
} catch {
    Write-StartupLog "잠금 파일 처리 실패(무시하고 계속 진행): $($_.Exception.Message)"
}

$listener = New-Object System.Net.HttpListener
# "localhost"로 바인딩하면 HttpListener(정확히는 커널의 http.sys)가 요청의 Host 헤더를 "localhost"와
# 엄격히 비교해서, Cloudflare Tunnel처럼 외부 도메인(Host 헤더가 다름)을 통해 들어오는 요청은
# "400 Bad Request - Invalid Hostname"으로 거부한다(2026-08-09, 공개 배포 시도 중 발견).
# "+"(와일드카드)로 바인딩하면 어떤 Host 헤더든 받아들인다. 이건 관리자 권한으로 1회
# `netsh http add urlacl url=http://+:포트/ user=<사용자명>`을 해둬야 하는데, 이미 해뒀음(2026-08-09).
# 참고: 이 urlacl을 등록하고 나면 오히려 "localhost" 단독 바인딩은 암묵적으로 허용되던 권한이 사라져서
# "Access is denied"로 실패하게 된다(둘 다 시도해보고 확인함) — 그러니 "+"로 계속 가는 게 맞다.
$prefix = "http://+:$Global:ServerPort/"
$listener.Prefixes.Add($prefix)

# PC 부팅 직후에는 네트워크 스택이 아직 완전히 초기화되지 않았을 수 있어, 실패 시 간격을 늘려가며 여러 번 재시도한다.
$started = $false
$lastErrorMsg = $null
for ($attempt = 1; $attempt -le 4; $attempt++) {
    try {
        $listener.Start()
        $started = $true
        break
    } catch {
        $lastErrorMsg = $_.Exception.Message
        Write-StartupLog "리스너 시작 실패(시도 $attempt/4): $lastErrorMsg"
        if ($attempt -lt 4) {
            $waitSec = 2 * $attempt
            Write-Host "포트 $($Global:ServerPort)을 바로 사용할 수 없어 ${waitSec}초 후 다시 시도합니다... (시도 $attempt/4)" -ForegroundColor Yellow
            Start-Sleep -Seconds $waitSec
        }
    }
}
if (-not $started) {
    Write-StartupLog "서버 시작 최종 실패: $lastErrorMsg"
    Write-Error "서버를 시작하지 못했습니다. 포트 $($Global:ServerPort)이 다른 프로그램에서 사용 중이거나 접근이 차단되었습니다: $lastErrorMsg"
    exit 1
}
Write-StartupLog "리스너 시작 성공: $prefix"
Write-Host "주식분석기 서버 실행 중: $prefix" -ForegroundColor Green
Write-Host "브라우저에서 위 주소로 접속하세요. 종료하려면 이 창에서 Ctrl+C 를 누르세요." -ForegroundColor Yellow

try {
while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    try {
        $req = $ctx.Request
        $path = $req.Url.AbsolutePath
        $qs = Parse-QueryString $req.Url.Query
        # API 요청 처리 도중 프로세스가 죽으면(크래시 등) 정상 종료 로그 없이 사라지는데, 그 경우
        # 어떤 요청을 처리하던 중이었는지 알 수 없어 진단이 막혔었다. API 경로는 항상 시작 시점을 남긴다.
        if ($path -like '/api/*') { Write-StartupLog "요청: $path$($req.Url.Query)" }

        if ($path -eq '/api/search') {
            $q = $qs['q']
            if (-not $q) { Send-Json $ctx @{ ok = $false; error = "검색어가 필요합니다." } 400; continue }
            $result = Search-Stocks -Query $q
            Send-Json $ctx @{ ok = $true; kr = $result.kr; us = $result.us; usUnavailable = $result.usUnavailable }
        }
        elseif ($path -eq '/api/kr/overview') {
            $corpCode = $qs['corp_code']
            if (-not $corpCode) { Send-Json $ctx @{ ok = $false; error = "corp_code가 필요합니다." } 400; continue }
            $overview = Get-KrOverview -CorpCode $corpCode
            Send-Json $ctx $overview
        }
        elseif ($path -eq '/api/us/overview') {
            $symbol = $qs['symbol']
            if (-not $symbol) { Send-Json $ctx @{ ok = $false; error = "symbol이 필요합니다." } 400; continue }
            $overview = Get-UsOverview -Symbol $symbol
            Send-Json $ctx $overview
        }
        elseif ($path -eq '/api/screen') {
            # 스크리너: ?minRoe=10&maxPer=15&maxDebtRatio=100&minOpMargin=5 (전부 선택적, %/배는 실수값 그대로 예: 10 = 10%)
            function _pd($v) { if ([string]::IsNullOrWhiteSpace($v)) { return $null } else { return [double]$v / 100.0 } }
            $minRoe = _pd $qs['minRoe']
            $maxPer = if ([string]::IsNullOrWhiteSpace($qs['maxPer'])) { $null } else { [double]$qs['maxPer'] }
            $maxDebtRatio = _pd $qs['maxDebtRatio']
            $minOpMargin = _pd $qs['minOpMargin']
            $screen = Search-Screener -MinRoe $minRoe -MaxPer $maxPer -MaxDebtRatio $maxDebtRatio -MinOpMargin $minOpMargin
            Send-Json $ctx (@{ ok = $true } + $screen)
        }
        elseif ($path -eq '/api/cb-monitor') {
            # 이번 달 CB(전환사채) 발행 현황: ?refresh=1 이면 캐시 무시하고 새로 수집(수십 건 문서 다운로드로 다소 오래 걸림)
            $force = $qs['refresh'] -eq '1'
            $report = if ($force) { Get-CbMonitorReport -Force } else { Get-CbMonitorReport }
            Send-Json $ctx @{ ok = $true; month = $report.month; generatedAt = $report.generatedAt; count = $report.count; items = $report.items }
        }
        elseif ($path -eq '/api/cb-scheme-watchlist/add') {
            # 관심종목 수동 추가: ?name=X&corpCode=Y&stockCode=Z
            $addResult = Add-CbSchemeWatchlistEntry -Name $qs['name'] -CorpCode $qs['corpCode'] -StockCode $qs['stockCode'] -Source 'manual'
            Send-Json $ctx $addResult
        }
        elseif ($path -eq '/api/cb-scheme-watchlist/remove') {
            # 관심종목 삭제: ?corpCode=Y
            if (-not $qs['corpCode']) { Send-Json $ctx @{ ok = $false; error = "corpCode가 필요합니다." } 400; continue }
            $removeResult = Remove-CbSchemeWatchlistEntry -CorpCode $qs['corpCode']
            Send-Json $ctx $removeResult
        }
        elseif ($path -eq '/api/cb-scheme-watchlist/scan-frequent') {
            # 최근 180일간 CB를 3회 이상 발행한 기업을 찾아 관심종목에 자동 편입 — 시장 전체를 훑느라
            # 3~4분 걸리는데, 이 서버가 단일 스레드라 여기서 직접 돌리면 그동안 다른 모든 요청(대시보드
            # 열기 포함)이 큐에 막혀버렸다(2026-08-10, 실사용 중 "클릭해도 안 열린다"로 발견됨).
            # 그래서 별도 프로세스(_run_frequent_scan.ps1)로 떼어내 던져놓고 이 요청은 바로 응답한다.
            $scanLockPath = Join-Path $DataDir "cb_scheme_scan.lock"
            $alreadyRunning = $false
            if (Test-Path $scanLockPath) {
                try {
                    $lockPid = [int](Get-Content $scanLockPath -Raw)
                    if (Get-Process -Id $lockPid -ErrorAction SilentlyContinue) { $alreadyRunning = $true }
                } catch {}
            }
            if (-not $alreadyRunning) {
                $scanScript = Join-Path $ScriptDir "_run_frequent_scan.ps1"
                $scanArgs = if ($script:IsCorePwsh) { @("-NoProfile", "-File", "`"$scanScript`"") } else { @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$scanScript`"") }
                $p = if ($script:IsCorePwsh) {
                    Start-Process -FilePath $script:PwshExeName -ArgumentList $scanArgs -PassThru
                } else {
                    Start-Process -FilePath $script:PwshExeName -ArgumentList $scanArgs -WindowStyle Hidden -PassThru
                }
                Set-Content -Path $scanLockPath -Value $p.Id -Encoding ASCII
            }
            Send-Json $ctx @{ ok = $true; started = (-not $alreadyRunning); alreadyRunning = $alreadyRunning; message = if ($alreadyRunning) { "이미 스캔이 진행 중입니다. 잠시 후 상태를 확인해주세요." } else { "백그라운드에서 스캔을 시작했습니다(3~4분 소요). /api/cb-scheme-watchlist/scan-status 로 진행 상황을 확인하세요." } }
        }
        elseif ($path -eq '/api/cb-scheme-watchlist/scan-status') {
            # 백그라운드 스캔의 현재 상태(진행중/완료+결과)를 조회
            $statusPath = Join-Path $DataDir "cb_scheme_scan_status.json"
            if (-not (Test-Path $statusPath)) { Send-Json $ctx @{ ok = $true; status = 'never_run' }; continue }
            try {
                $statusJson = Get-Content $statusPath -Raw -Encoding UTF8
                $status = $statusJson | ConvertFrom-Json
                Send-Json $ctx @{ ok = $true; status = if ($status.running) { 'running' } else { 'done' }; detail = $status }
            } catch {
                Send-Json $ctx @{ ok = $true; status = 'unknown' }
            }
        }
        elseif ($path -eq '/api/cb-scheme-dashboard') {
            # 관심종목 CB 작전주 메커니즘 대시보드: ?refresh=1 이면 캐시 무시하고 새로 수집(42종목 전수 조회로 다소 오래 걸림)
            $force = $qs['refresh'] -eq '1'
            $dash = if ($force) { Get-CbSchemeDashboard -Force } else { Get-CbSchemeDashboard }
            Send-Json $ctx @{ ok = $true; generatedAt = $dash.generatedAt; count = $dash.count; items = $dash.items }
        }
        elseif ($path -eq '/api/cb-scheme-chart') {
            # CB 작전주 대시보드에서 종목 클릭 시 보여줄 시세+거래량 시계열(600거래일)
            $stockCode = $qs['stockCode']
            if (-not $stockCode) { Send-Json $ctx @{ ok = $false; error = "stockCode가 필요합니다." } 400; continue }
            $chartData = Get-CbSchemeChartSeries -StockCode $stockCode
            if (-not $chartData) { Send-Json $ctx @{ ok = $false; error = "시세 데이터를 가져오지 못했습니다." } 400; continue }
            Send-Json $ctx @{ ok = $true; series = $chartData.series }
        }
        elseif ($path -eq '/api/chart') {
            # 주가 차트 + 패턴: ?market=KR&key=005930 (KR은 종목코드, US는 티커)
            $market = $qs['market']; $key = $qs['key']
            if (-not $market -or -not $key) { Send-Json $ctx @{ ok = $false; error = "market/key가 필요합니다." } 400; continue }
            $chart = Build-ChartData -Market $market -Key $key
            Send-Json $ctx $chart
        }
        elseif ($path -eq '/api/report') {
            # 보고서 다운로드: ?market=KR&key=00126380&format=docx|xlsx
            $market = $qs['market']; $key = $qs['key']; $fmt = $qs['format']
            if (-not $market -or -not $key) { Send-Json $ctx @{ ok = $false; error = "market/key가 필요합니다." } 400; continue }
            if (-not $fmt) { $fmt = 'docx' }
            $overview = if ($market -eq 'KR') { Get-KrOverview -CorpCode $key } else { Get-UsOverview -Symbol $key }
            if (-not $overview.ok) { Send-Json $ctx $overview 400; continue }
            $safeName = ($overview.name -replace '[\\/:*?"<>|]', '_')
            if ($fmt -eq 'xlsx') {
                $bytes = New-ReportXlsx -Overview $overview
                Send-Download $ctx $bytes "$($safeName)_투자가치분석.xlsx" "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            } else {
                $bytes = New-ReportDocx -Overview $overview
                Send-Download $ctx $bytes "$($safeName)_투자가치분석_보고서.docx" "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            }
        }
        else {
            $rel = if ($path -eq '/' -or $path -eq '') { '/index.html' } else { $path }
            $filePath = Join-Path $ScriptDir ($rel.TrimStart('/'))
            $fullScriptDir = (Resolve-Path $ScriptDir).Path
            $resolvedFile = [System.IO.Path]::GetFullPath($filePath)
            if ($resolvedFile.StartsWith($fullScriptDir) -and (Test-Path $resolvedFile -PathType Leaf)) {
                if ($rel -eq '/index.html') {
                    Send-IndexHtml $ctx $resolvedFile
                } else {
                    Send-File $ctx $resolvedFile
                }
            } else {
                $ctx.Response.StatusCode = 404
                $ctx.Response.OutputStream.Close()
            }
        }
    } catch {
        Write-Warning "요청 처리 중 오류: $($_.Exception.Message)"
        Write-StartupLog "요청 처리 오류($path): $($_.Exception.Message)"
        try { Send-Json $ctx @{ ok = $false; error = "서버 오류: $($_.Exception.Message)" } 500 } catch {}
    }
}
} finally {
    # Ctrl+C 등으로 스크립트가 종료될 때 리스너를 확실히 해제해 다음 실행 시 포트 충돌이 남지 않게 한다.
    if ($listener.IsListening) { $listener.Stop() }
    $listener.Close()
    Remove-Item $LockPath -ErrorAction SilentlyContinue
    Write-StartupLog "서버 종료(포트 반환됨)"
    Write-Host "서버를 종료했습니다. 포트가 정상적으로 반환되었습니다." -ForegroundColor Yellow
}
