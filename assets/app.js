// 모든 페이지가 같이 쓰는 Supabase 연결과 머리글(로그인 상태) 처리
import { createClient } from "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm";

export const CFG = window.SHORTS_CONFIG || {};
export const configured =
  !!CFG.SUPABASE_URL && !CFG.SUPABASE_URL.includes("YOUR-PROJECT") &&
  !!CFG.SUPABASE_ANON_KEY && !CFG.SUPABASE_ANON_KEY.includes("YOUR-ANON");

export const sb = configured
  ? createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY, {
      auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
    })
  : null;

export const $ = (s, el = document) => el.querySelector(s);

export function showMsg(el, text, kind = "info") {
  el.textContent = text;
  el.className = `msg show ${kind}`;
}
export function hideMsg(el) { el.className = "msg"; }

export function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

export function fmtDate(iso) {
  if (!iso) return "-";
  const d = new Date(iso);
  return d.toLocaleString("ko-KR", { year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" });
}
export function fmtSize(n) {
  if (!n && n !== 0) return "";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / 1024 / 1024).toFixed(1)} MB`;
}

// Supabase 오류를 알아듣기 쉬운 말로
export function koError(err) {
  const m = (err && (err.message || err.error_description || String(err))) || "알 수 없는 오류";
  if (/Invalid login credentials/i.test(m)) return "이메일 또는 비밀번호가 맞지 않습니다.";
  if (/Email not confirmed/i.test(m)) return "이메일 인증이 아직 안 되었습니다. 받은편지함의 인증 메일을 눌러 주세요.";
  if (/User already registered/i.test(m)) return "이미 가입된 이메일입니다. 로그인해 주세요.";
  if (/Password should be at least/i.test(m)) return "비밀번호는 6자 이상이어야 합니다.";
  if (/rate limit/i.test(m)) return "요청이 너무 잦습니다. 잠시 뒤 다시 시도해 주세요.";
  if (/Failed to fetch/i.test(m)) return "서버에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요.";
  return m;
}

export async function getSession() {
  if (!sb) return null;
  const { data } = await sb.auth.getSession();
  return data.session;
}

export async function getMember(userId) {
  const { data, error } = await sb.from("members").select("*").eq("id", userId).maybeSingle();
  if (error) throw error;
  return data;
}

// 머리글 오른쪽 버튼: 로그인 전 / 후
export async function renderNav() {
  const box = document.getElementById("nav-right");
  if (!box) return;
  const session = await getSession();
  if (!session) {
    box.innerHTML = `
      <a class="btn" href="login.html">로그인</a>
      <a class="btn btn-primary" href="login.html#signup">사용 신청</a>`;
    return;
  }
  let isAdmin = false, isApprover = false, waiting = 0, pending = 0;
  try { const m = await getMember(session.user.id); isAdmin = !!m?.is_admin; isApprover = !!m?.is_approver; } catch {}
  if (isAdmin) {
    // 관리자: 답변을 기다리는 질문 수
    const { count } = await sb.from("board_posts").select("id", { count: "exact", head: true })
      .eq("answered", false).eq("status", "open");
    waiting = count || 0;
  }
  if (isAdmin || isApprover) {
    // 관리자·승인 담당자: 승인을 기다리는 신청 수
    const { count } = await sb.from("members").select("id", { count: "exact", head: true })
      .eq("approved", false).eq("is_admin", false);
    pending = count || 0;
  }
  const badge = (n) => n ? ` <span class="nav-badge">${n}</span>` : "";
  box.innerHTML = `
    ${isAdmin ? `<a class="btn" href="admin.html">관리자${badge(pending)}</a>`
      : isApprover ? `<a class="btn" href="admin.html">승인 관리${badge(pending)}</a>` : ""}
    <a class="btn" href="board.html">질문 게시판${waiting ? ` <span class="nav-badge">${waiting}</span>` : ""}</a>
    <a class="btn btn-primary" href="download.html">내 다운로드</a>
    <button class="btn" id="logout-btn">로그아웃</button>`;
  document.getElementById("logout-btn").onclick = async () => {
    await sb.auth.signOut();
    location.href = "index.html";
  };
}

export function setupWarning() {
  const w = document.createElement("div");
  w.className = "setup-warn";
  w.innerHTML = "⚠ 아직 Supabase 연결 정보가 없습니다. <code>config.js</code> 에 Project URL 과 anon key 를 넣어 주세요. (배포안내.md 2단계)";
  document.querySelector("main")?.prepend(w);
}
