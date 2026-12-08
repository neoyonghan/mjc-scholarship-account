"use strict";
/* ---------- 학생 신청 화면 (로그인 없이 신청) ---------- */
const F = $("#regForm");
const MAX = 5 * 1024 * 1024;
const TYPES = { "image/jpeg": "jpg", "image/png": "png", "application/pdf": "pdf" };
const EMPTY_DROP = '<span>클릭하여 파일 선택</span><span class="hint">JPG·PNG·PDF, 5MB 이하</span>';
const files = { bankDoc: null };

applyTitle();
$("#retention").textContent = CONFIG.RETENTION;
if (!configOK()) { showConfigBanner(); $("#submitBtn").disabled = true; }

/* 선택 목록 채우기 */
CONFIG.PAY_TYPES.forEach(p => F.payType.add(new Option(p, p)));
CONFIG.BANKS.forEach(b => F.bank.add(new Option(b, b)));
(function () {
  const grp = (label, list, suffix = "") => {
    const g = document.createElement("optgroup"); g.label = label;
    list.forEach(d => g.append(new Option(d + suffix, d + suffix))); return g;
  };
  const etc = document.createElement("optgroup"); etc.label = "기타";
  etc.append(new Option("목록에 없음 (직접 입력)", "__etc"));
  F.dept.append(grp("전문학사과정", CONFIG.DEPTS), grp("학사학위 전공심화과정", CONFIG.DEPTS_ADV, "(전공심화)"),
                grp("조기취업형 계약학과", CONFIG.DEPTS_EARLY, "(조기취업형)"), etc);
  F.dept.addEventListener("change", () => {
    const on = F.dept.value === "__etc";
    F.deptEtc.classList.toggle("hidden", !on);
    if (on) F.deptEtc.focus(); else F.deptEtc.value = "";
  });
})();

/* 사업·대회 목록 (관리자가 등록한 것 중 모집중인 것만 서버가 내려줌) */
let programs = [], programsLoaded = false;
async function loadPrograms() {
  try {
    programs = await SB.select("programs", "select=id,name,pay_type,start_date,end_date,active&order=created_at.desc");
    programs = programs.filter(p => programState(p) === "모집중");     // 화면에서도 한 번 더 확인
    programsLoaded = true;
  } catch (err) { console.warn(err); programs = []; programsLoaded = false; }
  fillPrograms();
}
function fillPrograms() {
  const sel = F.program, type = F.payType.value, keep = sel.value;
  const list = programs.filter(p => p.pay_type === type);
  sel.length = 0;
  if (!type) { sel.add(new Option("지급 구분을 먼저 선택하세요", "")); sel.disabled = true; }
  else if (!programsLoaded) { sel.add(new Option("목록을 불러오지 못했습니다 (새로고침)", "")); sel.disabled = true; }
  else if (!list.length) { sel.add(new Option("모집중인 사업·대회 없음", "")); sel.disabled = true; }
  else {
    sel.add(new Option("선택", ""));
    list.forEach(p => sel.add(new Option(p.name, p.id)));
    sel.disabled = false;
    if (list.some(p => p.id === keep)) sel.value = keep;
  }
  $("#progReq").classList.toggle("hidden", sel.disabled);
  showProgHint();
  loadTeams();
}
function showProgHint() {
  const p = programs.find(x => x.id === F.program.value);
  const type = F.payType.value, none = type && programsLoaded && !programs.some(x => x.pay_type === type);
  $("#progHint").textContent = p ? `신청기간: ${periodText(p)}`
    : none ? "해당 지급 구분에 등록된 사업·대회가 없습니다. 선택 없이 신청할 수 있습니다." : "";
}
F.payType.addEventListener("change", fillPrograms);
F.program.addEventListener("change", () => { showProgHint(); loadTeams(); });

/* 팀명 드롭다운 (목록에서만 선택)
 *  · 기본: config.js 의 TEAMS(엑셀 '팀별 집계' 80팀)를 학부별로 묶어 표시
 *  · 관리자가 그 사업·대회의 팀 목록을 등록했다면 그 목록을 우선 표시 */
let teams = [], teamSeq = 0, teamMode = "cfg";            // "db" = 관리자 등록 목록, "cfg" = 기본 목록
const CFG_TEAMS = (CONFIG.TEAMS || []).map(([college, dept, name], i) => ({ id: "cfg:" + i, college, dept, name }));
const useTeamList = () => teamMode === "db";
function teamOptions(list) {
  const sel = F.teamId, groups = new Map();
  list.forEach(t => { const k = t.college || "기타"; if (!groups.has(k)) groups.set(k, []); groups.get(k).push(t); });  // 학부 순서는 목록 순서대로
  for (const [k, items] of groups) {
    const g = document.createElement("optgroup"); g.label = k;
    items.slice().sort((a, b) => a.name.localeCompare(b.name, "ko"))
      .forEach(t => g.append(new Option(t.dept ? `${t.name}  ·  ${t.dept}` : t.name, t.id)));
    sel.append(g);
  }
}
async function loadTeams() {
  const pid = F.program.disabled ? "" : F.program.value, seq = ++teamSeq, keep = F.teamId.value;
  let dbTeams = [];
  if (pid) {
    try { dbTeams = await SB.select("teams", "select=id,college,dept,name&program_id=eq." + encodeURIComponent(pid) + "&order=name.asc"); }
    catch (err) { console.warn(err); dbTeams = []; }
    if (seq !== teamSeq) return;                         // 그 사이 다른 사업을 고른 경우
  }
  const sel = F.teamId; sel.innerHTML = "";                 // 옵션과 묶음(optgroup) 모두 비움
  if (dbTeams.length) {
    teamMode = "db"; teams = dbTeams;
    sel.add(new Option(`팀 선택 (${teams.length}팀)`, ""));
    teamOptions(teams.slice().sort((a, b) => (a.college || "힣").localeCompare(b.college || "힣", "ko")));
    $("#teamHint").textContent = "이 사업·대회에 등록된 팀입니다. 목록에 우리 팀이 없으면 담당자에게 문의하세요.";
  } else {
    teamMode = "cfg"; teams = CFG_TEAMS;
    sel.add(new Option(`팀 선택 (${teams.length}팀)`, ""));
    teamOptions(teams);
    $("#teamHint").textContent = "";
  }
  if ([...sel.options].some(o => o.value === keep)) sel.value = keep;
  sel.closest(".f").classList.remove("invalid");
}
/* 팀을 고르면 학과가 비어 있을 때 팀의 학과로 채움 */
F.teamId.addEventListener("change", () => {
  const t = teams.find(x => x.id === F.teamId.value);
  if (t && t.dept && !F.dept.value && [...F.dept.options].some(o => o.value === t.dept)) F.dept.value = t.dept;
});
loadTeams();                                             // 기본 팀 목록은 바로 표시
if (configOK()) loadPrograms();

/* 입력 정리 */
F.stuPhone.addEventListener("input", e => e.target.value = fmtPhone(e.target.value));
F.stuId.addEventListener("input", e => e.target.value = digits(e.target.value));
F.account.addEventListener("input", e => e.target.value = e.target.value.replace(/[^\d-]/g, ""));
F.stuName.addEventListener("blur", e => { if (!F.holder.value) F.holder.value = e.target.value.trim(); });

/* 통장 사본 첨부 */
$$(".drop").forEach(d => {
  d.innerHTML = EMPTY_DROP;
  const inp = F[d.dataset.for];
  d.tabIndex = 0; d.setAttribute("role", "button"); d.setAttribute("aria-label", "통장 사본 파일 선택");
  d.addEventListener("click", () => inp.click());
  d.addEventListener("keydown", e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); inp.click(); } });
  inp.addEventListener("change", () => {
    const f = inp.files[0]; if (!f) return;
    if (f.size > MAX) { toast("5MB 이하 파일만 첨부할 수 있습니다."); inp.value = ""; return; }
    if (!TYPES[f.type]) { toast("JPG·PNG·PDF 파일만 가능합니다."); inp.value = ""; return; }
    files[d.dataset.for] = f;
    if (f.type.startsWith("image/")) d.innerHTML = `<img src="${URL.createObjectURL(f)}" alt=""><span class="fname">${esc(f.name)}</span>`;
    else d.innerHTML = `<span style="font-size:28px">📄</span><span class="fname">${esc(f.name)}</span>`;
    d.closest(".f").classList.remove("invalid");
  });
});

function clearExtras() {
  files.bankDoc = null; F.bankDoc.value = "";
  $$(".drop").forEach(d => d.innerHTML = EMPTY_DROP);
  F.deptEtc.classList.add("hidden");
  $$(".invalid").forEach(x => x.classList.remove("invalid"));
}
function resetForm() { F.reset(); clearExtras(); fillPrograms(); }
F.addEventListener("reset", () => setTimeout(() => { clearExtras(); fillPrograms(); }));

/* 제출 */
F.addEventListener("submit", async e => {
  e.preventDefault();
  $$(".invalid").forEach(x => x.classList.remove("invalid"));
  const bad = [];
  const mark = el => { const f = el.closest(".f"); if (f) { f.classList.add("invalid"); bad.push(f); } };
  const v = n => F[n].value.trim();

  if (!v("payType")) mark(F.payType);
  if (!F.program.disabled && !v("program")) mark(F.program);
  if (!v("teamId")) mark(F.teamId);
  if (!/^\d{6,12}$/.test(v("stuId"))) mark(F.stuId);
  if (!v("stuName")) mark(F.stuName);
  if (!v("dept") || (v("dept") === "__etc" && !v("deptEtc"))) mark(F.dept);
  if (!/^01[016789]-?\d{3,4}-?\d{4}$/.test(v("stuPhone"))) mark(F.stuPhone);
  if (v("stuEmail") && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(v("stuEmail"))) mark(F.stuEmail);
  if (!v("bank")) mark(F.bank);
  const accLen = digits(v("account")).length;
  if (accLen < 10 || accLen > 16) mark(F.account);
  if (!v("holder") || v("holder").replace(/\s/g, "") !== v("stuName").replace(/\s/g, "")) mark(F.holder);
  if (!files.bankDoc) mark(F.bankDoc);                  // 통장 사본 필수
  if (!F.agree1.checked) mark(F.agree1);
  if (bad.length) {
    bad[0].scrollIntoView({ behavior: "smooth", block: "center" });
    const first = bad[0].querySelector(".drop, input:not([type=file]):not(.hidden), select");
    if (first) first.focus({ preventScroll: true });
    toast(`입력 내용을 확인하세요. (${bad.length}건)`); return;
  }

  const id = crypto.randomUUID();
  if (v("website")) { showDone(id); return; }           // 자동 입력 프로그램: 저장하지 않음

  const btn = $("#submitBtn"); btn.disabled = true; btn.textContent = "제출 중…";
  try {
    let bankPath = null;
    if (files.bankDoc) {
      bankPath = `${id}/bankbook.${TYPES[files.bankDoc.type]}`;
      await SB.upload(CONFIG.BUCKET, bankPath, files.bankDoc);
    }
    await SB.insert("applications", {
      id, pay_type: v("payType"), program_id: F.program.disabled ? null : (v("program") || null),
      stu_id: v("stuId"), name: v("stuName"),
      team_id: useTeamList() ? v("teamId") : null,
      team: useTeamList() ? null : ((teams.find(t => t.id === v("teamId")) || {}).name || null),
      dept: v("dept") === "__etc" ? v("deptEtc") : v("dept"), grade: v("grade") || null,
      phone: v("stuPhone"), email: v("stuEmail") || null,
      bank: v("bank"), account: v("account"), holder: v("holder"),
      bank_doc_path: bankPath, agreed: true
    });
    let no = null;
    try { no = await SB.rpc("receipt_no", { p_id: id }); } catch (e) { console.warn(e); }
    const pg = F.program.disabled ? null : programs.find(x => x.id === v("program"));
    showDone(id, no, pg ? pg.name : "");
  } catch (err) {
    console.error(err);
    let msg = "제출하지 못했습니다. 잠시 후 다시 시도해 주세요.";
    if (err.message === "BANKDOC_REQUIRED") msg = "통장 사본을 첨부해 주세요.";
    else if (err.message === "TOO_MANY") msg = "같은 학번으로 하루 5회까지 신청할 수 있습니다. 내일 다시 신청하세요.";
    else if (err.message === "TEAM_REQUIRED" || err.message === "TEAM_INVALID") {
      msg = "팀 목록이 바뀌었습니다. 목록을 새로 불러왔으니 팀을 다시 선택해 주세요.";
      loadTeams();
    }
    else if (err.message === "PROGRAM_CLOSED" || err.message === "PROGRAM_MISMATCH") {
      msg = "선택한 사업·대회의 신청이 마감되었거나 변경되었습니다. 목록을 새로 불러왔으니 다시 선택해 주세요.";
      loadPrograms();
    }
    else if (err.status === 413 || /size|large/i.test(err.message)) msg = "파일이 너무 큽니다. 5MB 이하로 줄여 주세요.";
    else if (/mime|type/i.test(err.message)) msg = "JPG·PNG·PDF 파일만 올릴 수 있습니다.";
    else if (err.code === "23514") msg = "입력 형식이 올바르지 않습니다. 내용을 다시 확인해 주세요.";
    else if (err instanceof TypeError) msg = "인터넷 연결을 확인해 주세요.";
    toast(msg, 5000);
  } finally {
    btn.disabled = !configOK(); btn.textContent = "등록 신청";
  }
});

// 접수번호: 서버가 매긴 일련번호(세 자리, 001부터). 번호를 못 받으면 신청 ID 앞 8자리로 대신 표시
const receiptText = (id, no) => (Number(no) > 0 ? String(no).padStart(3, "0") : id.slice(0, 8).toUpperCase());
function showDone(id, no, progName) {   // 접수번호는 사업·대회별 번호
  $("#rcpt").textContent = (progName ? progName + " · " : "") + "접수번호 " + receiptText(id, no) + " · " + loc(new Date().toISOString()).slice(0, 16);
  resetForm();
  $("#formWrap").classList.add("hidden");
  $("#doneWrap").classList.remove("hidden");
  window.scrollTo({ top: 0 });
}
$("#againBtn").addEventListener("click", () => {
  $("#doneWrap").classList.add("hidden");
  $("#formWrap").classList.remove("hidden");
});
