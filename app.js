const searchInput = document.getElementById('searchInput');
const searchBtn = document.getElementById('searchBtn');
const searchResults = document.getElementById('searchResults');
const statusEl = document.getElementById('status');
const reportEl = document.getElementById('report');
const featuredNewsCard = document.getElementById('featuredNewsCard');

searchBtn.addEventListener('click', doSearch);
searchInput.addEventListener('keydown', (e) => { if (e.key === 'Enter') doSearch(); });

// ---------- 스크리너 ----------
document.getElementById('screenerToggle').addEventListener('click', () => {
  document.getElementById('screenerBody').classList.toggle('hidden');
});
document.getElementById('screenerRunBtn').addEventListener('click', runScreener);

async function runScreener() {
  const box = document.getElementById('screenerResults');
  box.innerHTML = '<div class="empty-note">찾는 중...</div>';
  const params = new URLSearchParams();
  const minRoe = document.getElementById('scMinRoe').value;
  const maxPer = document.getElementById('scMaxPer').value;
  const maxDebt = document.getElementById('scMaxDebt').value;
  const minOpMargin = document.getElementById('scMinOpMargin').value;
  if (minRoe !== '') params.set('minRoe', minRoe);
  if (maxPer !== '') params.set('maxPer', maxPer);
  if (maxDebt !== '') params.set('maxDebtRatio', maxDebt);
  if (minOpMargin !== '') params.set('minOpMargin', minOpMargin);
  try {
    const res = await fetch(`/api/screen?${params.toString()}`);
    const data = await res.json();
    if (!data.ok) { box.innerHTML = '<div class="empty-note">조회에 실패했습니다.</div>'; return; }
    if (data.matched === 0) {
      box.innerHTML = `<div class="empty-note">조건에 맞는 종목이 없습니다 (누적된 후보 ${data.totalCandidates}개 중 0개 일치). 여러 종목을 분석/비교해볼수록 후보 풀이 늘어납니다.</div>`;
      return;
    }
    let html = `<p class="empty-note">누적 후보 ${data.totalCandidates}개 중 ${data.matched}개 일치 (ROE 높은 순, 상위 ${data.results.length}개 표시)</p>`;
    html += '<div class="table-scroll"><table class="peer-table"><thead><tr><th>기업</th><th>ROE</th><th>PER</th><th>영업이익률</th><th>부채비율</th><th>매출성장</th></tr></thead><tbody>';
    data.results.forEach(r => {
      html += `<tr class="screener-row" data-corp="${escapeHtml(r.corpCode)}"><td>${escapeHtml(r.name)}</td><td>${fmtPctRatio(r.roe)}</td><td>${fmtX(r.per)}</td><td>${fmtPctRatio(r.opMargin)}</td><td>${fmtPctRatio(r.debtRatio)}</td><td>${fmtPctRatio(r.revGrowth)}</td></tr>`;
    });
    html += '</tbody></table></div>';
    box.innerHTML = html;
    box.querySelectorAll('.screener-row').forEach(row => {
      row.addEventListener('click', () => {
        searchResults.classList.add('hidden');
        loadOverview('KR', row.getAttribute('data-corp'));
        window.scrollTo({ top: 0, behavior: 'smooth' });
      });
    });
  } catch (e) {
    box.innerHTML = '<div class="empty-note">조회 중 오류가 발생했습니다.</div>';
  }
}

// ---------- 이번 달 CB(전환사채) 발행 현황 모니터 ----------
let cbMonitorLoaded = false;
document.getElementById('cbMonitorToggle').addEventListener('click', () => {
  document.getElementById('cbMonitorBody').classList.toggle('hidden');
  if (!cbMonitorLoaded) { cbMonitorLoaded = true; loadCbMonitor(false); }
});
document.getElementById('cbMonitorRefresh').addEventListener('click', () => loadCbMonitor(true));

const CB_CLASS_LABEL = { green: '🟢 성장/전략', red: '🔴 채무상환/방어', yellow: '🟡 판단보류', unknown: '⚪ 미확인' };
const CB_USE_LABEL = { '시설자금': '시설투자', '영업양수': '영업양수', '운영자금': '운영자금', '채무상환': '채무상환', '타법인증권취득': '지분취득', '기타': '기타' };

// PowerShell ConvertTo-Json은 원소가 1개인 배열을 배열이 아닌 단일 객체로 직렬화한다 — 방어적으로 항상 배열화.
function asArray(v) {
  if (Array.isArray(v)) return v;
  if (v === null || v === undefined) return [];
  return [v];
}

async function loadCbMonitor(force) {
  const box = document.getElementById('cbMonitorList');
  const badge = document.getElementById('cbMonitorBadge');
  box.innerHTML = '<div class="empty-note">이번 달 CB 발행 공시를 수집·분석하는 중입니다... (문서 수에 따라 수십 초 이상 걸릴 수 있습니다)</div>';
  try {
    const res = await fetch(`/api/cb-monitor${force ? '?refresh=1' : ''}`);
    const data = await res.json();
    if (!data.ok) { box.innerHTML = '<div class="empty-note">조회에 실패했습니다.</div>'; return; }
    badge.textContent = `${data.count}건`;
    badge.classList.remove('hidden');
    if (data.count === 0) { box.innerHTML = '<div class="empty-note">이번 달 전환사채 발행 공시가 아직 없습니다.</div>'; return; }
    const items = asArray(data.items);
    const majorSh = items.filter(it => it.majorShareholderParticipated);
    const highlightHtml = majorSh.length
      ? `<div class="cb-major-sh-box">
           <div class="cb-major-sh-title">👑 최대주주가 직접 참여한 CB (${majorSh.length}건)</div>
           <div class="cb-major-sh-chips">${majorSh.map(it => `<span class="cb-major-sh-chip" data-corp="${escapeHtml(it.corpCode || '')}">${escapeHtml(it.name)}</span>`).join('')}</div>
         </div>`
      : '';
    box.innerHTML = highlightHtml + items.map(renderCbItem).join('');
    box.querySelectorAll('.cb-major-sh-chip').forEach(chip => {
      chip.addEventListener('click', () => {
        const target = box.querySelector(`.cb-item[data-corp="${chip.getAttribute('data-corp')}"]`);
        if (target) { target.scrollIntoView({ behavior: 'smooth', block: 'center' }); target.classList.add('cb-flash'); setTimeout(() => target.classList.remove('cb-flash'), 1200); }
      });
    });
    box.querySelectorAll('.cb-item').forEach(el => {
      el.addEventListener('click', () => {
        const detail = el.nextElementSibling;
        if (detail && detail.classList.contains('cb-detail')) detail.classList.toggle('hidden');
      });
    });
  } catch (e) {
    box.innerHTML = '<div class="empty-note">조회 중 오류가 발생했습니다.</div>';
  }
}

function renderCbItem(item) {
  const cls = item.classification || {};
  const dotClass = `cb-dot cb-${cls.class || 'unknown'}`;
  const dateFmt = item.date ? `${item.date.slice(0, 4)}.${item.date.slice(4, 6)}.${item.date.slice(6, 8)}` : '';
  const amountText = (item.totalAmount !== undefined && item.totalAmount !== null) ? fmtAmount(item.totalAmount, 'KR') : 'N/A';
  const useText = cls.primary ? `${CB_USE_LABEL[cls.primary] || cls.primary} ${cls.primaryPct}%` : '용도 파싱 실패';

  let detailHtml = '';
  if (item.error) {
    detailHtml = `<div class="cb-detail hidden"><p class="empty-note">문서 분석 실패: ${escapeHtml(item.error)}</p></div>`;
  } else {
    const amounts = item.amounts || {};
    const amountsHtml = Object.keys(CB_USE_LABEL).map(k => {
      const v = amounts[k];
      if (!v) return '';
      return `<span class="cb-use-chip">${CB_USE_LABEL[k]} ${fmtAmount(v, 'KR')}</span>`;
    }).join('');

    const terms = item.terms || {};
    const termsHtml = `
      <div class="cb-terms">
        <span>전환가액 ${terms.conversionPrice ? terms.conversionPrice + '원' : 'N/A'}</span>
        <span>리픽싱 최저한도 ${terms.repricingFloor ? terms.repricingFloor + '원' : 'N/A'}</span>
        <span>표면이자율 ${terms.couponRate || '0%'}</span>
        <span>만기수익률 ${terms.yieldToMaturity !== null && terms.yieldToMaturity !== undefined ? terms.yieldToMaturity + '%' : 'N/A'}</span>
        <span>만기일 ${terms.maturityDate || 'N/A'}</span>
      </div>`;

    const subs = asArray(item.subscribers).slice().sort((a, b) => (b.amount || 0) - (a.amount || 0));
    const subsHtml = subs.length
      ? '<ul class="cb-subs">' + subs.map(s => `<li>${escapeHtml(s.name)}${s.relation ? `<span class="cb-sub-rel">(${escapeHtml(s.relation)})</span>` : ''} — ${fmtAmount(s.amount, 'KR')}</li>`).join('') + '</ul>'
      : '<p class="empty-note">인수인 정보 없음</p>';

    // FND_USE1/2/3 같은 6개 법정 카테고리 숫자만으로는 "운영자금"처럼 넓은 용도의 실제 내용을 알 수 없어,
    // 같은 문서 안의 세부 사용계획 서술(FND*_DTL)을 있으면 그대로 보여준다 — 판단보류를 좁히는 데 도움됨.
    const fundDetails = asArray(item.fundDetails);
    const fundDetailsHtml = fundDetails.length
      ? `<div class="cb-fund-details">
           <div class="cb-subs-title">DART 공시상 세부 사용계획</div>
           <ul>${fundDetails.map(d => `<li>${escapeHtml(d)}</li>`).join('')}</ul>
         </div>`
      : '';

    const newsQuery = encodeURIComponent(`${item.name} 전환사채`);
    const newsUrl = `https://search.naver.com/search.naver?where=news&query=${newsQuery}&sort=1`;
    const newsLinkHtml = `<a class="dl-btn secondary cb-news-link" href="${newsUrl}" target="_blank" rel="noopener">📰 "${escapeHtml(item.name)} 전환사채" 관련 뉴스 보기</a>`;

    detailHtml = `
      <div class="cb-detail hidden">
        <div class="cb-use-chips">${amountsHtml}</div>
        ${termsHtml}
        ${fundDetailsHtml}
        <div class="cb-subs-title">인수인 (CB 주체)</div>
        ${subsHtml}
        ${newsLinkHtml}
      </div>`;
  }

  return `
    <div class="cb-item" data-corp="${escapeHtml(item.corpCode || '')}">
      <span class="${dotClass}"></span>
      <span class="cb-name">${escapeHtml(item.name)}</span>
      ${item.corrected ? '<span class="cb-corrected-tag" title="같은 달 원공시가 정정되어 최신 내용으로 반영됨">정정반영</span>' : ''}
      ${item.majorShareholderParticipated ? `<span class="cb-major-sh-tag" title="인수인 중 최대주주 포함: ${escapeHtml(asArray(item.majorShareholderNames).join(', '))}">👑 최대주주 참여</span>` : ''}
      <span class="cb-class-label">${CB_CLASS_LABEL[cls.class] || CB_CLASS_LABEL.unknown}</span>
      <span class="cb-use-text">${useText}</span>
      <span class="cb-amount">${amountText}</span>
      <span class="cb-date">${dateFmt}</span>
    </div>${detailHtml}`;
}

// ---------- CB 작전주 메커니즘 대시보드 (관심종목) ----------
let cbSchemeLoaded = false;
document.getElementById('cbSchemeToggle').addEventListener('click', () => {
  document.getElementById('cbSchemeBody').classList.toggle('hidden');
  if (!cbSchemeLoaded) { cbSchemeLoaded = true; loadCbScheme(false); }
});
document.getElementById('cbSchemeRefresh').addEventListener('click', () => loadCbScheme(true));

function fmtDateCompact(yyyymmdd) {
  if (!yyyymmdd || yyyymmdd.length !== 8) return yyyymmdd || '';
  return `${yyyymmdd.slice(2, 4)}.${yyyymmdd.slice(4, 6)}.${yyyymmdd.slice(6, 8)}`;
}

// 상한가 발생일 클릭 시 그 날짜(+다음날까지) 뉴스로 바로 넘어가도록 네이버 뉴스 기간검색 링크를 만든다.
// 상한가는 보통 당일 장중~다음날 아침 사이에 이유를 다루는 기사가 나오는 경우가 많아 이틀을 잡는다.
function cbSchemeLimitUpNewsUrl(stockName, yyyymmdd) {
  if (!yyyymmdd || yyyymmdd.length !== 8) return null;
  const y = yyyymmdd.slice(0, 4), m = yyyymmdd.slice(4, 6), d = yyyymmdd.slice(6, 8);
  const start = new Date(Number(y), Number(m) - 1, Number(d));
  const end = new Date(start); end.setDate(end.getDate() + 1);
  const fmt = dt => `${dt.getFullYear()}.${String(dt.getMonth() + 1).padStart(2, '0')}.${String(dt.getDate()).padStart(2, '0')}`;
  const q = encodeURIComponent(`${stockName} 상한가`);
  return `https://search.naver.com/search.naver?where=news&query=${q}&sort=0&pd=3&ds=${fmt(start)}&de=${fmt(end)}`;
}

function cbSchemeLimitUpDetailText(d) {
  const bits = [];
  if (d.gapPct !== null && d.gapPct !== undefined) bits.push(`갭업 ${d.gapPct > 0 ? '+' : ''}${d.gapPct}%`);
  if (d.volRatio1d !== null && d.volRatio1d !== undefined) bits.push(`1일 전 거래량 ${d.volRatio1d}배`);
  if (d.volRatio2d !== null && d.volRatio2d !== undefined) bits.push(`2일 전 ${d.volRatio2d}배`);
  if (d.daysAboveMa20Before) bits.push(`MA20위 ${d.daysAboveMa20Before}/10일 유지`);
  if (d.consecutiveStreak > 1) bits.push(`${d.consecutiveStreak}연속 상한가`);
  return bits.length ? ' · ' + bits.join(' · ') : '';
}

let cbSchemeItemsCache = [];
const cbSchemeChartCache = {}; // stockCode -> series (그래프 중복 로딩 방지)

// ---------- 관심종목 관리(추가/삭제/빈발 발행사 자동 스캔) ----------
document.getElementById('cbSchemeAddSearchBtn').addEventListener('click', searchCbSchemeAdd);
document.getElementById('cbSchemeAddInput').addEventListener('keydown', (e) => { if (e.key === 'Enter') searchCbSchemeAdd(); });
document.getElementById('cbSchemeScanBtn').addEventListener('click', runCbSchemeFrequentScan);

async function searchCbSchemeAdd() {
  const q = document.getElementById('cbSchemeAddInput').value.trim();
  const box = document.getElementById('cbSchemeAddResults');
  if (!q) { box.innerHTML = ''; return; }
  box.innerHTML = '<div class="empty-note">검색 중...</div>';
  try {
    const res = await fetch(`/api/search?q=${encodeURIComponent(q)}`);
    const data = await res.json();
    const krResults = asArray(data.kr);
    if (!data.ok || !krResults.length) { box.innerHTML = '<div class="empty-note">국내 상장사 검색 결과가 없습니다.</div>'; return; }
    box.innerHTML = '<div class="cb-scheme-add-list">' + krResults.map(r =>
      `<div class="cb-scheme-add-item">
        <span>${escapeHtml(r.corp_name)} <span class="cb-scheme-subdate">${escapeHtml(r.stock_code || '')}</span></span>
        <button class="dl-btn secondary cb-scheme-add-btn" data-name="${escapeHtml(r.corp_name)}" data-corp="${escapeHtml(r.corp_code)}" data-stock="${escapeHtml(r.stock_code || '')}">+ 추가</button>
      </div>`
    ).join('') + '</div>';
    box.querySelectorAll('.cb-scheme-add-btn').forEach(btn => {
      btn.addEventListener('click', () => addCbSchemeWatchlistEntry(btn.getAttribute('data-name'), btn.getAttribute('data-corp'), btn.getAttribute('data-stock'), btn));
    });
  } catch (e) {
    box.innerHTML = '<div class="empty-note">검색 중 오류가 발생했습니다.</div>';
  }
}

async function addCbSchemeWatchlistEntry(name, corpCode, stockCode, btnEl) {
  if (!stockCode) { alert('종목코드가 없는 회사(비상장 등)는 시세를 조회할 수 없어 추가할 수 없습니다.'); return; }
  btnEl.disabled = true; btnEl.textContent = '추가 중...';
  try {
    const res = await fetch(`/api/cb-scheme-watchlist/add?name=${encodeURIComponent(name)}&corpCode=${encodeURIComponent(corpCode)}&stockCode=${encodeURIComponent(stockCode)}`);
    const data = await res.json();
    if (!data.ok) { alert(data.error || '추가에 실패했습니다.'); btnEl.disabled = false; btnEl.textContent = '+ 추가'; return; }
    btnEl.textContent = '✓ 추가됨';
    cbSchemeLoaded = false;
    loadCbScheme(true);
  } catch (e) {
    alert('추가 중 오류가 발생했습니다.');
    btnEl.disabled = false; btnEl.textContent = '+ 추가';
  }
}

async function removeCbSchemeWatchlistEntry(corpCode, name) {
  if (!confirm(`"${name}"을(를) 관심종목에서 삭제할까요?`)) return;
  try {
    const res = await fetch(`/api/cb-scheme-watchlist/remove?corpCode=${encodeURIComponent(corpCode)}`);
    const data = await res.json();
    if (!data.ok) { alert('삭제에 실패했습니다.'); return; }
    cbSchemeLoaded = false;
    loadCbScheme(true);
  } catch (e) {
    alert('삭제 중 오류가 발생했습니다.');
  }
}

let cbSchemeScanPollTimer = null;

async function runCbSchemeFrequentScan() {
  const box = document.getElementById('cbSchemeScanResult');
  const btn = document.getElementById('cbSchemeScanBtn');
  btn.disabled = true;
  box.innerHTML = '<div class="empty-note">스캔 요청 중...</div>';
  try {
    // 이 스캔은 서버에서 별도 프로세스로 백그라운드 실행되므로(대시보드 조회 등 다른 요청이 막히지
    // 않도록, 2026-08-10 변경) 여기서 완료를 기다리지 않고 바로 응답이 온다 — 진행 상황은 폴링으로 확인.
    const res = await fetch('/api/cb-scheme-watchlist/scan-frequent?refresh=1');
    const data = await res.json();
    if (!data.ok) { box.innerHTML = '<div class="empty-note">스캔 요청에 실패했습니다.</div>'; btn.disabled = false; return; }
    box.innerHTML = `<div class="empty-note">🔄 ${escapeHtml(data.message || '백그라운드에서 스캔 중입니다...')}</div>`;
    pollCbSchemeScanStatus(box, btn);
  } catch (e) {
    btn.disabled = false;
    box.innerHTML = '<div class="empty-note">스캔 요청 중 오류가 발생했습니다.</div>';
  }
}

function pollCbSchemeScanStatus(box, btn) {
  if (cbSchemeScanPollTimer) clearInterval(cbSchemeScanPollTimer);
  cbSchemeScanPollTimer = setInterval(async () => {
    try {
      const res = await fetch('/api/cb-scheme-watchlist/scan-status');
      const data = await res.json();
      if (!data.ok || data.status === 'running' || data.status === 'never_run') return; // 아직 진행 중, 계속 대기
      clearInterval(cbSchemeScanPollTimer);
      cbSchemeScanPollTimer = null;
      btn.disabled = false;
      const d = data.detail || {};
      if (d.error) {
        box.innerHTML = `<div class="empty-note">스캔 중 오류: ${escapeHtml(d.error)}</div>`;
      } else if (d.addedCount > 0) {
        box.innerHTML = `<div class="empty-note">✅ 최근 180일 내 3회 이상 CB 발행한 기업 ${d.frequentIssuerCount}곳 중 신규 ${d.addedCount}곳을 관심종목에 추가했습니다: ${escapeHtml(asArray(d.addedNames).join(', '))}</div>`;
        cbSchemeLoaded = false;
        loadCbScheme(true);
      } else {
        box.innerHTML = `<div class="empty-note">최근 180일 내 3회 이상 CB 발행한 기업 ${d.frequentIssuerCount || 0}곳 모두 이미 관심종목에 있습니다. 새로 추가된 종목은 없습니다.</div>`;
      }
    } catch (e) {
      // 일시적 오류는 무시하고 다음 폴링에서 재시도
    }
  }, 10000);
}

async function loadCbScheme(force) {
  const wrap = document.getElementById('cbSchemeTableWrap');
  const badge = document.getElementById('cbSchemeBadge');
  wrap.innerHTML = '<div class="empty-note">관심종목 시세·공시를 하나씩 수집하는 중입니다... (42종목 전수 조회라 1~2분 정도 걸릴 수 있습니다)</div>';
  try {
    const res = await fetch(`/api/cb-scheme-dashboard${force ? '?refresh=1' : ''}`);
    const data = await res.json();
    if (!data.ok) { wrap.innerHTML = '<div class="empty-note">조회에 실패했습니다.</div>'; return; }
    const items = asArray(data.items);
    cbSchemeItemsCache = items;
    badge.textContent = `${items.length}종목`;
    badge.classList.remove('hidden');
    if (!items.length) { wrap.innerHTML = '<div class="empty-note">데이터가 없습니다.</div>'; return; }

    const alerts = items.filter(it => it.ok && it.precursorAlert && it.precursorAlert.active);
    alerts.sort((a, b) => (asArray(b.precursorAlert.reasons).length - asArray(a.precursorAlert.reasons).length) || (b.precursorAlert.score - a.precursorAlert.score));
    const alertHtml = alerts.length
      ? `<div class="cb-scheme-alert-box">
          <div class="cb-scheme-alert-title">⚠️ 지금 전조증상 보이는 종목 (${alerts.length}개) — 상한가·CB 발행 이력까지 상세 표시</div>
          ${alerts.map(a => renderCbSchemeAlertDetail(a)).join('')}
        </div>`
      : '';

    const sourceBadge = (src) => src === 'auto-frequent' ? '<span class="cb-scheme-source-badge" title="빈발 CB 발행사 자동 스캔으로 추가됨">자동</span>' : '';

    let html = alertHtml + '<div class="table-scroll"><table class="cb-scheme-table"><thead><tr>' +
      '<th>종목</th><th>현재가</th><th>MA20</th><th>MA60</th><th>거래량/20일평균</th>' +
      '<th>상한가 횟수</th><th>CB 발행 횟수</th><th>CB→상한가 연계</th><th></th><th></th>' +
      '</tr></thead><tbody>';
    items.forEach((it, idx) => {
      if (!it.ok) {
        html += `<tr><td>${escapeHtml(it.name)}</td><td colspan="8" class="empty-note">${escapeHtml(it.error || '데이터 없음')}</td>
          <td><button class="cb-scheme-remove-btn" data-corp="${escapeHtml(it.corpCode || '')}" data-name="${escapeHtml(it.name)}" onclick="event.stopPropagation()" title="관심종목에서 삭제">✕</button></td></tr>`;
        return;
      }
      const maCls = (cur, ma) => ma === null || ma === undefined ? '' : (cur > ma ? 'cb-scheme-up' : 'cb-scheme-down');
      const volRatioText = it.volumeRatio !== null && it.volumeRatio !== undefined ? `${it.volumeRatio}배` : 'N/A';
      const linkedCls = it.cbLinkedCount >= 3 ? 'cb-scheme-flag-high' : (it.cbLinkedCount >= 1 ? 'cb-scheme-flag-mid' : '');
      const alertBadge = it.precursorAlert && it.precursorAlert.active ? '<span class="cb-scheme-alert-badge" title="지금 전조증상 감지됨">⚠️</span>' : '';
      html += `<tr class="cb-scheme-row" data-idx="${idx}">
        <td class="cb-scheme-name">${alertBadge}${escapeHtml(it.name)}${sourceBadge(it.source)}</td>
        <td>${fmtNum(it.latestPrice)}<div class="cb-scheme-subdate">${fmtDateCompact(it.latestDate)}</div></td>
        <td class="${maCls(it.latestPrice, it.ma20)}">${it.ma20 !== null && it.ma20 !== undefined ? fmtNum(it.ma20) : 'N/A'}</td>
        <td class="${maCls(it.latestPrice, it.ma60)}">${it.ma60 !== null && it.ma60 !== undefined ? fmtNum(it.ma60) : 'N/A'}</td>
        <td>${volRatioText}</td>
        <td>${it.limitUpCount}</td>
        <td>${it.cbCount}</td>
        <td class="${linkedCls}">${it.cbLinkedCount}</td>
        <td><a href="${it.newsUrl}" target="_blank" rel="noopener" onclick="event.stopPropagation()">📰</a></td>
        <td><button class="cb-scheme-remove-btn" data-corp="${escapeHtml(it.corpCode || '')}" data-name="${escapeHtml(it.name)}" onclick="event.stopPropagation()" title="관심종목에서 삭제">✕</button></td>
      </tr>
      <tr class="cb-scheme-detail-row hidden" id="cbSchemeDetail${idx}"><td colspan="10">${renderCbSchemeDetail(it, idx)}</td></tr>`;
    });
    html += '</tbody></table></div>';
    wrap.innerHTML = html;

    wrap.querySelectorAll('.cb-scheme-remove-btn').forEach(btn => {
      btn.addEventListener('click', () => removeCbSchemeWatchlistEntry(btn.getAttribute('data-corp'), btn.getAttribute('data-name')));
    });

    wrap.querySelectorAll('.cb-scheme-row').forEach(row => {
      row.addEventListener('click', () => {
        const idx = row.getAttribute('data-idx');
        const detailRow = document.getElementById(`cbSchemeDetail${idx}`);
        const wasHidden = detailRow.classList.contains('hidden');
        detailRow.classList.toggle('hidden');
        if (wasHidden) loadCbSchemeChart(cbSchemeItemsCache[idx], idx);
      });
    });
  } catch (e) {
    wrap.innerHTML = '<div class="empty-note">조회 중 오류가 발생했습니다.</div>';
  }
}

const cbSchemeZoomState = {}; // idx -> {start, end} (풀 시리즈 기준 인덱스 범위), 없으면 전체 기간
// idx -> boolean. 휠 확대는 "클릭해서 포커스를 준 그래프에서만" 동작해야 하는데, 확대할 때마다
// chartBox.innerHTML을 통째로 다시 그려 svg가 매번 새로 생성되므로 지역 변수로는 포커스 상태가
// 리렌더 사이에 사라진다. 그래서 idx 기준으로 이 모듈 스코프 객체에 상태를 별도로 유지한다.
const cbSchemeFocusState = {};

async function loadCbSchemeChart(item, idx) {
  const chartBox = document.getElementById(`cbSchemeChartBox${idx}`);
  if (!chartBox) return;
  try {
    let series = cbSchemeChartCache[item.stockCode];
    if (!series) {
      chartBox.innerHTML = '<div class="empty-note">그래프 데이터를 불러오는 중...</div>';
      const res = await fetch(`/api/cb-scheme-chart?stockCode=${encodeURIComponent(item.stockCode)}`);
      const data = await res.json();
      if (!data.ok) { chartBox.innerHTML = `<div class="empty-note">${escapeHtml(data.error || '그래프를 불러오지 못했습니다.')}</div>`; return; }
      series = data.series;
      cbSchemeChartCache[item.stockCode] = series;
    }
    delete cbSchemeZoomState[idx];
    renderCbSchemeChartZoomed(chartBox, series, item, idx);
  } catch (e) {
    chartBox.innerHTML = '<div class="empty-note">그래프를 불러오는 중 오류가 발생했습니다.</div>';
  }
}

function renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx) {
  const range = cbSchemeZoomState[idx];
  const view = range ? fullSeries.slice(range.start, range.end + 1) : fullSeries;
  const hintHtml = range
    ? `<div class="cb-scheme-zoom-hint"><button type="button" class="cb-scheme-zoom-reset">🔍 전체 기간 다시 보기</button><span>클릭 후 스크롤로 더 확대/축소하거나 드래그로 구간을 다시 선택할 수 있어요</span></div>`
    : `<div class="cb-scheme-zoom-hint"><span>💡 그래프를 클릭한 뒤 스크롤하면 커서 위치를 중심으로 확대/축소되고, 드래그하면 그 구간만 확대할 수 있어요</span></div>`;
  chartBox.innerHTML = hintHtml + drawCbSchemeChart(view, item);

  const resetBtn = chartBox.querySelector('.cb-scheme-zoom-reset');
  if (resetBtn) {
    resetBtn.addEventListener('click', () => {
      delete cbSchemeZoomState[idx];
      renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx);
    });
  }
  const svg = chartBox.querySelector('svg');
  if (svg) wireCbSchemeChartDragZoom(svg, chartBox, fullSeries, item, idx, view.length);
}

function wireCbSchemeChartDragZoom(svg, chartBox, fullSeries, item, idx, n) {
  // 대시보드 SVG에는 별도 차트 라이브러리가 없어 드래그-확대를 직접 구현한다. viewBox 폭과 width
  // 속성이 동일(1:1 스케일)이라 clientX에서 svg의 getBoundingClientRect().left를 빼면 그대로
  // SVG 사용자 좌표가 되고, drawCbSchemeChart의 leftPad/rightPad/W 공식을 그대로 복제해 역산한다.
  const leftPad = 58, rightPad = 42;
  const W = Math.max(1000, n * 4);
  const stepX = (W - leftPad - rightPad) / Math.max(1, n - 1);
  const range = cbSchemeZoomState[idx];
  const baseStart = range ? range.start : 0;

  const xToIdx = (clientX) => {
    const rect = svg.getBoundingClientRect();
    const localX = clientX - rect.left;
    const i = Math.round((localX - leftPad) / stepX);
    return Math.max(0, Math.min(n - 1, i));
  };

  let overlay = null, startClientX = 0;

  const onMove = (e) => {
    if (!overlay) return;
    const rect = svg.getBoundingClientRect();
    const x1 = Math.min(startClientX, e.clientX) - rect.left;
    const x2 = Math.max(startClientX, e.clientX) - rect.left;
    overlay.setAttribute('x', Math.max(0, x1).toFixed(1));
    overlay.setAttribute('width', Math.max(0, x2 - Math.max(0, x1)).toFixed(1));
  };

  const onUp = (e) => {
    document.removeEventListener('mousemove', onMove);
    document.removeEventListener('mouseup', onUp);
    if (!overlay) return;
    overlay.remove();
    const dragPx = Math.abs(e.clientX - startClientX);
    overlay = null;
    if (dragPx < 15) return; // 짧은 드래그(클릭 실수)는 무시
    let i1 = xToIdx(startClientX), i2 = xToIdx(e.clientX);
    if (i1 > i2) { const t = i1; i1 = i2; i2 = t; }
    if (i2 - i1 < 3) return; // 최소 구간 보장(3거래일 미만은 확대 의미 없음)
    cbSchemeZoomState[idx] = { start: baseStart + i1, end: baseStart + i2 };
    renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx);
  };

  // 클릭으로 그래프에 "포커스"를 준 뒤에만 휠 스크롤이 확대/축소로 동작하게 한다 — 그냥 페이지를
  // 스크롤하다가 마우스가 그래프 위를 지나갈 때 의도치 않게 확대되는 걸 막기 위함(2026-08-10).
  let focused = !!cbSchemeFocusState[idx];
  chartBox.classList.toggle('cb-scheme-chart-focused', focused);
  const setFocused = (on) => {
    focused = on;
    cbSchemeFocusState[idx] = on;
    chartBox.classList.toggle('cb-scheme-chart-focused', on);
  };
  const onDocClickAway = (e) => {
    if (svg.contains(e.target)) return;
    setFocused(false);
    document.removeEventListener('click', onDocClickAway);
  };
  if (focused) document.addEventListener('click', onDocClickAway);

  svg.addEventListener('mousedown', (e) => {
    if (e.button !== 0) return;
    startClientX = e.clientX;
    overlay = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
    overlay.setAttribute('y', '0');
    overlay.setAttribute('height', svg.getAttribute('height'));
    overlay.setAttribute('x', '0');
    overlay.setAttribute('width', '0');
    overlay.setAttribute('fill', '#2563eb');
    overlay.setAttribute('opacity', '0.15');
    svg.appendChild(overlay);
    document.addEventListener('mousemove', onMove);
    document.addEventListener('mouseup', onUp);
    e.preventDefault();
  });

  svg.addEventListener('click', () => {
    if (!focused) {
      setFocused(true);
      document.addEventListener('click', onDocClickAway);
    }
  });

  svg.addEventListener('dblclick', () => {
    if (!cbSchemeZoomState[idx]) return;
    delete cbSchemeZoomState[idx];
    renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx);
  });

  // 휠 확대/축소: 위로 스크롤(deltaY<0)하면 커서 위치를 중심으로 좁혀서 확대, 아래로 스크롤하면 넓혀서
  // 축소. 전체 구간(fullSeries)을 벗어나지 않게 클램프하고, 5거래일 미만으로는 더 좁아지지 않게 한다.
  svg.addEventListener('wheel', (e) => {
    if (!focused) return;
    e.preventDefault();
    const curStart = baseStart, curWidth = n;
    const absIdx = baseStart + xToIdx(e.clientX);
    const factor = e.deltaY < 0 ? 0.8 : 1.25;
    const fullLen = fullSeries.length;
    let newWidth = Math.round(curWidth * factor);
    newWidth = Math.max(5, Math.min(fullLen, newWidth));
    if (newWidth >= fullLen - 1) {
      if (cbSchemeZoomState[idx]) { delete cbSchemeZoomState[idx]; renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx); }
      return;
    }
    const relPos = curWidth > 0 ? (absIdx - curStart) / curWidth : 0.5;
    let newStart = Math.round(absIdx - relPos * newWidth);
    newStart = Math.max(0, Math.min(fullLen - newWidth, newStart));
    const newEnd = newStart + newWidth - 1;
    cbSchemeZoomState[idx] = { start: newStart, end: newEnd };
    renderCbSchemeChartZoomed(chartBox, fullSeries, item, idx);
  }, { passive: false });
}

function drawCbSchemeChart(series, item) {
  const n = series.length;
  if (n < 2) return '<div class="empty-note">그래프를 그리기에 데이터가 부족합니다.</div>';

  const dateIdx = {};
  series.forEach((s, i) => { dateIdx[s.date] = i; });

  // 600거래일치를 좁은 폭에 욱여넣으면 날짜 라벨이 서로 겹쳐 안 보인다는 피드백(2026-08-09)에 따라,
  // 하루당 최소 4px를 확보하도록 가로 폭을 데이터량에 맞춰 늘리고(픽셀 고정, 화면에 맞춰 축소하지 않음)
  // 좌우 스크롤(.chart-scroll)로 보게 한다 — 이러면 확대해서 보는 것과 같은 효과를 낸다.
  // 2026-08-10: 마커 글씨를 키운 뒤 CB발행일 라벨(맨 위)과 오른쪽 끝 상한가/거래량급증 라벨이 SVG
  // 경계 밖으로 잘려 나가는 문제가 생겨(viewBox 밖은 기본적으로 잘림) 여백을 넉넉히 늘렸다.
  const W = Math.max(1000, n * 4), priceH = 260, volH = 90, gapH = 10, leftPad = 58, rightPad = 42, padTop = 26, padBottom = 10;
  const totalH = priceH + gapH + volH + padBottom;
  const stepX = (W - leftPad - rightPad) / (n - 1);
  const xAt = i => leftPad + i * stepX;

  const closes = series.map(s => s.close).filter(v => v !== null && v !== undefined);
  const maxP = Math.max(...closes), minP = Math.min(...closes);
  const priceRange = (maxP - minP) || 1;
  const yPriceAt = p => padTop + (maxP - p) / priceRange * (priceH - padTop - padBottom);

  const volumes = series.map(s => s.volume || 0);
  const maxVol = Math.max(...volumes) || 1;
  const volTop = priceH + gapH;
  const yVolAt = v => volTop + volH - (v / maxVol * volH);

  const pathFrom = (key) => {
    let d = '';
    series.forEach((s, i) => {
      const v = s[key];
      if (v === null || v === undefined) return;
      d += (d ? 'L' : 'M') + xAt(i).toFixed(1) + ',' + yPriceAt(v).toFixed(1) + ' ';
    });
    return d;
  };

  // width를 인라인 스타일로 W(px)에 고정해 부모 컨테이너 폭에 맞춰 축소되지 않게 한다 — 그래야
  // .chart-scroll의 가로 스크롤과 결합해 "확대해서 보는" 효과가 실제로 난다(100%로 두면 다시 눌려서
  // 예전처럼 촘촘해짐).
  let svg = `<svg viewBox="0 0 ${W} ${totalH}" width="${W}" height="${totalH}" style="width:${W}px;max-width:none;" class="price-chart cb-scheme-svg">`;

  // 가격 그리드/축
  for (let g = 0; g <= 4; g++) {
    const p = minP + priceRange * g / 4;
    const y = yPriceAt(p);
    svg += `<line x1="${leftPad}" y1="${y.toFixed(1)}" x2="${W - rightPad}" y2="${y.toFixed(1)}" stroke="#eef2f6" stroke-width="1"/>`;
    svg += `<text x="${leftPad - 6}" y="${(y + 3.5).toFixed(1)}" font-size="11" fill="#64748b" text-anchor="end">${fmtNum(p)}</text>`;
  }

  // CB 발행일 — 세로 파란 점선(가격+거래량 영역 전체 관통) + 위쪽에 날짜 텍스트(세로로 회전해 겹침을 줄임)
  asArray(item.cbHistory).forEach(cb => {
    const i = dateIdx[cb.date];
    if (i === undefined) return;
    const x = xAt(i);
    svg += `<line x1="${x.toFixed(1)}" y1="${padTop}" x2="${x.toFixed(1)}" y2="${(volTop + volH).toFixed(1)}" stroke="#2563eb" stroke-width="1.5" stroke-dasharray="4,3" opacity="0.8"/>`;
    svg += `<polygon points="${(x - 6).toFixed(1)},4 ${(x + 6).toFixed(1)},4 ${x.toFixed(1)},${padTop}" fill="#2563eb"/>`;
    svg += `<text x="${(x + 3).toFixed(1)}" y="${padTop + 9}" font-size="10.5" font-weight="700" fill="#1e40af" transform="rotate(-45 ${(x + 3).toFixed(1)} ${padTop + 9})" paint-order="stroke" stroke="white" stroke-width="3">${fmtDateCompact(cb.date)}</text>`;

    // CB 발행 "전" 거래량이 이상 급증하기 시작한 지점 — 밝은 시안색 역삼각 마커(가격 영역 하단, 다른
    // 색과 겹치지 않게 2026-08-10 팔레트 전면 재조정 — 청록/노랑 계열이 서로 비슷해 안 보인다는 피드백)
    if (cb.preSurgeDate && cb.preSurgeDate !== cb.date) {
      const pi = dateIdx[cb.preSurgeDate];
      if (pi !== undefined) {
        const px = xAt(pi), py = yPriceAt(series[pi].close);
        svg += `<polygon points="${(px - 6).toFixed(1)},${(py + 7).toFixed(1)} ${(px + 6).toFixed(1)},${(py + 7).toFixed(1)} ${px.toFixed(1)},${(py + 16).toFixed(1)}" fill="#00b8d9" stroke="white" stroke-width="1.3"/>`;
        svg += `<text x="${px.toFixed(1)}" y="${(py + 29).toFixed(1)}" font-size="10.5" font-weight="800" fill="#0891b2" text-anchor="middle" transform="rotate(-45 ${px.toFixed(1)} ${(py + 29).toFixed(1)})" paint-order="stroke" stroke="white" stroke-width="3">${fmtDateCompact(cb.preSurgeDate)}</text>`;
      }
    }
  });

  // 거래량 급증 시작점(CB→상한가 연계 구간) — 진한 라임색 삼각 마커(거래량 바 위) + 날짜 텍스트
  // (기존 주황이 MA20 색과 비슷해 구분이 안 된다는 피드백으로 계열을 아예 바꿈, 2026-08-10)
  asArray(item.cbLinkage).forEach(l => {
    if (!l.volumeSurgeDate) return;
    const i = dateIdx[l.volumeSurgeDate];
    if (i === undefined) return;
    const x = xAt(i);
    const y = yVolAt(series[i].volume || 0);
    svg += `<polygon points="${(x - 6).toFixed(1)},${(y - 2).toFixed(1)} ${(x + 6).toFixed(1)},${(y - 2).toFixed(1)} ${x.toFixed(1)},${(y - 12).toFixed(1)}" fill="#65a30d" stroke="white" stroke-width="1.3"/>`;
    svg += `<text x="${x.toFixed(1)}" y="${(y - 15).toFixed(1)}" font-size="10.5" font-weight="800" fill="#4d7c0f" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">${fmtDateCompact(l.volumeSurgeDate)}</text>`;
  });

  // 이중천정형/이중바닥형 — 두 스윙 고점(또는 저점)을 점선으로 연결 + 라벨(2026-08-10 추가).
  // 헤드앤숄더·삼각형 등은 자동판별 신뢰도가 낮아 넣지 않았음(백엔드 주석 참고).
  asArray(item.chartPatterns).forEach(p => {
    const i1 = dateIdx[p.date1], i2 = dateIdx[p.date2];
    if (i1 === undefined || i2 === undefined) return;
    const x1 = xAt(i1), x2 = xAt(i2);
    const y1 = yPriceAt(p.price1), y2 = yPriceAt(p.price2);
    const color = p.signal === 'bearish' ? '#7c3aed' : '#0d9488';
    svg += `<line x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}" stroke="${color}" stroke-width="1.6" stroke-dasharray="5,4" opacity="0.8"><title>${escapeHtml(p.note)}</title></line>`;
    svg += `<circle cx="${x1.toFixed(1)}" cy="${y1.toFixed(1)}" r="4.5" fill="white" stroke="${color}" stroke-width="2"/>`;
    svg += `<circle cx="${x2.toFixed(1)}" cy="${y2.toFixed(1)}" r="4.5" fill="white" stroke="${color}" stroke-width="2"/>`;
    const midX = (x1 + x2) / 2, midY = Math.min(y1, y2) - 9;
    svg += `<text x="${midX.toFixed(1)}" y="${midY.toFixed(1)}" font-size="10.5" font-weight="800" fill="${color}" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">${p.type}</text>`;
  });

  // MA20 / MA60
  const ma20Path = pathFrom('ma20');
  const ma60Path = pathFrom('ma60');
  if (ma20Path) svg += `<path d="${ma20Path}" fill="none" stroke="#f59e0b" stroke-width="1.2" opacity="0.9"/>`;
  if (ma60Path) svg += `<path d="${ma60Path}" fill="none" stroke="#8b5cf6" stroke-width="1.2" opacity="0.9"/>`;

  // 종가선
  svg += `<path d="${pathFrom('close')}" fill="none" stroke="#1e3a5f" stroke-width="1.6"/>`;

  // 상한가일 — 종가선 위 빨간 점 + 날짜 텍스트(45도 회전, 점끼리 몰려 있어도 최대한 안 겹치게 위/아래
  // 번갈아 배치), 클릭하면 그 날짜 관련 뉴스 검색으로 이동(투명한 넓은 원으로 클릭 영역 확보)
  asArray(item.limitUpDays).forEach((d, li) => {
    const i = dateIdx[d.date];
    if (i === undefined) return;
    const x = xAt(i), y = yPriceAt(series[i].close);
    const newsUrl = cbSchemeLimitUpNewsUrl(item.name, d.date);
    const labelY = li % 2 === 0 ? y - 12 : y + 20;
    const detailText = cbSchemeLimitUpDetailText(d);
    const streakTag = d.consecutiveStreak > 1 ? ` 🔥${d.consecutiveStreak}연속` : '';
    svg += `<a href="${newsUrl}" target="_blank" rel="noopener" class="cb-scheme-chart-link"><title>${escapeHtml(fmtDateCompact(d.date))} (+${d.changePct}%)${escapeHtml(detailText)} — 관련 뉴스 검색</title>` +
      `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="10" fill="transparent"/>` +
      `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="5" fill="#dc2626" stroke="white" stroke-width="1.4"/>` +
      `<text x="${(x + 3).toFixed(1)}" y="${labelY.toFixed(1)}" font-size="10.5" font-weight="800" fill="#991b1b" transform="rotate(-45 ${(x + 3).toFixed(1)} ${labelY.toFixed(1)})" paint-order="stroke" stroke="white" stroke-width="3">${fmtDateCompact(d.date)}${streakTag}</text></a>`;

    // 상한가 발생 "전" 거래량이 이상 급증하기 시작한 지점 — 선명한 핫핑크 역삼각 마커(거래량 바 위)
    // (기존 자홍색이 상한가 빨간 점과 비슷해 헷갈린다는 피드백으로 더 밝고 채도 높은 색으로 교체, 2026-08-10)
    if (d.preSurgeDate && d.preSurgeDate !== d.date) {
      const pi = dateIdx[d.preSurgeDate];
      if (pi !== undefined) {
        const px = xAt(pi), py = yVolAt(series[pi].volume || 0);
        svg += `<polygon points="${(px - 6).toFixed(1)},${(py - 2).toFixed(1)} ${(px + 6).toFixed(1)},${(py - 2).toFixed(1)} ${px.toFixed(1)},${(py - 11).toFixed(1)}" fill="#ff2fb0" stroke="white" stroke-width="1.3"/>`;
        svg += `<text x="${px.toFixed(1)}" y="${(py - 14).toFixed(1)}" font-size="10.5" font-weight="800" fill="#c2166f" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">${fmtDateCompact(d.preSurgeDate)}</text>`;
      }
    }
  });

  // 거래량 바
  series.forEach((s, i) => {
    const x = xAt(i), y = yVolAt(s.volume || 0);
    const barW = Math.max(stepX * 0.8, 0.6);
    svg += `<rect x="${(x - barW / 2).toFixed(1)}" y="${y.toFixed(1)}" width="${barW.toFixed(1)}" height="${(volTop + volH - y).toFixed(1)}" fill="#94a3b8" opacity="0.5"/>`;
  });

  // 캔들패턴(장악형/샛별·석별형/삼병형 등 핵심 패턴만) — 매수신호는 초록 다이아(캔들 아래),
  // 매도신호는 진한 빨강 다이아(캔들 위)로 표시. 도지/잉태형 등 보조 패턴은 상세 목록에서만 보여줌
  // (600거래일 전체에 다 그리면 너무 촘촘해짐, 2026-08-10).
  asArray(item.candlePatterns).filter(p => p.strong).forEach(p => {
    const i = dateIdx[p.date];
    if (i === undefined) return;
    const x = xAt(i), y = yPriceAt(series[i].close);
    const isBull = p.signal === 'bullish';
    const color = isBull ? '#059669' : '#b91c1c';
    const cy = y + (isBull ? 16 : -16);
    svg += `<polygon points="${x.toFixed(1)},${(cy - 5.5).toFixed(1)} ${(x + 5.5).toFixed(1)},${cy.toFixed(1)} ${x.toFixed(1)},${(cy + 5.5).toFixed(1)} ${(x - 5.5).toFixed(1)},${cy.toFixed(1)}" fill="${color}" stroke="white" stroke-width="1.2"><title>${escapeHtml(fmtDateCompact(p.date))} ${escapeHtml(p.pattern)}(${isBull ? '매수신호' : '매도신호'}) — ${escapeHtml(p.note)}</title></polygon>`;
  });

  // 지금 활성화된 전조증상 지점 — 노란 별 마커 + 세로 강조선(다른 마커와 헷갈리지 않게 가장 위에 그림)
  const alert = item.precursorAlert;
  if (alert && alert.active && alert.volumeRatioDate) {
    const ai = dateIdx[alert.volumeRatioDate];
    if (ai !== undefined) {
      const ax = xAt(ai);
      svg += `<line x1="${ax.toFixed(1)}" y1="${padTop}" x2="${ax.toFixed(1)}" y2="${(volTop + volH).toFixed(1)}" stroke="#eab308" stroke-width="2.5" opacity="0.4"/>`;
      const ay = yPriceAt(series[ai].close);
      svg += `<circle cx="${ax.toFixed(1)}" cy="${(ay - 16).toFixed(1)}" r="9" fill="#eab308" stroke="white" stroke-width="1.8"><title>⚠️ 지금 전조증상 감지 지점</title></circle>` +
        `<text x="${ax.toFixed(1)}" y="${(ay - 12.5).toFixed(1)}" font-size="11.5" font-weight="900" text-anchor="middle" fill="#78350f">!</text>`;
    }
  }

  // x축 날짜 라벨(대략 8개 지점)
  const labelStep = Math.max(1, Math.floor(n / 8));
  for (let i = 0; i < n; i += labelStep) {
    svg += `<text x="${xAt(i).toFixed(1)}" y="${totalH - 4}" font-size="10.5" font-weight="600" fill="#64748b" text-anchor="middle">${fmtDateCompact(series[i].date)}</text>`;
  }

  svg += `</svg>`;

  const alertNoteHtml = (alert && alert.active)
    ? `<div class="cb-scheme-graph-alert">
        <b>⚠️ 지금 전조증상 감지됨 (점수 ${alert.score}점)</b> — 그래프의 노란 별(!) 지점 참고
        <ul>${asArray(alert.reasons).map(r => `<li>${escapeHtml(r)}</li>`).join('')}</ul>
      </div>`
    : '';

  return `
    ${alertNoteHtml}
    <div class="cb-scheme-chart-legend">
      <span><span class="cb-scheme-legend-dot" style="background:#1e3a5f"></span>종가</span>
      <span><span class="cb-scheme-legend-dot" style="background:#f59e0b"></span>MA20</span>
      <span><span class="cb-scheme-legend-dot" style="background:#8b5cf6"></span>MA60</span>
      <span><span class="cb-scheme-legend-dot" style="background:#2563eb"></span>CB 발행일</span>
      <span title="상한가 마커에 마우스를 올리면 갭업%·전일/2일전 거래량배율·MA20위 유지일수·연속상한가 여부가 함께 뜹니다">🔴 상한가 (호버로 상세 확인)</span>
      <span><span class="cb-scheme-legend-dot" style="background:#65a30d"></span>CB→상한가 구간 거래량 급증</span>
      <span title="CB 발행 전 20거래일 내 거래량이 20일 평균 대비 2배 이상으로 처음 튄 날 — 시안색 역삼각"><span class="cb-scheme-legend-dot" style="background:#00b8d9"></span>CB 발행 전 변동 시작</span>
      <span title="상한가 전 20거래일 내 거래량이 20일 평균 대비 2배 이상으로 처음 튄 날 — 상한가보다 보통 1~3일 먼저 나타남, 핫핑크 역삼각"><span class="cb-scheme-legend-dot" style="background:#ff2fb0"></span>상한가 발생 전 변동 시작</span>
      <span><span class="cb-scheme-legend-dot" style="background:#eab308;border-radius:50%"></span>지금 전조증상 지점</span>
      <span title="상승장악형/샛별형·석별형/적삼병·흑삼병 등 핵심 캔들패턴만 표시(호버로 패턴명·설명 확인)">🟢🔺매수 🔴🔻매도 캔들패턴</span>
      <span title="스윙 고점/저점 두 곳을 점선으로 연결 — 보라색은 이중천정형(매도), 청록색은 이중바닥형(매수)"><span class="cb-scheme-legend-dot" style="background:#7c3aed"></span>이중천정/<span class="cb-scheme-legend-dot" style="background:#0d9488"></span>이중바닥</span>
    </div>
    <div class="chart-scroll">${svg}</div>`;
}

function renderCbSchemeAlertDetail(a) {
  const reasons = asArray(a.precursorAlert.reasons);
  const cbs = asArray(a.cbHistory);
  const volText = (a.latestVolume !== null && a.latestVolume !== undefined)
    ? `최근 거래량 ${fmtNum(a.latestVolume)}주 (20일 평균 ${fmtNum(a.avgVolume20)}주, ${a.volumeRatio !== null && a.volumeRatio !== undefined ? a.volumeRatio + '배' : 'N/A'})`
    : '';
  const cbHtml = cbs.length
    ? '<div class="cb-scheme-chips">' + cbs.map(c => `<span class="cb-scheme-chip cb-scheme-chip-blue">${fmtDateCompact(c.date)}</span>`).join('') + '</div>'
    : '<span class="empty-note">CB 발행 이력 없음</span>';
  return `
    <div class="cb-scheme-alert-item">
      <b>${escapeHtml(a.name)}</b> — 원인 ${reasons.length}개, 점수 ${a.precursorAlert.score}점
      <ul>${reasons.map(r => `<li>${escapeHtml(r)}</li>`).join('')}</ul>
      ${volText ? `<div class="cb-scheme-alert-vol">${escapeHtml(volText)}</div>` : ''}
      <div class="cb-scheme-alert-cb">CB 발행 이력: ${cbHtml}</div>
    </div>`;
}

function renderCbSchemeDetail(it, idx) {
  const limitUps = asArray(it.limitUpDays);
  const cbs = asArray(it.cbHistory);
  const linkage = asArray(it.cbLinkage);

  const limitUpHtml = limitUps.length
    ? '<div class="cb-scheme-chips">' + limitUps.map(d => {
        const title = `이 날짜 관련 뉴스 검색${cbSchemeLimitUpDetailText(d)}`;
        const streakTag = d.consecutiveStreak > 1 ? ` 🔥${d.consecutiveStreak}연속` : '';
        return `<a class="cb-scheme-chip cb-scheme-chip-red" href="${cbSchemeLimitUpNewsUrl(it.name, d.date)}" target="_blank" rel="noopener" title="${escapeHtml(title)}">${fmtDateCompact(d.date)} (+${d.changePct}%)${streakTag}</a>`;
      }).join('') + '</div>'
    : '<p class="empty-note">해당 기간 상한가 없음</p>';

  const cbHtml = cbs.length
    ? '<div class="cb-scheme-chips">' + cbs.map(c => `<span class="cb-scheme-chip cb-scheme-chip-blue">${fmtDateCompact(c.date)}</span>`).join('') + '</div>'
    : '<p class="empty-note">해당 기간 CB 발행 이력 없음</p>';

  const linkageHtml = linkage.length
    ? '<ul class="op-list">' + linkage.map(l => `<li>CB 발행일 ${fmtDateCompact(l.cbDate)} → 이후 60일 내 상한가 ${l.limitUpsWithin60d}회 (${asArray(l.limitUpDates).map(fmtDateCompact).join(', ')})</li>`).join('') + '</ul>'
    : '<p class="empty-note">CB 발행 뒤 60일 내 상한가로 이어진 사례 없음</p>';

  const candlePatterns = asArray(it.candlePatterns).slice().sort((a, b) => b.date.localeCompare(a.date));
  const candleShown = candlePatterns.slice(0, 20);
  const candleChipCls = (p) => p.signal === 'bullish' ? 'cb-scheme-chip-green' : (p.signal === 'bearish' ? 'cb-scheme-chip-darkred' : 'cb-scheme-chip-gray');
  const candleHtml = candlePatterns.length
    ? '<div class="cb-scheme-chips">' + candleShown.map(p => `<span class="cb-scheme-chip ${candleChipCls(p)}" title="${escapeHtml(p.note)}">${fmtDateCompact(p.date)} ${escapeHtml(p.pattern)}${p.strong ? ' ★' : ''}</span>`).join('') + '</div>'
      + (candlePatterns.length > candleShown.length ? `<p class="empty-note">최근 90거래일 중 ${candlePatterns.length}건 발생 — 최신 ${candleShown.length}건만 표시</p>` : '')
    : '<p class="empty-note">최근 90거래일 내 감지된 캔들패턴 없음</p>';

  const chartPatterns = asArray(it.chartPatterns);
  const chartPatternHtml = chartPatterns.length
    ? '<ul class="op-list">' + chartPatterns.map(p => `<li><span class="${p.signal === 'bullish' ? 'cb-scheme-up' : 'cb-scheme-down'}">${p.type}</span> — ${escapeHtml(p.note)}</li>`).join('') + '</ul>'
    : '<p class="empty-note">감지된 이중천정형/이중바닥형 없음</p>';

  return `
    <div class="cb-scheme-chart-box" id="cbSchemeChartBox${idx}">
      <div class="empty-note">그래프를 불러오는 중...</div>
    </div>
    <div class="cb-scheme-detail">
      <div class="cb-scheme-detail-col">
        <div class="cb-subs-title">🔴 상한가 발생일 (최근 ~600거래일)</div>
        ${limitUpHtml}
      </div>
      <div class="cb-scheme-detail-col">
        <div class="cb-subs-title">🔵 CB 발행일</div>
        ${cbHtml}
      </div>
      <div class="cb-scheme-detail-col">
        <div class="cb-subs-title">🔗 CB→상한가 연계 상세</div>
        ${linkageHtml}
      </div>
      <div class="cb-scheme-detail-col">
        <div class="cb-subs-title">🕯️ 캔들패턴 (최근 90거래일, ★=핵심 패턴)</div>
        ${candleHtml}
      </div>
      <div class="cb-scheme-detail-col">
        <div class="cb-subs-title">📐 차트패턴 (이중천정/이중바닥)</div>
        ${chartPatternHtml}
      </div>
    </div>`;
}

// ---------- 대시보드 (검색한 종목의 종합점수 목록, localStorage 저장) ----------
// 화면 우측 상단에 고정된 박스 1개로 표시
const DASHBOARD_KEY = 'stockAnalyzer_dashboard';
const DASHBOARD_MIN_KEY = 'stockAnalyzer_dashboard_minimized';

function loadDashboard() {
  try { return JSON.parse(localStorage.getItem(DASHBOARD_KEY)) || []; } catch { return []; }
}
function saveDashboard(list) {
  try { localStorage.setItem(DASHBOARD_KEY, JSON.stringify(list)); } catch {}
}
function isDashboardMinimized() {
  try { return localStorage.getItem(DASHBOARD_MIN_KEY) === '1'; } catch { return false; }
}
function setDashboardMinimized(min) {
  try { localStorage.setItem(DASHBOARD_MIN_KEY, min ? '1' : '0'); } catch {}
}
function upsertDashboard(entry) {
  const list = loadDashboard();
  const idx = list.findIndex(x => x.market === entry.market && x.key === entry.key);
  if (idx >= 0) list.splice(idx, 1);
  list.unshift(entry);
  saveDashboard(list.slice(0, 30));
  renderDashboard();
}
function dashItemHtml(e) {
  return `
    <div class="dash-item" data-market="${e.market}" data-key="${escapeHtml(e.key)}">
      <div class="dash-grade" style="background:${gradeColor(e.grade)}">${e.total ?? '-'}</div>
      <div class="dash-info">
        <div class="dash-name">${escapeHtml(e.name)}</div>
      </div>
    </div>`;
}
function wireDashItems(container) {
  container.querySelectorAll('.dash-item').forEach(el => {
    el.addEventListener('click', () => {
      loadOverview(el.getAttribute('data-market'), el.getAttribute('data-key'));
      window.scrollTo({ top: 0, behavior: 'smooth' });
    });
  });
}
function renderDashboard() {
  const list = loadDashboard();
  const box = document.getElementById('dashboardBox');
  const reopenBtn = document.getElementById('dashboardReopen');
  const listEl = document.getElementById('dashboardList');
  const countEl = document.getElementById('dashboardCount');

  if (list.length === 0) {
    box.classList.add('hidden'); reopenBtn.classList.add('hidden');
    return;
  }

  const minimized = isDashboardMinimized();
  document.getElementById('dashboardReopenCount').textContent = `(${list.length})`;

  if (minimized) {
    box.classList.add('hidden');
    reopenBtn.classList.remove('hidden');
    return;
  }
  reopenBtn.classList.add('hidden');
  box.classList.remove('hidden');
  countEl.textContent = `(${list.length})`;

  listEl.innerHTML = list.map(dashItemHtml).join('');
  wireDashItems(listEl);
}
document.getElementById('dashboardClear').addEventListener('click', () => {
  saveDashboard([]);
  renderDashboard();
});
document.getElementById('dashboardToggle').addEventListener('click', () => {
  setDashboardMinimized(true);
  renderDashboard();
});
document.getElementById('dashboardReopen').addEventListener('click', () => {
  setDashboardMinimized(false);
  renderDashboard();
});
renderDashboard();

function showStatus(msg) {
  statusEl.textContent = msg;
  statusEl.classList.remove('hidden');
}
function hideStatus() { statusEl.classList.add('hidden'); }

async function doSearch() {
  const q = searchInput.value.trim();
  if (!q) return;
  hideStatus();
  reportEl.classList.add('hidden');
  featuredNewsCard.classList.add('hidden');
  searchResults.innerHTML = '<div class="group-label">검색 중...</div>';
  searchResults.classList.remove('hidden');

  try {
    const res = await fetch(`/api/search?q=${encodeURIComponent(q)}`);
    const data = await res.json();
    if (!data.ok) { showStatus(data.error || '검색에 실패했습니다.'); searchResults.classList.add('hidden'); return; }
    renderSearchResults(data);
  } catch (err) {
    showStatus('서버에 연결할 수 없습니다. server.ps1이 실행 중인지 확인해 주세요.');
    searchResults.classList.add('hidden');
  }
}

function renderSearchResults(data) {
  const kr = data.kr || [];
  const us = data.us || [];
  if (kr.length === 0 && us.length === 0) {
    if (data.usUnavailable) {
      searchResults.innerHTML = '<div class="group-label">검색 결과가 없습니다. (미국 종목 데이터는 SEC 서버 접속 제한으로 아직 불러오지 못했습니다. 잠시 후 다시 검색해 보세요.)</div>';
    } else {
      searchResults.innerHTML = '<div class="group-label">검색 결과가 없습니다.</div>';
    }
    return;
  }
  let html = '';
  if (kr.length > 0) {
    html += '<div class="group-label">한국 종목 (DART)</div>';
    kr.forEach(item => {
      html += `<div class="result-item" data-market="KR" data-key="${item.corp_code}">
        <span>${escapeHtml(item.corp_name)}</span><span class="code">${escapeHtml(item.stock_code)}</span>
      </div>`;
    });
  }
  if (us.length > 0) {
    html += '<div class="group-label">미국 종목 (SEC EDGAR)</div>';
    us.forEach(item => {
      html += `<div class="result-item" data-market="US" data-key="${item.ticker}">
        <span>${escapeHtml(item.title)}</span><span class="code">${escapeHtml(item.ticker)}</span>
      </div>`;
    });
  }
  searchResults.innerHTML = html;
  searchResults.querySelectorAll('.result-item').forEach(el => {
    el.addEventListener('click', () => {
      const market = el.getAttribute('data-market');
      const key = el.getAttribute('data-key');
      loadOverview(market, key);
    });
  });
}

async function loadOverview(market, key) {
  hideStatus();
  reportEl.classList.add('hidden');
  featuredNewsCard.classList.add('hidden');
  showStatus('데이터를 불러오는 중입니다...');
  try {
    const url = market === 'KR'
      ? `/api/kr/overview?corp_code=${encodeURIComponent(key)}`
      : `/api/us/overview?symbol=${encodeURIComponent(key)}`;
    const res = await fetch(url);
    const data = await res.json();
    if (!data.ok) { showStatus(data.error || '데이터를 가져오지 못했습니다.'); return; }
    hideStatus();
    renderReport(data);
  } catch (err) {
    showStatus('서버 요청 중 오류가 발생했습니다.');
  }
}

function escapeHtml(str) {
  if (str === null || str === undefined) return '';
  return String(str).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

let currentOverview = null;
let currentKrwRate = null; // US 종목일 때 USD->KRW 환율 (달러 금액 아래 원화 병기용)

// ---------- 포맷 ----------
// 핵심 하이라이트용: 첫 문장(또는 maxLen)까지만 잘라 보여주고, 전체 근거는 종합의견에서 확인하게 함
function highlightText(text, maxLen = 100) {
  const norm = text.replace(/\s+/g, ' ').trim();
  const dotIdx = norm.indexOf('. ');
  let s = (dotIdx > 0 && dotIdx < maxLen * 1.3) ? norm.slice(0, dotIdx + 1) : norm;
  if (s.length > maxLen) s = s.slice(0, maxLen).trim() + '…';
  return s;
}
function fmtAmount(value, market) {
  if (value === null || value === undefined) return 'N/A';
  if (market === 'KR') {
    return Math.round(value / 100000000).toLocaleString('ko-KR') + '억원';
  }
  const usdText = Math.round(value / 1000000).toLocaleString('en-US') + '백만$';
  if (currentKrwRate) {
    const krwEok = Math.round((value * currentKrwRate) / 100000000);
    return `${usdText}<span class="krw-sub">(₩${krwEok.toLocaleString('ko-KR')}억)</span>`;
  }
  return usdText;
}
function fmtPctRatio(value) { // 소수(0.13) -> 13.0%
  if (value === null || value === undefined) return 'N/A';
  return (value * 100).toFixed(1) + '%';
}
function fmtX(value) {
  if (value === null || value === undefined) return 'N/A';
  return value.toFixed(2) + '배';
}
function fmtNum(value, digits) {
  if (value === null || value === undefined) return 'N/A';
  return Number(value).toLocaleString('en-US', { maximumFractionDigits: digits || 0 });
}
function fmtScore(value) {
  if (value === null || value === undefined) return 'N/A';
  return Number(value).toFixed(1);
}
function signClass(value) {
  if (value === null || value === undefined) return '';
  return value < 0 ? 'neg' : 'pos';
}
function gradeColor(grade) {
  if (!grade) return '#64748b';
  const g = grade.charAt(0);
  const map = { 'A': '#16a34a', 'B': '#2563eb', 'C': '#64748b', 'D': '#ea580c', 'F': '#dc2626' };
  return map[g] || '#64748b';
}
function scoreColor(score) {
  if (score === null || score === undefined) return '#94a3b8';
  if (score >= 90) return '#16a34a';
  if (score >= 70) return '#2563eb';
  if (score >= 50) return '#64748b';
  if (score >= 40) return '#ea580c';
  return '#dc2626';
}

// derived 배열을 오래된->최신 순으로
function yearsAsc(a) { return a.derived.slice().reverse(); }

function renderReport(data) {
  currentOverview = data;
  reportEl.classList.remove('hidden');
  const a = data.analysis;
  const marketLabel = data.market === 'KR' ? '한국 (DART)' : '미국 (SEC EDGAR)';
  const badgeColor = data.market === 'KR' ? '#2563eb' : '#7c3aed';
  const price = data.priceInfo && data.priceInfo.price;
  currentKrwRate = (data.market === 'US' && data.priceInfo && data.priceInfo.krwRate) ? data.priceInfo.krwRate : null;
  let priceStr = price ? `${fmtNum(price)} ${data.priceInfo.currency}` : '주가 조회 실패';
  if (price && currentKrwRate) {
    priceStr += ` <span style="color:#94a3b8;font-size:12px;">(₩${Math.round(price * currentKrwRate).toLocaleString('ko-KR')})</span>`;
  }
  const divYield = a.valuation ? a.valuation.divYield : null;
  const divYieldStr = price ? (divYield !== null && divYield !== undefined ? fmtPctRatio(divYield) : '무배당') : 'N/A';

  document.getElementById('headerCard').innerHTML = `
    <div>
      <div class="name">${escapeHtml(data.name)} <span id="priceChange7d" class="price-change-badge"></span></div>
      <div class="meta">${escapeHtml(data.code)} · ${marketLabel} · 현재가 ${priceStr} · 배당수익률 ${divYieldStr}</div>
    </div>
    <div class="grade-badge" style="background:${gradeColor(a.grade)}">
      <div class="grade-total">${fmtScore(a.total)}</div>
      <div class="grade-label-sm">${escapeHtml(a.grade)}</div>
    </div>
  `;

  renderChart(data);
  renderInvestment(data);
  renderProfile(data);
  renderKeyIssues(data);
  renderVerdict(data);
  renderCashflow(data);
  renderHealth(data);
  renderProfit(data);
  renderValuation(data);
  renderIndicators(data);
  renderFeaturedNews(data);
  renderTrend(data);
  renderPeer(data);
  renderDisclosures(data);
  renderOpinion(data);
  wireDownloads(data);

  upsertDashboard({
    market: data.market,
    key: data.corpCode,
    name: data.name,
    total: fmtScore(a.total),
    grade: a.grade
  });
}

function renderTrend(data) {
  const t = data.analysis.trend;
  const card = document.getElementById('trendCard');
  const badge = document.getElementById('trendBadge');
  if (!card) { return; }
  if (!t || !t.available) { card.classList.add('hidden'); return; }
  card.classList.remove('hidden');

  const overallColor = t.overall === '개선세' ? '#16a34a' : (t.overall === '악화세' ? '#dc2626' : '#ea580c');
  badge.textContent = t.overall;
  badge.style.background = overallColor;

  const arrow = (d) => d === 'up' ? '▲' : (d === 'down' ? '▼' : '▬');
  const asColor = (a) => a === 'good' ? '#16a34a' : (a === 'bad' ? '#dc2626' : '#64748b');
  let html = '<div class="trend-items">';
  t.items.forEach(it => {
    html += `<div class="trend-item">
      <span class="trend-label">${escapeHtml(it.label)}</span>
      <span class="trend-arrow" style="color:${asColor(it.assessment)}">${arrow(it.direction)}</span>
    </div>`;
  });
  html += '</div>';
  html += `<p class="trend-summary">${escapeHtml(t.summary)}</p>`;
  document.getElementById('trendBox').innerHTML = html;
}

function renderPeer(data) {
  const p = data.analysis.peer;
  const card = document.getElementById('peerCard');
  const badge = document.getElementById('peerBadge');
  if (!p || !p.available) {
    card.classList.remove('hidden');
    badge.textContent = '해당 없음';
    badge.style.background = '#94a3b8';
    document.getElementById('peerBox').innerHTML = `<div class="empty-note">${escapeHtml((p && p.reason) || '내장 동종업계 피어 그룹이 없는 종목입니다.')} 대표 업종(반도체·전선·자동차·2차전지·인터넷/빅테크 등)에 속한 주요 종목은 순위 비교가 제공됩니다.</div>`;
    return;
  }
  card.classList.remove('hidden');
  const tier = p.overallRank <= p.peerCount * 0.34 ? '상위권' : (p.overallRank <= p.peerCount * 0.67 ? '중위권' : '하위권');
  const tierColor = tier === '상위권' ? '#16a34a' : (tier === '중위권' ? '#ea580c' : '#dc2626');
  badge.textContent = `${p.sector} ${tier}`;
  badge.style.background = tierColor;

  // 순위 요약
  let html = `<div class="peer-rankbar">`;
  const rankItems = [
    ['영업이익률', p.ranks.opMargin],
    ['ROE', p.ranks.roe],
    ['부채비율↓', p.ranks.debtRatio],
    ['매출성장률', p.ranks.revGrowth],
  ];
  rankItems.forEach(([label, rank]) => {
    const rc = rank === 1 ? '#16a34a' : (rank === p.peerCount ? '#dc2626' : '#475569');
    html += `<div class="peer-rankitem"><div class="peer-rlabel">${label}</div><div class="peer-rank" style="color:${rc}">${rank === null ? '-' : rank + '위'}</div></div>`;
  });
  html += `</div>`;
  html += `<p class="peer-overall">동종업계 <b>${escapeHtml(p.sector)}</b> ${p.peerCount}개사 중 종합 지표 순위 약 <b style="color:${tierColor}">${Math.round(p.overallRank)}위</b> (${tier}) · 매출액 상위 ${(p.displayRows || []).length}개사와 비교</p>`;

  // 비교 테이블 (매출액 기준 정렬, 상위 5개 = 분석대상 포함)
  const rows = p.displayRows || [p.self, ...p.peers];
  html += `<div class="peer-subtitle">매출액 상위 ${rows.length}개사 비교</div>`;
  html += '<div class="table-scroll"><table class="peer-table"><thead><tr><th>매출순위</th><th>기업</th><th>영업이익률</th><th>ROE</th><th>부채비율</th><th>매출성장</th></tr></thead><tbody>';
  let anyGrowthNull = false;
  rows.forEach((r, idx) => {
    const cls = r.isSelf ? ' class="peer-self"' : '';
    const nm = r.isSelf ? `${escapeHtml(data.name)} ★` : escapeHtml(r.name);
    const rankNo = r.revenue !== null && r.revenue !== undefined ? (idx + 1) : '-';
    if (r.revGrowth === null || r.revGrowth === undefined) anyGrowthNull = true;
    html += `<tr${cls}><td class="peer-rank-no">${rankNo}</td><td>${nm}</td><td>${fmtPctRatio(r.opMargin)}</td><td>${fmtPctRatio(r.roe)}</td><td>${fmtPctRatio(r.debtRatio)}</td><td>${fmtPctRatio(r.revGrowth)}</td></tr>`;
  });
  html += '</tbody></table></div>';
  if (anyGrowthNull) html += `<div class="empty-note">※ 매출성장 N/A: 전년도 매출 데이터가 없어 증가율을 계산할 수 없는 기업입니다.</div>`;

  // 밸류에이션 비교 (시가총액 기준 순위)
  const cur = data.priceInfo ? data.priceInfo.currency : '';
  const valRows = rows.slice().sort((a, b) => {
    const av = a.marketCap, bv = b.marketCap;
    if (av === null || av === undefined) return 1;
    if (bv === null || bv === undefined) return -1;
    return bv - av;
  });
  html += `<div class="peer-subtitle">밸류에이션 비교 (시가총액 기준 순위)</div>`;
  html += '<div class="table-scroll"><table class="peer-table"><thead><tr><th>순위</th><th>기업</th><th>현재가</th><th>시가총액</th><th>영업이익</th><th>당기순이익</th><th>EPS</th><th>PER</th><th>PBR</th></tr></thead><tbody>';
  let anyPriceFail = false, anyPbrFail = false;
  valRows.forEach((r, idx) => {
    const cls = r.isSelf ? ' class="peer-self"' : '';
    const nm = r.isSelf ? `${escapeHtml(data.name)} ★` : escapeHtml(r.name);
    const rankNo = (r.marketCap !== null && r.marketCap !== undefined) ? (idx + 1) : '-';
    const hasPrice = r.price !== null && r.price !== undefined;
    if (!hasPrice) anyPriceFail = true;
    const priceStr = hasPrice ? `${fmtNum(r.price)} ${cur}` : 'N/A (조회 실패)';
    const epsStr = (r.eps !== null && r.eps !== undefined) ? fmtNum(r.eps) : 'N/A';
    const perStr = (r.eps !== null && r.eps !== undefined && r.eps <= 0) ? '적자' : fmtX(r.per);
    if (hasPrice && (r.pbr === null || r.pbr === undefined)) anyPbrFail = true;
    html += `<tr${cls}><td class="peer-rank-no">${rankNo}</td><td>${nm}</td><td>${priceStr}</td><td>${fmtAmount(r.marketCap, data.market)}</td><td>${fmtAmount(r.operatingIncome, data.market)}</td><td>${fmtAmount(r.netIncome, data.market)}</td><td>${epsStr}</td><td>${perStr}</td><td>${fmtX(r.pbr)}</td></tr>`;
  });
  html += '</tbody></table></div>';
  if (anyPriceFail) html += `<div class="empty-note">※ 일부 종목은 시세 조회에 실패해 현재가·시가총액·PER·PBR이 N/A로 표시될 수 있습니다.</div>`;
  if (anyPbrFail) html += `<div class="empty-note">※ PBR N/A: 순자산(자본총계) 데이터를 가져오지 못한 기업입니다.</div>`;

  // 최근 3년 매출 비교 (최신 연도 매출 기준 순위)
  const years = p.displayYears || [];
  if (years.length > 0) {
    const revOf = (row, yr) => {
      const arr = row.revenues || [];
      const hit = arr.find(x => Number(x.year) === Number(yr));
      return hit ? hit.revenue : null;
    };
    const latestYear = years[years.length - 1];
    const revRows = rows.slice().sort((a, b) => {
      const av = revOf(a, latestYear), bv = revOf(b, latestYear);
      if (av === null && bv === null) return 0;
      if (av === null) return 1;
      if (bv === null) return -1;
      return bv - av;
    });
    html += `<div class="peer-subtitle">최근 ${years.length}년 매출 비교 (${latestYear}년 매출 기준 순위)</div>`;
    html += '<div class="table-scroll"><table class="peer-table"><thead><tr><th>순위</th><th>기업</th>';
    years.forEach(y => html += `<th>${y}</th>`);
    html += '</tr></thead><tbody>';
    let anyRevYearMissing = false;
    revRows.forEach((r, idx) => {
      const cls = r.isSelf ? ' class="peer-self"' : '';
      const nm = r.isSelf ? `${escapeHtml(data.name)} ★` : escapeHtml(r.name);
      const rankNo = revOf(r, latestYear) !== null ? (idx + 1) : '-';
      html += `<tr${cls}><td class="peer-rank-no">${rankNo}</td><td>${nm}</td>`;
      years.forEach(y => {
        const rv = revOf(r, y);
        if (rv === null) anyRevYearMissing = true;
        html += `<td>${fmtAmount(rv, data.market)}</td>`;
      });
      html += '</tr>';
    });
    html += '</tbody></table></div>';
    if (anyRevYearMissing) html += `<div class="empty-note">※ 매출 N/A: 해당 연도의 사업보고서 데이터가 없는 기업입니다(상장/설립 시기 등에 따라 일부 연도 데이터가 없을 수 있습니다).</div>`;
  }

  html += `<div class="empty-note">※ 최신 사업연도 기준. 부채비율은 낮을수록, 나머지는 높을수록 우수. 피어 데이터는 최대 7일 캐시됩니다.</div>`;
  document.getElementById('peerBox').innerHTML = html;
}

async function renderChart(data) {
  const card = document.getElementById('chartCard');
  const box = document.getElementById('chartBox');
  card.classList.remove('hidden');
  box.innerHTML = '<div class="empty-note">차트를 불러오는 중...</div>';
  try {
    const res = await fetch(`/api/chart?market=${encodeURIComponent(data.market)}&key=${encodeURIComponent(data.code)}`);
    const chart = await res.json();
    if (!chart.ok || !chart.series || !chart.series.length) {
      box.innerHTML = `<div class="empty-note">${escapeHtml(chart.error || '차트 데이터를 가져오지 못했습니다.')}</div>`;
      return;
    }
    drawPriceChart(box, chart);
    renderPriceChangeBadges(chart.series);
  } catch (e) {
    box.innerHTML = '<div class="empty-note">차트를 불러오는 중 오류가 발생했습니다.</div>';
  }
}

function renderPriceChangeBadges(series) {
  const badge = document.getElementById('priceChange7d');
  if (!badge) return;
  const periods = [
    { days: 7, label: '7일' },
    { days: 30, label: '30일' },
    { days: 365, label: '1년' },
  ];
  const latest = series[series.length - 1];
  const parts = periods.map(p => {
    const targetDate = new Date(latest.date);
    targetDate.setDate(targetDate.getDate() - p.days);
    let base = null;
    for (let i = series.length - 1; i >= 0; i--) {
      if (new Date(series[i].date) <= targetDate) { base = series[i]; break; }
    }
    if (!base || !base.close) return '';
    const pct = (latest.close - base.close) / base.close;
    const arrow = pct > 0 ? '▲' : (pct < 0 ? '▼' : '-');
    const color = pct > 0 ? '#dc2626' : (pct < 0 ? '#2563eb' : '#64748b');
    return `<span style="white-space:nowrap;"><span style="color:${color};font-weight:600;font-size:15px;">${arrow} ${Math.abs(pct * 100).toFixed(1)}%</span> <span style="color:#94a3b8;font-size:12px;">(최근 ${p.label})</span></span>`;
  }).filter(Boolean);
  badge.innerHTML = parts.join(' <span style="color:#cbd5e1;">·</span> ');
}

function drawPriceChart(container, chart) {
  const series = chart.series;
  const patterns = chart.patterns || [];
  const currentSignal = chart.currentSignal || null;
  const n = series.length;
  const W = 900, priceH = 280, volH = 80, gapH = 12, padTop = 10, padBottom = 16;
  const totalH = priceH + gapH + volH + padBottom;
  const leftPad = 56, rightPad = 8;
  const plotW = W - leftPad - rightPad;

  const allHighs = series.map(s => s.high);
  const allLows = series.map(s => s.low);
  const maVals = [];
  series.forEach(s => { if (s.ma20 != null) maVals.push(s.ma20); if (s.ma60 != null) maVals.push(s.ma60); if (s.ma120 != null) maVals.push(s.ma120); });
  let maxP = Math.max(...allHighs, ...(maVals.length ? maVals : allHighs));
  let minP = Math.min(...allLows, ...(maVals.length ? maVals : allLows));
  const pricePad = (maxP - minP) * 0.06 || 1;
  maxP += pricePad; minP -= pricePad;

  const maxVol = Math.max(...series.map(s => s.volume || 0), 1);

  const xStep = plotW / n;
  const candleW = Math.max(1, xStep * 0.6);
  const xAt = i => leftPad + i * xStep + xStep / 2;
  const yPriceAt = p => padTop + (maxP - p) / (maxP - minP) * (priceH - padTop);
  const volTop = priceH + gapH;
  const yVolAt = v => volTop + volH - (v / maxVol) * volH;

  const fmtAxis = (p) => p >= 1000 ? Math.round(p).toLocaleString('ko-KR') : p.toFixed(2);
  // 차트 위 번호 마커(①②③...)와 아래 패턴 설명의 번호를 동일한 표기로 맞추기 위한 헬퍼
  const circledNum = (i) => (i >= 1 && i <= 20) ? '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳'[i - 1] : `(${i})`;

  // 20일선/60일선/120일선이 현재 주가와 어떤 관계에 있는지(정배열/역배열, 골든·데드크로스)를 종목별로 계산해 설명함
  const buildMaCommentary = () => {
    const last = series[series.length - 1];
    if (last.ma20 == null || last.ma60 == null) return null;
    const price = last.close, ma20 = last.ma20, ma60 = last.ma60, ma120 = last.ma120;
    const has120 = ma120 != null;

    let trendText;
    if (has120) {
      if (price > ma20 && ma20 > ma60 && ma60 > ma120) trendText = '주가가 20일선-60일선-120일선 순으로 위에 놓인 완전 정배열 상태로 단기·중기·장기 추세가 모두 상승세입니다';
      else if (price < ma20 && ma20 < ma60 && ma60 < ma120) trendText = '주가가 20일선-60일선-120일선 순으로 아래에 놓인 완전 역배열 상태로 단기·중기·장기 추세가 모두 하락세입니다';
      else if (price > ma20 && price > ma60 && price > ma120) trendText = '주가가 세 이동평균선보다 모두 위에 있어 전반적으로 반등 흐름이 나타나고 있습니다';
      else if (price < ma20 && price < ma60 && price < ma120) trendText = '주가가 세 이동평균선보다 모두 아래에 있어 전반적으로 조정 흐름이 나타나고 있습니다';
      else trendText = '주가와 이동평균선들이 뒤섞여 있어 방향성이 뚜렷하지 않은 혼조 구간입니다';
    } else {
      if (price > ma20 && ma20 > ma60) trendText = '주가가 20일선, 60일선 순으로 위에 놓인 정배열 상태로 단기·중기 추세가 모두 상승세입니다';
      else if (price < ma20 && ma20 < ma60) trendText = '주가가 20일선, 60일선 순으로 아래에 놓인 역배열 상태로 단기·중기 추세가 모두 하락세입니다';
      else if (price > ma20 && price > ma60) trendText = '주가가 두 이동평균선보다 위에 있어 단기 반등 흐름이 나타나고 있습니다';
      else if (price < ma20 && price < ma60) trendText = '주가가 두 이동평균선보다 아래에 있어 단기 조정 흐름이 나타나고 있습니다';
      else trendText = '주가와 이동평균선이 뒤섞여 있어 방향성이 뚜렷하지 않은 혼조 구간입니다';
    }

    // keyA/keyB 두 이동평균선이 최근 lookback 거래일 내에 교차한 지점을 찾아 골든/데드크로스 여부를 반환
    const findCross = (keyA, keyB, lookback) => {
      const from = Math.max(1, series.length - lookback);
      for (let i = series.length - 1; i >= from; i--) {
        const cur = series[i], prev = series[i - 1];
        if (cur[keyA] == null || cur[keyB] == null || prev[keyA] == null || prev[keyB] == null) continue;
        const curDiff = cur[keyA] - cur[keyB], prevDiff = prev[keyA] - prev[keyB];
        const daysAgo = series.length - 1 - i;
        if (prevDiff <= 0 && curDiff > 0) return { daysAgo, golden: true };
        if (prevDiff >= 0 && curDiff < 0) return { daysAgo, golden: false };
      }
      return null;
    };
    const whenTextOf = (daysAgo) => daysAgo === 0 ? '오늘' : `${daysAgo}거래일 전`;

    const crossMsgs = [];
    const cross2060 = findCross('ma20', 'ma60', Math.min(40, series.length - 1));
    if (cross2060) {
      crossMsgs.push(cross2060.golden
        ? `${whenTextOf(cross2060.daysAgo)} 20일선이 60일선을 아래에서 위로 뚫는 골든크로스가 발생해 단기 반등 신호로 해석될 수 있습니다.`
        : `${whenTextOf(cross2060.daysAgo)} 20일선이 60일선을 위에서 아래로 뚫는 데드크로스가 발생해 단기 약세 신호로 해석될 수 있습니다.`);
    }
    if (has120) {
      const cross60120 = findCross('ma60', 'ma120', Math.min(90, series.length - 1));
      if (cross60120) {
        crossMsgs.push(cross60120.golden
          ? `${whenTextOf(cross60120.daysAgo)} 60일선이 120일선을 아래에서 위로 뚫는 중장기 골든크로스가 발생해 추세가 상승으로 전환될 신호로 해석될 수 있습니다.`
          : `${whenTextOf(cross60120.daysAgo)} 60일선이 120일선을 위에서 아래로 뚫는 중장기 데드크로스가 발생해 추세가 하락으로 전환될 신호로 해석될 수 있습니다.`);
      }
    }
    const crossText = crossMsgs.join(' ');
    return { price, ma20, ma60, ma120, trendText, crossText };
  };

  // 최근 20일 평균 거래량 대비 오늘 거래량이 얼마나 증감했는지, 가격 방향과 결합해 매수/매도 우위를 판단
  const buildVolumeCommentary = () => {
    if (series.length < 21) return null;
    const last = series[series.length - 1];
    const priorVols = series.slice(-21, -1).map(s => s.volume || 0);
    const avgVol = priorVols.reduce((a, b) => a + b, 0) / priorVols.length;
    if (!avgVol) return null;
    const todayVol = last.volume || 0;
    const ratio = todayVol / avgVol;
    const priceUp = last.close >= last.open;

    let signal, reasonText;
    if (ratio >= 1.5 && priceUp) {
      signal = 'buy';
      reasonText = `평소(최근 20일 평균)보다 거래량이 ${ratio.toFixed(1)}배로 크게 늘어난 가운데 주가도 상승해, 실제 자금 유입을 동반한 신뢰도 높은 상승으로 해석됩니다.`;
    } else if (ratio >= 1.5 && !priceUp) {
      signal = 'sell';
      reasonText = `평소보다 거래량이 ${ratio.toFixed(1)}배로 급증한 가운데 주가는 하락해, 매도 물량이 강하게 출회된 약세 신호로 해석됩니다.`;
    } else if (ratio <= 0.6 && priceUp) {
      signal = 'neutral';
      reasonText = `거래량이 평소의 ${Math.round(ratio * 100)}% 수준으로 부진한 채 주가만 상승해, 매수 강도가 약하고 되돌려질 수 있는 신뢰도 낮은 상승입니다.`;
    } else if (ratio <= 0.6 && !priceUp) {
      signal = 'neutral';
      reasonText = `거래량이 평소의 ${Math.round(ratio * 100)}% 수준으로 한산한 채 주가가 하락해, 매도 압력이 크지 않은 완만한 조정으로 해석됩니다.`;
    } else {
      signal = 'neutral';
      reasonText = `거래량이 평소 수준(최근 20일 평균 대비 ${Math.round(ratio * 100)}%)과 큰 차이가 없어 뚜렷한 수급 변화 신호는 보이지 않습니다.`;
    }

    // 최근 5일 평균 거래량 vs 그 이전 15일 평균 거래량으로 거래량 자체의 추세(증가/감소)도 함께 확인
    let trendText = '';
    if (series.length >= 21) {
      const recent5 = series.slice(-5).map(s => s.volume || 0);
      const prior15 = series.slice(-20, -5).map(s => s.volume || 0);
      const recentAvg = recent5.reduce((a, b) => a + b, 0) / recent5.length;
      const priorAvg = prior15.reduce((a, b) => a + b, 0) / prior15.length;
      if (priorAvg > 0) {
        const trendRatio = recentAvg / priorAvg;
        if (trendRatio >= 1.3) trendText = ' 최근 5일 평균 거래량도 직전 대비 늘어나는 추세여서 관심이 쏠리고 있음을 보여줍니다.';
        else if (trendRatio <= 0.7) trendText = ' 최근 5일 평균 거래량은 직전 대비 줄어드는 추세로, 시장의 관심이 식어가고 있을 수 있습니다.';
      }
    }

    return { avgVol, todayVol, ratio, priceUp, signal, reasonText: reasonText + trendText };
  };

  let svg = `<svg viewBox="0 0 ${W} ${totalH}" class="price-chart" preserveAspectRatio="xMidYMid meet">`;

  for (let g = 0; g <= 4; g++) {
    const p = minP + (maxP - minP) * g / 4;
    const y = yPriceAt(p);
    svg += `<line x1="${leftPad}" y1="${y.toFixed(1)}" x2="${W - rightPad}" y2="${y.toFixed(1)}" stroke="#eef2f6" stroke-width="1"/>`;
    svg += `<text x="${leftPad - 6}" y="${(y + 3).toFixed(1)}" font-size="9" fill="#94a3b8" text-anchor="end">${fmtAxis(p)}</text>`;
  }

  // 매수 신호=빨간색, 매도 신호=초록색(국내 증시 관례에 맞춤). 방향 미확정은 회색.
  const patternColors = { buy: '#dc2626', sell: '#16a34a', neutral: '#64748b' };

  // 패턴이 걸친 날짜 구간을 옅은 색 배경 띠로 먼저 깔아(캔들보다 아래 레이어) 어디서 패턴이 발생했는지 한눈에 보이게 함
  // 확정 패턴이 아닌 "유사 패턴(approx)"은 배경/마커를 옅게 표시해 신뢰도 차이를 시각적으로 구분함
  patterns.forEach((p, pIdx) => {
    const color = patternColors[p.signal] || '#475569';
    const idxs = p.points.map(pt => series.findIndex(s => s.date === pt.date)).filter(i => i !== -1);
    if (idxs.length === 0) return;
    const minI = Math.min(...idxs), maxI = Math.max(...idxs);
    const bx = xAt(minI) - xStep / 2, bw = (xAt(maxI) + xStep / 2) - bx;
    svg += `<rect x="${bx.toFixed(1)}" y="${padTop}" width="${bw.toFixed(1)}" height="${(priceH - padTop).toFixed(1)}" fill="${color}" opacity="${p.approx ? 0.05 : 0.08}"/>`;
  });

  series.forEach((s, i) => {
    const x = xAt(i);
    const up = s.close >= s.open;
    const color = up ? '#dc2626' : '#2563eb';
    const yh = yPriceAt(s.high), yl = yPriceAt(s.low), yo = yPriceAt(s.open), yc = yPriceAt(s.close);
    svg += `<line x1="${x.toFixed(1)}" y1="${yh.toFixed(1)}" x2="${x.toFixed(1)}" y2="${yl.toFixed(1)}" stroke="${color}" stroke-width="1"/>`;
    const bodyTop = Math.min(yo, yc), bodyH = Math.max(1, Math.abs(yc - yo));
    svg += `<rect x="${(x - candleW / 2).toFixed(1)}" y="${bodyTop.toFixed(1)}" width="${candleW.toFixed(1)}" height="${bodyH.toFixed(1)}" fill="${color}"/>`;
  });

  const drawMaLine = (key, color) => {
    let d = '';
    series.forEach((s, i) => {
      if (s[key] === null || s[key] === undefined) return;
      const x = xAt(i), y = yPriceAt(s[key]);
      d += (d === '' ? `M${x.toFixed(1)},${y.toFixed(1)}` : ` L${x.toFixed(1)},${y.toFixed(1)}`);
    });
    if (d) svg += `<path d="${d}" fill="none" stroke="${color}" stroke-width="1.4"/>`;
  };
  drawMaLine('ma20', '#f59e0b');
  drawMaLine('ma60', '#7c3aed');
  drawMaLine('ma120', '#0d9488');

  // 패턴 연결선+번호 마커는 맨 위 레이어에 굵고 크게 그려서 캔들에 묻히지 않도록 함
  patterns.forEach((p, pIdx) => {
    const color = patternColors[p.signal] || '#475569';
    const pts = p.points.map(pt => {
      const idx = series.findIndex(s => s.date === pt.date);
      if (idx === -1) return null;
      return { x: xAt(idx), y: yPriceAt(pt.price) };
    }).filter(Boolean);
    const opacity = p.approx ? 0.55 : 1;
    if (pts.length >= 2) {
      const d = pts.map((pt, i) => (i === 0 ? `M${pt.x.toFixed(1)},${pt.y.toFixed(1)}` : ` L${pt.x.toFixed(1)},${pt.y.toFixed(1)}`)).join('');
      // 흰색 언더레이(halo)를 먼저 깔아 캔들/이평선 위에서도 또렷하게 보이도록 함
      svg += `<path d="${d}" fill="none" stroke="white" stroke-width="4.5" stroke-linejoin="round" opacity="${opacity}"/>`;
      svg += `<path d="${d}" fill="none" stroke="${color}" stroke-width="2.2" stroke-dasharray="5,3" stroke-linejoin="round" opacity="${opacity}"/>`;
    }
    pts.forEach((pt, i) => {
      svg += `<circle cx="${pt.x.toFixed(1)}" cy="${pt.y.toFixed(1)}" r="6.5" fill="${color}" stroke="white" stroke-width="1.8" opacity="${opacity}"/>`;
      svg += `<text x="${pt.x.toFixed(1)}" y="${(pt.y + 3.5).toFixed(1)}" font-size="8.5" font-weight="700" fill="white" text-anchor="middle" opacity="${opacity}">${i + 1}</text>`;
    });
    // 패턴 라벨을 첫 지점 위쪽에 작은 태그로 표시 (유사 패턴은 "(유사)" 접미사를 붙여 확정 패턴과 구분)
    if (pts.length > 0) {
      const labelPt = pts[0];
      const labelY = Math.max(padTop + 10, labelPt.y - 14);
      const labelText = p.approx ? `${p.label}(유사)` : p.label;
      svg += `<text x="${labelPt.x.toFixed(1)}" y="${labelY.toFixed(1)}" font-size="10" font-weight="700" fill="${color}" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3" opacity="${opacity}">${escapeHtml(labelText)}</text>`;
    }
  });

  // 현재 시점 캔들 신호는 텍스트 박스뿐 아니라 차트 위 최신 캔들 자리에도 화살표로 표시해 한눈에 보이게 함
  if (currentSignal && n > 0) {
    const csColor = patternColors[currentSignal.signal] || '#64748b';
    const x = xAt(n - 1);
    const last = series[n - 1];
    if (currentSignal.signal === 'buy') {
      const baseY = yPriceAt(last.low) + 16, tipY = baseY - 10;
      svg += `<polygon points="${(x - 6).toFixed(1)},${baseY.toFixed(1)} ${(x + 6).toFixed(1)},${baseY.toFixed(1)} ${x.toFixed(1)},${tipY.toFixed(1)}" fill="${csColor}" stroke="white" stroke-width="1.3"/>`;
      svg += `<text x="${x.toFixed(1)}" y="${(baseY + 12).toFixed(1)}" font-size="9" font-weight="700" fill="${csColor}" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">현재</text>`;
    } else if (currentSignal.signal === 'sell') {
      const baseY = yPriceAt(last.high) - 16, tipY = baseY + 10;
      svg += `<polygon points="${(x - 6).toFixed(1)},${baseY.toFixed(1)} ${(x + 6).toFixed(1)},${baseY.toFixed(1)} ${x.toFixed(1)},${tipY.toFixed(1)}" fill="${csColor}" stroke="white" stroke-width="1.3"/>`;
      svg += `<text x="${x.toFixed(1)}" y="${(baseY - 8).toFixed(1)}" font-size="9" font-weight="700" fill="${csColor}" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">현재</text>`;
    } else {
      const y = yPriceAt(last.high) - 16;
      svg += `<circle cx="${x.toFixed(1)}" cy="${y.toFixed(1)}" r="5.5" fill="${csColor}" stroke="white" stroke-width="1.3"/>`;
      svg += `<text x="${x.toFixed(1)}" y="${(y - 9).toFixed(1)}" font-size="9" font-weight="700" fill="${csColor}" text-anchor="middle" paint-order="stroke" stroke="white" stroke-width="3">현재</text>`;
    }
  }

  series.forEach((s, i) => {
    const x = xAt(i);
    const up = s.close >= s.open;
    const color = up ? '#dc2626' : '#2563eb';
    const y = yVolAt(s.volume || 0);
    svg += `<rect x="${(x - candleW / 2).toFixed(1)}" y="${y.toFixed(1)}" width="${candleW.toFixed(1)}" height="${(volTop + volH - y).toFixed(1)}" fill="${color}" opacity="0.45"/>`;
  });

  const labelCount = 5;
  for (let k = 0; k <= labelCount; k++) {
    const i = Math.round(k * (n - 1) / labelCount);
    const x = xAt(i);
    svg += `<text x="${x.toFixed(1)}" y="${totalH - 2}" font-size="9" fill="#94a3b8" text-anchor="middle">${escapeHtml(series[i].date.slice(5))}</text>`;
  }
  svg += `</svg>`;

  let html = `<div class="chart-legend">
    <span><i class="legend-dot" style="background:#dc2626"></i>상승(양봉)</span>
    <span><i class="legend-dot" style="background:#2563eb"></i>하락(음봉)</span>
    <span><i class="legend-dot" style="background:#f59e0b"></i>20일선</span>
    <span><i class="legend-dot" style="background:#7c3aed"></i>60일선</span>
    <span><i class="legend-dot" style="background:#0d9488"></i>120일선</span>
  </div>`;
  html += svg;

  // 며칠~몇 주 전 스윙 기반 패턴과 달리, 가장 최근 캔들이 지금 이 순간 어떤 신호인지는 항상 표시한다.
  if (currentSignal) {
    const csColor = patternColors[currentSignal.signal] || '#64748b';
    const csBadgeText = currentSignal.signal === 'buy' ? '매수 신호' : (currentSignal.signal === 'sell' ? '매도 신호' : '중립/관망');
    html += `<div class="current-signal-note" style="border-left-color:${csColor}">
      <b>🕯️ 현재 시점(${escapeHtml(currentSignal.date)}) 캔들 분석</b>
      <p><span class="pattern-badge" style="background:${csColor}">${csBadgeText}</span> <b>${escapeHtml(currentSignal.label)}</b></p>
      <p>${escapeHtml(currentSignal.note)}</p>
    </div>`;
  }

  if (patterns.length > 0) {
    html += `<div class="pattern-list">`;
    patterns.forEach(p => {
      const badgeClass = p.signal === 'buy' ? 'pattern-buy' : (p.signal === 'sell' ? 'pattern-sell' : 'pattern-neutral');
      const badgeText = p.signal === 'buy' ? '매수 신호' : (p.signal === 'sell' ? '매도 신호' : '방향 미확정');
      const itemClass = p.approx ? 'pattern-item pattern-approx' : 'pattern-item';
      const finalBadgeText = p.approx ? `${badgeText}(유사)` : badgeText;
      // 차트 위 원 번호(①②③...)가 각각 어느 시점/역할을 가리키는지 설명하는 목록.
      // 순서는 차트에 그려진 번호 마커와 동일하게 p.points 배열 순서를 그대로 따른다.
      let pointsHtml = '';
      if (p.points && p.points.length > 0) {
        const numColor = patternColors[p.signal] || '#475569';
        pointsHtml = `<ol class="pattern-points">` + p.points.map((pt, i) => {
          const roleText = pt.role ? escapeHtml(pt.role) : (pt.type === 'high' ? '고점' : '저점');
          const priceText = pt.price >= 1000 ? Math.round(pt.price).toLocaleString('ko-KR') : pt.price;
          return `<li><span class="pt-num" style="color:${numColor}">${circledNum(i + 1)}</span> ${roleText} <span class="pt-meta">${escapeHtml(pt.date.slice(5))} · ${priceText}</span></li>`;
        }).join('') + `</ol>`;
      }
      html += `<div class="${itemClass}">
        <span class="pattern-badge ${badgeClass}">${finalBadgeText}</span>
        <b>${escapeHtml(p.label)}</b>
        <p>${escapeHtml(p.note)}</p>
        ${pointsHtml}
      </div>`;
    });
    html += `</div>`;
  } else {
    html += `<div class="empty-note">현재 뚜렷한 차트 패턴이 감지되지 않았습니다.</div>`;
  }

  // "오늘 캔들"만 보는 현재 시점 분석과 달리, 최근 90거래일 전체를 훑어 상승·하락샅바/잉태형/반격형/
  // 적삼병·흑삼병 등의 이력을 칩으로 나열한다(2026-08-10 추가). ★=장악형/샛별·석별형/삼병형(핵심 신호).
  const candleHistory = asArray(chart.candlePatternHistory).slice().sort((a, b) => b.date.localeCompare(a.date));
  if (candleHistory.length > 0) {
    const candleChipCls = (p) => p.signal === 'bullish' ? 'cb-scheme-chip-green' : (p.signal === 'bearish' ? 'cb-scheme-chip-darkred' : 'cb-scheme-chip-gray');
    const shown = candleHistory.slice(0, 24);
    html += `<div class="cb-subs-title">🕯️ 캔들패턴 이력 (최근 90거래일, ★=핵심 패턴)</div>
      <div class="cb-scheme-chips">${shown.map(p => `<span class="cb-scheme-chip ${candleChipCls(p)}" title="${escapeHtml(p.note)}">${escapeHtml(p.date.slice(5))} ${escapeHtml(p.pattern)}${p.strong ? ' ★' : ''}</span>`).join('')}</div>
      ${candleHistory.length > shown.length ? `<div class="empty-note">최근 90거래일 중 ${candleHistory.length}건 발생 — 최신 ${shown.length}건만 표시</div>` : ''}`;
  }
  html += `<div class="empty-note profile-source">※ 위 패턴 감지는 규칙 기반 근사치이며 오탐지 가능성이 있는 참고 자료입니다. 투자 조언이 아니며 최종 판단과 책임은 투자자 본인에게 있습니다.</div>`;

  // 매수/매도 신호(현재 시점 캔들 분석 + 위 차트 패턴) 다음에 이동평균선 설명을 배치
  const maInfo = buildMaCommentary();
  if (maInfo) {
    const ma120Html = maInfo.ma120 != null ? ` · <span style="color:#0d9488">120일선 ${fmtAxis(maInfo.ma120)}</span>` : '';
    const titleText = maInfo.ma120 != null ? '이동평균선(20일·60일·120일)이 주가에 미치는 영향' : '이동평균선(20일·60일)이 주가에 미치는 영향';
    const ma120Explain = maInfo.ma120 != null ? ' 120일선은 반년 단위의 장기 추세를 보여주며, 주가가 이 선 아래로 오래 머물면 장기 약세 국면일 가능성이 큽니다.' : '';
    const cross120Explain = maInfo.ma120 != null ? ' 60일선이 120일선을 교차하는 중장기 골든·데드크로스는 20일·60일 교차보다 느리게 나타나지만 추세 전환의 신뢰도가 더 높다고 여겨집니다.' : '';
    html += `<div class="ma-note">
      <b>📐 ${titleText}</b>
      <p class="ma-current">현재가 ${fmtAxis(maInfo.price)} · <span style="color:#f59e0b">20일선 ${fmtAxis(maInfo.ma20)}</span> · <span style="color:#7c3aed">60일선 ${fmtAxis(maInfo.ma60)}</span>${ma120Html}</p>
      <p>${escapeHtml(maInfo.trendText)}.${maInfo.crossText ? ' ' + escapeHtml(maInfo.crossText) : ''}</p>
      <p class="ma-explain">20일선은 최근 한 달 남짓의 평균 매매가로 단기 추세와 지지·저항선 역할을 하고, 60일선은 분기 단위의 중기 추세를 보여줍니다.${ma120Explain} 주가가 이평선 위에 있으면 해당 기간 매수 심리가 우세했다는 뜻이고, 이평선을 뚫고 내려가면 추세 전환 가능성이, 이평선 부근에서 반등하면 지지력이 있다는 신호로 흔히 해석됩니다. 20일선이 60일선을 아래에서 위로 뚫는 골든크로스는 대표적인 매수 신호로, 반대로 위에서 아래로 뚫는 데드크로스는 매도 신호로 해석되지만 둘 다 후행지표이므로 다른 지표와 함께 참고하는 것이 좋습니다.${cross120Explain}</p>
    </div>`;
  }

  const volInfo = buildVolumeCommentary();
  if (volInfo) {
    const volColor = patternColors[volInfo.signal] || '#64748b';
    const volBadgeText = volInfo.signal === 'buy' ? '매수 우위' : (volInfo.signal === 'sell' ? '매도 우위' : '중립/참고');
    html += `<div class="volume-note" style="border-left-color:${volColor}">
      <b>📊 거래량이 주가에 미치는 영향</b>
      <p class="ma-current">오늘 거래량 ${Math.round(volInfo.todayVol).toLocaleString('ko-KR')} · 최근 20일 평균 ${Math.round(volInfo.avgVol).toLocaleString('ko-KR')} · <span style="color:${volColor}">평균 대비 ${Math.round(volInfo.ratio * 100)}%</span></p>
      <p><span class="pattern-badge" style="background:${volColor}">${volBadgeText}</span> ${escapeHtml(volInfo.reasonText)}</p>
      <p class="ma-explain">거래량은 주가 움직임의 신뢰도를 가늠하는 척도입니다. 상승할 때 거래량이 함께 늘면 실제 매수 자금이 유입된 진짜 상승일 가능성이 높고, 반대로 거래량 없이 주가만 오르면 소수의 매매로 만들어진 가짜 상승(속임수)일 위험이 있습니다. 하락 역시 거래량이 실릴수록 매도 심리가 강하다는 뜻이고, 거래량이 급감한 상태에서의 하락은 매도세가 소진돼가는 신호로도 해석됩니다. 다만 거래량은 후행적으로 확인되는 지표이므로, 다른 지표·패턴과 함께 참고하는 것이 좋습니다.</p>
    </div>`;
  }

  container.innerHTML = html;
}

function renderInvestment(data) {
  const ip = data.investmentPoints;
  const card = document.getElementById('investmentCard');
  const box = document.getElementById('investmentBox');
  if (!ip || !ip.available) { card.classList.add('hidden'); return; }
  card.classList.remove('hidden');

  let html = `<div class="investment-headline-badge">💡 ${escapeHtml(ip.headline)}</div>`;

  const strengths = ip.strengths || [];
  if (strengths.length) {
    html += `<ul class="strength-list">`;
    strengths.forEach(s => { html += `<li><span class="strength-check">✓</span>${escapeHtml(s)}</li>`; });
    html += `</ul>`;
  } else {
    html += `<div class="empty-note">회사가 공시한 자료에서 구체적인 강점 요인을 찾지 못했습니다.</div>`;
  }

  html += `<div class="empty-note profile-source">※ 이 요약은 회사가 공시한 사업보고서/재무데이터를 바탕으로 자동 생성되며, 투자 조언이 아닙니다.</div>`;
  box.innerHTML = html;
}

function renderProfile(data) {
  const p = data.profile;
  const card = document.getElementById('profileCard');
  const box = document.getElementById('profileBox');
  if (!p || !p.ok) { card.classList.add('hidden'); return; }
  card.classList.remove('hidden');

  let html = '<div class="profile-facts">';
  if (p.founded) html += `<div class="pf-item"><span class="pf-label">설립</span><span class="pf-val">${escapeHtml(p.founded)}${p.yearsInBusiness !== null && p.yearsInBusiness !== undefined ? ` (업력 ${p.yearsInBusiness}년)` : ''}</span></div>`;
  if (p.ceo) html += `<div class="pf-item"><span class="pf-label">대표이사</span><span class="pf-val">${escapeHtml(p.ceo)}</span></div>`;
  if (p.homepage) {
    // DART/SEC 데이터의 홈페이지 값은 보통 프로토콜 없이 저장되어 있어(예: "www.samsung.com") 링크로 열 때 https://를 붙여준다.
    const homeUrl = /^https?:\/\//i.test(p.homepage) ? p.homepage : `https://${p.homepage}`;
    html += `<div class="pf-item"><span class="pf-label">홈페이지</span><span class="pf-val"><a href="${escapeHtml(homeUrl)}" target="_blank" rel="noopener noreferrer">${escapeHtml(p.homepage)}</a></span></div>`;
  }
  html += '</div>';

  const overviewParas = p.overview || [];
  if (overviewParas.length) {
    html += `<div class="profile-section"><div class="profile-section-title">📝 사업 개요</div>`;
    overviewParas.forEach(para => html += `<p>${escapeHtml(para)}</p>`);
    html += `</div>`;
  }

  const names = p.customerNames || [];
  const notes = p.customerNotes || [];
  if (names.length || notes.length || p.customerSearchUrl) {
    html += `<div class="profile-section"><div class="profile-section-title">🤝 주요 매출처 / 고객</div>`;
    if (names.length) {
      html += `<div class="chip-list">` + names.map(n => `<span class="chip">${escapeHtml(n)}</span>`).join('') + `</div>`;
      if (p.customerSource === 'homepage') {
        html += `<div class="empty-note profile-source">※ 사업보고서에 거래처명이 없어 회사 홈페이지의 고객사/파트너사 소개에서 대신 찾은 값입니다 — 로고 이미지 기반 추정이라 실제와 다르거나 누락될 수 있습니다.</div>`;
      }
    } else if (notes.length) {
      html += `<div class="empty-note">사업보고서에 구체적인 거래처명은 없지만, 관련 언급은 아래와 같습니다.</div>`;
    } else if (p.customerSearchUrl) {
      html += `<div class="empty-note">사업보고서와 회사 홈페이지 어디에서도 구체적인 거래처명을 찾지 못했습니다.</div>
        <a class="dl-btn secondary" href="${p.customerSearchUrl}" target="_blank" rel="noopener">📰 "${escapeHtml(data.name)} 주요 매출처" 뉴스 검색</a>`;
    }
    if (notes.length) {
      html += `<ul class="op-list">` + notes.map(n => `<li>${escapeHtml(n)}</li>`).join('') + `</ul>`;
    }
    html += `</div>`;
  }

  if (p.patents && p.patents.length) {
    html += `<div class="profile-section"><div class="profile-section-title">🔬 특허 · 지식재산권 (원문 언급)</div><ul class="op-list">`;
    p.patents.forEach(pt => html += `<li>${escapeHtml(pt)}</li>`);
    html += `</ul></div>`;
  }

  if (!overviewParas.length && !names.length && !notes.length && !(p.patents && p.patents.length)) {
    html += `<div class="empty-note">사업보고서/10-K 원문에서 관련 내용을 찾지 못했습니다.</div>`;
  }
  if (p.sourceNote) {
    html += `<div class="empty-note profile-source">※ ${escapeHtml(p.sourceNote)} — 원문 발췌이며 요약 오차가 있을 수 있습니다.</div>`;
  }
  box.innerHTML = html;
}

function renderKeyIssues(data) {
  const card = document.getElementById('keyIssuesCard');
  const box = document.getElementById('keyIssuesBox');
  const keyIssues = data.keyIssues || [];
  if (!keyIssues.length) { card.classList.add('hidden'); return; }
  card.classList.remove('hidden');

  let html = `<div class="issue-timeline">`;
  keyIssues.forEach(d => {
    const arrow = d.direction === 'up' ? '▲' : (d.direction === 'down' ? '▼' : '▬');
    const cls = d.direction === 'up' ? 'issue-arrow-up' : (d.direction === 'down' ? 'issue-arrow-down' : 'issue-arrow-flat');
    html += `<div class="issue-item">
      <div class="issue-head">
        <span class="d-date">${escapeHtml(d.date)}</span>
        <span class="issue-arrow ${cls}">${arrow}</span>
        <span class="issue-label">${escapeHtml(d.label)}</span>
        <a href="${escapeHtml(d.url)}" target="_blank" rel="noopener">${escapeHtml(d.title)}</a>
      </div>
      <div class="issue-reason">${escapeHtml(d.reason || '')}</div>
    </div>`;
  });
  html += `</div>`;
  box.innerHTML = html;
}

function renderVerdict(data) {
  const a = data.analysis;
  const n = a.narrative || {};
  let html = `<div class="verdict-head">
    <div class="verdict-score" style="color:${gradeColor(a.grade)}">${fmtScore(a.total)}<span>/100</span></div>
    <div class="verdict-grade">등급 <b style="color:${gradeColor(a.grade)}">${escapeHtml(a.grade)}</b></div>
  </div>`;

  if (n.summary) {
    html += `<p class="verdict-summary">${escapeHtml(n.summary)}</p>`;
  }

  const topPos = (n.positives || []).slice(0, 3);
  const topNeg = (n.negatives || []).slice(0, 3);
  if (topPos.length || topNeg.length) {
    html += `<ul class="verdict-highlights">`;
    topPos.forEach(p => html += `<li><span class="op-tag op-tag-pos">우수</span>${escapeHtml(highlightText(p))}</li>`);
    topNeg.forEach(p => html += `<li><span class="op-tag op-tag-neg">주의</span>${escapeHtml(highlightText(p))}</li>`);
    html += `</ul>`;
    html += `<div class="empty-note">※ 핵심만 추렸습니다. 전체 근거는 아래 "🧭 종합의견"에서 영역별로 확인할 수 있습니다.</div>`;
  }

  html += `<div class="verdict-subtitle">영역별 점수 상세</div>`;
  html += '<table class="score-table"><thead><tr><th>평가 영역</th><th>가중치</th><th>점수</th><th>가중점수</th></tr></thead><tbody>';
  a.scoreTable.forEach(r => {
    html += `<tr>
      <td>${escapeHtml(r.category)}</td>
      <td>${Math.round(r.weight * 100)}%</td>
      <td><span class="mini-chip" style="background:${scoreColor(r.score)}">${fmtScore(r.score)}</span></td>
      <td>${fmtScore(r.weighted)}</td>
    </tr>`;
  });
  html += `<tr class="total-row"><td>합계</td><td>100%</td><td></td><td><b>${fmtScore(a.total)}</b></td></tr>`;
  html += '</tbody></table>';

  document.getElementById('verdictBox').innerHTML = html;
}

function yearHeader(rows) {
  let h = '<table><thead><tr><th>구분</th>';
  rows.forEach(x => h += `<th>${x.year}</th>`);
  h += '</tr></thead><tbody>';
  return h;
}

function buildRows(container, years, market, defs, footnotes) {
  let html = yearHeader(years);
  const nullKeys = [];
  defs.forEach(([label, key, type]) => {
    html += `<tr><td>${label}</td>`;
    let anyNull = false;
    years.forEach(x => {
      const v = x[key];
      if (v === null || v === undefined) anyNull = true;
      let disp;
      if (type === 'amount') disp = fmtAmount(v, market);
      else if (type === 'pct') disp = fmtPctRatio(v);
      else if (type === 'x') disp = fmtX(v);
      else disp = (v === null || v === undefined) ? 'N/A' : v;
      html += `<td class="${type === 'amount' ? signClass(v) : ''}">${disp}</td>`;
    });
    if (anyNull && footnotes && footnotes[key]) nullKeys.push(key);
    html += '</tr>';
  });
  html += '</tbody></table>';
  const seenNotes = new Set();
  nullKeys.forEach(key => {
    const note = footnotes[key];
    if (seenNotes.has(note)) return;
    seenNotes.add(note);
    html += `<div class="empty-note">※ ${escapeHtml(note)}</div>`;
  });
  document.getElementById(container).innerHTML = html;
}

function setScoreChip(id, score) {
  const el = document.getElementById(id);
  if (!el) return;
  el.textContent = fmtScore(score) + '점';
  el.style.background = scoreColor(score);
}

function renderCashflow(data) {
  const a = data.analysis, years = yearsAsc(a);
  const defs = [
    ['매출액', 'revenue', 'amount'],
    ['영업활동현금흐름(OCF)', 'ocf', 'amount'],
    ['CAPEX(설비투자)', 'capex', 'amount'],
    ['FCF(OCF−CAPEX)', 'fcf', 'amount'],
    ['FCF마진', 'fcfMargin', 'pct'],
    ['OCF/순이익(이익의 질)', 'ocfToNi', 'x'],
    ['OCF/부채총계', 'ocfToDebt', 'pct'],
  ];
  if (data.market === 'KR') defs.push(['순현금', 'netCash', 'amount']);
  const revNote = '매출액 N/A: 증권사 등 일부 금융업은 이자수익·수수료수익 등으로 손익을 구분해 표시해 단일 매출액 계정이 없는 경우가 있습니다.';
  const capexNote = 'CAPEX N/A: 해당 연도 투자활동 현금흐름에서 유형/무형자산 취득 내역이 사업보고서에 구분 표시되지 않아 산출되지 않습니다.';
  const fcfMarginNote = 'FCF마진 N/A: 매출액 또는 CAPEX 데이터가 없는 연도라 계산되지 않습니다(위 매출액/CAPEX 안내 참고).';
  buildRows('cashflowTable', years, data.market, defs, {
    revenue: revNote, capex: capexNote, fcf: capexNote, fcfMargin: fcfMarginNote,
  });
  setScoreChip('cfScore', a.categoryScores['현금흐름 건전성']);
}

function renderHealth(data) {
  const a = data.analysis, years = yearsAsc(a);
  const defs = [
    ['자산총계', 'assets', 'amount'],
    ['부채총계', 'liabilities', 'amount'],
    ['자본총계', 'equity', 'amount'],
    ['부채비율', 'debtRatio', 'pct'],
    ['유동비율', 'currentRatio', 'pct'],
    ['자기자본비율', 'equityRatio', 'pct'],
    ['이자보상배율', 'interestCov', 'x'],
  ];
  buildRows('healthTable', years, data.market, defs, {
    currentRatio: '유동비율 N/A: 은행 등 금융업은 재무상태표를 유동/비유동으로 구분하지 않아 산출되지 않습니다.',
  });
  setScoreChip('stScore', a.categoryScores['재무안정성']);
}

function renderProfit(data) {
  const a = data.analysis, years = yearsAsc(a);
  const defs = [
    ['매출액', 'revenue', 'amount'],
    ['영업이익', 'operatingIncome', 'amount'],
    ['경상이익', 'pretaxIncome', 'amount'],
    ['당기순이익', 'netIncome', 'amount'],
    ['순이익률', 'netMargin', 'pct'],
    ['ROE', 'roe', 'pct'],
    ['ROA', 'roa', 'pct'],
  ];
  buildRows('profitTable', years, data.market, defs, {
    revenue: '매출액 N/A: 증권사 등 일부 금융업은 이자수익·수수료수익 등으로 손익을 구분해 표시해 단일 매출액 계정이 없는 경우가 있습니다.',
    netMargin: '순이익률 N/A: 매출액 계정이 없어 계산되지 않습니다(위 매출액 안내 참고).',
  });
  // 수익성/성장성 두 점수 함께 표시
  const pr = a.categoryScores['수익성'], gr = a.categoryScores['성장성'];
  const el = document.getElementById('prScore');
  el.innerHTML = `수익성 ${fmtScore(pr)} · 성장성 ${fmtScore(gr)}`;
  el.style.background = scoreColor(Math.min(pr ?? 100, gr ?? 100));
}

function renderValuation(data) {
  const a = data.analysis, v = a.valuation;
  const cur = data.priceInfo ? data.priceInfo.currency : '';
  const hasPrice = v.price !== null && v.price !== undefined;
  // 배당 지표가 비어있을 때: 주가는 있는데 값이 없으면 무배당으로 간주
  const divStr = (val) => {
    if (val !== null && val !== undefined) return fmtPctRatio(val);
    return hasPrice ? '무배당' : 'N/A';
  };
  const withKrw = (usdVal) => {
    if (usdVal === null || usdVal === undefined || !currentKrwRate) return '';
    return ` <span class="krw-sub">(₩${Math.round(usdVal * currentKrwRate).toLocaleString('ko-KR')})</span>`;
  };
  let perCell = v.per === null && v.eps !== null && v.eps <= 0 ? '적자' : fmtX(v.per);
  // 업종평균 PER은 적자 기업이 많이 섞이면 네이버 쪽 계산이 음수로 나올 수 있어(예: 신규상장/성장주 업종),
  // 그런 경우는 비교 기준으로 의미가 없으므로 표시하지 않는다.
  if (v.sameIndustryPer !== null && v.sameIndustryPer !== undefined && v.sameIndustryPer > 0) {
    perCell += ` <span class="krw-sub">(업종평균 ${fmtX(v.sameIndustryPer)})</span>`;
  }

  const rows = [
    ['현재 주가', hasPrice ? `${fmtNum(v.price)} ${cur}${withKrw(v.price)}` : 'N/A (조회 실패)'],
  ];
  if (v.week52High !== null && v.week52High !== undefined && v.week52Low !== null && v.week52Low !== undefined) {
    rows.push(['52주 최고/최저', `${fmtNum(v.week52High)} / ${fmtNum(v.week52Low)} ${cur}`]);
  }
  rows.push(
    ['EPS(주당순이익)', v.eps === null ? 'N/A' : `${fmtNum(v.eps)}${withKrw(v.eps)}`],
    ['PER', perCell],
    ['PBR', fmtX(v.pbr)],
    ['PSR', fmtX(v.psr)],
    ['배당수익률', divStr(v.divYield)],
    ['배당성향', divStr(v.payout)],
  );
  if (v.targetPrice !== null && v.targetPrice !== undefined && hasPrice) {
    const upside = (v.targetPrice - v.price) / v.price;
    const upsideStr = `${upside >= 0 ? '+' : ''}${(upside * 100).toFixed(1)}%`;
    const upsideColor = upside >= 0 ? '#dc2626' : '#2563eb';
    rows.push(['증권사 평균 목표주가', `${fmtNum(v.targetPrice)} ${cur} <span style="color:${upsideColor};font-weight:600;">(${upsideStr})</span>`]);
  }
  if (v.foreignHoldRate !== null && v.foreignHoldRate !== undefined) {
    rows.push(['외국인 보유율', `${v.foreignHoldRate.toFixed(2)}%`]);
  }

  let html = '<table><tbody>';
  rows.forEach(([k, val]) => html += `<tr><td>${k}</td><td class="val-cell">${val}</td></tr>`);
  html += '</tbody></table>';
  if (v.price === null) html += '<div class="empty-note">현재가를 조회하지 못해 PER·PBR·PSR 등이 계산되지 않았습니다.</div>';
  else if (v.psr === null) html += '<div class="empty-note">PSR N/A: 증권사 등 일부 금융업은 단일 매출액 계정이 없어 계산되지 않습니다.</div>';
  if (data.market === 'KR' && v.targetPrice === null) {
    html += '<div class="empty-note">※ 업종평균 PER·목표주가는 네이버 증권 데이터를 보완용으로 사용하며, 종목에 따라 제공되지 않을 수 있습니다.</div>';
  }
  document.getElementById('valuationTable').innerHTML = html;
  setScoreChip('valScore', a.categoryScores['밸류에이션']);
}

function renderIndicators(data) {
  const a = data.analysis;
  let html = '<table class="indicator-table"><thead><tr><th>영역</th><th>지표</th><th>값</th><th>점수</th></tr></thead><tbody>';
  a.indicators.forEach(ind => {
    let valStr;
    if (ind.value === null || ind.value === undefined) valStr = ind.note ? '—' : 'N/A';
    else if (ind.fmt === 'pct') valStr = fmtPctRatio(ind.value);
    else if (ind.fmt === 'x') valStr = fmtX(ind.value);
    else valStr = Number(ind.value).toFixed(2);

    let scoreCell;
    if (ind.score === null || ind.score === undefined) {
      scoreCell = `<span class="na-note">${escapeHtml(ind.note || 'N/A')}</span>`;
    } else {
      const sub = ind.note ? `<div class="na-sub">${escapeHtml(ind.note)}</div>` : '';
      scoreCell = `<span class="mini-chip" style="background:${scoreColor(ind.score)}">${ind.score}</span>${sub}`;
    }
    html += `<tr title="${escapeHtml(ind.desc || '')}">
      <td class="cat-cell">${escapeHtml(ind.category)}</td>
      <td>${escapeHtml(ind.name)}</td>
      <td class="val-cell">${valStr}</td>
      <td>${scoreCell}</td>
    </tr>`;
  });
  html += '</tbody></table>';
  document.getElementById('indicatorTable').innerHTML = html;
}

function renderFeaturedNews(data) {
  const q = encodeURIComponent(`[특징주] ${data.name}`);
  const url = `https://search.naver.com/search.naver?where=news&query=${q}&sort=1`;
  document.getElementById('featuredNewsLink').innerHTML =
    `<a class="dl-btn secondary" href="${url}" target="_blank" rel="noopener">📰 "[특징주] ${escapeHtml(data.name)}" 뉴스 최신순 보기</a>
     <div class="empty-note profile-source">※ 네이버 뉴스 검색 결과(최신순 정렬)로 바로 연결됩니다.</div>`;
  featuredNewsCard.classList.remove('hidden');
}

function renderDisclosures(data) {
  const list = data.disclosures || [];
  if (list.length === 0) {
    document.getElementById('disclosureList').innerHTML = '<div class="empty-note">최근 공시 내역이 없습니다.</div>';
    return;
  }
  let html = '';
  list.forEach(d => {
    const issueBadge = d.isIssue ? '<span class="issue-badge">이슈</span>' : '';
    html += `<div class="disclosure-item">
      <span class="d-date">${escapeHtml(d.date)}</span>
      ${issueBadge}
      <a href="${escapeHtml(d.url)}" target="_blank" rel="noopener">${escapeHtml(d.title)}</a>
    </div>`;
  });
  document.getElementById('disclosureList').innerHTML = html;
}

const CATEGORY_ICON = {
  '현금흐름 건전성': '💰',
  '재무안정성': '🩺',
  '수익성': '📈',
  '성장성': '🚀',
  '밸류에이션': '💵',
  '동종업계 비교': '🏭',
  '주주환원': '🤝',
  '⚠️ 주요 리스크 이벤트(최우선 확인)': '',
};

function renderOpinion(data) {
  const a = data.analysis;
  const n = a.narrative;
  const container = document.getElementById('opinionText');
  let html = `<div class="opinion-grade"><span class="grade-tag" style="background:${gradeColor(a.grade)}">${escapeHtml(a.grade)}</span><span class="grade-label">총점 ${fmtScore(a.total)}점</span></div>`;

  if (n.summary) {
    html += `<div class="opinion-section"><div class="opinion-section-title">📝 한줄 요약</div><p>${escapeHtml(n.summary)}</p></div>`;
  }

  const cats = n.byCategory || [];
  if (cats.length) {
    html += `<div class="opinion-section"><div class="opinion-section-title">🔎 영역별 상세 설명</div></div>`;
    cats.forEach(c => {
      const total = c.positives.length + c.neutrals.length + c.negatives.length;
      if (!total) return;
      const meta = (c.weight !== null && c.weight !== undefined)
        ? `가중치 ${Math.round(c.weight * 100)}% · <span class="mini-chip" style="background:${scoreColor(c.score)}">${fmtScore(c.score)}점</span>`
        : `<span class="mini-chip" style="background:#94a3b8">참고</span>`;
      html += `<div class="opinion-cat">
        <div class="opinion-cat-head">
          <span class="opinion-cat-name">${(c.category in CATEGORY_ICON ? CATEGORY_ICON[c.category] : '📌')} ${escapeHtml(c.category)}</span>
          <span class="opinion-cat-meta">${meta}</span>
        </div>
        <ul class="op-list">`;
      c.positives.forEach(p => html += `<li><span class="op-tag op-tag-pos">우수</span>${escapeHtml(p)}</li>`);
      c.neutrals.forEach(p => html += `<li><span class="op-tag op-tag-neu">보통</span>${escapeHtml(p)}</li>`);
      c.negatives.forEach(p => html += `<li><span class="op-tag op-tag-neg">주의</span>${escapeHtml(p)}</li>`);
      html += `</ul></div>`;
    });
  }

  html += `<p class="opinion-disclaimer">※ 이 분석은 공개된 재무·시세 데이터를 바탕으로 자동 생성된 참고용 자료이며, 투자 조언이 아닙니다. 투자 판단과 책임은 투자자 본인에게 있습니다.</p>`;
  container.innerHTML = html;
}

function wireDownloads(data) {
  const base = `/api/report?market=${encodeURIComponent(data.market)}&key=${encodeURIComponent(data.corpCode)}`;
  document.getElementById('dlDocx').onclick = () => { window.location.href = base + '&format=docx'; };
  document.getElementById('dlXlsx').onclick = () => { window.location.href = base + '&format=xlsx'; };
}
