# 종합 주식 분석기

종목명·티커를 입력하면 **현금흐름·재무건전성·수익성·성장성·밸류에이션**을 점수화해
투자가치 등급(A~F)과 종합의견을 정리하고, **Word/Excel 보고서**로 다운로드할 수 있는 로컬 웹앱입니다.

## 실행 방법
1. `실행하기.bat` 을 더블클릭합니다. (PowerShell 서버가 뜨고 브라우저가 자동으로 열립니다)
2. 브라우저에서 `http://localhost:3459` 접속
3. 종료: 검은 PowerShell 창에서 `Ctrl + C`

수동 실행: `powershell -ExecutionPolicy Bypass -File server.ps1`

## 데이터 출처
- **한국 종목**: 금융감독원 OpenDART (재무제표·공시), 네이버 금융 (현재가)
- **미국 종목**: SEC EDGAR XBRL (재무제표·공시), stooq (현재가)
- API 키는 `config.local.ps1` 에 저장 — 외부 공유 금지

> ⚠️ SEC EDGAR는 과도한 연속 요청 시 약 10분간 접속을 제한합니다(공정접근정책).
> 미국 종목이 "티커를 찾을 수 없습니다"로 나오면 잠시 후 다시 시도하세요.
> 한 번 성공하면 티커 목록이 30일간 캐시됩니다.

## 평가 방법론
5개 영역·16개 지표를 100점 만점으로 점수화 후 가중평균합니다.

| 영역 | 가중치 | 지표 |
|---|---|---|
| 현금흐름 건전성 | 30% | OCF/순이익, FCF마진, CAPEX/OCF, OCF/부채, FCF배당커버리지 |
| 재무안정성 | 25% | 부채비율, 유동비율, 자기자본비율, 이자보상배율 |
| 수익성 | 20% | 영업이익률, ROE, ROA |
| 성장성 | 15% | 매출·OCF 2개년 CAGR |
| 밸류에이션 | 10% | PER, PBR |

등급: A(85+) / B(70~85) / C(55~70) / D(40~55) / F(<40)

## 파일 구성
- `server.ps1` — HTTP 서버 + API 라우팅
- `lib.ps1` — DART/SEC 데이터 수집, 주가 조회, 검색
- `analysis.ps1` — 16개 지표 계산 + 가중치 점수/등급 엔진
- `report.ps1` — docx/xlsx 보고서 생성
- `index.html` / `style.css` / `app.js` — 프론트엔드
- `config.local.ps1` — API 키(개인 정보)
- `data/` — 기업코드·티커 캐시

## render.com 배포
Docker(PowerShell Core)로 컨테이너화되어 있어 Windows 로컬 실행과 동일한 코드로 배포할 수 있습니다.

1. 이 저장소를 본인 GitHub 계정에 push합니다.
2. [render.com](https://render.com) 가입 후 대시보드에서 **New → Blueprint**를 선택하고 이 저장소를 연결하면
   `render.yaml`을 읽어 자동으로 서비스가 구성됩니다(Docker, free 플랜).
3. 서비스 생성 화면(또는 생성 후 Environment 탭)에서 아래 환경변수를 입력합니다 — `config.local.ps1`과
   동일한 값이며, 절대 코드에 커밋하지 마세요:
   - `DART_API_KEY`
   - `SEC_USER_AGENT` (예: `StockAnalyzerApp contact@example.com`)
   - `NAVER_API_KEY_ID`
   - `NAVER_API_KEY`
4. Deploy가 끝나면 Render가 준 `https://<서비스명>.onrender.com` 주소로 접속합니다.

**알아둘 점(무료 플랜 기준)**
- 디스크가 휘발성이라 재배포/재시작 시 `data/cache`뿐 아니라 관심종목 목록(`data/cb_scheme_watchlist.json`)에
  런타임 중 추가한 변경도 초기화되고, 저장소에 커밋된 초기 시드 상태로 돌아갑니다. 계속 유지하려면 Render의
  유료 플랜(Persistent Disk)이 필요합니다.
- 무료 플랜은 일정 시간 요청이 없으면 슬립 상태가 되어, 슬립 후 첫 요청은 응답이 느릴 수 있습니다.
- 로컬 개발은 지금처럼 `config.local.ps1`을 그대로 쓰면 됩니다(둘 다 있으면 `config.ps1`이 로컬 파일을 우선함).

## 면책
본 도구의 분석은 공개 데이터 기반 자동 생성 참고 자료이며 투자 조언이 아닙니다.
투자 판단과 그 결과에 대한 책임은 투자자 본인에게 있습니다.
