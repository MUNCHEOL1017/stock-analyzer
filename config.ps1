# 설정/시크릿 로딩 — 로컬 개발(Windows)과 render.com 배포(Docker/Linux) 양쪽에서 동작해야 한다.
# 우선순위: config.local.ps1(있으면, 로컬 개발용 — git에는 절대 커밋하지 않음) > 환경변수(배포용).
# render.com에서는 config.local.ps1 파일 자체가 저장소에 없으므로 아래 환경변수 경로만 쓰인다.
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$localConfigPath = Join-Path $ScriptDir "config.local.ps1"
if (Test-Path $localConfigPath) {
    . $localConfigPath
}

if (-not $Global:DartApiKey -and $env:DART_API_KEY) { $Global:DartApiKey = $env:DART_API_KEY }
if (-not $Global:SecUserAgent -and $env:SEC_USER_AGENT) { $Global:SecUserAgent = $env:SEC_USER_AGENT }
if (-not $Global:NaverApiKeyId -and $env:NAVER_API_KEY_ID) { $Global:NaverApiKeyId = $env:NAVER_API_KEY_ID }
if (-not $Global:NaverApiKey -and $env:NAVER_API_KEY) { $Global:NaverApiKey = $env:NAVER_API_KEY }

# render.com은 리스닝할 포트를 $env:PORT로 지정해준다(서비스마다 매번 달라짐). 로컬 개발은 기존 3477 유지.
$Global:ServerPort = if ($env:PORT) { [int]$env:PORT } elseif ($Global:ServerPort) { $Global:ServerPort } else { 3477 }

if (-not $Global:DartApiKey) {
    Write-Warning "DART_API_KEY가 설정되지 않았습니다 — config.local.ps1을 만들거나 환경변수 DART_API_KEY를 설정하세요."
}
