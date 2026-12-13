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

// ---- Edris, assembled from layers: outfit for his job, arms by Strength, glasses, paint, beanie ----
const KHAKI = ["#CDB38A", "#B89C70", "#DCC6A0"], DARK = ["#34353D", "#25262C", "#4A4B55"], DENIM = ["#A3C1DE", "#86A6C6", "#B6CFE6"];
const WHITE = ["#F4F6FA", "#D9DEE8"], NAVY = ["#2E3A59", "#232C45", "#3B4A6E"], BLACKSHOE = "#2B2433";
const CASUAL = { s: ["#34353D", "#25262C"], p: DENIM, panther: true };
const scrubs = (a, b) => ({ s: [a, b], p: [a, b, a], vneck: b, body: ["vneck"] });
const suit = (a, b, tie) => ({ s: [a, b], p: [a, b, a], body: ["suit", "tie"], tie, shoe: BLACKSHOE });
const coverall = (a, b, head, hat) => ({ s: [a, b], p: [a, b, a], body: ["zip"], head, hat });
const UNIFORMS = {
  janitor: { ...coverall("#5E86A8", "#4B6E8C"), body: ["zip", "nametag"] },
  mcdonalds: { s: ["#D93A3A", "#B52D2D"], p: DARK, head: "cap", hat: ["#D93A3A", "#FFD95E"], body: ["nametag"] },
  qamaria: { s: ["#F2E3C9", "#DCC8A8"], p: DARK, body: ["apron"], apron: "#7A4A2E" },
  cashier: { s: ["#3E6FD8", "#2F58B0"], p: KHAKI, body: ["nametag"] },
  retail: { s: ["#E5484D", "#C23A3F"], p: KHAKI, body: ["nametag"] },
  bagger: { s: ["#3FAF6A", "#2F8F55"], p: KHAKI, body: ["apron", "nametag"], apron: "#2F7A4E" },
  barista: { s: WHITE, p: DARK, body: ["apron"], apron: "#2F7A4E" },
  delivery: { s: ["#8A5A3A", "#6F4730"], p: ["#8A5A3A", "#6F4730", "#9C6C4A"], head: "cap", hat: ["#8A5A3A", "#6F4730"] },
  lifeguard: { s: ["#E5484D", "#C23A3F"], p: ["#E5484D", "#C23A3F", "#F06A6E"], body: ["whistle"] },
  tutor: { s: ["#BFD7F2", "#9FBBE0"], p: KHAKI, body: ["tie"], tie: "#26324F" },
  dental_recep: { ...scrubs("#3FA7A0", "#2E8A84"), body: ["vneck", "nametag"] },
  line_cook: { s: WHITE, p: DARK, body: ["apron"], apron: "#C9CED8" },
  bank_teller: suit(...NAVY.slice(0, 2), "#B52D2D"),
  forklift: { s: ["#7A7F8C", "#62666F"], p: DENIM, body: ["vest"], head: "hardhat", hat: ["#FFD95E"] },
  mechanic: coverall("#34497A", "#283A63", "cap", ["#34497A", "#283A63"]),
  elec_apprentice: coverall("#3E6FD8", "#2F58B0", "hardhat", ["#FFD95E"]),
  personal_trainer: { s: ["#3FAF6A", "#2F8F55"], p: ["#2B2433", "#1E1926", "#3A3346"], body: ["whistle"] },
  real_estate: suit("#4A4B55", "#34353D", "#E5484D"),
  tattoo: { s: ["#26222C", "#1A1720"], p: DARK },
  chef: { s: WHITE, p: DARK, body: ["zip"], head: "chef" },
  teacher: { s: ["#BFD7F2", "#9FBBE0"], p: KHAKI, body: ["tie"], tie: "#B52D2D" },
  plumber: coverall("#3E6FD8", "#2F58B0", "cap", ["#E5484D", "#B52D2D"]),
  electrician: coverall("#34497A", "#283A63", "hardhat", ["#FFD95E"]),
  police: { s: ["#26324F", "#1D2740"], p: ["#26324F", "#1D2740", "#34436A"], head: "police", body: ["badge"], shoe: BLACKSHOE },
  paralegal: suit(...NAVY.slice(0, 2), "#6D3FD8"),
  firefighter: { s: ["#C9A66B", "#B08E55"], p: ["#C9A66B", "#B08E55", "#D6B67E"], head: "fire", body: ["stripes"], shoe: BLACKSHOE },
  detective: { s: ["#B8935C", "#9C7A48"], p: DARK, head: "fedora", body: ["suit"], shoe: BLACKSHOE },
  music_producer: { ...CASUAL, head: "headphones" },
  nurse: { ...scrubs("#3FA7A0", "#2E8A84"), body: ["vneck", "steth", "nametag"] },
  accountant: suit(...NAVY.slice(0, 2), "#3FAF6A"),
  architect: { s: ["#BFD7F2", "#9FBBE0"], p: KHAKI, head: "hardhat", hat: ["#F4F6FA"] },
  software_eng: { ...CASUAL, head: "headphones" },
  pilot: { s: WHITE, p: ["#26324F", "#1D2740", "#34436A"], head: "pilot", body: ["tie"], tie: "#26324F", shoe: BLACKSHOE },
  pharmacist: { s: WHITE, p: ["#3FA7A0", "#2E8A84", "#5BBDB6"], vneck: "#3FA7A0", body: ["vneck", "nametag"] },
  pro_athlete: { s: ["#6D3FD8", "#5730B8"], p: ["#6D3FD8", "#5730B8", "#8455EA"], body: ["number"] },
  film_director: { s: ["#26222C", "#1A1720"], p: DARK, head: "beret" },
  lawyer: suit("#34353D", "#25262C", "#6D3FD8"),
  professor: { ...suit("#8C6A44", "#735535", "#3E8E50"), glasses: true },
  dentist: { s: WHITE, p: ["#3FA7A0", "#2E8A84", "#5BBDB6"], vneck: "#3FA7A0", body: ["vneck", "steth"] },
  mech_engineer: { s: ["#BFD7F2", "#9FBBE0"], p: KHAKI, head: "hardhat", hat: ["#F4F6FA"], body: ["vest"] },
  doctor: { s: WHITE, p: ["#3FA7A0", "#2E8A84", "#5BBDB6"], vneck: "#3FA7A0", body: ["vneck", "steth"] },
  surgeon: { s: ["#4C9F70", "#3D8559"], p: ["#4C9F70", "#3D8559", "#5FB283"], vneck: "#3D8559", body: ["vneck"], head: "scrub", hat: ["#4C9F70"] },
  astronaut: { s: WHITE, p: [WHITE[0], WHITE[1], "#E9EDF3"], body: ["patch", "zip"], shoe: "#C9CED8" },
};
function lookFor(S) {
  const st = S.state, owned = S.owned || [];
  const u = UNIFORMS[st.job_id] || CASUAL;
  const s = st.strength || 0, c = st.creativity || 0;
  return {
    u,
    arms: s >= 75 ? "buff" : s >= 50 ? "strong" : s >= 25 ? "mid" : "thin",
    glasses: u.glasses || owned.includes("masters") || owned.includes("phd"),
    smudges: c >= 30,
    beanie: c >= 60 && !u.head,
  };
}
function edrisLayers(expr, look) {
  const E = ART.ed, L = look || { u: CASUAL, arms: "thin" }, u = L.u || CASUAL;
  const sick = expr === "sick";
  let out = E.legs + E.pants + (u.pocket === false ? "" : E.pocket) + E.torso + (u.panther ? E.panther : "") +
    (u.body || []).map((b) => ART.edBody[b] || "").join("") + E.arms[L.arms || "thin"] + (L.smudges ? ART.edBody.smudges : "") +
    E.neck + E.hairBack + E.head + E.hairFront + E.ears + (E.faces[expr] || E.faces.content) +
    (L.glasses ? ART.edHead.glasses : "") + (u.head ? ART.edHead[u.head] : L.beanie ? ART.edHead.beanie : "");
  const tok = {
    S1: u.s[0], S2: u.s[1], P1: u.p[0], P2: u.p[1], P3: u.p[2] || u.p[0],
    SK: sick ? "#8E8B5C" : "#8B5A3C", SKD: sick ? "#74714A" : "#74472E", SHOE: u.shoe || "#fff",
    HAT: (u.hat || [])[0] || "#26222C", HAT2: (u.hat || [])[1] || (u.hat || [])[0] || "#26222C",
    APRON: u.apron || "#7A4A2E", TIE: u.tie || "#B52D2D", VNECK: u.vneck || "#2E8A84", COAT: "#F4F6FA",
  };
  return out.replace(/%%(\w+)%%/g, (_, k) => tok[k] || "#000");
}
function drawEdris(expr, look, label = "Edris") {
  return `<svg viewBox="0 0 200 282" role="img" aria-label="${label}">${ART.ed.shadow}${edrisLayers(expr, look)}</svg>`;
}
function drawDesk(kind, look) {
  const D = ART.deskParts, sk = "#8B5A3C";
  return `<svg viewBox="-10 0 220 282" role="img" aria-label="Edris at his desk">${D.chair}${edrisLayers("reading", look)}${D.desk}${kind === "study" ? D.book : D.pad}${D.hands.replace(/%%SK%%/g, sk)}</svg>`;
}

// ---- sound & vibration (off unless she turns it on) ----
const Sfx = {
  on: () => localStorage.getItem("sfx") === "1",
  set(v) { localStorage.setItem("sfx", v ? "1" : "0"); if (v) this.play("pop"); },
  ctx: null,
  tone(freq, start, dur, type = "sine", vol = 0.18) {
    const c = this.ctx, o = c.createOscillator(), g = c.createGain();
    o.type = type; o.frequency.value = freq; g.gain.setValueAtTime(vol, c.currentTime + start);
    g.gain.exponentialRampToValueAtTime(0.001, c.currentTime + start + dur);
    o.connect(g); g.connect(c.destination); o.start(c.currentTime + start); o.stop(c.currentTime + start + dur + 0.02);
  },
  play(name) {
    if (!this.on()) return;
    try {
      this.ctx = this.ctx || new (window.AudioContext || window.webkitAudioContext)();
      if (this.ctx.state === "suspended") this.ctx.resume();
      if (name === "chomp") { this.tone(220, 0, 0.08, "square", 0.08); this.tone(180, 0.12, 0.08, "square", 0.08); this.tone(240, 0.24, 0.08, "square", 0.07); }
      if (name === "cash") { this.tone(1046, 0, 0.12, "triangle"); this.tone(1568, 0.1, 0.3, "triangle"); }
      if (name === "pop") this.tone(660, 0, 0.09, "sine", 0.15);
      if (name === "buzz") { this.tone(880, 0, 0.1, "sine", 0.12); this.tone(1175, 0.12, 0.14, "sine", 0.12); }
      if (name === "love") { [523, 659, 784, 1046].forEach((f, i) => this.tone(f, i * 0.12, 0.25, "triangle", 0.12)); }
    } catch (e) {}
    const vib = { chomp: [30, 40, 30], cash: [40, 60, 80], buzz: [120, 80, 120], pop: [15], love: [60, 60, 60, 60, 200] }[name];
    if (vib && navigator.vibrate) navigator.vibrate(vib);
  },
};
