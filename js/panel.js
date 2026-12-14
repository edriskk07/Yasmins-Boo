// Edris's control panel.
const root = $("#app");
let S = null, CAT = {}, LIST = [];
let busy = false;
let toolsOpen = false, resetArmed = false;
let draft = null;   // tuning changes not saved yet
const KNOBS = [
  ["hunger_rate", "Hunger drains", "How fast Hunger goes down"],
  ["thirst_rate", "Thirst drains", "How fast Thirst goes down"],
  ["fun_rate", "Fun drains", "How fast Fun goes down"],
  ["price_food", "Food & drink prices", "On top of all prices"],
  ["price_all", "All prices", "Shop, school, gyms, dates, rent"],
  ["pay_rate", "Job pay", "What every shift pays"],
];

async function load() {
  const [{ data: cat, error: e1 }, { data: st, error: e2 }] = await Promise.all([
    LIST.length ? Promise.resolve({ data: LIST }) : sb.from("catalog").select("*").order("kind").order("sort"),
    sb.rpc("get_state"),
  ]);
  if (e1 || e2) return toast(niceError(e1 || e2), true);
  LIST = cat; CAT = Object.fromEntries(cat.map((c) => [c.id, c]));
  S = st; syncClock(S.now);
  const [{ data: msgs }, { data: logs }] = await Promise.all([
    sb.from("messages").select("*").order("created_at", { ascending: true }).limit(200),
    sb.from("log").select("*").order("created_at", { ascending: false }).limit(40),
  ]);
  S.msgs = msgs || []; S.logs = logs || [];
  render();
  if (S.unread) sb.rpc("mark_read");
}
async function act(fn, args, ok) {
  if (busy) return; busy = true;
  const { error } = await sb.rpc(fn, args);
  busy = false;
  if (error) return toast(niceError(error), true);
  if (ok) toast(ok);
  await load();
}

function render() {
  const keep = $("#msgInput")?.value || "";
  const alive = S.alive, st = S.state, a = S.activity;
  let status = "";
  if (!alive && !S.last_run) status = `<div class="card"><div class="name">Waiting for Yasmin</div><div class="meta">Edris's first life starts the first time she logs in.</div></div>`;
  else if (!alive) status = `<div class="card dark" style="color:#fff"><div class="name">Edris is ${S.last_run?.end_reason === "won" ? "married!" : S.last_run?.end_reason === "evicted" ? "evicted" : "dead"}</div><div class="meta" style="color:#D8CFF2">${esc(S.last_run?.summary?.cause || "")} · waiting for Yasmin to start a new life</div></div>`;
  else {
    const where = a && new Date(a.ends_at).getTime() > nowMs() ? `${a.kind === "work" ? "At work: " : a.kind === "date" ? "On a date: " : ""}${esc(CAT[a.ref_id]?.name)} · back ${clock(a.ends_at)}` : S.night && !S.awake ? "Asleep" : "Home";
    status = `<div class="card" style="display:flex;flex-direction:column;gap:8px">
      <div class="row" style="justify-content:space-between"><span class="meta">YOU IN HER GAME · DAY ${S.day}</span><span class="name" style="font-size:16px">${money(st.money)}</span></div>
      ${barsHTML(st)}
      <div class="chips"><span class="chip c-no">${where}</span><span class="chip c-k">K ${st.knowledge}</span><span class="chip c-c">C ${st.creativity}</span><span class="chip c-s">S ${st.strength}</span>${st.job_id ? `<span class="chip c-ok">${esc(CAT[st.job_id]?.name)}</span>` : ""}${st.sick || S.poisoned ? `<span class="chip c-bad">Sick</span>` : ""}</div></div>`;
  }
  const cur = S.mood && new Date(S.mood.expires_at).getTime() > nowMs() ? S.mood : null;
  const moods = Object.entries(MOODS).map(([m, e]) => `<button class="${cur && cur.mood === m ? "on" : ""}" data-mood="${esc(m)}" style="border:2.5px solid var(--ol);border-radius:14px;padding:7px 5px;background:${cur && cur.mood === m ? "var(--purple)" : "#fff"};color:${cur && cur.mood === m ? "#fff" : "var(--ink)"};display:flex;flex-direction:column;align-items:center;gap:1px"><span class="fred" style="font-size:14.5px;font-weight:600">${m}</span><span style="font-size:10.5px;font-weight:800;opacity:.85;font-family:Nunito">${e}</span></button>`).join("");
  const foods = LIST.filter((c) => c.kind === "food" || c.kind === "drink");
  const crave = S.craving ? `<div class="chip c-warn" style="font-size:12.5px">Current: ${esc(CAT[S.craving.item_id]?.name)} · ${fmtLeft(new Date(S.craving.expires_at) - nowMs())} left</div>` : "";
  root.innerHTML = `<main class="main" style="background:#F1ECFF"><div class="pad">
    <div class="row"><div class="face" style="width:52px;height:52px">${alive ? drawEdris(edrisFace(S), lookFor(S)) : ART.edris.sleepy}</div><div class="grow"><div class="name" style="font-size:23px">Edris panel</div><div class="meta" style="color:#2F8A4E">${lastSeen()}</div></div><button class="btn sm w" id="logout">Log out</button></div>
    ${status}
    <a class="btn big" href="view.html" style="text-decoration:none">${icon("mood")} Watch her screen (view only)</a>
    <div class="row" style="justify-content:space-between"><span class="name" style="font-size:18px">Your mood</span><span class="meta" style="color:#8F1A55">${cur ? `${esc(cur.mood)} · ends ${clock(cur.expires_at)}` : "None set"}</span></div>
    <div class="grid3">${moods}</div>
    ${cur ? `<button class="btn sm w" data-clear>Clear mood</button>` : ""}
    <div class="name" style="font-size:18px">Post a craving</div>
    ${crave}
    <form class="row" id="craveForm" style="gap:8px"><select class="field" name="item" style="flex:2">${foods.map((c) => `<option value="${c.id}">${esc(c.name)}</option>`).join("")}</select><select class="field" name="h" style="flex:1">${[1, 2, 3, 4, 6, 8, 12].map((h) => `<option value="${h}" ${h === 3 ? "selected" : ""}>${h}h</option>`).join("")}</select><button class="btn o" ${alive ? "" : "disabled"}>Post</button></form>
    <div class="name" style="font-size:18px">Messages</div>
    <div class="card" style="display:flex;flex-direction:column;gap:7px;max-height:300px;overflow-y:auto" id="thread">${S.msgs.map((m) => `<div class="msg ${m.sender === "edris" ? "me" : "them"}">${esc(m.body)}<small>${clock(m.created_at)}</small></div>`).join("") || `<div class="empty">No messages yet.</div>`}</div>
    <form class="row" id="msgForm" style="gap:8px"><input class="field" id="msgInput" name="body" maxlength="500" placeholder="Message Yasmin…" autocomplete="off"><button class="btn" style="width:50px;height:46px" aria-label="Send">${icon("send")}</button></form>
    <details class="card" ${toolsOpen ? "open" : ""} id="tools" style="background:#FFF4D1"><summary class="name" style="font-size:16px;cursor:pointer">Test tools (only you can see these)</summary>
      <div class="chips" style="margin-top:8px;gap:6px">
        <button class="btn sm y" data-dev="give500" ${alive ? "" : "disabled"}>+ $500</button>
        <button class="btn sm y" data-dev="give5000" ${alive ? "" : "disabled"}>+ $5,000</button>
        <button class="btn sm b" data-dev="fill" ${alive ? "" : "disabled"}>Fill all bars</button>
        <button class="btn sm" data-dev="finish" ${alive ? "" : "disabled"}>Finish everything in progress</button>
        <button class="btn sm r" data-dev="reset">${resetArmed ? "Tap again to wipe everything" : "Reset game"}</button>
      </div><div class="meta" style="margin-top:6px">Reset deletes every life, message and mood. There's no undo.</div>
      <div class="name" style="font-size:16px;margin-top:14px">Skip time</div>
      <div class="meta">Fast-forwards the game: shifts and dates finish, school completes, food spoils, rent comes due, and his bars drain like real time passed. Tap Fill all bars first if you only want timers done.</div>
      <div class="chips" style="margin-top:8px;gap:6px">${[[10, "+10 min"], [60, "+1 hr"], [240, "+4 hr"], [720, "+12 hr"], [1440, "+1 day"]].map(([m, l]) => `<button class="btn sm w" data-skip="${m}" ${alive ? "" : "disabled"}>${l}</button>`).join("")}</div>
      <div class="name" style="font-size:16px;margin-top:14px">Game tuning</div>
      <div class="meta">1× is normal. Changes apply right away for Yasmin.</div>
      <div style="display:flex;flex-direction:column;gap:6px;margin-top:8px">${tuningRows()}</div>
      <div class="row" style="margin-top:10px;gap:8px"><button class="btn sm" data-tune="save" ${dirty() ? "" : "disabled"}>Save changes</button><button class="btn sm w" data-tune="normal">Back to normal</button></div>
    </details>
    <div class="name" style="font-size:18px">Activity</div>
    <div class="card" style="display:flex;flex-direction:column;gap:6px">${S.logs.map((l) => `<div class="row" style="font-size:13px;font-weight:700"><span style="width:9px;height:9px;border-radius:50%;flex:none;border:1.5px solid var(--ol);background:${l.actor === "edris" ? "#6D3FD8" : l.actor === "yasmin" ? "#EC5FA6" : "#F2933A"}"></span><span class="grow">${esc(l.text)}</span><span class="meta">${clock(l.created_at)}</span></div>`).join("") || `<div class="empty">Nothing yet.</div>`}</div>
  </div></main>`;
  const th = $("#thread"); th.scrollTop = th.scrollHeight;
  $("#msgInput").value = keep;
  $("#logout").onclick = async () => { await sb.auth.signOut(); location.reload(); };
  root.querySelectorAll("[data-mood]").forEach((b) => (b.onclick = () => act("set_mood", { p_mood: b.dataset.mood }, "Mood set for 8 hours")));
  const cl = $("[data-clear]"); if (cl) cl.onclick = () => act("set_mood", { p_mood: null }, "Mood cleared");
  $("#craveForm").onsubmit = (e) => { e.preventDefault(); act("post_craving", { p_item: e.target.item.value, p_hours: Number(e.target.h.value) }, "Craving posted"); };
  $("#tools").ontoggle = (e) => { toolsOpen = e.target.open; };
  root.querySelectorAll("[data-skip]").forEach((b) => (b.onclick = () => {
    const m = Number(b.dataset.skip);
    act("dev_skip", { p_minutes: m }, `Skipped ahead ${m >= 1440 ? "1 day" : m >= 60 ? m / 60 + "h" : m + " min"}`);
  }));
  root.querySelectorAll("[data-step]").forEach((b) => (b.onclick = () => {
    const [k, d] = b.dataset.step.split(":"); draft = { ...tuneVals() };
    if (k === "fire_hours") draft.fire_hours = Math.max(2, Math.min(96, (+draft.fire_hours || 12) + Number(d) * 2));
    else draft[k] = Math.max(0.25, Math.min(4, Math.round(((+draft[k] || 1) + Number(d) * 0.25) * 100) / 100));
    render();
  }));
  root.querySelectorAll("[data-tune]").forEach((b) => (b.onclick = async () => {
    const k = b.dataset.tune;
    if (k === "fire") { draft = { ...tuneVals(), fire_enabled: !tuneVals().fire_enabled }; return render(); }
    if (k === "normal") draft = { hunger_rate: 1, thirst_rate: 1, fun_rate: 1, price_food: 1, price_all: 1, pay_rate: 1, fire_enabled: true, fire_hours: 12 };
    const body = {}; ["hunger_rate", "thirst_rate", "fun_rate", "price_food", "price_all", "pay_rate", "fire_enabled", "fire_hours"].forEach((x) => (body[x] = tuneVals()[x]));
    draft = null;
    await act("dev_settings", { p: body }, k === "normal" ? "Everything back to normal" : "Saved. Yasmin's game uses the new settings now.");
  }));
  root.querySelectorAll("[data-dev]").forEach((b) => (b.onclick = () => {
    const k = b.dataset.dev;
    if (k === "reset") {
      if (!resetArmed) { resetArmed = true; render(); setTimeout(() => { resetArmed = false; if (S) render(); }, 4000); return; }
      resetArmed = false; return act("dev_reset", {}, "Game reset. Yasmin starts fresh next time she opens it.");
    }
    if (k === "give500") return act("dev_give", { p_amount: 500 }, "+$500");
    if (k === "give5000") return act("dev_give", { p_amount: 5000 }, "+$5,000");
    if (k === "fill") return act("dev_fill", {}, "Bars filled");
    if (k === "finish") return act("dev_finish", {}, "Everything finished");
  }));
  $("#msgForm").onsubmit = (e) => { e.preventDefault(); const v = e.target.body.value.trim(); if (!v) return; e.target.body.value = ""; act("send_message", { p_body: v }); };
}
function tuneVals() { return draft || (S && S.settings) || {}; }
function dirty() { return !!draft && JSON.stringify(draft) !== JSON.stringify(S.settings); }
function tuningRows() {
  const v = tuneVals(), step = (k, d) => `<button class="btn sm w" data-step="${k}:${d}" style="width:38px;padding:0">${d > 0 ? "+" : "−"}</button>`;
  const rows = KNOBS.map(([k, label, hint]) => `<div class="row" style="gap:6px"><div class="grow"><div class="name" style="font-size:14px">${label}</div><div class="meta" style="font-size:11px">${hint}</div></div>${step(k, -1)}<span class="name" style="width:52px;text-align:center;font-size:16px;${+v[k] !== 1 ? "color:#7A4BDB" : ""}">${(+v[k] || 1).toFixed(2).replace(/\.?0+$/, "")}×</span>${step(k, 1)}</div>`).join("");
  return rows + `<div class="row" style="gap:6px;margin-top:4px"><div class="grow"><div class="name" style="font-size:14px">Getting fired</div><div class="meta" style="font-size:11px">Fired after this many waking hours with no shift. He can't go back to that job.</div></div>
    <button class="btn sm ${v.fire_enabled ? "g" : "w"}" data-tune="fire">${v.fire_enabled ? "On" : "Off"}</button>${step("fire_hours", -1)}<span class="name" style="width:44px;text-align:center;font-size:16px">${v.fire_hours}h</span>${step("fire_hours", 1)}</div>`;
}
function lastSeen() {
  const y = S.logs.find((l) => l.actor === "yasmin");
  if (!y) return "Yasmin hasn't played yet";
  const ago = nowMs() - new Date(y.created_at).getTime();
  return ago < 60000 ? "Yasmin is playing right now" : `Yasmin was last active ${fmtLeft(ago)} ago`;
}

async function start() {
  root.innerHTML = `<div class="loginwrap"><p>Loading…</p></div>`;
  await load();
  subscribeLive(["messages", "moods", "cravings", "log"], load);
  setInterval(() => { if (!busy && document.activeElement?.id !== "msgInput") load(); }, 60000);
}
boot(root, "edris", "Edris control panel", start);
