// Shared by both pages: Supabase connection, login, small helpers.
const sb = window.SB_MOCK || supabase.createClient(CONFIG.url, CONFIG.key, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false },
});

const $ = (sel, root = document) => root.querySelector(sel);
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const icon = (n) => (ART.icons[n] || "");
const money = (n) => "$" + Number(n || 0).toLocaleString("en-US");

let serverOffset = 0; // server clock minus device clock, in ms
const nowMs = () => Date.now() + serverOffset;
function syncClock(serverNow) { if (serverNow) serverOffset = new Date(serverNow).getTime() - Date.now(); }

function fmtLeft(ms) {
  if (ms <= 0) return "now";
  const m = Math.ceil(ms / 60000);
  if (m < 60) return m + "m";
  const h = Math.floor(m / 60), r = m % 60;
  if (h < 24) return h + "h" + (r ? " " + r + "m" : "");
  const d = Math.floor(h / 24);
  return d + "d " + (h % 24) + "h";
}
function clock(iso) {
  return new Date(iso).toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", timeZone: "America/New_York" });
}
function shortDate(iso) {
  return new Date(iso).toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "America/New_York" });
}

let toastTimer;
function toast(msg, err = false) {
  document.querySelectorAll(".toast").forEach((t) => t.remove());
  const t = document.createElement("div");
  t.className = "toast" + (err ? " err" : "");
  t.textContent = msg;
  document.body.appendChild(t);
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.remove(), err ? 3600 : 2400);
}

function niceError(e) {
  const m = (e && (e.message || e.error_description)) || String(e);
  if (/Failed to fetch|NetworkError/i.test(m)) return "No connection. Try again in a moment.";
  if (/JWT|token/i.test(m)) return "Your login expired. Please sign in again.";
  return m;
}

const MOODS = {
  "Happy": "+5% pay",
  "In love": "+10% date Fun",
  "Hungry": "Hunger drains 15% faster",
  "Tired": "Work pays 10% less",
  "Sick": "Workouts and hobbies −25%",
  "Stressed": "Fun drains 20% faster",
  "Bored": "Hobbies give half the Fun",
  "Missing you": "Fun drains faster, dates +25%",
  "Grumpy": "Skill gains −10%",
};

// ---- login -------------------------------------------------------------
function renderLogin(root, subtitle, onDone) {
  root.innerHTML = `
  <div class="loginwrap">
    <div class="center"><div style="width:150px">${ART.edris.happy}</div></div>
    <h1>Edris</h1>
    <p>${esc(subtitle)}</p>
    <form id="loginForm" class="card" style="display:flex;flex-direction:column;gap:12px">
      <label>Email<input class="field" type="email" name="email" autocomplete="username" required></label>
      <label>Password<input class="field" type="password" name="password" autocomplete="current-password" required></label>
      <button class="btn big" type="submit">Log in</button>
    </form>
  </div>`;
  $("#loginForm", root).addEventListener("submit", async (ev) => {
    ev.preventDefault();
    const f = new FormData(ev.target), btn = ev.target.querySelector("button");
    btn.disabled = true; btn.textContent = "Logging in…";
    const { error } = await sb.auth.signInWithPassword({ email: f.get("email").trim(), password: f.get("password") });
    if (error) { toast(error.message === "Invalid login credentials" ? "Wrong email or password" : niceError(error), true); btn.disabled = false; btn.textContent = "Log in"; return; }
    onDone();
  });
}

// Make sure someone is logged in with the right role, then call start().
async function boot(root, wantRole, subtitle, start) {
  const { data } = await sb.auth.getSession();
  if (!data.session) return renderLogin(root, subtitle, () => boot(root, wantRole, subtitle, start));
  const { data: role, error } = await sb.rpc("my_role");
  if (error) { toast(niceError(error), true); return renderLogin(root, subtitle, () => boot(root, wantRole, subtitle, start)); }
  if (!role) {
    root.innerHTML = `<div class="loginwrap"><h1>Almost there</h1><p>This login isn't set up for the game yet. Add it to the profiles table in Supabase.</p><button class="btn big w" id="out">Log out</button></div>`;
    $("#out").onclick = async () => { await sb.auth.signOut(); location.reload(); };
    return;
  }
  if (role !== wantRole) { location.replace(role === "edris" ? "edris.html" : "index.html"); return; }
  start();
}

// Live updates: refetch when anything relevant changes.
// Only listen to tables the other person changes, so our own reads never trigger a reload loop.
function subscribeLive(tables, onChange) {
  if (!sb.channel) return;
  let t;
  const kick = () => { clearTimeout(t); t = setTimeout(onChange, 300); };
  const ch = sb.channel("live");
  tables.forEach((table) =>
    ch.on("postgres_changes", { event: "*", schema: "public", table }, kick));
  ch.subscribe();
}

function barsHTML(st) {
  const b = (k, ic, col, bg, v) => `<div class="bar ${v < 25 ? "low" : ""}" title="${k}" style="color:${col}">${icon(ic)}<div class="track" style="background:${bg}"><div class="fill" style="width:${Math.max(0, Math.min(100, v))}%;background:${col}"></div></div></div>`;
  return `<div class="bars">${b("Hunger", "hunger", "#F2933A", "#FDE7D2", st.hunger)}${b("Thirst", "thirst", "#3E96EE", "#DCEEFF", st.thirst)}${b("Fun", "fun", "#EC5FA6", "#FFE0EA", st.fun)}</div>`;
}
const health = (st) => Math.round((Number(st.hunger) + Number(st.thirst) + Number(st.fun)) / 3);

function edrisFace(S) {
  const st = S.state;
  if (st.sick || S.poisoned) return "sick";
  if (S.night && !S.awake) return "sleepy";
  if (st.hunger < 25) return "hungry";
  if (st.thirst < 25) return "thirsty";
  if (st.fun < 25) return "bored";
  if (st.fun >= 75) return "happy";
  return "content";
}

const TOMB = `<svg viewBox="0 0 240 230" role="img" aria-label="Tombstone"><g fill="#211611" stroke="#3B2A22" stroke-width="3"><ellipse cx="120" cy="34" rx="44" ry="20"></ellipse></g><ellipse cx="120" cy="14" rx="34" ry="7" fill="none" stroke="#FFD95E" stroke-width="5"></ellipse><path d="M60 210 V110 Q60 58 120 58 Q180 58 180 110 V210 Z" fill="#C9CED8" stroke="#3B2A22" stroke-width="3.5" stroke-linejoin="round"></path><path d="M150 70 Q176 84 176 120 V210 H158 V116 Q158 86 150 70 Z" fill="#AEB4C2"></path><text x="120" y="128" text-anchor="middle" font-family="Fredoka,sans-serif" font-weight="700" font-size="26" fill="#3B2A22">EDRIS</text><path d="M30 212 q90 -16 180 0 v10 H30 z" fill="#7BC47F" stroke="#3B2A22" stroke-width="3" stroke-linejoin="round"></path></svg>`;
