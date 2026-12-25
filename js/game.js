// Yasmin's game. The same file also runs Edris's read-only "Watch her screen" page (view.html).
const root = $("#app");
const READONLY = document.body.dataset.readonly === "1";
const viewOnly = () => toast("You're watching her screen. Nothing you tap changes her game.");
let S = null;            // state from get_state()
let CAT = {};            // catalog by id
let LIST = [];           // catalog in order
let view = "home";
let sub = { kitchen: "fridge", shop: "food", grow: "school", dates: "dates", phone: "messages" };
let busy = false;
let lastActivityId = null, lastTaskId = null;
let drawer = false;       // fridge drawer open on Home
let drawerAnim = false;   // slide up only at the moment it opens, never on refreshes
let lastJSON = "";
let reaction = null;      // { text, until } speech bubble over Yasmin
const LOOK = () => lookFor(S);
function etClock() {
  const p = new Intl.DateTimeFormat("en-US", { timeZone: "America/New_York", hour: "numeric", minute: "numeric", hour12: false }).formatToParts(new Date(nowMs()));
  const h = Number(p.find((x) => x.type === "hour").value) % 24, m = Number(p.find((x) => x.type === "minute").value);
  return h + m / 60;
}
const yasAtWork = () => { const h = etClock(); return h >= 12 && h < 14; };
const yasArt = () => { const h = etClock(); return h >= 14 && h < 15 ? ART.yasminNurse : ART.yasmin; };
const yasNote = (x, y) => sp(x + 4, y + 40, 128, `<div class="sticky yasnote">${icon("health")}<div class="fred" style="font-size:15px;font-weight:700;line-height:1.1">Yasmin's at the hospital</div><div style="font-size:12px;font-weight:800">Back at 2 PM with $100</div></div>`, "z-index:1");

const ITEM_ART = { cup_ramen: "ramen", canned_beans: "can", canned_soup: "can", canned_tuna: "can", spam: "can", banana: "banana", pbj: "pbj", hot_dog: "burger", frozen_pizza: "pizza", burger_meal: "burger", tacos: "taco", chicken_meal: "burger", rice_bowl: "bowl", shawarma: "shawarma", pho: "bowl", mandi: "bowl", pizza: "pizza", sushi: "sushi", steak: "steak", lobster: "steak", wagyu: "steak", tasting_menu: "steak", ice_cream: "cake", cake: "cake", kunafa: "cake", bottled_water: "water", soda: "soda", gatorade: "soda", coconut_water: "juice", karak: "coffee", iced_coffee: "coffee", qamaria_coffee: "coffee", boba: "boba", smoothie: "juice", matcha: "coffee", fresh_juice: "juice", mocktail: "juice", medicine: "pill", flowers: "flower", chocolate: "gift", teddy: "gift", jewelry: "gift", apartment: "key", house: "key" };
const itemArt = (id) => ART.items[ITEM_ART[id]] || ART.items.gift;
const owns = (id) => S.owned.includes(id);
const away = () => S.activity && new Date(S.activity.ends_at).getTime() > nowMs();
const homeTask = () => S.task && new Date(S.task.ends_at).getTime() > nowMs() ? S.task : null;
const asleep = () => S.night && !S.awake;
const today = (k) => (S.counts && S.counts[k]) || 0;

// ---------------------------------------------------------------- data
let BASE = [], tuneKey = null, dragging = false, pendingRender = false;
async function loadCatalog() {
  const { data, error } = await sb.from("catalog").select("*").order("kind").order("sort");
  if (error) throw error;
  BASE = data; applyTuning(true);
}
// Prices, pay and rent follow the multipliers Edris sets in his panel (same math as the database).
const tuned = () => (S && S.settings) || {};
const up = (x) => Math.max(1, Math.ceil(x - 1e-9));
function applyTuning(force) {
  const t = tuned(), key = JSON.stringify(t);
  if (!force && key === tuneKey) return;
  tuneKey = key;
  const all = +t.price_all || 1, food = +t.price_food || 1, pay = +t.pay_rate || 1;
  LIST = BASE.map((c) => {
    const n = { ...c, data: { ...c.data } };
    if (c.price) n.price = up(c.price * all * (["food", "drink", "medicine"].includes(c.kind) ? food : 1));
    if (c.kind === "job") n.data.pay = Math.round(c.data.pay * pay);
    if (c.kind === "home") n.data.bill = up(c.data.bill * all);
    return n;
  });
  CAT = Object.fromEntries(LIST.map((c) => [c.id, c]));
}
// What each activity takes out of him per hour [Hunger, Thirst, Fun], same as the database.
const COST = { work: [4, 4, 3], workout: [12, 0, 0], study: [2, 0, 8], hobby: [3, 3, 0], date: [4, 4, 0] };
function costChips(kind, minutes, extraThirst = 0, allInclusive = false) {
  if (allInclusive) return `<span class="chip c-ok">All-inclusive</span>`;
  const t = tuned(), [h, th, f] = COST[kind];
  const amt = (r, mul) => (r ? Math.max(1, Math.ceil((r * minutes) / 60)) * mul : 0);
  const H = Math.round(amt(h, +t.hunger_rate || 1)), T = Math.round(amt(th, +t.thirst_rate || 1) + extraThirst), F = Math.round(amt(f, +t.fun_rate || 1));
  return (H ? `<span class="chip c-h">−${H} ${icon("hunger")}</span>` : "") + (T ? `<span class="chip c-t">−${T} ${icon("thirst")}</span>` : "") + (F ? `<span class="chip c-f">−${F} ${icon("fun")}</span>` : "");
}
const catFood = () => up(3 * (+tuned().price_all || 1));
async function refresh() {
  const { data, error } = await sb.rpc("get_state");
  if (error) return toast(niceError(error), true);
  const j = JSON.stringify({ ...data, now: 0 });
  setS(data);
  if (j !== lastJSON) { lastJSON = j; render(); }
}
function setS(data) {
  const prev = S;
  const keep = prev && prev.lastEdrisMsg; S = data; if (S) S.lastEdrisMsg = keep; syncClock(S && S.now);
  if (BASE.length) applyTuning();
  if (S && S.alive && S.state.yasmin_paid_on && localStorage.getItem("yasPaid") !== S.state.yasmin_paid_on) {
    const first = localStorage.getItem("yasPaid") === null && prev === null;
    localStorage.setItem("yasPaid", S.state.yasmin_paid_on);
    if (!first || S.state.yasmin_paid_on === todayET()) {
      Sfx.play("cash");
      if (S.state.moved_in) say("I'm home from the hospital! Added $100 for us", 9000);
      else setTimeout(() => toast("Yasmin finished her nursing shift and sent Edris $100"), 400);
    }
  }
  if (prev && prev.alive && S && S.alive) {
    const wasOut = prev.activity && !S.activity;
    if (wasOut && S.state.money > prev.state.money) Sfx.play("cash");
    if (wasOut && S.state.moved_in && prev.activity.kind !== "date") say("Welcome home!");
  }
}
function say(text, ms = 6000) { reaction = { text, until: Date.now() + ms }; setTimeout(() => { if (reaction && Date.now() >= reaction.until) { reaction = null; if (view === "home") render(); } }, ms + 50); }
async function act(fn, args = {}, okMsg) {
  if (READONLY) return viewOnly();
  if (busy) return;
  busy = true; document.body.classList.add("spin");
  const { data, error } = await sb.rpc(fn, args);
  busy = false; document.body.classList.remove("spin");
  if (error) return toast(niceError(error), true);
  if (data && typeof data === "object" && "alive" in data) setS(data);
  else await refresh();
  if (okMsg) toast(okMsg);
  render();
}

// ---------------------------------------------------------------- chrome
function hudHTML() {
  const st = S.state;
  return `${READONLY ? `<div class="watchbar"><span>${icon("mood")} Watching Yasmin live · view only</span><a href="edris.html">Back to panel</a></div>` : ""}<header class="hud">
    <div class="hud-row">
      <div class="pill money">${icon("coin")}${money(st.money)}</div>
      <div class="day">Day ${S.day} together</div>
      <div class="pill hp" style="color:#E5484D">${icon("health")}<span style="color:var(--ink)">${health(st)}</span></div>
    </div>
    ${barsHTML(st)}
  </header>`;
}
function navHTML() {
  const tabs = [["home", "home", "Home"], ["kitchen", "kitchen", "Kitchen"], ["shop", "shop", "Shop"], ["work", "work", "Work"], ["grow", "grow", "Grow"], ["dates", "dates", "Dates"]];
  return `<nav class="nav">${tabs.map(([v, i, l]) => `<button data-view="${v}" class="${view === v ? "on" : ""}">${icon(i)}${l}</button>`).join("")}</nav>`;
}

function render() {
  if (!S) return;
  if (dragging) { pendingRender = true; return; }
  if (!S.alive) return renderEnd();
  const keepScroll = $(".main")?.scrollTop || 0;
  const drawerScroll = $("#drawerList")?.scrollLeft || 0;
  const sheet = $("#sheet"); if (sheet) sheet.remove();
  const body = { home: homeView, kitchen: kitchenView, shop: shopView, work: workView, grow: growView, dates: datesView }[view]();
  root.innerHTML = `${hudHTML()}<main class="main ${view === "home" ? "scene-mode" : ""}">${body}</main>${navHTML()}`;
  if (view !== "home") $(".main").scrollTop = keepScroll;
  if ($("#drawerList")) $("#drawerList").scrollLeft = drawerScroll;
  if (sheet) root.appendChild(sheet);
  wire();
  tick();
}

// ---------------------------------------------------------------- home
const POS = {
  parents: { edris: [118, 268, 154], plant: [262, 98, 38], wall: [[186, 176, 44], [150, 30, 120]], rug: [65, 468, 260] },
  apartment: { edris: [130, 268, 150], plant: [196, 150, 36], wall: [[262, 70, 50], [60, 214, 120]], rug: [65, 470, 260] },
  house: { edris: [124, 300, 140], edrisTogether: [56, 340, 136], yasmin: [192, 340, 136], plant: [212, 132, 36], wall: [[26, 70, 140], [30, 150, 46]], rug: [40, 486, 310] },
};
const FLOOR = ["bean_bag", "monstera", "lava_lamp", "record_player", "bookshelf", "aquarium", "fire_pit", "hammock"];
const FRONT = [[2, 572, 74], [80, 590, 64], [312, 572, 76], [236, 596, 66], [156, 600, 60]];
const BACK = [[300, 296, 70], [234, 300, 60], [168, 304, 56]];
const sp = (x, y, w, html, extra = "") => `<div class="sp" style="left:${x / 3.9}%;top:${y / 6.6}%;width:${w / 3.9}%;${extra}">${html}</div>`;

function homeView() {
  const st = S.state, P = POS[st.home], ownedDecor = S.owned.filter((id) => CAT[id]?.kind === "decor");
  let layers = `<div class="room">${ART.rooms[st.home]}</div>`;
  // wall decor
  let wi = 0;
  if (owns("posters")) { const [x, y, w] = P.wall[st.home === "house" ? 1 : 0]; layers += sp(x, y, w, ART.decor.posters); wi++; }
  if (owns("neon_sign")) { const [x, y, w] = st.home === "house" ? P.wall[0] : P.wall[1]; layers += sp(x, y, st.home === "house" ? 140 : 110, ART.decor.neon_sign); }
  if (owns("fairy_lights")) layers += sp(0, 22, 390, ART.decor.fairy_lights);
  if (owns("led_lights")) layers += sp(0, 4, 390, ART.decor.led_lights);
  if (st.plant_stage > 0) layers += sp(...P.plant, st.plant_dead ? ART.plant.dead : ART.plant[String(Math.min(6, st.plant_stage))]);
  if (owns("rug")) layers += sp(...P.rug, ART.decor.rug);
  const floor = FLOOR.filter(owns), back = floor.slice(5), front = floor.slice(0, 5);
  back.forEach((id, i) => { const [x, y, w] = BACK[i]; layers += sp(x, y, w, ART.decor[id]); });
  // characters
  if (!away()) {
    const face = edrisFace(S), together = st.home === "house" && st.moved_in;
    const [x, y, w] = together ? P.edrisTogether : P.edris;
    const enrolled = st.enrolled_until && new Date(st.enrolled_until).getTime() > nowMs();
    const task = homeTask() || (enrolled ? { kind: "study" } : null);
    if (task && !asleep() && !(st.sick || S.poisoned)) {
      // at the desk: reading for school, sketching for hobbies
      const dw = w * 1.3;
      layers += sp(x - (dw - w) / 2, y + 26, dw, drawDesk(task.kind === "study" ? "study" : "hobby", LOOK()), "z-index:1").replace('class="sp"', 'class="sp char" id="edrisChar"');
    } else {
      layers += sp(x, y, w, drawEdris(face, LOOK()), "z-index:1").replace('class="sp"', `class="sp char ${face === "sleepy" ? "" : "bounce"}" id="edrisChar"`);
    }
    if (together && yasAtWork()) {
      layers += yasNote(P.yasmin[0], P.yasmin[1]);
    } else if (together) {
      layers += sp(...P.yasmin, yasArt(), "z-index:1");
      if (reaction && Date.now() < reaction.until) layers += sp(P.yasmin[0] - 10, P.yasmin[1] - 46, 170, `<div class="bubble say">${esc(reaction.text)}<span class="hearts">♥ ♥</span></div>`, "z-index:3");
    }
  } else if (st.home === "house" && st.moved_in && S.activity.kind !== "date") {
    if (yasAtWork()) layers += yasNote(POS.house.yasmin[0], POS.house.yasmin[1]);
    else {
      layers += sp(...POS.house.yasmin, yasArt(), "z-index:1");
      if (reaction && Date.now() < reaction.until) layers += sp(POS.house.yasmin[0] - 10, POS.house.yasmin[1] - 46, 170, `<div class="bubble say">${esc(reaction.text)}<span class="hearts">♥ ♥</span></div>`, "z-index:3");
    }
  }
  if (st.cat_name) layers += sp(st.home === "house" ? 296 : 290, 470, 84, ART.cat, "z-index:1");
  front.forEach((id, i) => { const [x, y, w] = FRONT[i]; layers += sp(x, y, w, ART.decor[id], "z-index:1"); });
  const souv = S.souvenirs || [];
  if (souv.length) {
    const [sx, sy, sw] = { parents: [168, 214, 92], apartment: [24, 216, 150], house: [24, 196, 150] }[st.home];
    layers += sp(sx, sy, sw, ART.shelf);
    const step = sw / Math.max(souv.length, 3);
    souv.forEach((n, i) => { layers += sp(sx + 6 + i * Math.min(step, 26), sy - 22, 24, ART.souvenirs[n] || ""); });
  }
  if (S.night) {
    layers += `<div class="night-veil"></div>`;
    const [mx, my] = { parents: [296, 64], apartment: [182, 64], house: [318, 54] }[st.home];
    layers += sp(mx, my, 40, ART.moon, "z-index:1");
    if (st.home === "parents") layers += sp(318, 186, 90, `<div class="glow"></div>`, "z-index:1");
    if (owns("led_lights") || owns("fairy_lights") || owns("neon_sign")) layers += sp(0, 0, 390, `<div class="glow wide"></div>`, "z-index:1");
  }

  // overlays
  let ov = "";
  const mood = S.mood;
  const lastMsg = S.lastEdrisMsg;
  if (lastMsg && !away()) ov += `<div class="overlay" style="left:12px;top:12px"><div class="bubble"><small>EDRIS · ${clock(lastMsg.created_at)}</small>${esc(lastMsg.body)}</div></div>`;
  ov += `<div class="overlay" style="right:12px;top:12px"><button class="phonebtn" data-act="phone" aria-label="Open Edris's phone">${icon("phone")}${S.unread ? `<span class="dot">${S.unread}</span>` : ""}</button></div>`;
  if (mood && !away()) ov += `<div class="overlay" style="left:12px;top:${lastMsg ? 96 : 14}px;max-width:190px"><div class="moodbadge" style="white-space:normal">${esc(mood.mood)} · ${esc(MOODS[mood.mood] || "")}</div></div>`;
  if (S.craving) ov += `<div class="overlay" style="right:12px;top:74px;max-width:160px"><button class="card" data-go="kitchen" style="padding:6px 10px;text-align:left;font-family:Nunito"><div class="meta" style="color:#8A5A00">CRAVING · ${fmtLeft(new Date(S.craving.expires_at) - nowMs())}</div><div class="name" style="font-size:14px">${esc(CAT[S.craving.item_id]?.name)}</div></button></div>`;
  const billDue = st.home !== "parents" && (!st.bills_paid_through || st.bills_paid_through < todayET());
  const warn = [];
  const fh = tuned().fire_hours || 12;
  if (st.job_id && tuned().fire_enabled !== false && st.job_missed_h >= fh * 0.5 && !away())
    warn.push(`<div class="banner">${icon("work")}<span class="grow">No shift at ${esc(CAT[st.job_id].name)} in ${Math.floor(st.job_missed_h)}h. At ${fh}h he's fired.</span><button class="btn sm" data-act="work">Work</button></div>`);
  if (billDue) warn.push(`<div class="banner">${icon("bill")}<span class="grow">Rent ${money(S.bill)} is due by midnight or Edris gets evicted</span><button class="btn sm r" data-act="payBill">Pay</button></div>`);
  const low = [["hunger", "Hunger", "Feed him soon", "drawer"], ["thirst", "Thirst", "He needs a drink", "tap"], ["fun", "Fun", "Plan a date or a hobby", "dates"]].filter(([k]) => st[k] < 20);
  low.forEach(([k, n, tip, a]) => warn.push(`<div class="banner" style="background:#FFF4D1;color:#7A5A00">${icon(k)}<span class="grow">${n} is at ${Math.round(st[k])}. ${tip}${Number(st[k]) <= 0 ? " (he's sick)" : ""}</span>${away() ? "" : a === "dates" ? `<button class="btn sm y" data-go="dates">Dates</button>` : `<button class="btn sm o" data-act="${a}">${a === "tap" ? "Water" : "Feed"}</button>`}</div>`));
  if (warn.length && !drawer) ov += `<div class="overlay" style="left:10px;right:10px;bottom:${(st.cat_name || st.plant_stage) && !billDue ? 56 : 10}px;display:flex;flex-direction:column;gap:6px">${warn.slice(0, 2).join("")}</div>`;
  if (away()) {
    const a = S.activity, c = CAT[a.ref_id];
    const label = a.kind === "work" ? `At ${c.name}` : a.kind === "date" ? `${c.name} with Yasmin` : a.kind === "workout" ? `At ${c.name}` : a.kind === "study" ? "At the library" : c.name;
    ov += `<div class="overlay" style="left:0;right:0;top:28%;display:flex;justify-content:center"><div class="sticky">
      ${icon(a.kind === "date" ? "dates" : a.kind === "work" ? "work" : a.kind === "workout" ? "dumbbell" : a.kind === "study" ? "book" : "brush")}
      <div class="fred" style="font-size:22px;font-weight:700;line-height:1.1">${esc(label)}</div>
      <div style="font-weight:800">Back at ${clock(a.ends_at)}</div>
      <div class="progress" style="width:100%"><div data-from="${a.started_at}" data-until="${a.ends_at}" style="width:0;background:#F2933A"></div></div>
      <div style="font-size:13px;font-weight:800" data-left="${a.ends_at}"></div></div></div>`;
  }
  const task = homeTask();
  if (task) ov += `<div class="overlay" style="left:10px;top:${(lastMsg && !away() ? 96 : 14) + (mood && !away() ? 52 : 0)}px"><div class="moodbadge" style="background:#fff;color:var(--ink);border:2.5px solid var(--ol);display:flex;align-items:center;gap:6px">${icon(task.kind === "study" ? "book" : "brush")}<span>${task.kind === "study" ? "Studying" : esc(CAT[task.ref_id].name)} · <span data-left="${task.ends_at}"></span></span></div></div>`;
  const chores = [];
  if (st.plant_stage > 0 && !st.plant_dead && st.plant_watered_on !== todayET()) chores.push(`<button class="btn sm w" data-act="water">${icon("thirst")} Water plant</button>`);
  if (st.cat_name && st.cat_fed_on !== todayET()) chores.push(`<button class="btn sm w" data-act="feedCat">Feed ${esc(st.cat_name)} ${money(catFood())}</button>`);
  if (chores.length && !warn.length && !drawer) ov += `<div class="chores">${chores.join("")}</div>`;
  if (drawer && !away()) ov += drawerHTML();

  // action buttons
  let actions;
  if (away()) actions = `<button class="btn big w" data-go="shop">Shop while he's out</button>`;
  else if (asleep()) actions = `<button class="btn o" data-act="drawer">${drawer ? "Close fridge" : "Feed"}</button><button class="btn" data-act="wake">Wake him up (−5 Fun)</button>`;
  else {
    const j = CAT[st.job_id];
    actions = `<button class="btn o" data-act="drawer">${drawer ? "Close fridge" : "Feed"}</button><button class="btn b" data-act="tap">Tap water ${today("tap_water")}/5</button>` +
      (j ? `<button class="btn" data-act="work" ${homeTask() ? "disabled" : ""}>${homeTask() ? "Busy" : "Work"}</button>` : `<button class="btn" data-go="work">Get a job</button>`);
  }
  return `<div class="scene" style="background:${st.home === "house" ? "#FBE3D4" : st.home === "apartment" ? "#D8E6E4" : "#CFE3FA"}"><div class="stage">${layers}</div>${ov}</div><div class="actions">${actions}</div>`;
}
function todayET() { return new Date(nowMs()).toLocaleDateString("en-CA", { timeZone: "America/New_York" }); }

// fridge drawer: slides up over the scene; drag food up onto Edris
function drawerHTML() {
  const now = nowMs(), groups = {};
  const items = [...S.inventory.filter((i) => i.location === "fridge"), ...S.inventory.filter((i) => i.location === "pantry")];
  const cards = [];
  items.forEach((it) => {
    if (it.location === "pantry") { if (groups[it.item_id]) { groups[it.item_id].n++; return; } groups[it.item_id] = { n: 1 }; }
    cards.push(it);
  });
  const cell = (it) => {
    const c = CAT[it.item_id];
    let tag = "", col = "#fff", rotten = false;
    if (it.spoils_at) {
      const left = new Date(it.spoils_at) - now, total = new Date(it.spoils_at) - new Date(it.bought_at);
      if (left <= 0) { rotten = true; tag = "Rotten"; col = "#FFE3E4"; }
      else if (left <= total * 0.3) { tag = "Risky"; col = "#FFF4D1"; }
      else tag = fmtLeft(left);
    } else tag = "x" + groups[it.item_id].n;
    const crave = S.craving && S.craving.item_id === it.item_id;
    return `<div class="dcell ${rotten ? "" : "dragme"}" data-inv="${it.id}" style="background:${col};${crave ? "border-color:#E8A317;box-shadow:0 3px 0 #E8A317" : ""}">
      <div class="art" style="${rotten ? "filter:grayscale(.7)" : ""}">${itemArt(it.item_id)}</div>
      <div class="dname">${esc(c.name)}</div><div class="dtag">${crave ? "Craving!" : tag}</div>
      ${rotten ? `<button class="btn sm r" data-throw="${it.id}" aria-label="Throw out" style="height:26px;padding:0 8px">${icon("trash")}</button>` : ""}</div>`;
  };
  const anim = drawerAnim; drawerAnim = false;
  return `<div class="drawer ${anim ? "anim" : ""}" id="drawer"><div class="row" style="justify-content:space-between;padding:0 4px"><span class="name">Drag food up onto Edris</span><span class="meta">${S.state.home === "parents" ? "Your shelf" : "Fridge"} ${S.inventory.filter((i) => i.location === "fridge").length}/${S.fridge_slots}</span></div>
    <div class="dlist" id="drawerList">${cards.length ? cards.map(cell).join("") : `<div class="empty" style="padding:14px">Nothing to eat. Buy food in the Shop.</div>`}</div></div>`;
}

// ---------------------------------------------------------------- kitchen
function effChips(c, mult = 1) {
  const d = c.data, out = [];
  if (d.hunger) out.push(`<span class="chip c-h">${icon("hunger")}+${d.hunger}</span>`);
  if (d.thirst) out.push(`<span class="chip c-t">${icon("thirst")}+${d.thirst}</span>`);
  if (d.fun) out.push(`<span class="chip c-f">${icon("fun")}${d.fun > 0 ? "+" : ""}${Math.round(d.fun * mult)}</span>`);
  return out.join("");
}
function kitchenView() {
  const inv = S.inventory, fridge = inv.filter((i) => i.location === "fridge"), pantry = inv.filter((i) => i.location === "pantry");
  const now = nowMs();
  const card = (it, count) => {
    const c = CAT[it.item_id];
    let status = "", cls = "card", rotten = false;
    if (it.spoils_at) {
      const left = new Date(it.spoils_at) - now, total = new Date(it.spoils_at) - new Date(it.bought_at);
      if (left <= 0) { rotten = true; cls += ""; status = `<span class="chip c-bad">Rotten · flies! −1 Fun/hr</span>`; }
      else if (left <= total * 0.3) status = `<span class="chip c-warn">Risky · food poisoning chance · ${fmtLeft(left)}</span>`;
      else status = `<span class="chip c-ok">Fresh · ${fmtLeft(left)}</span>`;
    } else status = `<span class="chip c-no">Never spoils${count > 1 ? " · x" + count : ""}</span>`;
    const crave = S.craving && S.craving.item_id === it.item_id ? `<span class="chip c-warn">Craving! double Fun</span>` : "";
    return `<div class="${cls}" style="${rotten ? "background:#FFE3E4" : ""}"><div class="row">
      <div class="art" style="${rotten ? "filter:grayscale(.7)" : ""}">${itemArt(it.item_id)}</div>
      <div class="grow"><div class="name">${esc(c.name)}</div><div class="chips">${effChips(c)}${status}${crave}</div></div>
      ${rotten ? `<button class="btn sm r" data-throw="${it.id}" aria-label="Throw out">${icon("trash")}</button>` : `<button class="btn sm o" data-feed="${it.id}" ${away() ? "disabled" : ""}>Feed</button>`}
    </div></div>`;
  };
  let list;
  if (sub.kitchen === "fridge") list = fridge.length ? fridge.map((i) => card(i, 1)).join("") : `<div class="empty">The fridge is empty. Fresh food from the Shop goes here.</div>`;
  else {
    const groups = {};
    pantry.forEach((i) => { (groups[i.item_id] = groups[i.item_id] || []).push(i); });
    list = Object.values(groups).length ? Object.values(groups).map((g) => card(g[0], g.length)).join("") : `<div class="empty">The pantry is empty. Canned food and bottled drinks go here.</div>`;
  }
  const label = S.state.home === "parents" ? "Your shelf" : "Fridge";
  const blocked = away() ? "Edris is out right now" : "Tap Feed here, or open the fridge on Home and drag food onto him";
  return `<div class="pad">
    <div class="title"><h1>Kitchen</h1><span>${label} ${fridge.length}/${S.fridge_slots}</span></div>
    <div class="seg"><button data-sub="kitchen:fridge" class="${sub.kitchen === "fridge" ? "on" : ""}">Fridge</button><button data-sub="kitchen:pantry" class="${sub.kitchen === "pantry" ? "on" : ""}">Pantry</button></div>
    ${list}
    <div class="dropzone"><div class="face">${drawEdris(edrisFace(S), LOOK())}</div><div>${blocked}</div></div>
  </div>`;
}

// ---------------------------------------------------------------- shop
function shopView() {
  const t = sub.shop, st = S.state;
  const tabs = [["food", "Food"], ["drinks", "Drinks"], ["cozy", "Cozy"], ["gifts", "Gifts"], ["homes", "Homes"]];
  let body = "";
  const buyBtn = (c, extra = "") => {
    const can = st.money >= c.price;
    return `<button class="btn ${can ? "y" : "w"}" data-buy="${c.id}" ${can ? "" : "disabled"} ${extra}>${c.price ? money(c.price) : "Free"}</button>`;
  };
  if (t === "food" || t === "drinks") {
    const kind = t === "food" ? "food" : "drink";
    const items = LIST.filter((c) => c.kind === kind || (t === "food" && c.kind === "medicine"));
    body = `<div class="grid3">${items.map((c) => {
      const sp = c.kind === "medicine" ? "Cures food poisoning" : c.data.spoil_h ? `Spoils in ${c.data.spoil_h >= 24 ? c.data.spoil_h / 24 + "d" : c.data.spoil_h + "h"}` : "Never spoils";
      return `<div class="shopcard" style="${st.money < c.price ? "opacity:.55" : ""}"><div class="art">${itemArt(c.id)}</div><div class="name">${esc(c.name)}</div><div class="chips" style="justify-content:center">${effChips(c)}</div><div class="meta" style="font-size:10.5px">${sp}</div>${buyBtn(c)}</div>`;
    }).join("")}</div>`;
  } else if (t === "cozy") {
    const slots = st.home === "parents" ? 4 : st.home === "apartment" ? 8 : 14;
    const used = S.owned.filter((id) => CAT[id]?.kind === "decor").length;
    body = `<div class="meta">Decor slots ${used}/${slots}. Every cozy item makes Fun drain slower and comes with you when you move. Cozy ${S.cozy}.</div>` +
      LIST.filter((c) => c.kind === "decor").map((c) => {
        const has = owns(c.id), houseOnly = c.data.house_only && st.home !== "house";
        return `<div class="card ${has || houseOnly ? "locked" : ""}"><div class="row"><div class="ico" style="background:var(--pink)">${icon(c.id === "cat" ? "mood" : c.id === "plant" ? "grow" : "sparkle")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="chips"><span class="chip c-f">${icon("fun")}+${c.data.fun}</span><span class="chip c-ok">Cozy +${c.data.cozy}</span>${houseOnly ? `<span class="chip c-no">House only</span>` : ""}</div></div>${has ? `<span class="chip c-ok">${icon("check")} Owned</span>` : houseOnly ? "" : buyBtn(c, 'style="height:34px"')}</div></div>`;
      }).join("") +
      `<div class="section">Fridges</div>` +
      LIST.filter((c) => c.kind === "fridge").map((c) => {
        const has = owns(c.id), atParents = st.home === "parents";
        return `<div class="card ${has || atParents ? "locked" : ""}"><div class="row"><div class="ico" style="background:var(--sky)">${icon("kitchen")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="meta">${c.data.slots} slots${c.data.slower_spoil ? " · food lasts 50% longer" : ""}${atParents ? " · needs your own place" : ""}</div></div>${has ? `<span class="chip c-ok">Owned</span>` : atParents ? "" : buyBtn(c, 'style="height:34px"')}</div></div>`;
      }).join("");
  } else if (t === "gifts") {
    body = LIST.filter((c) => c.kind === "gift").map((c) => `<div class="card"><div class="row"><div class="art">${itemArt(c.id)}</div><div class="grow"><div class="name">${esc(c.name)} for Yasmin</div><div class="chips"><span class="chip c-f">${icon("fun")}+${c.data.fun}</span></div></div>${buyBtn(c, 'style="height:34px"')}</div></div>`).join("");
  } else {
    const homes = [["parents", "Mom and Dad's house", 0, "Free. One fridge shelf (4 slots), 4 decor slots, 11 PM curfew on dates."], ["apartment", "Apartment", 600, `Your own fridge, 8 decor slots, no curfew, bars drain 5% slower. Rent ${money(CAT.apartment.data.bill)}/day.`], ["house", "House", 3500, `Bars drain 10% slower, 14 decor slots, backyard dates, and Yasmin can move in. Rent ${money(CAT.house.data.bill)}/day.`]];
    const order = ["parents", "apartment", "house"], cur = order.indexOf(st.home);
    body = homes.map(([id, n, p, d], i) => `<div class="card ${i < cur ? "locked" : ""}"><div class="row"><div class="art">${ART.items.key}</div><div class="grow"><div class="name">${n}</div><div class="meta">${d}</div></div>${i === cur ? `<span class="chip c-ok">Home</span>` : i === cur + 1 ? buyBtn(CAT[id], 'style="height:34px"') : i > cur ? `<span class="chip c-no">${icon("lock")} Later</span>` : ""}</div></div>`).join("") +
      (st.home !== "parents" ? `<div class="card"><div class="row"><div class="ico" style="background:#FFE3E4;color:#9B1C22">${icon("bill")}</div><div class="grow"><div class="name">Rent ${money(S.bill)}/day</div><div class="meta">Paid through ${st.bills_paid_through ? shortDate(st.bills_paid_through + "T12:00:00") : "—"}. Prepay up to 3 days ahead.</div></div><button class="btn sm" data-act="payBill">Pay a day</button></div></div>` : "");
  }
  return `<div class="pad"><div class="title"><h1>Shop</h1><span>${money(st.money)}</span></div>
    <div class="tabs">${tabs.map(([k, l]) => `<button data-sub="shop:${k}" class="${t === k ? "on" : ""}">${l}</button>`).join("")}</div>${body}</div>`;
}

// ---------------------------------------------------------------- work
function reqChips(d) {
  const st = S.state, out = [];
  [["k", "Knowledge", st.knowledge], ["c", "Creativity", st.creativity], ["s", "Strength", st.strength]].forEach(([k, n, v]) => {
    if (d[k] > 0) out.push(`<span class="chip ${v >= d[k] ? "c-ok" : "c-no"}">${n} ${d[k]}</span>`);
  });
  if (d.degree) out.push(`<span class="chip ${owns(d.degree) ? "c-ok" : "c-no"}">${esc(CAT[d.degree].name)}</span>`);
  return out.join("") || `<span class="chip c-ok">No requirements</span>`;
}
function qualifies(d) {
  const st = S.state;
  return st.knowledge >= d.k && st.creativity >= d.c && st.strength >= d.s && (!d.degree || owns(d.degree));
}
function workView() {
  const st = S.state, j = CAT[st.job_id];
  let current = `<div class="card" style="background:var(--butter)"><div class="name">No job yet</div><div class="meta">Pick one of the starter jobs below.</div></div>`;
  if (j) {
    const done = today("job:" + j.id), max = j.data.max_day;
    let why = "";
    if (away()) why = "Edris is out";
    else if (homeTask()) why = "Busy at home · back to work after";
    else if (asleep()) why = "Edris is asleep";
    else if (st.sick || S.poisoned) why = "Too sick to work";
    else if (done >= max) why = "No more shifts today";
    const back = new Date(nowMs() + j.data.minutes * 60000).toISOString();
    current = `<div class="card" style="background:var(--butter);display:flex;flex-direction:column;gap:8px">
      <div class="row"><div class="grow"><div class="meta" style="color:#8A5A00">CURRENT JOB</div><div class="name" style="font-size:21px">${esc(j.name)}</div></div><div style="text-align:right"><div class="name" style="font-size:20px">${money(j.data.pay)}</div><div class="meta">per ${j.data.minutes >= 60 ? j.data.minutes / 60 + " hr" : j.data.minutes + " min"} shift</div></div></div>
      <div class="row" style="gap:6px;flex-wrap:wrap"><span class="meta" style="color:var(--ink)">Each shift costs</span>${costChips("work", j.data.minutes)}</div>
      ${tuned().fire_enabled !== false ? `<div class="meta" style="color:${st.job_missed_h >= (tuned().fire_hours || 12) * 0.5 ? "#9B1C22" : "var(--mute)"}">Skip work for ${tuned().fire_hours || 12} waking hours and he's fired (${Math.floor(st.job_missed_h || 0)}h so far)</div>` : ""}
      <div class="row" style="gap:6px"><span class="meta" style="color:var(--ink)">Shifts today</span>${Array.from({ length: max }, (_, i) => `<span style="width:20px;height:10px;border-radius:5px;border:2px solid var(--ol);background:${i < done ? "#F2933A" : "#fff"}"></span>`).join("")}<span class="meta" style="color:var(--ink)">${done}/${max}</span></div>
      <button class="btn big" data-act="work" ${why ? "disabled" : ""}>${why || `Start shift · back at ${clock(back)}`}</button></div>`;
  }
  const tiers = {};
  LIST.filter((c) => c.kind === "job").forEach((c) => (tiers[c.data.tier] = tiers[c.data.tier] || []).push(c));
  const len = (m) => (m >= 60 ? m / 60 + " hr" : m + " min");
  const jobs = Object.entries(tiers).map(([t, js]) => `<div class="section">Tier ${t} · ${len(js[0].data.minutes)} shifts</div>` + js.map((c) => {
    const fired = (st.fired_jobs || []).includes(c.id);
    const ok = qualifies(c.data) && !fired, cur = c.id === st.job_id;
    return `<div class="card ${ok ? "" : "locked"}" style="padding:8px 10px"><div class="row"><div class="grow"><div class="row" style="justify-content:space-between;gap:6px"><span class="name" style="font-size:15px">${esc(c.name)}</span><span class="meta" style="color:#2F8A4E;font-size:12.5px">${money(c.data.pay)}/shift</span></div><div class="meta">${len(c.data.minutes)} · max ${c.data.max_day}/day</div><div class="chips">${fired ? `<span class="chip c-bad">Fired · won't rehire</span>` : reqChips(c.data)}</div></div>${cur ? `<span class="btn sm g" style="pointer-events:none">Current</span>` : ok ? `<button class="btn sm w" data-job="${c.id}">Take job</button>` : `<div class="ico" style="background:#EEE9F2;border-radius:50%;width:34px;height:34px">${icon("lock")}</div>`}</div></div>`;
  }).join("")).join("");
  return `<div class="pad"><div class="title"><h1>Work</h1><span>50 jobs</span></div>${current}
    <div class="chips"><span class="chip c-k">${icon("know")} Knowledge ${st.knowledge}</span><span class="chip c-c">${icon("create")} Creativity ${st.creativity}</span><span class="chip c-s">${icon("str")} Strength ${st.strength}</span></div>${jobs}</div>`;
}

// ---------------------------------------------------------------- grow
function growView() {
  const st = S.state, t = sub.grow;
  const sc = (n, ic, col, bg, v) => `<div class="statcard" style="background:${bg};color:${col}">${icon(ic)}<b style="color:var(--ink)">${v}</b><small style="color:var(--ink)">${n}</small><div class="progress" style="width:100%;height:9px"><div style="width:${v}%;background:${col}"></div></div></div>`;
  const task = homeTask();
  const busyWhy = away() ? "Out" : task ? "Busy" : asleep() ? "Asleep" : st.sick || S.poisoned ? "Sick" : "";
  const homeWhy = away() ? "Out" : task ? "Busy" : asleep() ? "Asleep" : st.sick || S.poisoned ? "Sick" : "";
  let body = "";
  if (task && t !== "gym") body += `<div class="card" style="background:#EEE3FF"><div class="row"><div class="ico" style="background:#fff;color:var(--create)">${icon(task.kind === "study" ? "book" : "brush")}</div><div class="grow"><div class="meta" style="color:#5B2DB0">AT HOME · HE CAN'T GO OUT UNTIL IT'S DONE</div><div class="name">${esc(CAT[task.ref_id].name)}</div><div class="progress" style="margin-top:4px"><div data-from="${task.started_at}" data-until="${task.ends_at}" style="width:0;background:var(--create)"></div></div></div><span class="meta" data-left="${task.ends_at}"></span></div></div>`;
  if (t === "school") {
    if (st.enrolled_id) {
      const c = CAT[st.enrolled_id], end = new Date(st.enrolled_until).getTime(), start = end - c.data.hours * 3600000;
      body += `<div class="card" style="background:#DCE7FF;display:flex;flex-direction:column;gap:6px"><div class="row"><div class="grow"><div class="meta" style="color:#1E4BAE">ENROLLED</div><div class="name" style="font-size:18px">${esc(c.name)}</div></div>${c.data.k ? `<span class="chip c-k">+${c.data.k} Knowledge</span>` : ""}${c.data.c ? `<span class="chip c-c">+${c.data.c} Creativity</span>` : ""}</div>
        <div class="progress"><div data-from="${new Date(start).toISOString()}" data-until="${st.enrolled_until}" style="width:0;background:var(--know)"></div></div>
        <div class="row" style="justify-content:space-between"><span class="meta" style="color:var(--ink)" data-left="${st.enrolled_until}"></span><span class="meta" style="color:#8F1A55">School stress −10 Fun/day</span></div></div>`;
    }
    const lib = CAT.library;
    body += `<div class="card"><div class="row"><div class="ico" style="background:#DCE7FF;color:var(--know)">${icon("book")}</div><div class="grow"><div class="name">Library book</div><div class="meta">At home · ${money(CAT.library.price)} · 30 min · ${today("library")}/3 today · ${st.library_k}/15 read</div><div class="chips"><span class="chip c-k">+1 Knowledge</span>${costChips("study", 30)}</div></div><button class="btn sm" style="background:var(--know)" data-start="study:library" ${homeWhy || today("library") >= 3 || st.library_k >= 15 ? "disabled" : ""}>${homeWhy || "Read"}</button></div></div>`;
    body += LIST.filter((c) => c.kind === "course").map((c) => {
      const done = owns(c.id), cur = st.enrolled_id === c.id, d = c.data;
      const needs = d.requires && !owns(d.requires) ? "Needs " + CAT[d.requires].name : st.knowledge < (d.min_k || 0) ? "Needs Knowledge " + d.min_k : "";
      const gains = `${d.k ? `<span class="chip c-k">+${d.k} K</span>` : ""}${d.c ? `<span class="chip c-c">+${d.c} C</span>` : ""}${d.s ? `<span class="chip c-s">+${d.s} S</span>` : ""}`;
      const right = done ? `<span class="chip c-ok">${icon("check")} Done</span>` : cur ? `<span class="chip c-k">In progress</span>` : needs ? "" : `<button class="btn sm y" data-enroll="${c.id}" ${st.enrolled_id || st.money < c.price ? "disabled" : ""}>${c.price ? money(c.price) : "Free"}</button>`;
      return `<div class="card ${needs && !done ? "locked" : ""}"><div class="row"><div class="ico" style="background:${needs && !done ? "#EEE9F2" : "#DCE7FF"};color:${needs && !done ? "#6B6078" : "var(--know)"}">${icon(needs && !done ? "lock" : "book")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="meta">${d.hours}h${needs && !done ? " · " + needs : ""}</div><div class="chips">${gains}</div></div>${right}</div></div>`;
    }).join("");
  } else if (t === "gym") {
    body = LIST.filter((c) => c.kind === "gym").map((c) => {
      const has = c.price === 0 || owns(c.id), n = today("gym:" + c.id), d = c.data;
      return `<div class="card"><div class="row"><div class="ico" style="background:#FFE6D1;color:var(--str)">${icon("dumbbell")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="meta">${d.minutes} min · ${n}/${d.max_day} today</div><div class="chips"><span class="chip c-s">+${d.s} Strength</span>${d.fun ? `<span class="chip c-f">+${d.fun} Fun</span>` : ""}${costChips("workout", d.minutes, d.thirst_cost)}</div></div>${has ? `<button class="btn sm o" data-start="workout:${c.id}" ${busyWhy || n >= d.max_day ? "disabled" : ""}>${busyWhy || "Work out"}</button>` : `<button class="btn sm y" data-buy="${c.id}" ${st.money < c.price ? "disabled" : ""}>Join ${money(c.price)}</button>`}</div></div>`;
    }).join("");
  } else {
    body = `<div class="section">Gear</div>` + LIST.filter((c) => c.kind === "gear").map((c) => `<div class="card ${owns(c.id) ? "locked" : ""}"><div class="row"><div class="ico" style="background:#EEE3FF;color:var(--create)">${icon("brush")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="chips"><span class="chip c-c">+${c.data.c} Creativity now</span></div></div>${owns(c.id) ? `<span class="chip c-ok">Owned</span>` : `<button class="btn sm y" data-buy="${c.id}" ${st.money < c.price ? "disabled" : ""}>${money(c.price)}</button>`}</div></div>`).join("") +
      `<div class="section">Activities</div>` + LIST.filter((c) => c.kind === "hobby").map((c) => {
        const d = c.data, gear = d.gear && !owns(d.gear), n = today("hobby:" + c.id);
        return `<div class="card ${gear ? "locked" : ""}"><div class="row"><div class="ico" style="background:#EEE3FF;color:var(--create)">${icon(gear ? "lock" : "brush")}</div><div class="grow"><div class="name">${esc(c.name)}</div><div class="meta">${d.minutes} min · ${n}/${d.max_day} today${gear ? " · needs " + CAT[d.gear].name : ""}</div><div class="chips"><span class="chip c-c">+${d.c} Creativity</span>${d.fun ? `<span class="chip c-f">+${d.fun} Fun</span>` : ""}${gear ? "" : costChips("hobby", d.minutes)}</div></div>${gear ? "" : `<button class="btn sm" style="background:var(--create)" data-start="hobby:${c.id}" ${homeWhy || n >= d.max_day || st.money < c.price ? "disabled" : ""}>${homeWhy || (c.price ? money(c.price) : "Start")}</button>`}</div></div>`;
      }).join("");
  }
  return `<div class="pad"><div class="title"><h1>Grow</h1></div>
    <div class="statcards">${sc("Knowledge", "know", "#3B6FE0", "#DCE7FF", st.knowledge)}${sc("Creativity", "create", "#9A5BEF", "#EEE3FF", st.creativity)}${sc("Strength", "str", "#E8741E", "#FFE6D1", st.strength)}</div>
    <div class="seg">${[["school", "School"], ["gym", "Gym"], ["hobbies", "Hobbies"]].map(([k, l]) => `<button data-sub="grow:${k}" class="${t === k ? "on" : ""}">${l}</button>`).join("")}</div>${body}</div>`;
}

// ---------------------------------------------------------------- dates
const DATE_ICON = { park_walk: "tree", stargazing: "sparkle", netflix: "tv", board_games: "mood", picnic: "basket", ice_cream_date: "fun", arcade: "mood", movies: "popcorn", bowling: "bowling", mini_golf: "tree", karaoke: "music", paint_sip: "brush", pottery_date: "brush", escape_room: "lock", fancy_dinner: "hunger", concert: "music", theme_park: "sparkle", spa: "thirst", grill_night: "hunger", smores: "sparkle" };
async function loadAlbum() {
  const { data } = await sb.from("polaroids").select("*").eq("run_id", S.run.id).order("taken_at", { ascending: false });
  S.album = data || []; render();
}
function datesView() {
  const st = S.state;
  if (sub.dates === "album") {
    if (!S.album) { loadAlbum(); return `<div class="pad"><div class="empty">Loading memories…</div></div>`; }
    const souv = S.album.filter((p) => CAT[p.date_id].data.souvenir);
    return `<div class="pad"><div class="title"><h1>Memories</h1><span>${S.album.length} polaroids</span></div>
      <div class="seg"><button data-sub="dates:dates">Dates</button><button class="on">Album</button></div>
      ${souv.length ? `<div class="card"><div class="name">Souvenir shelf</div><div class="chips">${[...new Set(souv.map((p) => CAT[p.date_id].data.souvenir))].map((s) => `<span class="chip c-warn">${esc(s)}</span>`).join("")}</div></div>` : ""}
      ${S.album.length ? `<div class="grid3">${S.album.map((p) => `<div class="polaroid" style="transform:rotate(${(p.id % 5) - 2}deg)"><div class="pic scene">${ART.scenes[ART.dateScene[p.date_id] || "park"]}<div class="mini e">${drawEdris("happy", LOOK())}</div><div class="mini y">${ART.yasmin}</div></div>${esc(CAT[p.date_id].name)}<div class="meta">${shortDate(p.taken_at)}</div></div>`).join("")}</div>` : `<div class="empty">Every date adds a polaroid here.</div>`}</div>`;
  }
  const busyWhy = away() ? "Out" : homeTask() ? "Busy" : asleep() ? "Asleep" : "";
  let special = "";
  if (st.home === "house" && !st.moved_in) special += `<div class="card" style="background:var(--pink)"><div class="row"><div class="ico" style="background:#fff;color:#B8226E">${icon("home2")}</div><div class="grow"><div class="name">Move in together</div><div class="meta">${S.move_in_ready ? "Yasmin's ready to move in!" : "Needs Fun 85 or higher"}</div></div><button class="btn sm" style="background:#EC5FA6" data-act="moveIn" ${S.move_in_ready ? "" : "disabled"}>Move in</button></div></div>`;
  const list = LIST.filter((c) => c.kind === "date").map((c) => {
    const d = c.data, houseOnly = d.house_only && st.home !== "house", needs = d.needs && !owns(d.needs);
    const doneToday = d.once_per_day && today("date:" + c.id) >= 1, poor = st.money < c.price;
    const len = d.minutes >= 1440 ? d.minutes / 1440 + (d.minutes / 1440 === 1 ? " day" : " days") : d.minutes >= 60 ? d.minutes / 60 + " hr" : d.minutes + " min";
    const lock = houseOnly ? "House only" : needs ? "Needs " + CAT[d.needs].name : "";
    const right = lock ? "" : doneToday ? `<span class="chip c-ok">${icon("check")} Done today</span>` : `<button class="btn sm ${poor ? "w" : "y"}" data-start="date:${c.id}" ${busyWhy || poor ? "disabled" : ""}>${busyWhy || (c.price ? money(c.price) : "Free")}</button>`;
    return `<div class="card ${lock ? "locked" : ""}" style="padding:8px 10px;${poor && !lock ? "opacity:.6" : ""}"><div class="row"><div class="ico" style="background:var(--pink);color:#B8226E">${icon(lock ? "lock" : DATE_ICON[c.id] || "plane")}</div><div class="grow"><div class="name" style="font-size:15px">${esc(c.name)}</div><div class="meta">${len}${lock ? " · " + lock : ""}${d.souvenir ? " · souvenir" : ""}</div><div class="chips"><span class="chip c-f">${icon("fun")}+${d.fun}</span>${d.hunger ? `<span class="chip c-h">+${d.hunger}</span>` : ""}${lock ? "" : costChips("date", d.minutes, 0, !!d.pause)}${st.last_date_id === c.id ? `<span class="chip c-warn">Did this last · half Fun</span>` : ""}</div></div>${right}</div></div>`;
  }).join("");
  const mystery = S.ending_ready
    ? `<div class="card" style="background:#2E2740;color:#fff;border-color:#FFD95E;box-shadow:0 4px 0 #FFD95E"><div class="row"><div class="ico" style="background:#FFD95E;color:var(--ink)">${icon("sparkle")}</div><div class="grow"><div class="name" style="color:#FFD95E">Propose to Yasmin</div><div class="meta" style="color:#D8CFF2">Ring, wedding and honeymoon · $10,000</div></div><button class="btn sm y" data-act="propose">Propose</button></div></div>`
    : `<div class="card" style="background:#2E2740;color:#fff"><div class="row"><div class="ico" style="background:#4A3F63;color:#CFC4F0;border-color:#8E7FB8">${icon("lock")}</div><div class="grow"><div class="name" style="letter-spacing:.2em;color:#E9E1FF">???</div><div class="meta" style="color:#B9ACDD">Locked</div></div><span style="color:#FFD95E;width:22px">${icon("sparkle")}</span></div></div>`;
  return `<div class="pad"><div class="title"><h1>Dates with Yasmin</h1></div>
    <div class="seg"><button class="on">Dates</button><button data-sub="dates:album">Album</button></div>
    ${special}${list}${mystery}</div>`;
}

// ---------------------------------------------------------------- phone sheet
async function openPhone(tab) {
  if (tab) sub.phone = tab;
  const typed = $("#msgForm input")?.value || "";
  const t = sub.phone, st = S.state;
  let body = "", compose = "";
  if (t === "messages") {
    const { data } = await sb.from("messages").select("*").order("created_at", { ascending: true }).limit(200);
    body = (data || []).map((m) => `<div class="msg ${m.sender === "yasmin" ? "me" : "them"}">${esc(m.body)}<small>${clock(m.created_at)}</small></div>`).join("") || `<div class="empty">No messages yet. Say hi to Edris!</div>`;
    if (S.craving) body = `<div class="card" style="background:var(--butter)"><div class="row"><div class="art">${itemArt(S.craving.item_id)}</div><div class="grow"><div class="meta" style="color:#8A5A00">CRAVING · ${fmtLeft(new Date(S.craving.expires_at) - nowMs())} left</div><div class="name">${esc(CAT[S.craving.item_id].name)}</div><div class="meta" style="color:#8F1A55">Feed it in time for double Fun</div></div></div></div>` + body;
    if (!READONLY) compose = `<form class="compose" id="msgForm"><input name="body" maxlength="500" placeholder="Write Edris a note…" autocomplete="off"><button class="btn" aria-label="Send" style="width:50px;height:46px">${icon("send")}</button></form>`;
    if (S.unread && !READONLY) { sb.rpc("mark_read").then(() => { S.unread = 0; }); }
  } else if (t === "bills") {
    if (st.home === "parents") body = `<div class="empty">No bills while Edris lives with Mom and Dad.</div>`;
    else {
      const due = !st.bills_paid_through || st.bills_paid_through < todayET();
      body = `<div class="card" style="${due ? "background:#FFE3E4" : ""}"><div class="name">Rent · ${money(S.bill)} per day</div><div class="meta">${st.bills_paid_through ? "Paid through " + shortDate(st.bills_paid_through + "T12:00:00") : "Not paid yet"}</div><div class="meta" style="color:#9B1C22;margin-top:4px">If today's rent isn't paid by midnight, Edris is evicted and the game restarts.</div></div>
        <button class="btn big" data-act="payBill">Pay 1 day · ${money(S.bill)}</button>
        <button class="btn big w" data-act="payBill3">Prepay 3 days · ${money(S.bill * 3)}</button>`;
    }
  } else {
    const { data } = await sb.from("log").select("*").eq("run_id", S.run.id).order("created_at", { ascending: false }).limit(50);
    body = `<div class="row" style="justify-content:space-between"><button class="btn sm ${Sfx.on() ? "g" : "w"}" data-sfx>${Sfx.on() ? "Sound & vibration: On" : "Sound & vibration: Off"}</button><button class="btn sm w" data-logout>Log out</button></div>` + (data || []).map((l) => `<div class="row" style="font-size:13.5px;font-weight:700"><span style="width:9px;height:9px;border-radius:50%;flex:none;border:1.5px solid var(--ol);background:${l.actor === "edris" ? "#6D3FD8" : l.actor === "yasmin" ? "#EC5FA6" : "#F2933A"}"></span><span class="grow">${esc(l.text)}</span><span class="meta">${clock(l.created_at)}</span></div>`).join("") || `<div class="empty">Nothing yet.</div>`;
  }
  closeSheet();
  const el = document.createElement("div");
  el.className = "sheet-bg"; el.id = "sheet";
  el.innerHTML = `<div class="sheet" style="height:88%"><div class="sheet-head"><div class="face" style="width:46px;height:46px">${drawEdris("content", LOOK())}</div><div class="grow"><div class="name" style="font-size:21px">Edris's phone</div><div class="meta" style="color:#2F8A4E">${S.mood ? "Feeling " + esc(S.mood.mood.toLowerCase()) : "Edris is live"}</div></div><button class="x" data-close aria-label="Close">×</button></div>
    <div style="padding:0 14px 8px"><div class="seg">${[["messages", "Messages"], ["bills", "Bills"], ["alerts", "Alerts"]].map(([k, l]) => `<button data-phone="${k}" class="${t === k ? "on" : ""}">${l}</button>`).join("")}</div></div>
    <div class="sheet-body" id="sheetBody">${body}</div>${compose}</div>`;
  root.appendChild(el);
  const sbody = $("#sheetBody"); if (t === "messages") sbody.scrollTop = sbody.scrollHeight;
  el.addEventListener("click", (e) => {
    if (e.target === el || e.target.closest("[data-close]")) closeSheet();
    if (READONLY && e.target.closest("[data-logout],[data-sfx],[data-act]")) return viewOnly();
    if (e.target.closest("[data-logout]")) { sb.auth.signOut().then(() => location.reload()); return; }
    if (e.target.closest("[data-sfx]")) { Sfx.set(!Sfx.on()); openPhone("alerts"); return; }
    const p = e.target.closest("[data-phone]"); if (p) openPhone(p.dataset.phone);
    const a = e.target.closest("[data-act]");
    if (a) { const days = a.dataset.act === "payBill3" ? 3 : 1; act("pay_bill", { p_days: days }, days === 3 ? "Prepaid 3 days" : "Rent paid").then(() => openPhone("bills")); }
  });
  const f = $("#msgForm");
  if (f && typed) f.body.value = typed;
  if (f) f.addEventListener("submit", async (e) => {
    e.preventDefault();
    const v = f.body.value.trim(); if (!v) return;
    f.body.value = "";
    const { error } = await sb.rpc("send_message", { p_body: v });
    if (error) return toast(niceError(error), true);
    openPhone("messages");
  });
}
function closeSheet() { $("#sheet")?.remove(); }
function isPhoneOpen() { return !!$("#sheet"); }

function askName() {
  return new Promise((res) => {
    const el = document.createElement("div");
    el.className = "sheet-bg"; el.id = "sheet";
    el.innerHTML = `<div class="sheet"><div class="sheet-head"><div style="width:70px">${ART.cat}</div><div class="grow name" style="font-size:20px">Name your Ragdoll</div><button class="x" data-close aria-label="Close">×</button></div>
      <form class="sheet-body" id="nameForm"><input class="field" name="n" maxlength="20" placeholder="Cat's name" required autocomplete="off" style="flex:none"><button class="btn big">Adopt for $800</button></form></div>`;
    root.appendChild(el);
    el.querySelector("[data-close]").onclick = () => { el.remove(); res(null); };
    $("#nameForm").onsubmit = (e) => { e.preventDefault(); const v = e.target.n.value.trim(); el.remove(); res(v || null); };
    setTimeout(() => el.querySelector("input").focus(), 50);
  });
}
function confirmSheet(title, text, yes) {
  return new Promise((res) => {
    const el = document.createElement("div");
    el.className = "sheet-bg"; el.id = "sheet";
    el.innerHTML = `<div class="sheet"><div class="sheet-head"><div class="grow name" style="font-size:20px">${esc(title)}</div></div><div class="sheet-body"><p style="margin:0;font-weight:700">${esc(text)}</p><button class="btn big y" data-y>${esc(yes)}</button><button class="btn big w" data-n>Not yet</button></div></div>`;
    root.appendChild(el);
    el.querySelector("[data-y]").onclick = () => { el.remove(); res(true); };
    el.querySelector("[data-n]").onclick = () => { el.remove(); res(false); };
  });
}

// ---------------------------------------------------------------- end screens
function renderEnd() {
  const r = S.last_run, sm = r?.summary || {};
  const past = (S.past_lives || []).slice(0, 8);
  if (r && r.end_reason === "won") {
    root.innerHTML = `<main class="main" style="background:var(--pink)"><div class="pad center" style="padding-top:28px">
      <div class="meta" style="letter-spacing:.14em;color:#B8226E">YOU WON</div>
      <h1 style="margin:0;font-size:34px">Just married!</h1>
      <p style="margin:0;font-weight:700;color:var(--mute)">Off on the honeymoon. The plant finally bloomed.</p>
      <div class="row" style="justify-content:center;gap:0"><div style="width:150px">${drawEdris("happy", { u: { s: ["#26222C", "#1A1720"], p: ["#26222C", "#1A1720", "#34353D"], body: ["suit", "tie"], tie: "#26222C", shoe: "#2B2433" }, arms: "mid" })}</div><div style="width:150px">${ART.yasmin}</div></div>
      <div style="width:70px">${ART.plant["6"]}</div>
      ${summaryCard(sm)}
      <button class="btn big y" data-act="newLife">Play again</button></div></main>`;
  } else {
    const why = r?.end_reason === "evicted" ? `Evicted: ${esc(sm.cause || "")}` : `Edris ${esc(sm.cause || "didn't make it")}.`;
    root.innerHTML = `<main class="main dark"><div class="pad center" style="padding-top:28px">
      <div class="meta" style="letter-spacing:.14em;color:#B9ACDD">GAME OVER</div>
      <h1 style="margin:0;font-size:32px">${r?.end_reason === "evicted" ? "Edris got evicted" : "Edris didn't make it"}</h1>
      <p style="margin:0;font-weight:700;color:#D8CFF2">${why}</p>
      <div style="width:220px">${TOMB}</div>
      ${summaryCard(sm)}
      <button class="btn big y" data-act="newLife">Start a new life</button>
      ${past.length > 1 ? `<div class="card" style="width:100%;text-align:left;color:var(--ink)"><div class="name">Past lives</div>${past.map((p, i) => `<div class="meta" style="color:var(--ink)">Life ${S.past_lives.length - i}: ${p.summary?.days ?? "?"} ${p.summary?.days === 1 ? "day" : "days"} · ${esc(p.summary?.best_job || "no job")} · ${p.end_reason}</div>`).join("")}</div>` : ""}
    </div></main>`;
  }
  wire();
}
function summaryCard(sm) {
  const cell = (a, b) => `<div><div class="meta">${a}</div><div class="name" style="font-size:18px">${b}</div></div>`;
  return `<div class="card" style="width:100%;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px;text-align:left;color:var(--ink)">
    ${cell("Survived", (sm.days ?? "?") + (sm.days === 1 ? " day" : " days"))}${cell("Best job", esc(sm.best_job || "None"))}${cell("Money earned", money(sm.earned))}${cell("Canned meals", sm.canned_meals ?? 0)}${cell("Trips", sm.trips ?? 0)}${cell("Home", sm.home === "parents" ? "Mom and Dad's" : esc(sm.home || ""))}</div>`;
}

// ---------------------------------------------------------------- events
function wire() {
  root.onclick = async (e) => {
    const t = e.target.closest("button,[data-go]");
    if (!t || t.disabled) return;
    const d = t.dataset;
    if (READONLY && !(d.view || d.go || d.sub || d.phone || "close" in d || "y" in d || "n" in d || ["phone", "drawer"].includes(d.act))) return viewOnly();
    if (d.view) { view = d.view; return render(); }
    if (d.go) { view = d.go; return render(); }
    if (d.sub) { const [k, v] = d.sub.split(":"); sub[k] = v; if (k === "dates" && v === "album") S.album = null; return render(); }
    if (d.buy) {
      const c = CAT[d.buy];
      if (c.id === "cat") { const n = await askName(); if (!n) return; return act("buy", { p_item: c.id, p_qty: 1, p_name: n }, `Welcome home, ${n}!`); }
      if (c.kind === "home") { const ok = await confirmSheet(`Move to the ${c.name.toLowerCase()}?`, `Costs ${money(c.price)}, then rent of ${money(c.data.bill)} every day. Forget a day and Edris gets evicted.`, "Move in"); if (!ok) return; }
      if (c.kind !== "home" && c.price > 200) { const ok = await confirmSheet(`Buy ${c.name}?`, `This costs ${money(c.price)}. Edris has ${money(S.state.money)}.`, `Buy for ${money(c.price)}`); if (!ok) return; }
      await act("buy", { p_item: c.id, p_qty: 1 }, c.kind === "gift" ? null : `Bought ${c.name}`);
      Sfx.play(c.kind === "gift" ? "love" : "pop");
      if (c.kind === "gift") {
        const line = { flowers: "They're beautiful!", chocolate: "Yum, thank you!", teddy: "Sooo cute!", jewelry: "I love it!!" }[c.id] || "Thank you!";
        if (S.state.moved_in) { say(line); view = "home"; render(); } else toast(`Yasmin: "${line}"`);
      }
      return;
    }
    if (d.feed) return act("feed", { p_inv: Number(d.feed) }).then(() => { Sfx.play("chomp"); squish(); });
    if (d.throw) return act("throw_out", { p_inv: Number(d.throw) }, "Thrown out");
    if (d.job) return act("take_job", { p_job: d.job }, "New job!");
    if (d.enroll) {
      const c = CAT[d.enroll];
      if (c.price > 200) { const ok = await confirmSheet(`Enroll in ${c.name}?`, `Tuition is ${money(c.price)}. It takes ${c.data.hours} hours, and school stress costs a little Fun each day.`, `Pay ${money(c.price)}`); if (!ok) return; }
      return act("enroll", { p_course: d.enroll }, "Enrolled!");
    }
    if (d.start) {
      const [k0, ref0] = d.start.split(":"), c0 = CAT[ref0];
      if (c0 && c0.price > 200) { const ok = await confirmSheet(`${c0.name}?`, `This costs ${money(c0.price)}. Edris has ${money(S.state.money)}.`, `Go for ${money(c0.price)}`); if (!ok) return; }
    }
    if (d.start) { const [k, ref] = d.start.split(":"); return act("start", { p_kind: k, p_ref: ref }).then(() => { if (k === "workout" || k === "date") view = "home"; render(); }); }
    switch (d.act) {
      case "phone": return openPhone();
      case "drawer": drawer = !drawer; drawerAnim = drawer; return render();
      case "tap": return act("tap_water", {}, "Glug glug");
      case "work": return act("start", { p_kind: "work", p_ref: null }).then(() => { view = "home"; render(); });
      case "wake": return act("wake_up", {}, "He's up… grumpy");
      case "water": return act("water_plant", {}, "Plant watered");
      case "feedCat": return act("feed_cat", {}, `${S.state.cat_name} is happy`);
      case "payBill": return act("pay_bill", { p_days: 1 }, "Rent paid");
      case "moveIn": return act("move_in", {}, "Yasmin moved in!").then(() => { view = "home"; render(); });
      case "propose": {
        const ok = await confirmSheet("Ready?", "This spends $10,000 on the ring, the wedding and the honeymoon, and finishes the game.", "Propose");
        if (!ok) return;
        const { data, error } = await sb.rpc("propose");
        if (error) return toast(niceError(error), true);
        await playWedding();
        setS(data); return render();
      }
      case "newLife": return act("new_life").then(() => { view = "home"; render(); });
    }
  };
  setupDrawerDrag();
}
// the proposal and wedding: three short scenes, tap to skip ahead
function playWedding() {
  return new Promise((done) => {
    const look = LOOK();
    const groom = { u: { s: ["#26222C", "#1A1720"], p: ["#26222C", "#1A1720", "#34353D"], body: ["suit", "tie"], tie: "#26222C", shoe: "#2B2433" }, arms: look.arms, glasses: look.glasses };
    const scenes = [
      `<div class="wed sunset"><div class="wed-chars"><div class="wc">${drawEdris("happy", look)}<div class="ringbox">${ART.ring}</div></div><div class="wc">${ART.yasmin}</div></div><h1 class="wed-title">Will you marry me?</h1></div>`,
      `<div class="wed sunset"><div class="burst">${"♥ ".repeat(14)}</div><div class="wed-chars"><div class="wc jump">${drawEdris("happy", look)}</div><div class="wc jump">${ART.yasmin}</div></div><h1 class="wed-title">YES!</h1></div>`,
      `<div class="wed garden"><div class="arch">${ART.arch}</div><div class="confetti"></div><div class="wed-chars"><div class="wc">${drawEdris("happy", groom)}</div><div class="wc">${ART.yasmin}<div class="crown"><i style="background:#F9A8D4"></i><i style="background:#fff"></i><i style="background:#F472B6"></i><i style="background:#fff"></i><i style="background:#F9A8D4"></i></div></div></div><h1 class="wed-title">Just married!</h1></div>`,
    ];
    const el = document.createElement("div"); el.className = "wedding"; root.appendChild(el);
    let i = 0, timer;
    const next = () => {
      clearTimeout(timer);
      if (i >= scenes.length) { el.remove(); return done(); }
      el.innerHTML = scenes[i] + `<div class="tapnext">Tap to continue</div>`;
      Sfx.play(i === 1 ? "love" : "pop");
      i++; timer = setTimeout(next, i === 3 ? 4200 : 3000);
    };
    el.onclick = next; next();
  });
}
function squish() { const c = $("#edrisChar"); if (c) { c.classList.remove("squish"); void c.offsetWidth; c.classList.add("squish"); } }

// drag food from the drawer up onto Edris. Sideways swipes scroll the drawer; an upward pull picks food up.
// Smooth: the floating food moves with a GPU transform once per frame, Edris's position is measured once,
// and the screen never redraws mid-drag.
function setupDrawerDrag() {
  if (READONLY) return;
  document.querySelectorAll(".dragme").forEach((el) => {
    el.addEventListener("pointerdown", (e) => {
      if (e.target.closest("button") || away() || (e.pointerType === "mouse" && e.button !== 0)) return;
      const pid = e.pointerId, sx = e.clientX, sy = e.clientY;
      let ghost = null, rect = null, raf = 0, x = sx, y = sy, hot = false, decided = false, target = null;
      dragging = true;   // hold screen refreshes from the first touch until the finger lifts
      const paint = () => {
        raf = 0;
        ghost.style.transform = `translate3d(${x - 30}px, ${y - 30}px, 0) scale(1.15)`;
        const h = !!rect && x > rect.left - 24 && x < rect.right + 24 && y > rect.top - 24 && y < rect.bottom + 12;
        if (h !== hot) { hot = h; if (target) target.classList.toggle("hungry-hover", h); ghost.classList.toggle("hot", h); }
      };
      const stop = () => {
        window.removeEventListener("pointermove", move); window.removeEventListener("pointerup", end); window.removeEventListener("pointercancel", end);
        if (raf) cancelAnimationFrame(raf);
      };
      const release = () => { dragging = false; if (pendingRender) { pendingRender = false; render(); } };
      const move = (ev) => {
        if (ev.pointerId !== pid) return;
        x = ev.clientX; y = ev.clientY;
        if (!decided) {
          const dx = x - sx, dy = y - sy;
          if (Math.abs(dx) > 8 && Math.abs(dx) > Math.abs(dy)) { stop(); release(); return; }   // sideways: let the drawer scroll
          if (dy < -6 && Math.abs(dy) >= Math.abs(dx)) {
            decided = true;
            target = $("#edrisChar");
            ghost = document.createElement("div"); ghost.className = "ghost"; ghost.innerHTML = el.querySelector(".art").innerHTML;
            document.body.appendChild(ghost);
            rect = target ? target.getBoundingClientRect() : null;
            el.classList.add("lifted");
            try { el.setPointerCapture(pid); } catch (err) {}
          } else return;
        }
        if (ev.cancelable) ev.preventDefault();
        if (!raf) raf = requestAnimationFrame(paint);
      };
      const end = (ev) => {
        if (ev.pointerId !== pid) return;
        stop();
        if (!ghost) return release();
        const fed = ev.type === "pointerup" && hot;
        ghost.remove(); el.classList.remove("lifted"); if (target) target.classList.remove("hungry-hover");
        if (fed) { dragging = false; pendingRender = false; act("feed", { p_inv: Number(el.dataset.inv) }, "Nom nom").then(() => { Sfx.play("chomp"); squish(); }); }
        else release();
      };
      window.addEventListener("pointermove", move, { passive: false }); window.addEventListener("pointerup", end); window.addEventListener("pointercancel", end);
    });
  });
}

// ---------------------------------------------------------------- timers
function tick() {
  if (!S || !S.alive) return;
  const n = nowMs();
  document.querySelectorAll("[data-until]").forEach((el) => {
    const a = new Date(el.dataset.from).getTime(), b = new Date(el.dataset.until).getTime();
    el.style.width = Math.max(0, Math.min(100, ((n - a) / (b - a)) * 100)) + "%";
  });
  document.querySelectorAll("[data-left]").forEach((el) => { el.textContent = fmtLeft(new Date(el.dataset.left) - n) + " left"; });
  if (S.activity && new Date(S.activity.ends_at).getTime() <= n && lastActivityId !== S.activity.id) {
    lastActivityId = S.activity.id; refresh();
  }
  if (S.task && new Date(S.task.ends_at).getTime() <= n && lastTaskId !== S.task.id) { lastTaskId = S.task.id; refresh(); }
}

// latest message from Edris for the speech bubble
async function loadBubble() {
  const { data } = await sb.from("messages").select("*").eq("sender", "edris").order("created_at", { ascending: false }).limit(1);
  const m = data && data[0];
  if (S) S.lastEdrisMsg = m && Date.now() - new Date(m.created_at).getTime() < 6 * 3600000 ? m : null;
}

async function start() {
  root.innerHTML = `<div class="loginwrap"><div class="center"><div style="width:140px">${ART.edris.sleepy}</div><p>Waking Edris up…</p></div></div>`;
  try { await loadCatalog(); } catch (e) {
    root.innerHTML = `<div class="loginwrap"><div class="center"><div style="width:130px">${ART.edris.sick}</div><h1 style="font-size:26px">Couldn't load the game</h1><p>${esc(niceError(e))}</p><button class="btn big" id="retry">Try again</button><button class="btn big w" id="out">Log out</button></div></div>`;
    $("#retry").onclick = start; $("#out").onclick = async () => { await sb.auth.signOut(); location.reload(); };
    return;
  }
  await refresh(); await loadBubble(); render();
  await welcomeBack();
  if (!READONLY) setInterval(() => { if (!document.hidden) localStorage.setItem("lastSeen", String(Date.now())); }, 20000);
  else setInterval(() => { if (!document.hidden && !dragging) refresh(); }, 8000);
  subscribeLive(READONLY ? ["messages", "moods", "cravings", "log", "inventory", "owned"] : ["messages", "moods", "cravings"], async () => {
    const before = S && S.lastEdrisMsg && S.lastEdrisMsg.id;
    await loadBubble(); lastJSON = ""; await refresh();
    if (S && S.lastEdrisMsg && S.lastEdrisMsg.id !== before) Sfx.play("buzz");
    if (isPhoneOpen() && sub.phone === "messages") openPhone("messages");
  });
  setInterval(tick, 1000);
  setInterval(() => { if (!busy) refresh(); }, 60000);
  document.addEventListener("visibilitychange", async () => {
    if (document.hidden) { localStorage.setItem("lastSeen", String(Date.now())); return; }
    await refresh(); await welcomeBack();
  });
}

// "While you were gone": a summary when she comes back after 15+ minutes
async function welcomeBack() {
  if (READONLY) return;
  const last = Number(localStorage.getItem("lastSeen") || 0);
  localStorage.setItem("lastSeen", String(Date.now()));
  if (!last || Date.now() - last < 15 * 60000 || !S || !S.alive || isPhoneOpen()) return;
  const since = new Date(last - serverOffset).toISOString();
  const { data } = await sb.from("log").select("*").eq("run_id", S.run.id).gt("created_at", since).neq("actor", "yasmin").order("created_at", { ascending: true }).limit(30);
  const st = S.state, lines = [];
  (data || []).forEach((l) => lines.push(`<div class="row" style="font-size:14px;font-weight:700"><span style="width:9px;height:9px;border-radius:50%;flex:none;border:1.5px solid var(--ol);background:${l.actor === "edris" ? "#6D3FD8" : "#F2933A"}"></span><span class="grow">${esc(l.text)}</span><span class="meta">${clock(l.created_at)}</span></div>`));
  const status = [];
  [["hunger", "Hunger"], ["thirst", "Thirst"], ["fun", "Fun"]].forEach(([k, n]) => { if (st[k] < 35) status.push(`<span class="chip ${st[k] < 20 ? "c-bad" : "c-warn"}">${n} ${Math.round(st[k])}</span>`); });
  if (st.home !== "parents" && (!st.bills_paid_through || st.bills_paid_through < todayET())) status.push(`<span class="chip c-bad">Rent due tonight</span>`);
  if (S.activity) status.push(`<span class="chip c-no">Out until ${clock(S.activity.ends_at)}</span>`);
  if (S.craving) status.push(`<span class="chip c-warn">Craving ${esc(CAT[S.craving.item_id]?.name)}</span>`);
  const el = document.createElement("div"); el.className = "sheet-bg"; el.id = "sheet";
  el.innerHTML = `<div class="sheet"><div class="sheet-head"><div class="face" style="width:52px;height:52px">${drawEdris(edrisFace(S), LOOK())}</div><div class="grow"><div class="name" style="font-size:21px">While you were gone</div><div class="meta">${fmtLeft(Date.now() - last)} away</div></div></div>
    <div class="sheet-body">${status.length ? `<div class="chips">${status.join("")}</div>` : `<div class="chip c-ok" style="align-self:flex-start">Edris is doing fine</div>`}
    ${lines.length ? lines.join("") : `<div class="meta">Nothing happened. It was quiet.</div>`}
    <button class="btn big" data-close>Got it</button></div></div>`;
  root.appendChild(el);
  el.addEventListener("click", (e) => { if (e.target === el || e.target.closest("[data-close]")) el.remove(); });
}

boot(root, READONLY ? "edris" : "player", READONLY ? "Watch Yasmin's screen" : "Take care of Edris", start);
