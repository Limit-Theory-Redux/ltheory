let DB = { files: [], items: [], modules: [], recipes: [], hulls: [], weapons: {}, docs: {}, nextIds: {} };
let DRAFT = { items: {}, modules: {}, recipes: {}, hulls: {}, weapons: {}, docs: {}, raw: {} };
let STATE = {
  tab: 'items',
  search: '',
  filter1: '',
  filter2: '',
  sortKey: 'id',
  sortDir: 1,
  selectedId: null,
  docSection: {},
  rawFile: 'items.toml',
  rawDisk: {},
};

function draftCount() {
  return Object.keys(DRAFT.items).length
    + Object.keys(DRAFT.modules).length
    + Object.keys(DRAFT.recipes).length
    + Object.keys(DRAFT.hulls).length
    + Object.keys(DRAFT.weapons).length
    + Object.keys(DRAFT.docs).length
    + Object.keys(DRAFT.raw).length;
}

function updateDraftBadges() {
  const n = draftCount();
  const btn = document.getElementById('btnSaveAll');
  const disc = document.getElementById('btnDiscardAll');
  btn.textContent = n > 0 ? `Save All (${n})` : 'Saved';
  btn.disabled = n === 0;
  btn.className = n > 0 ? 'btn save-dirty' : 'btn';
  disc.style.display = n > 0 ? '' : 'none';

  const ci = Object.keys(DRAFT.items).length;
  const cm = Object.keys(DRAFT.modules).length;
  const cr = Object.keys(DRAFT.recipes).length;
  const ch = Object.keys(DRAFT.hulls).length;
  const cw = Object.keys(DRAFT.weapons).length;
  const cx = Object.keys(DRAFT.raw).length;
  document.getElementById('cnt-items').textContent = `(${mergedItems().length}${ci ? ' · ' + ci + '●' : ''})`;
  document.getElementById('cnt-modules').textContent = `(${mergedModules().length}${cm ? ' · ' + cm + '●' : ''})`;
  document.getElementById('cnt-recipes').textContent = `(${mergedRecipes().length}${cr ? ' · ' + cr + '●' : ''})`;
  document.getElementById('cnt-hulls').textContent = `(${mergedHulls().length}${ch ? ' · ' + ch + '●' : ''})`;
  document.getElementById('cnt-weapons').textContent = cw ? `(${cw}●)` : '';
  document.getElementById('cnt-raw').textContent = cx ? `(${cx}●)` : `(${(DB.files || []).length})`;
  for (const name of ['loot', 'ores', 'zones', 'salvage', 'missions', 'npcs', 'professions']) {
    const el = document.getElementById('cnt-doc-' + name);
    if (el) el.textContent = DRAFT.docs[name + '.toml'] ? '●' : '';
  }
}

function mergedList(baseList, draftMap) {
  const byId = new Map((baseList || []).map(x => [x.id, x]));
  for (const [k, v] of Object.entries(draftMap)) byId.set(parseId(k), v);
  return [...byId.values()];
}
function mergedItems()   { return mergedList(DB.items, DRAFT.items); }
function mergedModules() { return mergedList(DB.modules, DRAFT.modules); }
function mergedRecipes() { return mergedList(DB.recipes, DRAFT.recipes); }
function mergedHulls()   { return mergedList(DB.hulls, DRAFT.hulls); }

function nextAllocId(kind) {
  const baseNext = DB.nextIds[kind] || 1;
  const draftMap = kind === 'item' ? DRAFT.items : kind === 'module' ? DRAFT.modules : kind === 'hull' ? DRAFT.hulls : DRAFT.recipes;
  let mx = baseNext - 1;
  for (const k of Object.keys(draftMap)) mx = Math.max(mx, Number(k));
  return mx + 1;
}

const announce = (() => {
  const lastByKey = new Map();
  const queues = { polite: [], assertive: [] };
  const busy = { polite: false, assertive: false };
  function flush(kind) {
    const q = queues[kind];
    if (!q.length) { busy[kind] = false; return; }
    busy[kind] = true;
    const text = q.shift();
    const node = document.getElementById(kind === 'assertive' ? 'sr-alert' : 'sr-status');
    if (node) {
      if (node.textContent === text) {
        node.textContent = '';
        if (typeof requestAnimationFrame === 'function') {
          requestAnimationFrame(() => { node.textContent = text; });
        } else {
          setTimeout(() => { node.textContent = text; }, 0);
        }
      } else {
        node.textContent = text;
      }
    }
    setTimeout(() => flush(kind), 60);
  }
  return function announce(msg, { assertive = false, key = null } = {}) {
    const text = String(msg ?? '').trim();
    if (!text) return;
    if (key !== null) {
      if (lastByKey.get(key) === text) return;
      lastByKey.set(key, text);
    }
    const kind = assertive ? 'assertive' : 'polite';
    queues[kind].push(text);
    if (!busy[kind]) flush(kind);
  };
})();

function toast(msg, isErr = false) {
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.className = isErr ? 'show err' : 'show';
  clearTimeout(el._t);
  el._t = setTimeout(() => { el.className = ''; }, 2800);
  announce(msg, { assertive: Boolean(isErr) });
}

function esc(s) {
  return String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function sanitizeDomId(raw) {
  const str = String(raw ?? '');
  const clean = str.trim().replace(/[^A-Za-z0-9_-]+/g, '-').replace(/^-+|-+$/g, '') || 'field';
  if (clean === str && /^[A-Za-z0-9_-]+$/.test(str)) return clean;
  let h = 2166136261;
  for (let i = 0; i < str.length; i++) {
    h ^= str.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return `${clean}-${(h >>> 0).toString(36)}`;
}

function renderFormField({ id, label = '', labelHtml, controlHtml, hint = '', extraHtml = '', className = 'field', style = '' }) {
  const fieldId = id ? String(id) : `fld_${sanitizeDomId(label || 'control')}`;
  const lbl = labelHtml !== undefined ? labelHtml : esc(label);
  const hintHtml = hint ? `<span class="field-hint">${esc(hint)}</span>` : '';
  const styleAttr = style ? ` style="${style}"` : '';
  return `<div class="${className}"${styleAttr}><label for="${esc(fieldId)}">${lbl}</label>${controlHtml}${extraHtml}${hintHtml}</div>`;
}

function fieldInput({ id, label = '', labelHtml, value = '', type = 'text', className = '', attrs = '', hint = '', extraHtml = '', fieldStyle = '' }) {
  const fieldId = id ? String(id) : `fld_${sanitizeDomId(label || 'input')}`;
  const clsAttr = className ? ` class="${className}"` : '';
  const typeAttr = type && type !== 'text' ? ` type="${type}"` : '';
  const extra = attrs ? ` ${attrs}` : '';
  const controlHtml = `<input id="${esc(fieldId)}"${clsAttr}${typeAttr} value="${esc(value)}"${extra}>`;
  return renderFormField({ id: fieldId, label, labelHtml, controlHtml, hint, extraHtml, style: fieldStyle });
}

function fieldTextarea({ id, label = '', labelHtml, value = '', className = '', attrs = '', hint = '', fieldStyle = '' }) {
  const fieldId = id ? String(id) : `fld_${sanitizeDomId(label || 'textarea')}`;
  const clsAttr = className ? ` class="${className}"` : '';
  const extra = attrs ? ` ${attrs}` : '';
  const controlHtml = `<textarea id="${esc(fieldId)}"${clsAttr}${extra}>${esc(value)}</textarea>`;
  return renderFormField({ id: fieldId, label, labelHtml, controlHtml, hint, style: fieldStyle });
}

function fieldSelect({ id, label = '', labelHtml, optionsHtml = '', className = '', attrs = '', hint = '', fieldStyle = '' }) {
  const fieldId = id ? String(id) : `fld_${sanitizeDomId(label || 'select')}`;
  const clsAttr = className ? ` class="${className}"` : '';
  const extra = attrs ? ` ${attrs}` : '';
  const controlHtml = `<select id="${esc(fieldId)}"${clsAttr}${extra}>${optionsHtml}</select>`;
  return renderFormField({ id: fieldId, label, labelHtml, controlHtml, hint, style: fieldStyle });
}

function parseId(raw) {
  if (typeof raw === 'number') return raw;
  const s = String(raw ?? '');
  if (s !== '' && Number.isFinite(Number(s))) return Number(s);
  return s;
}

function fmtKm(v) {
  if (v == null || v === '') return '';
  const n = Number(v);
  return Number.isFinite(n) ? String(+(n / 1000).toFixed(3)) : String(v);
}

function fmtLocaleNum(v, fallbackHtml = '') {
  if (v == null || v === '' || v === 0) return fallbackHtml;
  const n = Number(v);
  return Number.isFinite(n) ? esc(n.toLocaleString()) : esc(v);
}

function fmtStatNum(v, fallback = 0) {
  if (v == null || v === '') return esc(Number(fallback).toLocaleString());
  const n = Number(v);
  return Number.isFinite(n) ? esc(n.toLocaleString()) : esc(v);
}

function cssEscape(val) {
  const s = String(val ?? '');
  if (typeof CSS !== 'undefined' && typeof CSS.escape === 'function') return CSS.escape(s);
  return s.replace(/["\\]/g, '\\$&');
}

function itemPriceMap() {
  const m = {};
  for (const it of mergedItems()) m[it.name] = Number(it.price || 0);
  return m;
}

const CSRF_TOKEN = document.querySelector('meta[name="csrf-token"]')?.getAttribute('content') || '';

async function api(url, opts = {}) {
  const method = (opts.method || 'GET').toUpperCase();
  const headers = new Headers(opts.headers || {});
  if (method === 'POST') {
    headers.set('X-CSRF-Token', CSRF_TOKEN);
    if (!headers.has('Content-Type')) {
      headers.set('Content-Type', 'application/json');
    }
  }
  const res = await fetch(url, { ...opts, headers });
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

async function reloadAll() {
  if (draftCount() > 0 && !confirm(`You have ${draftCount()} unsaved cached edit(s). Discard them and reload from disk?`)) return;
  try {
    DB = await api('/api/data');
    DRAFT = { items: {}, modules: {}, recipes: {}, hulls: {}, weapons: {}, docs: {}, raw: {} };
    STATE.rawDisk = {};
    refreshItemDatalist();
    updateDraftBadges();
    if (STATE.tab === 'raw') await loadRawFile(STATE.rawFile);
    render();
  } catch (e) {
    toast(e.message, true);
  }
}

function refreshItemDatalist() {
  const dl = document.getElementById('allItemNames');
  dl.innerHTML = mergedItems().map(it => `<option value="${esc(it.name)}">`).join('');
}

async function saveAllDrafts() {
  const n = draftCount();
  if (n === 0) return;
  try {
    const items = Object.values(DRAFT.items);
    for (const it of items) {
      if (!it.name || !it.group) throw new Error(`Item #${it.id}: Name and Group are required`);
    }
    const modules = Object.values(DRAFT.modules);
    for (const m of modules) {
      if (!m.name) throw new Error(`Module #${m.id}: Name is required`);
      if (!m.item) m.item = m.name;
    }
    const recipes = Object.values(DRAFT.recipes);
    for (const r of recipes) {
      if (!r.name || !r.class) throw new Error(`Recipe #${r.id}: Name and Class are required`);
    }
    const hulls = Object.values(DRAFT.hulls);
    for (const h of hulls) {
      if (!h.name || !h.item) throw new Error(`Ship #${h.id}: Name and Item are required`);
    }
    const weapons = Object.entries(DRAFT.weapons).map(([key, fields]) => ({ key, fields }));
    const payload = { items, modules, recipes, hulls, weapons, docs: DRAFT.docs, raw: DRAFT.raw };
    const res = await api('/api/save-all', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
    DB = res.data;
    DRAFT = { items: {}, modules: {}, recipes: {}, hulls: {}, weapons: {}, docs: {}, raw: {} };
    STATE.rawDisk = {};
    refreshItemDatalist();
    updateDraftBadges();
    if (STATE.tab === 'raw') await loadRawFile(STATE.rawFile);
    const cas = res.cascades || [];
    if (cas.length > 0) {
      const totalRefs = cas.reduce((s, c) => s + Object.values(c.files || {}).reduce((a, b) => a + b, 0), 0);
      toast(`Saved ${res.saved} change(s) · Cascaded ${cas.length} rename(s) across ${totalRefs} reference(s)`);
    } else {
      toast(`Saved ${res.saved} change(s) to res/data/*.toml`);
    }
    render();
    runTool('data-check');
  } catch (e) {
    toast(e.message, true);
  }
}

function discardAllDrafts() {
  if (!confirm(`Discard all ${draftCount()} cached unsaved edit(s)?`)) return;
  DRAFT = { items: {}, modules: {}, recipes: {}, hulls: {}, weapons: {}, docs: {}, raw: {} };
  refreshItemDatalist();
  updateDraftBadges();
  render();
  toast('Discarded cached edits');
}

function revertSingle(bucket, key) {
  if (!DRAFT[bucket]) return;
  delete DRAFT[bucket][key];
  refreshItemDatalist();
  updateDraftBadges();
  render();
  toast('Reverted entry');
}

window.addEventListener('keydown', e => {
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 's') {
    e.preventDefault();
    if (draftCount() > 0) saveAllDrafts();
  }
});

window.addEventListener('beforeunload', e => {
  if (draftCount() > 0) { e.preventDefault(); e.returnValue = ''; }
});

async function runTool(kind) {
  const drawer = document.getElementById('termDrawer');
  const title = document.getElementById('termTitle');
  const out = document.getElementById('termOut');
  drawer.classList.add('open');
  title.textContent = `Running ${kind}...`;
  title.style.color = 'var(--gold)';
  out.textContent = 'Running...';
  try {
    const res = await api('/api/validate', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ kind }),
    });
    const summary = `${kind} — ${res.ok ? 'PASSED (exit 0)' : 'FAILED (exit ' + res.code + ')'}`;
    title.textContent = summary;
    title.style.color = res.ok ? 'var(--green)' : 'var(--red)';
    out.textContent = res.output || '(no output)';
    announce(summary, { assertive: !res.ok });
  } catch (e) {
    title.textContent = `${kind} — ERROR`;
    title.style.color = 'var(--red)';
    out.textContent = e.message;
    announce(`${kind} error: ${e.message}`, { assertive: true });
  }
}

// Drag-resizable bottom terminal drawer (remembers height in localStorage)
(() => {
  const drawer = document.getElementById('termDrawer');
  const resizer = document.getElementById('termResizer');
  if (!drawer || !resizer) return;
  const saved = Number(localStorage.getItem('meridian_term_height'));
  if (saved >= 80) drawer.style.height = saved + 'px';

  let startY = 0, startH = 0, dragging = false;
  resizer.addEventListener('mousedown', e => {
    dragging = true;
    startY = e.clientY;
    startH = drawer.getBoundingClientRect().height;
    resizer.classList.add('dragging');
    document.body.style.cursor = 'ns-resize';
    document.body.style.userSelect = 'none';
    e.preventDefault();
  });
  window.addEventListener('mousemove', e => {
    if (!dragging) return;
    const maxH = Math.max(120, window.innerHeight - 120);
    const nextH = Math.max(80, Math.min(maxH, Math.round(startH + (startY - e.clientY))));
    drawer.style.height = nextH + 'px';
  });
  window.addEventListener('mouseup', () => {
    if (!dragging) return;
    dragging = false;
    resizer.classList.remove('dragging');
    document.body.style.cursor = '';
    document.body.style.userSelect = '';
    localStorage.setItem('meridian_term_height', String(Math.round(drawer.getBoundingClientRect().height)));
  });
})();

const tabButtons = [...document.querySelectorAll('.tab')];
async function activateTab(btn) {
  tabButtons.forEach(b => {
    b.classList.remove('active');
    b.setAttribute('aria-selected', 'false');
  });
  btn.classList.add('active');
  btn.setAttribute('aria-selected', 'true');
  const app = document.getElementById('app');
  if (app && btn.id) app.setAttribute('aria-labelledby', btn.id);
  STATE.tab = btn.dataset.tab;
  STATE.filter1 = '';
  STATE.filter2 = '';
  STATE.sortKey = 'id';
  STATE.sortDir = 1;
  STATE.selectedId = null;
  if (STATE.tab === 'raw') await loadRawFile(STATE.rawFile);
  render(true);
}
tabButtons.forEach((btn, idx) => {
  btn.addEventListener('click', () => activateTab(btn));
  btn.addEventListener('keydown', e => {
    let nextIdx = -1;
    if (e.key === 'ArrowRight') nextIdx = (idx + 1) % tabButtons.length;
    else if (e.key === 'ArrowLeft') nextIdx = (idx - 1 + tabButtons.length) % tabButtons.length;
    else if (e.key === 'Home') nextIdx = 0;
    else if (e.key === 'End') nextIdx = tabButtons.length - 1;
    if (nextIdx >= 0) {
      e.preventDefault();
      tabButtons[nextIdx].focus();
      activateTab(tabButtons[nextIdx]);
    }
  });
});

document.getElementById('btnSaveAll')?.addEventListener('click', saveAllDrafts);
document.getElementById('btnDiscardAll')?.addEventListener('click', discardAllDrafts);
document.getElementById('btnReload')?.addEventListener('click', reloadAll);
document.getElementById('btnCloseTerm')?.addEventListener('click', () => {
  document.getElementById('termDrawer')?.classList.remove('open');
});
document.querySelectorAll('[data-tool]').forEach(btn => {
  btn.addEventListener('click', () => runTool(btn.dataset.tool));
});

function sortBy(key) {
  if (STATE.sortKey === key) STATE.sortDir *= -1;
  else { STATE.sortKey = key; STATE.sortDir = 1; }
  render(false, { focusSortKey: key });
}

function render(resetScroll = false, opts = {}) {
  updateDraftBadges();
  const prevWrap = !resetScroll ? document.querySelector('.table-wrap') : null;
  const savedTop = prevWrap ? prevWrap.scrollTop : 0;
  const savedLeft = prevWrap ? prevWrap.scrollLeft : 0;
  const app = document.getElementById('app');
  if (STATE.tab === 'items') renderItems(app);
  else if (STATE.tab === 'modules') renderModules(app);
  else if (STATE.tab === 'recipes') renderRecipes(app);
  else if (STATE.tab === 'hulls') renderHulls(app);
  else if (STATE.tab === 'weapons') renderWeapons(app);
  else if (STATE.tab.startsWith('doc:')) renderStructuredDoc(app, STATE.tab.slice(4));
  else if (STATE.tab === 'raw') renderRaw(app);
  const nextWrap = document.querySelector('.table-wrap');
  if (nextWrap) {
    nextWrap.scrollTop = resetScroll ? 0 : savedTop;
    nextWrap.scrollLeft = resetScroll ? 0 : savedLeft;
  }
  if (opts && opts.focusSortKey) {
    const sortBtn = app.querySelector(`.sort-btn[data-sort-key="${cssEscape(opts.focusSortKey)}"]`);
    if (sortBtn && document.activeElement !== sortBtn) sortBtn.focus();
  }
}

function syncSortHeaders(app) {
  if (!app || typeof app.querySelectorAll !== 'function') return;
  app.querySelectorAll('th.sortable .sort-btn[data-sort-key]').forEach(btn => {
    const th = typeof btn.closest === 'function' ? btn.closest('th') : null;
    if (!th || typeof th.setAttribute !== 'function') return;
    const key = btn.dataset.sortKey;
    const ariaSort = STATE.sortKey === key ? (STATE.sortDir === 1 ? 'ascending' : 'descending') : 'none';
    if (typeof th.getAttribute !== 'function' || th.getAttribute('aria-sort') !== ariaSort) {
      th.setAttribute('aria-sort', ariaSort);
    }
  });
}

const FIELD_LABEL = {
  items: {
    name: 'Name',
    group: 'Group',
    volume: 'Volume',
    mass: 'Mass',
    price: 'Price',
    description: 'Description',
  },
  modules: {
    name: 'Name',
    slot: 'Slot',
    class: 'Class',
  },
  recipes: {
    name: 'Name',
    class: 'Category',
    duration: 'Duration',
  },
  hulls: {
    name: 'Name',
    class: 'Class',
    role: 'Role',
    hp: 'Hull HP',
    shd: 'Shield',
    cargoCapacity: 'Cargo',
    moduleSlots: 'Slots',
  },
};

function recordKindLabel(bucket) {
  if (bucket === 'items') return 'Item';
  if (bucket === 'modules') return 'Module';
  if (bucket === 'recipes') return 'Recipe';
  if (bucket === 'hulls') return 'Ship';
  return 'Record';
}

function recordDisplayLabel(bucket, rec) {
  const kind = recordKindLabel(bucket);
  const name = (rec && rec.name) ? String(rec.name).trim() : '';
  return name ? `${kind} ${rec.id} (${name})` : `${kind} ${rec.id}`;
}

function cellEditLabel(bucket, rec, field) {
  const col = (FIELD_LABEL[bucket] && FIELD_LABEL[bucket][field]) || field;
  return `Edit ${col} for ${recordDisplayLabel(bucket, rec)}`;
}

function renderSortTh(key, label, opts = {}) {
  const ariaSort = STATE.sortKey === key ? (STATE.sortDir === 1 ? 'ascending' : 'descending') : 'none';
  const thCls = opts.cls ? `sortable ${opts.cls}` : 'sortable';
  const styleAttr = opts.style ? ` style="${esc(opts.style)}"` : '';
  return `<th scope="col" class="${thCls}" aria-sort="${ariaSort}"${styleAttr}><button type="button" class="sort-btn" data-sort-key="${esc(key)}">${esc(label)}</button></th>`;
}

function renderRowSelectButtonHtml(bucket, rec, dirty, isSelected) {
  const label = `Select ${recordDisplayLabel(bucket, rec)}`;
  const dot = dirty ? '<span class="dirty-dot" aria-hidden="true">●</span>' : '';
  return `<button type="button" class="row-select-btn" data-row-id="${esc(rec.id)}" aria-pressed="${isSelected ? 'true' : 'false'}" aria-label="${esc(label)}">${dot}${esc(rec.id)}</button>`;
}

function renderRowIdCell(bucket, rec, dirty, isSelected) {
  return `<td class="row-id-cell mono dim">${renderRowSelectButtonHtml(bucket, rec, dirty, isSelected)}</td>`;
}

function renderEditableCell(bucket, rec, field, opts = {}) {
  const tdCls = opts.cls ? `${opts.cls} editable` : 'editable';
  const titleAttr = opts.title ? ` title="${esc(opts.title)}"` : '';
  return `<td class="${tdCls}" data-bucket="${esc(bucket)}" data-id="${esc(rec.id)}" data-edit="${esc(field)}"${titleAttr}>${formatCellHtml(bucket, rec, field, opts)}</td>`;
}

function updateRowIdCell(tr, bucket, rec, dirty) {
  if (!tr || !tr.children[0]) return;
  const td = tr.children[0];
  const btn = td.querySelector('button.row-select-btn');
  const dot = dirty ? '<span class="dirty-dot" aria-hidden="true">●</span>' : '';
  const label = `Select ${recordDisplayLabel(bucket, rec)}`;
  if (btn) {
    btn.innerHTML = `${dot}${esc(rec.id)}`;
    btn.setAttribute('aria-label', label);
  } else {
    td.innerHTML = renderRowSelectButtonHtml(bucket, rec, dirty, tr.classList.contains('selected'));
  }
}

function updateEditableCell(td, bucket, rec, field, opts = {}) {
  if (!td || td.classList.contains('editing')) return;
  const btn = td.querySelector('button.cell-btn');
  if (btn) {
    btn.innerHTML = opts.valueHtml !== undefined ? opts.valueHtml : formatCellValueHtml(bucket, rec, field);
    btn.setAttribute('aria-label', cellEditLabel(bucket, rec, field));
  } else {
    td.innerHTML = formatCellHtml(bucket, rec, field, opts);
  }
  if (opts.title !== undefined) td.title = opts.title;
}

/* ======================== ITEMS TAB ======================== */
function mountItemsShell(app, groups, groupsKey, nextId, tbodyHtml) {
  app.dataset.tab = 'items';
  app.innerHTML = `
    <section class="list-pane" aria-labelledby="view-heading">
      <h2 id="view-heading" class="sr-only">Items</h2>
      <div class="toolbar">
        <input class="search" id="srch" aria-label="Search items" placeholder="Search items by id, name, description..." value="${esc(STATE.search)}">
        <select id="flt1" aria-label="Filter items by group">
          <option value="">All Groups (${groups.length})</option>
          ${groups.map(g => `<option value="${esc(g)}" ${STATE.filter1===g?'selected':''}>${esc(g)}</option>`).join('')}
        </select>
        <button class="btn primary" id="btnNewItem">+ New Item (#${esc(nextId)})</button>
      </div>
      <div class="table-wrap" tabindex="0" role="region" aria-label="Items table">
        <table>
          <thead><tr>
            ${renderSortTh('id', 'ID', { style: 'width:58px' })}
            ${renderSortTh('name', 'Name', { style: 'width:28%' })}
            ${renderSortTh('group', 'Group', { style: 'width:136px' })}
            ${renderSortTh('volume', 'Vol m³', { style: 'width:72px;text-align:right' })}
            ${renderSortTh('mass', 'Mass t', { style: 'width:68px;text-align:right' })}
            ${renderSortTh('price', 'Price', { style: 'width:88px;text-align:right' })}
            <th scope="col">Description</th>
          </tr></thead>
          <tbody id="itemsBody">${tbodyHtml}</tbody>
        </table>
      </div>
    </section>
    <aside class="editor-pane" id="itemEditor" aria-label="Item editor"></aside>
  `;
  const flt1 = document.getElementById('flt1');
  if (flt1) flt1.dataset.optionsKey = groupsKey;
  bindToolbar();
  document.getElementById('btnNewItem').onclick = () => {
    const id = nextAllocId('item');
    DRAFT.items[id] = { id, name: '', group: STATE.filter1 || 'Equipment', mass: 10, volume: 12.5, price: 1000, description: '' };
    STATE.selectedId = id;
    render();
    document.getElementById('f_name')?.focus();
  };
}

function renderItems(app) {
  const all = mergedItems();
  const groups = [...new Set(all.map(i => i.group))];
  const groupsKey = JSON.stringify(groups);
  const q = STATE.search.toLowerCase();
  let rows = all.filter(it => {
    if (STATE.filter1 && it.group !== STATE.filter1) return false;
    if (q && !`${it.id} ${it.name} ${it.group} ${it.description || ''}`.toLowerCase().includes(q)) return false;
    return true;
  });
  rows.sort((a, b) => {
    const va = a[STATE.sortKey] ?? '';
    const vb = b[STATE.sortKey] ?? '';
    if (typeof va === 'number' || typeof vb === 'number') return (Number(va || 0) - Number(vb || 0)) * STATE.sortDir;
    return String(va).localeCompare(String(vb)) * STATE.sortDir;
  });

  const modByItem = new Map(mergedModules().map(m => [m.item, m]));
  const sel = all.find(i => i.id === STATE.selectedId) || null;
  const nextId = nextAllocId('item');
  const tbodyHtml = rows.map(it => {
    const dirty = Boolean(DRAFT.items[it.id]);
    const isSel = Boolean(sel && sel.id === it.id);
    const linkedMod = modByItem.get(it.name);
    const effDesc = it.description || (linkedMod && linkedMod.description) || '';
    return `
      <tr data-id="${esc(it.id)}" class="${isSel?'selected':''} ${dirty?'dirty':''}"${isSel?' aria-current="true"':''}>
        ${renderRowIdCell('items', it, dirty, isSel)}
        ${renderEditableCell('items', it, 'name')}
        ${renderEditableCell('items', it, 'group')}
        ${renderEditableCell('items', it, 'volume', { cls: 'num' })}
        ${renderEditableCell('items', it, 'mass', { cls: 'num dim' })}
        ${renderEditableCell('items', it, 'price', { cls: 'num' })}
        ${renderEditableCell('items', it, 'description', { cls: 'dim', title: effDesc, valueHtml: esc(effDesc) })}
      </tr>
    `;
  }).join('');

  if (app.dataset.tab !== 'items') {
    mountItemsShell(app, groups, groupsKey, nextId, tbodyHtml);
  } else {
    const srch = document.getElementById('srch');
    if (srch && srch.value !== STATE.search) srch.value = STATE.search;

    const flt1 = document.getElementById('flt1');
    if (flt1) {
      if (flt1.dataset.optionsKey !== groupsKey) {
        flt1.innerHTML = `<option value="">All Groups (${groups.length})</option>`
          + groups.map(g => `<option value="${esc(g)}">${esc(g)}</option>`).join('');
        flt1.dataset.optionsKey = groupsKey;
      }
      if (flt1.value !== STATE.filter1) flt1.value = STATE.filter1;
    }

    const btnNew = document.getElementById('btnNewItem');
    if (btnNew) btnNew.textContent = `+ New Item (#${nextId})`;

    syncSortHeaders(app);
    const tbody = document.getElementById('itemsBody');
    if (tbody) tbody.innerHTML = tbodyHtml;
  }
  if (sel) renderItemForm(sel);
  else document.getElementById('itemEditor').innerHTML = `<div class="editor-body dim">Select an item to edit or click <strong>+ New Item</strong>.<br><br>Edits are cached automatically as you move between items. Press <strong>Save All</strong> (or <span class="mono">Ctrl+S</span>) when ready.</div>`;
}

function syncLinkedDescription(sourceBucket, rec) {
  const desc = (rec.description || '').trim();
  if (sourceBucket === 'items') {
    const mod = mergedModules().find(m => m.item === rec.name);
    if (mod && (mod.description || '').trim() !== desc) {
      DRAFT.modules[mod.id] = { ...mod, description: desc };
    }
  } else if (sourceBucket === 'modules') {
    const it = mergedItems().find(i => i.name === rec.item);
    if (it && (it.description || '').trim() !== desc) {
      DRAFT.items[it.id] = { ...it, description: desc };
    }
  }
}

function renderItemForm(it) {
  const all = mergedItems();
  const groups = [...new Set(all.map(i => i.group))];
  const dirty = Boolean(DRAFT.items[it.id]);
  const linkedMod = mergedModules().find(m => m.item === it.name);
  const shownDesc = it.description || (linkedMod && linkedMod.description) || '';
  const pane = document.getElementById('itemEditor');
  pane.innerHTML = `
    <div class="editor-head">
      <h3>${dirty ? '● ' : ''}Item #${esc(it.id)}</h3>
      <span class="pill ${dirty?'gold':'teal'} mono">${dirty ? 'CACHED' : 'id = ' + esc(it.id)}</span>
    </div>
    <div class="editor-body">
      ${fieldInput({ id: 'f_name', label: 'Name', value: it.name })}
      ${fieldInput({
        id: 'f_group',
        label: 'Group',
        value: it.group,
        attrs: 'list="grpList"',
        extraHtml: `<datalist id="grpList">${groups.map(g => `<option value="${esc(g)}">`).join('')}</datalist>`,
      })}
      <div class="row3">
        ${fieldInput({ id: 'f_volume', label: 'Volume (m³)', type: 'number', attrs: 'step="any"', value: it.volume ?? it.mass ?? 0 })}
        ${fieldInput({ id: 'f_mass', label: 'Mass (t)', type: 'number', attrs: 'step="any"', value: it.mass ?? 0 })}
        ${fieldInput({ id: 'f_price', label: 'Price (cr)', type: 'number', attrs: 'step="any"', value: it.price ?? 0 })}
      </div>
      ${fieldTextarea({
        id: 'f_desc',
        labelHtml: `Description ${linkedMod ? '<span style="color:var(--teal)">(auto-synced with Module #' + esc(linkedMod.id) + ')</span>' : '(optional — shown on tooltip)'}`,
        value: shownDesc,
        attrs: 'placeholder="Optional lore or usage description..."',
      })}
      <div class="field">
        <h4 class="field-label">Live Tooltip Preview</h4>
        <div class="tt-card" id="ttPrev"></div>
      </div>
      <div class="field">
        <h4 class="field-label">Foreign-Key References <span style="color:var(--teal)">(auto-cascaded on rename)</span></h4>
        <div class="dim mono" style="font-size:11px;line-height:1.5" id="fkRefs"></div>
      </div>
    </div>
    <div class="editor-foot">
      <span class="dim mono" style="font-size:11px">Auto-cached · Ctrl+S to save</span>
      <div style="display:flex;gap:6px">
        ${dirty ? `<button class="btn sm danger" data-action="revert" data-bucket="items" data-key="${esc(it.id)}">Revert</button>` : ''}
        <button class="btn sm primary" data-action="save-all">Save All</button>
      </div>
    </div>
  `;
  const syncItem = () => {
    const updated = {
      id: it.id,
      name: document.getElementById('f_name').value,
      group: document.getElementById('f_group').value,
      volume: Number(document.getElementById('f_volume').value || 0),
      mass: Number(document.getElementById('f_mass').value || 0),
      price: Number(document.getElementById('f_price').value || 0),
      description: document.getElementById('f_desc').value,
    };
    DRAFT.items[it.id] = updated;
    syncLinkedDescription('items', updated);
    refreshItemDatalist();
    updateDraftBadges();
    updatePrev(updated);
    // Update the selected table row live without losing input focus
    const tr = document.querySelector('tr.selected');
    if (tr) {
      tr.classList.add('dirty');
      updateRowIdCell(tr, 'items', updated, true);
      updateEditableCell(tr.children[1], 'items', updated, 'name');
      updateEditableCell(tr.children[2], 'items', updated, 'group');
      updateEditableCell(tr.children[3], 'items', updated, 'volume');
      updateEditableCell(tr.children[4], 'items', updated, 'mass');
      updateEditableCell(tr.children[5], 'items', updated, 'price');
      updateEditableCell(tr.children[6], 'items', updated, 'description', { valueHtml: esc(updated.description || ''), title: updated.description || '' });
    }
  };
  const updatePrev = (u) => {
    const d = (u.description || (linkedMod && linkedMod.description) || '').trim();
    const v = u.volume ?? u.mass ?? 0;
    const priceNum = Number(u.price);
    const priceLabel = Number.isFinite(priceNum) && priceNum > 0
      ? priceNum.toLocaleString() + ' cr'
      : (u.price && !Number.isFinite(priceNum) ? String(u.price) : 'Untraded');
    document.getElementById('ttPrev').innerHTML = `
      <div class="tt-name">${esc(u.name || 'Unnamed Item')}</div>
      <div class="tt-sub">${esc(u.group || 'Item')}</div>
      ${d ? `<div class="tt-desc">${esc(d)}</div>` : ''}
      <div class="tt-foot"><span>Station Market</span><span>${esc(v)} m³ · ${esc(u.mass ?? 0)} t · ${esc(priceLabel)}</span></div>
    `;
  };
  ['f_name','f_group','f_volume','f_mass','f_price','f_desc'].forEach(id => document.getElementById(id).addEventListener('input', syncItem));
  updatePrev(it);
  const baseName = (DB.items.find(x => x.id === it.id) || it).name;
  const inRecs = mergedRecipes().filter(r => (r.inputs || []).some(x => x.item === baseName));
  const outRecs = mergedRecipes().filter(r => (r.outputs || []).some(x => x.item === baseName));
  const mods = mergedModules().filter(m => m.item === baseName);
  const fkEl = document.getElementById('fkRefs');
  if (fkEl) {
    fkEl.innerHTML = `Inputs: <strong>${inRecs.length}</strong> recipe(s) · Outputs: <strong>${outRecs.length}</strong> recipe(s) · Modules: <strong>${mods.length}</strong>`;
  }
}

/* ======================== MODULES TAB ======================== */
function mountModulesShell(app, nextId, tbodyHtml) {
  const slots = ['weapon', 'module', 'auxiliary', 'keystone'];
  const classes = ['S', 'M', 'L', 'C'];
  app.dataset.tab = 'modules';
  app.innerHTML = `
    <section class="list-pane" aria-labelledby="view-heading">
      <h2 id="view-heading" class="sr-only">Equipment Modules</h2>
      <div class="toolbar">
        <input class="search" id="srch" aria-label="Search modules" placeholder="Search modules by name, slot, description..." value="${esc(STATE.search)}">
        <select id="flt1" aria-label="Filter modules by slot">
          <option value="">All Slots</option>
          ${slots.map(s => `<option value="${s}" ${STATE.filter1===s?'selected':''}>${s}</option>`).join('')}
        </select>
        <select id="flt2" aria-label="Filter modules by hull class">
          <option value="">All Classes</option>
          ${classes.map(c => `<option value="${c}" ${STATE.filter2===c?'selected':''}>${c}</option>`).join('')}
        </select>
        <button class="btn primary" id="btnNewMod">+ New Module (#${esc(nextId)})</button>
      </div>
      <div class="table-wrap" tabindex="0" role="region" aria-label="Equipment modules table">
        <table>
          <thead><tr>
            ${renderSortTh('id', 'ID', { style: 'width:56px' })}
            ${renderSortTh('name', 'Name', { style: 'width:32%' })}
            ${renderSortTh('slot', 'Slot', { style: 'width:94px' })}
            <th scope="col" style="width:58px">Class</th>
            <th scope="col">Effects / Weapon</th>
          </tr></thead>
          <tbody id="modulesBody">${tbodyHtml}</tbody>
        </table>
      </div>
    </section>
    <aside class="editor-pane" id="modEditor" aria-label="Module editor"></aside>
  `;
  bindToolbar();
  document.getElementById('btnNewMod').onclick = () => {
    const id = nextAllocId('module');
    DRAFT.modules[id] = { id, name: '', item: '', slot: 'module', class: 'M', description: '', effects: { add: {}, scale: {} }, _createItem: true };
    STATE.selectedId = id;
    render();
    document.getElementById('m_name')?.focus();
  };
}

function renderModules(app) {
  const all = mergedModules();
  const q = STATE.search.toLowerCase();
  let rows = all.filter(m => {
    if (STATE.filter1 && m.slot !== STATE.filter1) return false;
    if (STATE.filter2 && (m.class || m.size || 'S') !== STATE.filter2) return false;
    if (q && !`${m.id} ${m.name} ${m.slot} ${m.description || ''}`.toLowerCase().includes(q)) return false;
    return true;
  });
  rows.sort((a, b) => {
    const va = a[STATE.sortKey] ?? '';
    const vb = b[STATE.sortKey] ?? '';
    if (typeof va === 'number' || typeof vb === 'number') return (Number(va || 0) - Number(vb || 0)) * STATE.sortDir;
    return String(va).localeCompare(String(vb)) * STATE.sortDir;
  });

  const sel = all.find(m => m.id === STATE.selectedId) || null;
  const nextId = nextAllocId('module');
  const tbodyHtml = rows.map(m => {
    const dirty = Boolean(DRAFT.modules[m.id]);
    const isSel = Boolean(sel && sel.id === m.id);
    const eff = m.weapon ? `weapon: ${m.weapon}`
      : [m.effects?.add ? 'add ' + JSON.stringify(m.effects.add) : '', m.effects?.scale ? 'scale ' + JSON.stringify(m.effects.scale) : ''].filter(Boolean).join(' · ');
    return `
      <tr data-id="${esc(m.id)}" class="${isSel?'selected':''} ${dirty?'dirty':''}"${isSel?' aria-current="true"':''}>
        ${renderRowIdCell('modules', m, dirty, isSel)}
        ${renderEditableCell('modules', m, 'name')}
        ${renderEditableCell('modules', m, 'slot')}
        ${renderEditableCell('modules', m, 'class', { cls: 'mono' })}
        <td class="mono dim" style="font-size:11px;max-width:300px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap">${esc(eff)}</td>
      </tr>
    `;
  }).join('');

  if (app.dataset.tab !== 'modules') {
    mountModulesShell(app, nextId, tbodyHtml);
  } else {
    const srch = document.getElementById('srch');
    if (srch && srch.value !== STATE.search) srch.value = STATE.search;
    const flt1 = document.getElementById('flt1');
    if (flt1 && flt1.value !== STATE.filter1) flt1.value = STATE.filter1;
    const flt2 = document.getElementById('flt2');
    if (flt2 && flt2.value !== STATE.filter2) flt2.value = STATE.filter2;

    const btnNew = document.getElementById('btnNewMod');
    if (btnNew) btnNew.textContent = `+ New Module (#${nextId})`;

    syncSortHeaders(app);
    const tbody = document.getElementById('modulesBody');
    if (tbody) tbody.innerHTML = tbodyHtml;
  }

  if (sel) renderModuleForm(sel);
  else document.getElementById('modEditor').innerHTML = `<div class="editor-body dim">Select a module to edit or click <strong>+ New Module</strong>.</div>`;
}

function runSyncCallback(name) {
  if (name === 'syncActiveModule') syncActiveModule();
}

function kvRowInnerHtml(prefix, onChangeFn, k = '', v = 1.0) {
  const groupLabel = prefix === 'scale' ? 'effects.scale' : 'effects.add';
  const valLabel = k ? `${groupLabel} value for ${k}` : `${groupLabel} stat value`;
  const rmLabel = k ? `Remove ${groupLabel} row ${k}` : `Remove ${groupLabel} row`;
  return `
      <input class="mono k" aria-label="${esc(groupLabel)} stat key" placeholder="stat key" value="${esc(k)}" data-kv-input="${esc(onChangeFn)}">
      <input class="cnt v" type="number" step="any" aria-label="${esc(valLabel)}" value="${esc(v)}" data-kv-input="${esc(onChangeFn)}">
      <button type="button" class="btn sm danger" aria-label="${esc(rmLabel)}" data-action="remove-kv" data-onchange="${esc(onChangeFn)}">×</button>
  `;
}

function kvRowsHtml(obj, prefix, onChangeFn) {
  return Object.entries(obj || {}).map(([k, v]) => `
    <div class="kv-row" data-kv="${esc(prefix)}">${kvRowInnerHtml(prefix, onChangeFn, k, v)}</div>
  `).join('');
}

function addKvRow(containerId, prefix, onChangeFn) {
  const div = document.createElement('div');
  div.className = 'kv-row';
  div.dataset.kv = prefix;
  div.innerHTML = kvRowInnerHtml(prefix, onChangeFn, '', 1.0);
  document.getElementById(containerId).appendChild(div);
  runSyncCallback(onChangeFn);
}

function readKv(containerId) {
  const out = {};
  document.querySelectorAll(`#${containerId} .kv-row`).forEach(r => {
    const k = r.querySelector('.k').value.trim();
    const v = Number(r.querySelector('.v').value);
    if (k && !Number.isNaN(v)) out[k] = v;
  });
  return out;
}

let activeModBase = null;
function syncActiveModule() {
  if (!activeModBase) return;
  const m = activeModBase;
  const payload = { ...m };
  payload.name = document.getElementById('m_name').value;
  payload.item = document.getElementById('m_item').value || payload.name;
  payload.slot = document.getElementById('m_slot').value;
  const cls = document.getElementById('m_class').value;
  const sz = document.getElementById('m_size').value;
  const wep = document.getElementById('m_weapon').value.trim();
  if (cls) payload.class = cls; else delete payload.class;
  if (sz) payload.size = sz; else delete payload.size;
  if (wep) payload.weapon = wep; else delete payload.weapon;
  payload.description = document.getElementById('m_desc').value;
  const addObj = readKv('kvAdd');
  const scaleObj = readKv('kvScale');
  payload.effects = {};
  if (Object.keys(addObj).length) payload.effects.add = addObj;
  if (Object.keys(scaleObj).length) payload.effects.scale = scaleObj;
  const abRaw = document.getElementById('m_ability').value.trim();
  const tlRaw = document.getElementById('m_tool').value.trim();
  try { if (abRaw) payload.ability = JSON.parse(abRaw); else delete payload.ability; } catch {}
  try { if (tlRaw) payload.tool = JSON.parse(tlRaw); else delete payload.tool; } catch {}
  const mk = document.getElementById('m_mkItem');
  if (mk) payload._createItem = mk.checked;
  DRAFT.modules[m.id] = payload;
  syncLinkedDescription('modules', payload);
  updateDraftBadges();
  const tr = document.querySelector('tr.selected');
  if (tr) {
    tr.classList.add('dirty');
    updateRowIdCell(tr, 'modules', payload, true);
    updateEditableCell(tr.children[1], 'modules', payload, 'name');
    updateEditableCell(tr.children[2], 'modules', payload, 'slot');
    updateEditableCell(tr.children[3], 'modules', payload, 'class');
  }
}

function renderModuleForm(m) {
  activeModBase = m;
  const isNew = !DB.modules.some(x => x.id === m.id);
  const dirty = Boolean(DRAFT.modules[m.id]);
  const pane = document.getElementById('modEditor');
  pane.innerHTML = `
    <div class="editor-head">
      <h3>${dirty ? '● ' : ''}Module #${esc(m.id)}</h3>
      <span class="pill ${dirty?'gold':'teal'} mono">${dirty ? 'CACHED' : 'id = ' + esc(m.id)}</span>
    </div>
    <div class="editor-body">
      ${fieldInput({ id: 'm_name', label: 'Name', value: m.name })}
      ${fieldInput({ id: 'm_item', label: 'Linked Item (items.toml)', value: m.item, attrs: 'list="allItemNames"' })}
      ${isNew ? `<label for="m_mkItem" style="display:flex;align-items:center;gap:6px;font-size:11px;color:var(--teal)"><input type="checkbox" id="m_mkItem" ${m._createItem!==false?'checked':''}> Also auto-create matching Equipment item in items.toml</label>` : ''}
      <div class="row3">
        ${fieldSelect({
          id: 'm_slot',
          label: 'Slot',
          optionsHtml: ['module','weapon','auxiliary','keystone'].map(s => `<option value="${s}" ${m.slot===s?'selected':''}>${s}</option>`).join(''),
        })}
        ${fieldSelect({
          id: 'm_class',
          label: 'Hull Class',
          optionsHtml: `<option value="">(default)</option>${['S','M','L','C'].map(c => `<option value="${c}" ${m.class===c?'selected':''}>${c}</option>`).join('')}`,
        })}
        ${fieldSelect({
          id: 'm_size',
          label: 'Weapon Size',
          optionsHtml: `<option value="">(none)</option>${['S','M','L','C'].map(c => `<option value="${c}" ${m.size===c?'selected':''}>${c}</option>`).join('')}`,
        })}
      </div>
      ${fieldInput({ id: 'm_weapon', label: 'Weapon Enum (if slot = weapon)', className: 'mono', value: m.weapon || '' })}
      ${fieldTextarea({ id: 'm_desc', label: 'Description', value: m.description || '' })}
      <div class="field">
        <div class="field-head">
          <h4 class="field-label" id="hdr-kvAdd">effects.add</h4>
          <button type="button" class="btn sm" data-action="add-kv" data-target="kvAdd" data-prefix="add" data-onchange="syncActiveModule">+ Add</button>
        </div>
        <div class="kv-list" id="kvAdd" role="group" aria-labelledby="hdr-kvAdd">${kvRowsHtml(m.effects?.add, 'add', 'syncActiveModule')}</div>
      </div>
      <div class="field">
        <div class="field-head">
          <h4 class="field-label" id="hdr-kvScale">effects.scale</h4>
          <button type="button" class="btn sm" data-action="add-kv" data-target="kvScale" data-prefix="scale" data-onchange="syncActiveModule">+ Add</button>
        </div>
        <div class="kv-list" id="kvScale" role="group" aria-labelledby="hdr-kvScale">${kvRowsHtml(m.effects?.scale, 'scale', 'syncActiveModule')}</div>
      </div>
      ${fieldTextarea({
        id: 'm_ability',
        label: 'ability (JSON object, optional)',
        className: 'code',
        value: m.ability ? JSON.stringify(m.ability) : '',
        attrs: `placeholder='{"key":"shieldBoost","cooldown":18,"magnitude":0.35}'`,
      })}
      ${fieldTextarea({
        id: 'm_tool',
        label: 'tool (JSON object, optional)',
        className: 'code',
        value: m.tool ? JSON.stringify(m.tool) : '',
        attrs: `placeholder='{"kind":"mining","range":1.5}'`,
      })}
    </div>
    <div class="editor-foot">
      <span class="dim mono" style="font-size:11px">Auto-cached · Ctrl+S to save</span>
      <div style="display:flex;gap:6px">
        ${dirty ? `<button class="btn sm danger" data-action="revert" data-bucket="modules" data-key="${esc(m.id)}">Revert</button>` : ''}
        <button class="btn sm primary" data-action="save-all">Save All</button>
      </div>
    </div>
  `;
  ['m_name','m_item','m_slot','m_class','m_size','m_weapon','m_desc','m_ability','m_tool','m_mkItem'].forEach(id => {
    const el = document.getElementById(id);
    if (el) el.addEventListener(el.tagName==='SELECT'||el.type==='checkbox'?'change':'input', syncActiveModule);
  });
}

/* ======================== RECIPES TAB ======================== */
const RECIPE_CLASS_LABEL = {
  Powerplant: 'Power',
  Refinery: 'Refining',
  Factory: 'Manufacturing',
  Hullworks: 'Shipbuilding',
};
function recipeClassLabel(c) { return RECIPE_CLASS_LABEL[c] || c; }

function mountRecipesShell(app, classes, classesKey, nextId, tbodyHtml) {
  app.dataset.tab = 'recipes';
  app.innerHTML = `
    <section class="list-pane" aria-labelledby="view-heading">
      <h2 id="view-heading" class="sr-only">Recipes</h2>
      <div class="toolbar">
        <input class="search" id="srch" aria-label="Search recipes" placeholder="Search recipes by name, input, or output item..." value="${esc(STATE.search)}">
        <select id="flt1" aria-label="Filter recipes by category">
          <option value="">All Categories (${classes.length})</option>
          ${classes.map(c => `<option value="${esc(c)}" ${STATE.filter1===c?'selected':''}>${esc(recipeClassLabel(c))}</option>`).join('')}
        </select>
        <button class="btn primary" id="btnNewRec">+ New Recipe (#${esc(nextId)})</button>
      </div>
      <div class="table-wrap" tabindex="0" role="region" aria-label="Recipes table">
        <table>
          <thead><tr>
            ${renderSortTh('id', 'ID', { style: 'width:54px' })}
            ${renderSortTh('name', 'Name')}
            ${renderSortTh('class', 'Category', { style: 'width:124px' })}
            ${renderSortTh('duration', 'Sec', { style: 'width:64px;text-align:right' })}
            <th scope="col" style="width:92px;text-align:right">In Cost</th>
            <th scope="col" style="width:92px;text-align:right">Out Val</th>
            <th scope="col" style="width:76px;text-align:right">Margin</th>
          </tr></thead>
          <tbody id="recipesBody">${tbodyHtml}</tbody>
        </table>
      </div>
    </section>
    <aside class="editor-pane" id="recEditor" aria-label="Recipe editor"></aside>
  `;
  const flt1 = document.getElementById('flt1');
  if (flt1) flt1.dataset.optionsKey = classesKey;
  bindToolbar();
  document.getElementById('btnNewRec').onclick = () => {
    const id = nextAllocId('recipe');
    DRAFT.recipes[id] = { id, name: '', class: STATE.filter1 || 'Factory', duration: 20, inputs: [], outputs: [] };
    STATE.selectedId = id;
    render();
    document.getElementById('r_name')?.focus();
  };
}

function renderRecipes(app) {
  const all = mergedRecipes();
  const prices = itemPriceMap();
  const classes = [...new Set(all.map(r => r.class))];
  const classesKey = JSON.stringify(classes);
  const q = STATE.search.toLowerCase();
  const calc = r => {
    const inCost = (r.inputs || []).reduce((s, x) => s + (prices[x.item] || 0) * Number(x.count || 0), 0);
    const outVal = (r.outputs || []).reduce((s, x) => s + (prices[x.item] || 0) * Number(x.count || 0), 0);
    const margin = inCost > 0 ? ((outVal - inCost) / inCost) * 100 : 0;
    return { inCost, outVal, margin };
  };
  let rows = all.filter(r => {
    if (STATE.filter1 && r.class !== STATE.filter1) return false;
    if (q) {
      const hay = `${r.id} ${r.name} ${r.class} ${recipeClassLabel(r.class)} ${(r.inputs||[]).map(x=>x.item).join(' ')} ${(r.outputs||[]).map(x=>x.item).join(' ')}`.toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
  rows.sort((a, b) => {
    const va = a[STATE.sortKey] ?? '';
    const vb = b[STATE.sortKey] ?? '';
    if (typeof va === 'number' || typeof vb === 'number') return (Number(va || 0) - Number(vb || 0)) * STATE.sortDir;
    return String(va).localeCompare(String(vb)) * STATE.sortDir;
  });

  const sel = all.find(r => r.id === STATE.selectedId) || null;
  const nextId = nextAllocId('recipe');
  const tbodyHtml = rows.map(r => {
    const dirty = Boolean(DRAFT.recipes[r.id]);
    const isSel = Boolean(sel && sel.id === r.id);
    const { inCost, outVal, margin } = calc(r);
    const mc = margin > 5 ? 'green' : margin < -5 ? 'red' : 'gold';
    return `
      <tr data-id="${esc(r.id)}" class="${isSel?'selected':''} ${dirty?'dirty':''}"${isSel?' aria-current="true"':''}>
        ${renderRowIdCell('recipes', r, dirty, isSel)}
        ${renderEditableCell('recipes', r, 'name')}
        ${renderEditableCell('recipes', r, 'class')}
        ${renderEditableCell('recipes', r, 'duration', { cls: 'num' })}
        <td class="num dim">${inCost.toLocaleString()}</td>
        <td class="num">${outVal.toLocaleString()}</td>
        <td class="num"><span class="pill ${mc}">${margin >= 0 ? '+' : ''}${margin.toFixed(0)}%</span></td>
      </tr>
    `;
  }).join('');

  if (app.dataset.tab !== 'recipes') {
    mountRecipesShell(app, classes, classesKey, nextId, tbodyHtml);
  } else {
    const srch = document.getElementById('srch');
    if (srch && srch.value !== STATE.search) srch.value = STATE.search;

    const flt1 = document.getElementById('flt1');
    if (flt1) {
      if (flt1.dataset.optionsKey !== classesKey) {
        flt1.innerHTML = `<option value="">All Categories (${classes.length})</option>`
          + classes.map(c => `<option value="${esc(c)}">${esc(recipeClassLabel(c))}</option>`).join('');
        flt1.dataset.optionsKey = classesKey;
      }
      if (flt1.value !== STATE.filter1) flt1.value = STATE.filter1;
    }

    const btnNew = document.getElementById('btnNewRec');
    if (btnNew) btnNew.textContent = `+ New Recipe (#${nextId})`;

    syncSortHeaders(app);
    const tbody = document.getElementById('recipesBody');
    if (tbody) tbody.innerHTML = tbodyHtml;
  }
  if (sel) renderRecipeForm(sel);
  else document.getElementById('recEditor').innerHTML = `<div class="editor-body dim">Select a recipe to edit or click <strong>+ New Recipe</strong>.</div>`;
}

function ioRowInnerHtml(kind = 'Recipe', item = '', count = 1) {
  const lower = kind.toLowerCase();
  const cntLabel = item ? `${kind} quantity for ${item}` : `${kind} quantity`;
  const rmLabel = item ? `Remove ${lower} ${item}` : `Remove ${lower} row`;
  return `
      <input list="allItemNames" class="k" aria-label="${esc(kind)} item name" placeholder="Item name" value="${esc(item)}" data-io-input="1">
      <input class="cnt v" type="number" min="1" step="1" aria-label="${esc(cntLabel)}" value="${esc(count)}" data-io-input="1">
      <button type="button" class="btn sm danger" aria-label="${esc(rmLabel)}" data-action="remove-io">×</button>
  `;
}

function ioRowsHtml(list, kind = 'Recipe') {
  return (list || []).map(x => `
    <div class="kv-row">${ioRowInnerHtml(kind, x.item, x.count)}</div>
  `).join('');
}

function addIoRow(containerId) {
  const kind = containerId === 'recOut' ? 'Output' : 'Input';
  const div = document.createElement('div');
  div.className = 'kv-row';
  div.innerHTML = ioRowInnerHtml(kind, '', 1);
  document.getElementById(containerId).appendChild(div);
  syncActiveRecipe();
}

function readIo(containerId) {
  const out = [];
  document.querySelectorAll(`#${containerId} .kv-row`).forEach(r => {
    const item = r.querySelector('.k').value.trim();
    const count = Math.max(1, parseInt(r.querySelector('.v').value || '1', 10));
    if (item) out.push({ item, count });
  });
  return out;
}

let activeRecBase = null;
function syncActiveRecipe() {
  if (!activeRecBase) return;
  const r = activeRecBase;
  const payload = {
    ...r,
    name: document.getElementById('r_name').value,
    class: document.getElementById('r_class').value,
    duration: Number(document.getElementById('r_dur').value || 10),
    inputs: readIo('recIn'),
    outputs: readIo('recOut'),
  };
  DRAFT.recipes[r.id] = payload;
  updateDraftBadges();
  const tr = document.querySelector('tr.selected');
  if (tr) {
    tr.classList.add('dirty');
    updateRowIdCell(tr, 'recipes', payload, true);
    updateEditableCell(tr.children[1], 'recipes', payload, 'name');
    updateEditableCell(tr.children[2], 'recipes', payload, 'class');
    updateEditableCell(tr.children[3], 'recipes', payload, 'duration');
  }
}

function renderRecipeForm(r) {
  activeRecBase = r;
  const classes = [...new Set(mergedRecipes().map(x => x.class))];
  const dirty = Boolean(DRAFT.recipes[r.id]);
  const pane = document.getElementById('recEditor');
  pane.innerHTML = `
    <div class="editor-head">
      <h3>${dirty ? '● ' : ''}Recipe #${esc(r.id)}</h3>
      <span class="pill ${dirty?'gold':'teal'} mono">${dirty ? 'CACHED' : 'id = ' + esc(r.id)}</span>
    </div>
    <div class="editor-body">
      ${fieldInput({ id: 'r_name', label: 'Name', value: r.name })}
      <div class="row2">
        ${fieldInput({
          id: 'r_class',
          label: 'Class',
          value: r.class,
          attrs: 'list="recClsList"',
          extraHtml: `<datalist id="recClsList">${classes.map(c => `<option value="${esc(c)}">`).join('')}</datalist>`,
        })}
        ${fieldInput({ id: 'r_dur', label: 'Duration (s)', type: 'number', attrs: 'step="any"', value: r.duration ?? 10 })}
      </div>
      <div class="field">
        <div class="field-head">
          <h4 class="field-label" id="hdr-recIn">Inputs</h4>
          <button type="button" class="btn sm" data-action="add-io" data-target="recIn">+ Add Input</button>
        </div>
        <div class="kv-list" id="recIn" role="group" aria-labelledby="hdr-recIn">${ioRowsHtml(r.inputs, 'Input')}</div>
      </div>
      <div class="field">
        <div class="field-head">
          <h4 class="field-label" id="hdr-recOut">Outputs</h4>
          <button type="button" class="btn sm" data-action="add-io" data-target="recOut">+ Add Output</button>
        </div>
        <div class="kv-list" id="recOut" role="group" aria-labelledby="hdr-recOut">${ioRowsHtml(r.outputs, 'Output')}</div>
      </div>
    </div>
    <div class="editor-foot">
      <span class="dim mono" style="font-size:11px">Auto-cached · Ctrl+S to save</span>
      <div style="display:flex;gap:6px">
        ${dirty ? `<button class="btn sm danger" data-action="revert" data-bucket="recipes" data-key="${esc(r.id)}">Revert</button>` : ''}
        <button class="btn sm primary" data-action="save-all">Save All</button>
      </div>
    </div>
  `;
  ['r_name','r_class','r_dur'].forEach(id => document.getElementById(id).addEventListener('input', syncActiveRecipe));
}

/* ======================== SHIPS (HULLS) TAB ======================== */
let activeHullBase = null;

function mountHullsShell(app, tbodyHtml) {
  const classes = ['S', 'M', 'L', 'C'];
  app.dataset.tab = 'hulls';
  app.innerHTML = `
    <section class="list-pane" aria-labelledby="view-heading">
      <h2 id="view-heading" class="sr-only">Ships</h2>
      <div class="toolbar">
        <input class="search" id="srch" aria-label="Search ships" placeholder="Search ships by name, role, item, description..." value="${esc(STATE.search)}">
        <select id="flt1" aria-label="Filter ships by class">
          <option value="">All Classes</option>
          ${classes.map(c => `<option value="${c}" ${STATE.filter1===c?'selected':''}>Class ${c}</option>`).join('')}
        </select>
        <button class="btn primary" id="btnNewHull">+ New Ship</button>
      </div>
      <div class="table-wrap" tabindex="0" role="region" aria-label="Ships table">
        <table>
          <thead><tr>
            ${renderSortTh('id', 'ID')}
            ${renderSortTh('name', 'Name')}
            ${renderSortTh('class', 'Class')}
            ${renderSortTh('role', 'Role')}
            ${renderSortTh('hp', 'Hull HP', { cls: 'num' })}
            ${renderSortTh('shd', 'Shield', { cls: 'num' })}
            ${renderSortTh('cargoCapacity', 'Cargo', { cls: 'num' })}
            ${renderSortTh('moduleSlots', 'Slots', { cls: 'num' })}
          </tr></thead>
          <tbody id="hullsBody">${tbodyHtml}</tbody>
        </table>
      </div>
    </section>
    <aside class="editor-pane" id="hullEditor" aria-label="Ship editor"></aside>
  `;
  bindToolbar();
  document.getElementById('btnNewHull').onclick = () => {
    const id = nextAllocId('hull');
    DRAFT.hulls[id] = {
      id, name: '', class: STATE.filter1 || 'S', role: '', description: '', item: '',
      moduleSlots: 4, scale: 0.015,
      stats: { maxHealth: 800, maxShield: 200, shieldRegen: 8 },
      capacitor: { maxCharge: 35, chargeRate: 22 },
      sockets: [{ pairId: 'ForeOuter', zone: 'Fore', surfaceBand: 'Top', mountSizeClass: 'M', mountRole: 'Line', z: 0.7, xFactor: 0.45 }],
    };
    STATE.selectedId = id;
    updateDraftBadges();
    render();
    document.getElementById('h_name')?.focus();
  };
}

function renderHulls(app) {
  const all = mergedHulls();
  const q = STATE.search.toLowerCase();
  const rows = all.filter(h => {
    if (STATE.filter1 && h.class !== STATE.filter1) return false;
    if (!q) return true;
    return `${h.id} ${h.name} ${h.role || ''} ${h.item || ''} ${h.description || ''}`.toLowerCase().includes(q);
  });
  rows.sort((a, b) => {
    const getv = (o, k) => k === 'hp' ? (o.stats?.maxHealth || 0) : k === 'shd' ? (o.stats?.maxShield || 0) : (o[k] ?? '');
    const va = getv(a, STATE.sortKey), vb = getv(b, STATE.sortKey);
    if (typeof va === 'number' || typeof vb === 'number') return (Number(va || 0) - Number(vb || 0)) * STATE.sortDir;
    return String(va).localeCompare(String(vb)) * STATE.sortDir;
  });
  const sel = all.find(h => h.id === STATE.selectedId) || null;
  const tbodyHtml = rows.map(h => {
    const dirty = Boolean(DRAFT.hulls[h.id]);
    const isSel = Boolean(sel && sel.id === h.id);
    return `<tr data-id="${esc(h.id)}" class="${isSel?'selected':''} ${dirty?'dirty':''}"${isSel?' aria-current="true"':''}>
      ${renderRowIdCell('hulls', h, dirty, isSel)}
      ${renderEditableCell('hulls', h, 'name')}
      ${renderEditableCell('hulls', h, 'class', { cls: 'mono' })}
      ${renderEditableCell('hulls', h, 'role', { cls: 'dim' })}
      ${renderEditableCell('hulls', h, 'hp', { cls: 'num mono' })}
      ${renderEditableCell('hulls', h, 'shd', { cls: 'num mono' })}
      ${renderEditableCell('hulls', h, 'cargoCapacity', { cls: 'num mono' })}
      ${renderEditableCell('hulls', h, 'moduleSlots', { cls: 'num mono' })}
    </tr>`;
  }).join('');

  if (app.dataset.tab !== 'hulls') {
    mountHullsShell(app, tbodyHtml);
  } else {
    const srch = document.getElementById('srch');
    if (srch && srch.value !== STATE.search) srch.value = STATE.search;
    const flt1 = document.getElementById('flt1');
    if (flt1 && flt1.value !== STATE.filter1) flt1.value = STATE.filter1;

    syncSortHeaders(app);
    const tbody = document.getElementById('hullsBody');
    if (tbody) tbody.innerHTML = tbodyHtml;
  }

  if (sel) renderHullForm(sel);
  else document.getElementById('hullEditor').innerHTML = '<div class="empty">Select a ship hull to edit its attributes, or click <strong>+ New Ship</strong>.</div>';
}

function socketRowsHtml(sockets) {
  const pairOpts = ['ForeOuter', 'ForeHeavy', 'MidOuter', 'MidHeavy', 'MidPd', 'AftPd'];
  const zoneOpts = ['Fore', 'Mid', 'Aft'];
  const bandOpts = ['Top', 'Bottom'];
  const sizeOpts = ['S', 'M', 'L', 'C'];
  const roleOpts = ['Line', 'Heavy', 'PointDefense'];
  const optHtml = (list, cur) => list.map(v => `<option value="${v}" ${v===cur?'selected':''}>${v}</option>`).join('');
  return (sockets || []).map((s, idx) => `
    <div class="doc-row sock-row">
      <select class="s_pair" aria-label="Socket ${idx + 1} pair ID" data-sock-input="1">${optHtml(pairOpts, s.pairId)}</select>
      <select class="s_zone" aria-label="Socket ${idx + 1} zone" data-sock-input="1">${optHtml(zoneOpts, s.zone)}</select>
      <select class="s_band" aria-label="Socket ${idx + 1} surface band" data-sock-input="1">${optHtml(bandOpts, s.surfaceBand)}</select>
      <select class="s_size" aria-label="Socket ${idx + 1} mount size class" data-sock-input="1">${optHtml(sizeOpts, s.mountSizeClass)}</select>
      <select class="s_role" aria-label="Socket ${idx + 1} mount role" data-sock-input="1">${optHtml(roleOpts, s.mountRole)}</select>
      <span class="doc-row-lbl" aria-hidden="true">z</span><input class="s_z num-in" type="number" step="0.01" aria-label="Socket ${idx + 1} Z position" value="${esc(s.z ?? 0)}" data-sock-input="1">
      <span class="doc-row-lbl" aria-hidden="true">x</span><input class="s_x num-in" type="number" step="0.01" aria-label="Socket ${idx + 1} X factor" value="${esc(s.xFactor ?? 0.5)}" data-sock-input="1">
      <button type="button" class="btn sm danger" aria-label="Remove weapon socket ${idx + 1}" data-action="remove-sock">×</button>
    </div>
  `).join('');
}

function addHullSocket() {
  const wrap = document.getElementById('hullSockets');
  const tmp = document.createElement('div');
  tmp.innerHTML = socketRowsHtml([{ pairId: 'ForeOuter', zone: 'Fore', surfaceBand: 'Top', mountSizeClass: 'M', mountRole: 'Line', z: 0.7, xFactor: 0.45 }]);
  wrap.appendChild(tmp.firstElementChild);
  syncActiveHull();
}

function syncActiveHull() {
  if (!activeHullBase) return;
  const h = activeHullBase;
  const numOpt = id => { const v = document.getElementById(id).value.trim(); return v === '' ? null : Number(v); };
  const stats = {
    maxHealth: Number(document.getElementById('h_hp').value || 0),
    maxShield: Number(document.getElementById('h_shd').value || 0),
    shieldRegen: Number(document.getElementById('h_reg').value || 0),
  };
  const armor = numOpt('h_arm');
  if (armor !== null && armor > 0) stats.armor = armor;
  const bonuses = {};
  for (const [elId, key] of [['h_bmine', 'miningRate'], ['h_bscan', 'scanRange'], ['h_bwarp', 'warpSpool']]) {
    const v = numOpt(elId);
    if (v !== null && v !== 1) bonuses[key] = v;
  }
  const sockets = [...document.querySelectorAll('#hullSockets .sock-row')].map(row => ({
    pairId: row.querySelector('.s_pair').value,
    zone: row.querySelector('.s_zone').value,
    surfaceBand: row.querySelector('.s_band').value,
    mountSizeClass: row.querySelector('.s_size').value,
    mountRole: row.querySelector('.s_role').value,
    z: Number(row.querySelector('.s_z').value || 0),
    xFactor: Number(row.querySelector('.s_x').value || 0.5),
  }));
  const payload = {
    ...h,
    id: h.id,
    name: document.getElementById('h_name').value.trim(),
    class: document.getElementById('h_cls').value,
    role: document.getElementById('h_role').value.trim(),
    item: document.getElementById('h_item').value.trim(),
    description: document.getElementById('h_desc').value.trim(),
    moduleSlots: Number(document.getElementById('h_mslots').value || 3),
    auxiliarySlots: numOpt('h_aslots'),
    keystoneSlots: numOpt('h_kslots'),
    cargoCapacity: numOpt('h_cargo'),
    scale: Number(document.getElementById('h_scale').value || 0.015),
    lanceFrame: document.getElementById('h_lance').checked || undefined,
    planetFrame: document.getElementById('h_planet').checked || undefined,
    stats,
    capacitor: {
      maxCharge: Number(document.getElementById('h_cap').value || 20),
      chargeRate: Number(document.getElementById('h_capr').value || 15),
    },
    bonuses: Object.keys(bonuses).length ? bonuses : undefined,
    sockets,
  };
  DRAFT.hulls[h.id] = payload;
  updateDraftBadges();
  const tr = document.querySelector('tr.selected');
  if (tr) {
    tr.classList.add('dirty');
    updateRowIdCell(tr, 'hulls', payload, true);
    updateEditableCell(tr.children[1], 'hulls', payload, 'name');
    updateEditableCell(tr.children[2], 'hulls', payload, 'class');
    updateEditableCell(tr.children[3], 'hulls', payload, 'role');
    updateEditableCell(tr.children[4], 'hulls', payload, 'hp');
    updateEditableCell(tr.children[5], 'hulls', payload, 'shd');
    updateEditableCell(tr.children[6], 'hulls', payload, 'cargoCapacity');
    updateEditableCell(tr.children[7], 'hulls', payload, 'moduleSlots');
  }
}

function renderHullForm(h) {
  activeHullBase = h;
  const dirty = Boolean(DRAFT.hulls[h.id]);
  const pane = document.getElementById('hullEditor');
  pane.innerHTML = `
    <div class="editor-head">
      <h3>${dirty ? '● ' : ''}Ship #${esc(h.id)} · ${esc(h.name || 'New Ship')}</h3>
      <span class="pill ${dirty?'gold':'teal'} mono">${dirty ? 'CACHED' : 'id = ' + esc(h.id)}</span>
    </div>
    <div class="editor-body">
      <div class="row2">
        ${fieldInput({ id: 'h_name', label: 'Name', value: h.name })}
        ${fieldSelect({
          id: 'h_cls',
          label: 'Class',
          optionsHtml: ['S','M','L','C'].map(c => `<option value="${c}" ${h.class===c?'selected':''}>${c}</option>`).join(''),
        })}
      </div>
      <div class="row2">
        ${fieldInput({ id: 'h_role', label: 'Role', value: h.role || '' })}
        ${fieldInput({ id: 'h_item', label: 'Hull Item (items.toml)', value: h.item || '', attrs: 'list="allItemNames"' })}
      </div>
      ${fieldTextarea({ id: 'h_desc', label: 'Description', value: h.description || '' })}
      <div class="row3">
        ${fieldInput({ id: 'h_hp', label: 'Hull HP', className: 'mono', type: 'number', attrs: 'step="50"', value: h.stats?.maxHealth ?? '' })}
        ${fieldInput({ id: 'h_shd', label: 'Shield HP', className: 'mono', type: 'number', attrs: 'step="50"', value: h.stats?.maxShield ?? '' })}
        ${fieldInput({ id: 'h_reg', label: 'Shield Regen /s', className: 'mono', type: 'number', attrs: 'step="1"', value: h.stats?.shieldRegen ?? '' })}
      </div>
      <div class="row3">
        ${fieldInput({ id: 'h_arm', label: 'Armor (optional)', className: 'mono', type: 'number', attrs: 'step="1"', value: h.stats?.armor ?? '' })}
        ${fieldInput({ id: 'h_cap', label: 'Cap Max', className: 'mono', type: 'number', attrs: 'step="1"', value: h.capacitor?.maxCharge ?? '' })}
        ${fieldInput({ id: 'h_capr', label: 'Cap Rate /s', className: 'mono', type: 'number', attrs: 'step="1"', value: h.capacitor?.chargeRate ?? '' })}
      </div>
      <div class="row3">
        ${fieldInput({ id: 'h_mslots', label: 'Module Slots', className: 'mono', type: 'number', attrs: 'step="1"', value: h.moduleSlots ?? 3 })}
        ${fieldInput({ id: 'h_aslots', label: 'Aux Slots', className: 'mono', type: 'number', attrs: 'step="1"', value: h.auxiliarySlots ?? '' })}
        ${fieldInput({ id: 'h_kslots', label: 'Keystone Slots', className: 'mono', type: 'number', attrs: 'step="1"', value: h.keystoneSlots ?? '' })}
      </div>
      <div class="row2">
        ${fieldInput({ id: 'h_cargo', label: 'Cargo Capacity (t)', className: 'mono', type: 'number', attrs: 'step="100" placeholder="2400 (default)"', value: h.cargoCapacity ?? '' })}
        ${fieldInput({ id: 'h_scale', label: 'Model Scale', className: 'mono', type: 'number', attrs: 'step="0.001"', value: h.scale ?? 0.015 })}
      </div>
      <div class="row3">
        ${fieldInput({ id: 'h_bmine', label: 'Mining Bonus (1.0=base)', className: 'mono', type: 'number', attrs: 'step="0.05" placeholder="1.0"', value: h.bonuses?.miningRate ?? '' })}
        ${fieldInput({ id: 'h_bscan', label: 'Scan Bonus', className: 'mono', type: 'number', attrs: 'step="0.05" placeholder="1.0"', value: h.bonuses?.scanRange ?? '' })}
        ${fieldInput({ id: 'h_bwarp', label: 'Warp Spool Bonus', className: 'mono', type: 'number', attrs: 'step="0.05" placeholder="1.0"', value: h.bonuses?.warpSpool ?? '' })}
      </div>
      <div style="display:flex;gap:16px;font-size:11px;color:var(--sub)">
        <label for="h_lance"><input type="checkbox" id="h_lance" ${h.lanceFrame?'checked':''}> Moon Lance Frame</label>
        <label for="h_planet"><input type="checkbox" id="h_planet" ${h.planetFrame?'checked':''}> Planet Lance Frame</label>
      </div>
      <div class="field">
        <div class="field-head">
          <h4 class="field-label" id="hdr-hullSockets">Weapon Sockets (mirrored pairs)</h4>
          <button type="button" class="btn sm" data-action="add-sock">+ Add Socket</button>
        </div>
        <div class="doc-rows" id="hullSockets" role="group" aria-labelledby="hdr-hullSockets">${socketRowsHtml(h.sockets)}</div>
      </div>
    </div>
    <div class="editor-foot">
      <span class="dim mono" style="font-size:11px">Auto-cached · Ctrl+S to save</span>
      <div style="display:flex;gap:6px">
        ${dirty ? `<button class="btn sm danger" data-action="revert" data-bucket="hulls" data-key="${esc(h.id)}">Revert</button>` : ''}
        <button class="btn sm primary" data-action="save-all">Save All</button>
      </div>
    </div>
  `;
  ['h_name','h_cls','h_role','h_item','h_desc','h_hp','h_shd','h_reg','h_arm','h_cap','h_capr','h_mslots','h_aslots','h_kslots','h_cargo','h_scale','h_bmine','h_bscan','h_bwarp'].forEach(id => {
    document.getElementById(id).addEventListener('input', syncActiveHull);
  });
  ['h_lance','h_planet'].forEach(id => document.getElementById(id).addEventListener('change', syncActiveHull));
}

/* ======================== STRUCTURED TOML DOC TABS ======================== */
// Field metadata: unit conversions (scale = display / stored), readable labels, hints, and wide layout
const FIELD_META = {
  'zones.toml': {
    detect_range:     { label: 'Detect Range (km)', scale: 10, hint: 'Base sensor signature range (1 GU = 10 km; ~374M km = 2.5 AU).' },
    identify_range:   { label: 'Identify Range (km)', scale: 10, hint: 'Auto-discovery distance when approaching the zone.' },
    stream_range:     { label: 'Stream Range (km)', scale: 10, hint: 'Distance at which volumetric clouds/anomalies spawn.' },
    scan_interval:    { label: 'Scan Interval (s)', hint: 'Seconds between sensor proximity checks.' },
    respawn_after:    { label: 'Respawn After (s)', hint: 'Min / max game seconds before a depleted zone reforms.' },
    radius:           { label: 'Cloud Radius (km)', scale: 10, hint: 'Min / max harvestable zone radius.' },
    core_radius:      { label: 'Core Radius (km)', scale: 10, hint: 'Inner high-yield radiation core radius.' },
    capacity:         { label: 'Capacity (units)', hint: 'Min / max resource units before depletion.' },
    move_speed_bonus: { label: 'Move Speed Bonus (×)', hint: 'Extra scoop speed when orbiting/flying inside the cloud.' },
    max_yield_mult:   { label: 'Max Yield Mult (×)', hint: 'Peak yield multiplier near the radiation core.' },
    safe_heat:        { label: 'Safe Heat (0–1)', hint: 'Normalized core proximity below which no hull burn occurs.' },
    shield_drain:     { label: 'Shield Drain (/s)', hint: 'Shield HP drained per second inside the hot core.' },
    hull_burn:        { label: 'Hull Burn (/s)', hint: 'Hull HP burned per second once shields drop.' },
    min_hostility:    { label: 'Min Hostility (0–4)' },
    max_hostility:    { label: 'Max Hostility (0–4)' },
  },
  'salvage.toml': {
    sites_per_system:  { label: 'Sites / System (count)', hint: 'Min / max salvage sites generated per star system.' },
    detect_range:      { label: 'Detect Range (km)', scale: 10, hint: 'Base sensor signature range (1 GU = 10 km).' },
    identify_range:    { label: 'Identify Range (km)', scale: 10, hint: 'Distance at which site type is identified.' },
    stream_range:      { label: 'Stream Range (km)', scale: 10, hint: 'Distance at which physical hulks & caches spawn.' },
    salvage_range:     { label: 'Salvage Range (km)', scale: 10, hint: 'Tractor Beam Mk I reach beyond target hull surface.' },
    cache_scan_range:  { label: 'Cache Scan Range (km)', scale: 10, hint: 'Close-range distance needed to unlock a cargo cache.' },
    cache_scan_time:   { label: 'Cache Scan Time (s)', hint: 'Seconds held within scan range to unlock a cache.' },
    scan_interval:     { label: 'Scan Interval (s)', hint: 'Seconds between site proximity checks.' },
    guard_spawn_range: { label: 'Guard Spawn Range (km)', scale: 10, hint: 'Distance at which pirate site guards activate.' },
    respawn_after:     { label: 'Respawn After (s)', hint: 'Min / max game seconds before a cleared site respawns.' },
    battle_chance:     { label: 'Battle Wreck Chance (0–1)', hint: 'Probability a border-war raid leaves persistent wreckage.' },
    battles_per_system:{ label: 'Max Battle Wrecks / Sys', hint: 'Cap on concurrent battle wreckage sites per system.' },
    battle_lifetime:   { label: 'Battle Wreck Lifetime (s)', hint: 'Seconds before unvisited battle wreckage despawns.' },
    guard_chance:      { label: 'Guard Chance (0–1)' },
    module_chance:     { label: 'Module Drop Chance (0–1)' },
    bpc_chance:        { label: 'BPC Drop Chance (0–1)' },
    min_hostility:     { label: 'Min Hostility (0–4)' },
    max_hostility:     { label: 'Max Hostility (0–4)' },
  },
  'missions.toml': {
    maxOffers:         { label: 'Max Board Offers (count)', hint: 'Max bounty listings shown on a station board at once.' },
    maxContracts:      { label: 'Max Active Bounties (count)', hint: 'Max bounties the player can hold simultaneously.' },
    refillDelay:       { label: 'Slot Refill Delay (s)', hint: 'Seconds an accepted offer slot stays empty before refilling.' },
    chaseBonus:        { label: 'Chase Bonus (+s)', hint: 'Extra seconds added to the timer when a fleeing target jumps away.' },
    range:             { label: 'Max Range (jumps)', hint: 'Maximum jump distance for spawned targets or destinations.' },
    postRange:         { label: 'Post Range (jumps)', hint: 'How many jumps away a station can post bounties for.' },
    postHereChance:    { label: 'Post Here Chance (0–1)', hint: 'Probability a new bounty spawns in the current system instead of a neighbor.' },
    warnAt:            { label: 'Low-Time Warning (s)', hint: 'Seconds remaining when the HUD warns the bounty is about to expire.' },
    nemesisPostChance: { label: 'Nemesis Chance (0–1)', hint: 'Probability an escaped bounty returns as a high-payout Nemesis.' },
    base:              { label: 'Base (s / cr)', hint: 'Base time (s) or base credit payout (cr) before scaling.' },
    perTier:           { label: 'Per-Tier Bonus (+s)', hint: 'Extra seconds added per bounty difficulty tier.' },
    perJump:           { label: 'Per-Jump (+s / +cr)', hint: 'Added per jump along the route.' },
    perTonne:          { label: 'Pay / Tonne (cr/t)', hint: 'Extra credits paid per tonne of courier cargo.' },
    interval:          { label: 'Check Interval (s)', hint: 'Seconds between wander or ambush rolls.' },
    chance:            { label: 'Trigger Chance (0–1)', hint: 'Probability the target jumps to an adjacent system each interval.' },
    requisitionPrice:  { label: 'Requisition Price (commendations)', hint: 'Commendation cost at faction offices to claim Mk II prize gear by slot.' },
    minHostility:      { label: 'Min Hostility (0–4)', hint: 'Minimum system hostility tier where pirate revenge squads ambush.' },
    distance:          { label: 'Spawn Distance (km)', scale: 10, hint: 'Distance from player where a revenge squad warps in.' },
    offersPerStation:  { label: 'Offers / Station (count)', hint: 'Number of contract offers generated per station.' },
    refresh:           { label: 'Board Refresh (s)', hint: 'Seconds before unaccepted contracts rotate out.' },
    maxActive:         { label: 'Max Active Contracts (count)', hint: 'Maximum simultaneous station contracts the player can accept.' },
    standing:          { label: 'Standing Gain', hint: 'Faction standing awarded on completion.' },
    weights:           { label: 'Contract Type Weights', hint: 'Relative spawn weights per contract kind (normalized automatically).' },
    packages:          { label: 'Packages (crates)', hint: 'Min / max sealed cargo crates to haul.' },
    collateral:        { label: 'Collateral (× pay)', hint: 'Deposit multiplier held up front and forfeited on failure.' },
    value:             { label: 'Order Value (cr)', hint: 'Min / max base market value of requested items.' },
    premium:           { label: 'Pay Premium (× value)', hint: 'Payout multiplier over base market price.' },
    rebuildPremium:    { label: 'Rebuild Premium (× value)', hint: 'Higher multiplier when the station urgently needs rebuild parts.' },
    units:             { label: 'Ore Quota (units)', hint: 'Min / max ore units requested.' },
    localPremium:      { label: 'Local Premium (× value)', hint: 'Payout multiplier for ores found in the local system.' },
    rarePremium:       { label: 'Rare Premium (× value)', hint: 'Payout multiplier for out-of-system rare ores.' },
    perAmbush:         { label: 'Per-Ambush Bonus (cr)', hint: 'Extra credits paid for each pirate ambush wave.' },
    ambushes:          { label: 'Ambushes (waves)', hint: 'Min / max ambush waves during the escort.' },
    pirates:           { label: 'Pirates / Wave (ships)', hint: 'Min / max hostile ships spawned per ambush.' },
    traderHealth:      { label: 'Trader HP (× base)', hint: 'Hull HP multiplier for the escorted freighter.' },
    cruiseSpeed:       { label: 'Cruise Speed (GU/s)', hint: 'Escort convoy travel speed.' },
    maxDistance:       { label: 'Max Distance (km)', scale: 10, hint: 'Max separation from the escorted ship before warning.' },
    leash:             { label: 'Leash Range (km)', scale: 10, hint: 'Distance beyond which the escort leash timer counts down.' },
    leashSeconds:      { label: 'Leash Grace (s)', hint: 'Seconds allowed outside leash range before failing the escort.' },
    time:              { label: 'Time Limit (s)', hint: 'Seconds allowed to complete the contract.' },
    credits:           { label: 'Reward (cr)' },
    commendations:     { label: 'Commendations' },
    prize:             { label: 'Prize Drop Chance (0–1+)' },
    weaponShare:       { label: 'Weapon Share (0–1)', hint: 'Chance a dropped prize is a weapon instead of a module.' },
    flee:              { label: 'Flee Threshold (0–1)', hint: 'Hull fraction at which the target attempts to warp away.' },
  },
  'professions.toml': {
    perk_label:  { label: 'Perk Label', wide: true, hint: 'Display format string shown in the Career tab (%d = perk percentage).' },
    perk_step:   { label: 'Perk Step / Rank (×)', hint: 'Bonus gained per rank above Novice (e.g. 0.08 = +8% per rank).' },
    description: { label: 'Description', wide: true },
  },
};

function getFieldMeta(fname, key) {
  return (FIELD_META[fname] && FIELD_META[fname][key]) || {};
}

function weightSumBarHtml(items, field = 'weight', target = 1.0) {
  if (!Array.isArray(items) || items.length === 0) return '';
  if (!items.some(x => x && typeof x[field] === 'number')) return '';
  const sum = items.reduce((acc, x) => acc + Number((x && x[field]) || 0), 0);
  const exact = Math.abs(sum - target) < 0.005;
  const pillCls = field === 'weight' ? (exact ? 'green' : 'gold') : 'teal';
  const note = field === 'weight'
    ? (exact ? 'sums to 1.00' : `diff ${(sum - target) >= 0 ? '+' : ''}${(sum - target).toFixed(2)} (relative weights)`)
    : 'expected avg drops / roll';
  return `<div class="sum-bar">
    <span>${field === 'weight' ? 'Weight Sum' : 'Chance Sum'}: <strong>${sum.toFixed(2)}</strong></span>
    <span class="pill ${pillCls}">${note}</span>
  </div>`;
}

function getDocDraft(fname) {
  if (!DRAFT.docs[fname]) {
    DRAFT.docs[fname] = JSON.parse(JSON.stringify((DB.docs && DB.docs[fname]) || {}));
  }
  return DRAFT.docs[fname];
}

function getDocView(fname) {
  return DRAFT.docs[fname] || (DB.docs && DB.docs[fname]) || {};
}

function rgbToHex(arr) {
  const c = v => Math.max(0, Math.min(255, Math.round(Number(v || 0) * 255))).toString(16).padStart(2, '0');
  return '#' + c(arr[0]) + c(arr[1]) + c(arr[2]);
}

function hexToRgb(hex) {
  const h = hex.replace('#', '');
  return [
    +(parseInt(h.slice(0, 2), 16) / 255).toFixed(2),
    +(parseInt(h.slice(2, 4), 16) / 255).toFixed(2),
    +(parseInt(h.slice(4, 6), 16) / 255).toFixed(2),
  ];
}

function isRgbArray(key, val) {
  return (key === 'color' || key === 'accent') && Array.isArray(val) && val.length === 3 && val.every(x => typeof x === 'number');
}

function isItemKey(key) {
  return key === 'item' || key === 'secondary';
}

function setByPath(root, path, value) {
  let cur = root;
  for (let i = 0; i < path.length - 1; i++) cur = cur[path[i]];
  cur[path[path.length - 1]] = value;
}

function getByPath(root, path) {
  let cur = root;
  for (const seg of path) { if (cur == null) return undefined; cur = cur[seg]; }
  return cur;
}

function docSet(fname, path, val, rerender = false) {
  const doc = getDocDraft(fname);
  setByPath(doc, path, val);
  updateDraftBadges();
  if (rerender) render();
}

function docRemoveAt(fname, path, idx) {
  const doc = getDocDraft(fname);
  const arr = getByPath(doc, path);
  if (Array.isArray(arr)) arr.splice(idx, 1);
  updateDraftBadges();
  render();
}

function docAddRow(fname, path, sample) {
  const doc = getDocDraft(fname);
  const arr = getByPath(doc, path);
  if (!Array.isArray(arr)) return;
  let next;
  if (sample && typeof sample === 'object' && !Array.isArray(sample)) {
    next = {};
    for (const [k, v] of Object.entries(sample)) {
      if (typeof v === 'number') next[k] = k === 'chance' ? 0.25 : k === 'weight' ? 0.5 : 1;
      else if (typeof v === 'boolean') next[k] = false;
      else if (Array.isArray(v)) next[k] = [...v];
      else if (typeof v === 'object' && v) next[k] = { ...v };
      else next[k] = '';
    }
  } else if (typeof sample === 'number') next = 0;
  else next = '';
  arr.push(next);
  updateDraftBadges();
  render();
}

function collectDocSections(doc) {
  const sections = [];
  for (const [k, v] of Object.entries(doc || {})) {
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      const children = Object.entries(v);
      // Expand map-of-subtables (like role.*, composition.*, archetypes.*, hostility.levels.*)
      const allSubObj = children.length > 0 && children.every(([, cv]) => cv && typeof cv === 'object' && !Array.isArray(cv));
      if (allSubObj && ['role', 'composition', 'archetypes', 'roles'].includes(k)) {
        for (const [ck] of children) sections.push({ id: `${k}.${ck}`, label: `${k}.${ck}`, path: [k, ck] });
      } else {
        sections.push({ id: k, label: k, path: [k] });
      }
    } else {
      sections.push({ id: k, label: k, path: [k] });
    }
  }
  return sections;
}

function renderValueEditor(fname, path, key, val, headingLevel = 3) {
  const hTag = 'h' + Math.min(6, Math.max(2, headingLevel));
  const childH = Math.min(6, headingLevel + 1);
  const grandChildH = Math.min(6, headingLevel + 2);
  const pJson = esc(JSON.stringify(path));
  const fAttr = esc(fname);
  const meta = getFieldMeta(fname, key);
  const label = meta.label || key;
  const hint = meta.hint || '';
  const hintHtml = hint ? `<span class="field-hint">${esc(hint)}</span>` : '';
  const scale = meta.scale || 1;
  const fieldStyle = meta.wide ? 'grid-column:1/-1' : '';
  const wideStyle = meta.wide ? ' style="grid-column:1/-1"' : '';
  const fid = `doc_${sanitizeDomId(`${fname}/${path.join('/')}`)}`;

  if (typeof val === 'boolean') {
    return `<div class="field"${wideStyle}><label for="${esc(fid)}"><input id="${esc(fid)}" type="checkbox" ${val?'checked':''} data-doc-input="bool" data-fname="${fAttr}" data-path="${pJson}"> ${esc(label)}</label>${hintHtml}</div>`;
  }
  if (typeof val === 'number') {
    const disp = scale !== 1 ? +(val * scale).toFixed(3) : val;
    const step = scale !== 1 ? 'any' : (Number.isInteger(val) ? '1' : 'any');
    const rerenderAttr = (key === 'weight' || key === 'chance') ? ' data-rerender-change="1"' : '';
    return fieldInput({
      id: fid,
      label,
      className: 'mono',
      type: 'number',
      value: disp,
      attrs: `step="${step}" data-doc-input="num" data-fname="${fAttr}" data-path="${pJson}" data-scale="${esc(scale)}"${rerenderAttr}`,
      hint,
      fieldStyle,
    });
  }
  if (typeof val === 'string') {
    const listAttr = isItemKey(key) || (path[0] === 'materials') ? ' list="allItemNames"' : '';
    if (val.length > 70 || key === 'description') {
      return fieldTextarea({
        id: fid,
        label,
        value: val,
        attrs: `data-doc-input="str" data-fname="${fAttr}" data-path="${pJson}"`,
        hint,
        fieldStyle: 'grid-column:1/-1',
      });
    }
    return fieldInput({
      id: fid,
      label,
      value: val,
      attrs: `${listAttr.trim()} data-doc-input="str" data-fname="${fAttr}" data-path="${pJson}"`.trim(),
      hint,
      fieldStyle,
    });
  }
  if (isRgbArray(key, val)) {
    return renderFormField({
      id: fid,
      label,
      controlHtml: `<div class="color-pair">
      <input id="${esc(fid)}" type="color" value="${esc(rgbToHex(val))}" data-doc-input="rgb" data-fname="${fAttr}" data-path="${pJson}">
      <span class="mono dim" style="font-size:12px">[${esc(val.join(', '))}]</span>
    </div>`,
      hint,
    });
  }
  if (Array.isArray(val)) {
    if (val.length === 2 && val.every(x => typeof x === 'number')) {
      const d0 = scale !== 1 ? +(val[0] * scale).toFixed(3) : val[0];
      const d1 = scale !== 1 ? +(val[1] * scale).toFixed(3) : val[1];
      return `<div class="field"${wideStyle}><span class="field-label">${esc(label)} (min / max)</span><div class="row2">
        <input class="mono" type="number" step="any" aria-label="${esc(label)} minimum" value="${esc(d0)}" data-doc-input="num" data-fname="${fAttr}" data-path="${esc(JSON.stringify([...path, 0]))}" data-scale="${esc(scale)}">
        <input class="mono" type="number" step="any" aria-label="${esc(label)} maximum" value="${esc(d1)}" data-doc-input="num" data-fname="${fAttr}" data-path="${esc(JSON.stringify([...path, 1]))}" data-scale="${esc(scale)}">
      </div>${hintHtml}</div>`;
    }
    if (val.every(x => typeof x === 'string')) {
      const useItems = path[0] === 'rarity' || key === 'items' || key === 'modules' || key === 'rare_modules';
      return `<div class="doc-card" style="grid-column:1/-1">
        <div class="doc-card-head"><${hTag}>${esc(label)} (${val.length})</${hTag}><button type="button" class="btn sm" data-doc-action="add-row" data-fname="${fAttr}" data-path="${pJson}" data-sample="${esc(JSON.stringify(''))}">+ Add</button></div>
        ${hintHtml}
        <div class="doc-rows">${val.map((s, idx) => `
          <div class="doc-row">
            <input class="${useItems?'item-in':''}" ${useItems?'list="allItemNames"':''} aria-label="${esc(label)} item ${idx + 1}" value="${esc(s)}" data-doc-input="str" data-fname="${fAttr}" data-path="${esc(JSON.stringify([...path, idx]))}">
            <button type="button" class="btn sm danger" aria-label="Remove ${esc(label)} item ${idx + 1}" data-doc-action="remove-at" data-fname="${fAttr}" data-path="${pJson}" data-idx="${esc(idx)}">×</button>
          </div>
        `).join('')}</div>
      </div>`;
    }
    if (val.every(x => x && typeof x === 'object' && !Array.isArray(x))) {
      const sample = val[0] || { item: '', weight: 1 };
      const sampleAttr = esc(JSON.stringify(sample));
      const isCompact = ['drops', 'ores', 'loot', 'pool'].includes(key);
      const sumBar = weightSumBarHtml(val, 'weight') || weightSumBarHtml(val, 'chance');
      if (isCompact) {
        return `<div class="doc-card" style="grid-column:1/-1">
          <div class="doc-card-head"><${hTag}>${esc(label)} (${val.length})</${hTag}><button type="button" class="btn sm" data-doc-action="add-row" data-fname="${fAttr}" data-path="${pJson}" data-sample="${sampleAttr}">+ Add Row</button></div>
          <div class="doc-rows">${val.map((row, idx) => `
            <div class="doc-row">
              ${Object.entries(row).map(([rk, rv]) => {
                const rp = esc(JSON.stringify([...path, idx, rk]));
                const rfid = `doc_${sanitizeDomId(`${fname}/${[...path, idx, rk].join('/')}`)}`;
                if (typeof rv === 'boolean') return `<label for="${esc(rfid)}"><input id="${esc(rfid)}" type="checkbox" ${rv?'checked':''} data-doc-input="bool" data-fname="${fAttr}" data-path="${rp}"> ${esc(rk)}</label>`;
                if (typeof rv === 'number') return `<label for="${esc(rfid)}">${esc(rk)}</label><input id="${esc(rfid)}" class="num-in" type="number" step="any" value="${esc(rv)}" data-doc-input="num" data-fname="${fAttr}" data-path="${rp}" data-scale="1"${(rk==='weight'||rk==='chance')?' data-rerender-change="1"':''}>`;
                return `<label for="${esc(rfid)}">${esc(rk)}</label><input id="${esc(rfid)}" class="${isItemKey(rk)?'item-in':''}" ${isItemKey(rk)?'list="allItemNames"':''} value="${esc(rv)}" data-doc-input="str" data-fname="${fAttr}" data-path="${rp}">`;
              }).join('')}
              <button type="button" class="btn sm danger" aria-label="Remove ${esc(label)} row ${idx + 1}" data-doc-action="remove-at" data-fname="${fAttr}" data-path="${pJson}" data-idx="${esc(idx)}">×</button>
            </div>
          `).join('')}</div>
          ${sumBar}
        </div>`;
      }
      return `<div class="doc-card" style="grid-column:1/-1">
        <div class="doc-card-head"><${hTag}>${esc(label)} (${val.length})</${hTag}><button type="button" class="btn sm" data-doc-action="add-row" data-fname="${fAttr}" data-path="${pJson}" data-sample="${sampleAttr}">+ Add Entry</button></div>
        ${val.map((row, idx) => `
          <div class="doc-card" style="background:var(--bg)">
            <div class="doc-card-head">
              <h${childH}>#${idx + 1} ${esc(row.name || row.title || row.id || '')}</h${childH}>
              <button type="button" class="btn sm danger" data-doc-action="remove-at" data-fname="${fAttr}" data-path="${pJson}" data-idx="${esc(idx)}">Remove</button>
            </div>
            <div class="doc-grid">${Object.entries(row).map(([rk, rv]) => renderValueEditor(fname, [...path, idx, rk], rk, rv, grandChildH)).join('')}</div>
          </div>
        `).join('')}
        ${sumBar}
      </div>`;
    }
    return fieldInput({
      id: fid,
      label,
      className: 'mono',
      value: JSON.stringify(val),
      attrs: `data-doc-input="json" data-fname="${fAttr}" data-path="${pJson}"`,
      hint,
    });
  }
  if (val && typeof val === 'object') {
    const numEntries = Object.values(val).filter(x => typeof x === 'number');
    const weightObjSum = key === 'weights' && numEntries.length > 0
      ? `<div class="sum-bar"><span>Weight Sum: <strong>${numEntries.reduce((a, b) => a + b, 0).toFixed(2)}</strong></span><span class="pill teal">relative weights</span></div>`
      : '';
    return `<div class="doc-card" style="grid-column:1/-1">
      <div class="doc-card-head"><${hTag}>${esc(label)}</${hTag}></div>
      ${hintHtml}
      <div class="doc-grid">${Object.entries(val).map(([ck, cv]) => renderValueEditor(fname, [...path, ck], ck, cv, childH)).join('')}</div>
      ${weightObjSum}
    </div>`;
  }
  return '';
}

function mountStructuredDocShell(app, fname, navHtml, paneHtml) {
  app.dataset.tab = 'doc:' + fname;
  app.innerHTML = `
    <div class="doc-layout">
      <aside class="doc-nav" aria-label="${esc(fname)} sections">
        <div class="toolbar" style="padding:8px">
          <input class="search" id="srch" aria-label="Filter ${esc(fname)} sections" placeholder="Filter ${esc(fname)}..." value="${esc(STATE.search)}" style="min-width:0">
        </div>
        <div class="doc-nav-list" id="docNavList">${navHtml}</div>
      </aside>
      <section class="doc-pane" id="docPane" aria-labelledby="view-heading">${paneHtml}</section>
    </div>
  `;
  bindToolbar();
}

function renderStructuredDoc(app, fname) {
  const doc = getDocView(fname);
  const dirty = Boolean(DRAFT.docs[fname]);
  const allSections = collectDocSections(doc);
  const q = STATE.search.toLowerCase();
  const sections = allSections.filter(s => {
    if (!q) return true;
    const val = getByPath(doc, s.path);
    return s.label.toLowerCase().includes(q) || JSON.stringify(val).toLowerCase().includes(q);
  });
  let activeId = STATE.docSection[fname];
  if (!sections.some(s => s.id === activeId)) activeId = sections[0]?.id || null;
  STATE.docSection[fname] = activeId;
  const active = sections.find(s => s.id === activeId) || null;
  const activeVal = active ? getByPath(doc, active.path) : null;

  const navHtml = sections.map(s => `<button class="doc-nav-item ${s.id===activeId?'active':''}" data-doc-action="select-section" data-fname="${esc(fname)}" data-section="${esc(s.id)}">
    <span>${esc(s.label)}</span>
  </button>`).join('');
  const paneHtml = `
    <div class="doc-card-head" style="border-bottom:1px solid var(--border);padding-bottom:8px">
      <h2 id="view-heading" style="font-size:14px">${dirty ? '● ' : ''}res/data/${esc(fname)}${active ? ' · [' + esc(active.label) + ']' : ''}</h2>
      <div style="display:flex;gap:6px;align-items:center">
        <span class="pill ${dirty?'gold':'teal'} mono">${dirty ? 'CACHED' : 'Saved'}</span>
        ${dirty ? `<button class="btn sm danger" data-action="revert" data-bucket="docs" data-key="${esc(fname)}">Revert File</button>` : ''}
        <button class="btn sm primary" data-action="save-all">Save All</button>
      </div>
    </div>
    ${active ? (
      activeVal && typeof activeVal === 'object' && !Array.isArray(activeVal)
        ? `<div class="doc-grid">${Object.entries(activeVal).map(([k, v]) => renderValueEditor(fname, [...active.path, k], k, v, 3)).join('')}</div>`
        : `<div class="doc-grid">${renderValueEditor(fname, active.path, active.label, activeVal, 3)}</div>`
    ) : '<div class="empty">No matching sections.</div>'}
  `;

  if (app.dataset.tab !== 'doc:' + fname) {
    mountStructuredDocShell(app, fname, navHtml, paneHtml);
  } else {
    const srch = document.getElementById('srch');
    if (srch && srch.value !== STATE.search) srch.value = STATE.search;
    const navList = document.getElementById('docNavList');
    if (navList) navList.innerHTML = navHtml;
    const pane = document.getElementById('docPane');
    if (pane) pane.innerHTML = paneHtml;
  }
}

/* ======================== WEAPONS TAB ======================== */
function weaponBalanceHtml(shd, arm) {
  const s = Number(shd || 0), a = Number(arm || 0);
  const prod = s * a;
  const avg = (s + a) / 2;
  const cls = prod > 1.15 ? 'gold' : prod < 0.90 ? 'red' : 'green';
  const verdict = prod > 1.15 ? 'HIGH' : prod < 0.90 ? 'LOW' : 'BALANCED';
  const bias = Math.abs(s - a) < 0.1 ? 'Neutral' : (s > a ? 'Anti-Shield' : 'Anti-Armor');
  return `<span>Shd×Arm: <strong>${Number.isFinite(prod) ? prod.toFixed(2) : '—'}</strong> · Avg: <strong>${Number.isFinite(avg) ? avg.toFixed(2) : '—'}</strong></span>
    <span><span class="pill ${cls}">${verdict}</span> <span class="pill">${bias}</span></span>`;
}

function renderWeapons(app) {
  app.dataset.tab = 'weapons';
  const classes = DB.weapons.classes || {};
  app.innerHTML = `<section class="wep-section" aria-labelledby="view-heading"><h2 id="view-heading" class="sr-only">Weapons</h2><div class="wep-grid">${Object.entries(classes).map(([key, base]) => {
    const c = DRAFT.weapons[key] || base;
    const dirty = Boolean(DRAFT.weapons[key]);
    const wk = sanitizeDomId(key);
    return `
    <fieldset class="wep-card ${dirty?'dirty':''}" data-wkey="${esc(key)}">
      <legend class="wep-legend"><h3><span>${dirty?'● ':''}${esc(c.label || key)}</span><span class="pill ${dirty?'gold':'teal'} mono">${esc(key)}</span></h3></legend>
      ${fieldTextarea({
        id: `wep_${wk}_desc`,
        label: 'Description',
        className: 'w_desc',
        value: c.description || '',
        attrs: 'style="min-height:92px"',
      })}
      <div class="row3">
        ${fieldInput({
          id: `wep_${wk}_opt`,
          label: 'Optimal (km)',
          className: 'w_opt mono',
          type: 'number',
          value: fmtKm(c.optimal_m),
          attrs: 'step="1"',
        })}
        ${fieldInput({
          id: `wep_${wk}_fall`,
          label: 'Falloff (km)',
          className: 'w_fall mono',
          type: 'number',
          value: fmtKm(c.falloff_m),
          attrs: 'step="1"',
        })}
        ${fieldInput({
          id: `wep_${wk}_trk`,
          label: 'Tracking (× mult)',
          className: 'w_trk mono',
          type: 'number',
          value: c.tracking ?? '',
          attrs: 'step="0.05"',
          hint: '1.0 = baseline traverse',
        })}
      </div>
      <div class="row2">
        ${fieldInput({
          id: `wep_${wk}_shd`,
          label: 'vs Shield Mult (×)',
          className: 'w_shd mono',
          type: 'number',
          value: c.shield_mult ?? '',
          attrs: 'step="0.05"',
        })}
        ${fieldInput({
          id: `wep_${wk}_arm`,
          label: 'vs Armor Mult (×)',
          className: 'w_arm mono',
          type: 'number',
          value: c.armor_mult ?? '',
          attrs: 'step="0.05"',
        })}
      </div>
      <div class="wep-balance">${weaponBalanceHtml(c.shield_mult, c.armor_mult)}</div>
      <div style="display:flex;justify-content:space-between;align-items:center;margin-top:4px">
        <div style="display:flex;gap:12px;font-size:12px;color:var(--sub)">
          <label for="wep_${esc(wk)}_guided"><input type="checkbox" id="wep_${esc(wk)}_guided" class="w_guided" ${c.guided?'checked':''}> Guided</label>
          <label for="wep_${esc(wk)}_anti"><input type="checkbox" id="wep_${esc(wk)}_anti" class="w_anti" ${c.anti_swarm?'checked':''}> Anti-Swarm</label>
        </div>
        <div style="display:flex;gap:6px">
          ${dirty ? `<button type="button" class="btn sm danger" data-action="revert" data-bucket="weapons" data-key="${esc(key)}">Revert</button>` : ''}
          <span class="dim mono" style="font-size:11px;align-self:center">${dirty ? 'Cached' : 'Saved'}</span>
        </div>
      </div>
    </fieldset>
  `;}).join('')}</div></section>`;
}

function syncWeaponCard(key, el) {
  const card = el.closest('.wep-card');
  const orig = (DB.weapons.classes && DB.weapons.classes[key]) || {};
  const shd = Number(card.querySelector('.w_shd').value);
  const arm = Number(card.querySelector('.w_arm').value);
  DRAFT.weapons[key] = {
    ...orig,
    description: card.querySelector('.w_desc').value,
    optimal_m: Math.round(Number(card.querySelector('.w_opt').value) * 1000),
    falloff_m: Math.round(Number(card.querySelector('.w_fall').value) * 1000),
    tracking: Number(card.querySelector('.w_trk').value),
    shield_mult: shd,
    armor_mult: arm,
    guided: card.querySelector('.w_guided').checked,
    anti_swarm: card.querySelector('.w_anti').checked,
  };
  const bal = card.querySelector('.wep-balance');
  if (bal) bal.innerHTML = weaponBalanceHtml(shd, arm);
  card.classList.add('dirty');
  updateDraftBadges();
}

/* ======================== RAW TOML TAB ======================== */
async function loadRawFile(fname) {
  STATE.rawFile = fname;
  if (STATE.rawDisk[fname] !== undefined) return;
  try {
    const res = await api('/api/raw/' + encodeURIComponent(fname));
    STATE.rawDisk[res.file] = res.content;
  } catch (e) { toast(e.message, true); }
}

function updateRawStatus() {
  const fname = STATE.rawFile;
  const dirty = DRAFT.raw[fname] !== undefined;
  const statusEl = document.getElementById('rawStatus');
  if (statusEl) {
    statusEl.textContent = dirty ? '● Cached (unsaved)' : 'Saved';
    statusEl.style.color = dirty ? 'var(--gold)' : 'var(--sub)';
  }
  const revertBtn = document.getElementById('btnRawRevert');
  if (revertBtn) {
    revertBtn.style.display = dirty ? '' : 'none';
    revertBtn.dataset.key = fname;
  }
  const sel = document.getElementById('rawSel');
  if (sel && sel.options) {
    for (const opt of sel.options) {
      const label = `${DRAFT.raw[opt.value] !== undefined ? '● ' : ''}res/data/${opt.value}`;
      if (opt.textContent !== label) opt.textContent = label;
    }
  }
}

function mountRawShell(app, fname, dirty, content, filesKey) {
  app.dataset.tab = 'raw';
  app.innerHTML = `
    <section class="raw-wrap" aria-labelledby="view-heading">
      <h2 id="view-heading" class="sr-only">Raw TOML Editor</h2>
      <div class="toolbar">
        <select id="rawSel" aria-label="Select TOML data file">
          ${(DB.files || []).map(f => `<option value="${esc(f)}" ${fname===f?'selected':''}>${DRAFT.raw[f]!==undefined?'● ':''}res/data/${esc(f)}</option>`).join('')}
        </select>
        <span id="rawStatus" class="mono" style="color:${dirty?'var(--gold)':'var(--sub)'}">${dirty ? '● Cached (unsaved)' : 'Saved'}</span>
        <div class="spacer"></div>
        <button class="btn sm danger" id="btnRawRevert" data-action="revert" data-bucket="raw" data-key="${esc(fname)}" style="${dirty?'':'display:none'}">Revert File</button>
        <button class="btn primary" data-action="save-all">Validate & Save All</button>
      </div>
      <textarea class="raw-text" id="rawText" aria-label="Raw TOML contents of res/data/${esc(fname)}" spellcheck="false">${esc(content)}</textarea>
    </section>
  `;
  const sel = document.getElementById('rawSel');
  if (sel) {
    sel.dataset.filesKey = filesKey;
    sel.onchange = async e => {
      await loadRawFile(e.target.value);
      render();
    };
  }
  const ta = document.getElementById('rawText');
  if (ta) {
    ta.oninput = () => {
      const curFile = STATE.rawFile;
      if (ta.value === STATE.rawDisk[curFile]) delete DRAFT.raw[curFile];
      else DRAFT.raw[curFile] = ta.value;
      updateRawStatus();
      updateDraftBadges();
    };
  }
}

function renderRaw(app) {
  const fname = STATE.rawFile;
  const dirty = DRAFT.raw[fname] !== undefined;
  const content = dirty ? DRAFT.raw[fname] : (STATE.rawDisk[fname] ?? '');
  const filesKey = JSON.stringify(DB.files || []);

  if (app.dataset.tab !== 'raw') {
    mountRawShell(app, fname, dirty, content, filesKey);
    return;
  }

  const sel = document.getElementById('rawSel');
  if (sel) {
    if (sel.dataset.filesKey !== filesKey) {
      sel.innerHTML = (DB.files || []).map(f => `<option value="${esc(f)}">${DRAFT.raw[f]!==undefined?'● ':''}res/data/${esc(f)}</option>`).join('');
      sel.dataset.filesKey = filesKey;
    }
    if (sel.value !== fname) sel.value = fname;
  }

  updateRawStatus();

  const ta = document.getElementById('rawText');
  if (ta) {
    const expectedLabel = `Raw TOML contents of res/data/${fname}`;
    if (typeof ta.setAttribute === 'function' && (typeof ta.getAttribute !== 'function' || ta.getAttribute('aria-label') !== expectedLabel)) {
      ta.setAttribute('aria-label', expectedLabel);
    }
    if (ta.value !== content) ta.value = content;
  }
}

function bindToolbar() {
  const s = document.getElementById('srch');
  if (s) s.oninput = e => { STATE.search = e.target.value; render(); };
  const f1 = document.getElementById('flt1');
  if (f1) f1.onchange = e => { STATE.filter1 = e.target.value; render(); };
  const f2 = document.getElementById('flt2');
  if (f2) f2.onchange = e => { STATE.filter2 = e.target.value; render(); };
}

function selectRow(id) {
  if (STATE.selectedId === id) return;
  STATE.selectedId = id;
  document.querySelectorAll('tbody tr.selected').forEach(tr => {
    tr.classList.remove('selected');
    tr.removeAttribute('aria-current');
    tr.querySelector('button.row-select-btn')?.setAttribute('aria-pressed', 'false');
  });
  const tr = document.querySelector(`tbody tr[data-id="${cssEscape(id)}"]`);
  if (tr) {
    tr.classList.add('selected');
    tr.setAttribute('aria-current', 'true');
    tr.querySelector('button.row-select-btn')?.setAttribute('aria-pressed', 'true');
  }
  if (STATE.tab === 'items') {
    const it = mergedItems().find(x => x.id === id);
    if (it) renderItemForm(it);
  } else if (STATE.tab === 'modules') {
    const m = mergedModules().find(x => x.id === id);
    if (m) renderModuleForm(m);
  } else if (STATE.tab === 'recipes') {
    const r = mergedRecipes().find(x => x.id === id);
    if (r) renderRecipeForm(r);
  } else if (STATE.tab === 'hulls') {
    const h = mergedHulls().find(x => x.id === id);
    if (h) renderHullForm(h);
  }
}

function getRecord(bucket, id) {
  const list = bucket === 'items' ? mergedItems() : bucket === 'modules' ? mergedModules() : bucket === 'hulls' ? mergedHulls() : mergedRecipes();
  return list.find(x => x.id === id) || null;
}

function formatCellValueHtml(bucket, rec, field) {
  if (bucket === 'items') {
    if (field === 'name') return `<strong>${esc(rec.name || '(unnamed)')}</strong>`;
    if (field === 'group') return `<span class="pill">${esc(rec.group)}</span>`;
    if (field === 'volume') return esc(rec.volume ?? rec.mass ?? 0);
    if (field === 'mass') return esc(rec.mass ?? 0);
    if (field === 'price') return fmtLocaleNum(rec.price, '<span class="dim">—</span>');
    if (field === 'description') {
      const linkedMod = rec.description ? null : mergedModules().find(m => m.item === rec.name);
      return esc(rec.description || (linkedMod && linkedMod.description) || '');
    }
  } else if (bucket === 'modules') {
    if (field === 'name') return `<strong>${esc(rec.name || '(unnamed)')}</strong>`;
    if (field === 'slot') {
      const sc = rec.slot==='keystone'?'gold':rec.slot==='auxiliary'?'teal':rec.slot==='weapon'?'red':'';
      return `<span class="pill ${sc}">${esc(rec.slot)}</span>`;
    }
    if (field === 'class') return esc(rec.class || rec.size || 'S');
  } else if (bucket === 'recipes') {
    if (field === 'name') return `<strong>${esc(rec.name || '(unnamed)')}</strong>`;
    if (field === 'class') return `<span class="pill">${esc(recipeClassLabel(rec.class))}</span>`;
    if (field === 'duration') return `${esc(rec.duration ?? 0)}s`;
  } else if (bucket === 'hulls') {
    if (field === 'name') return `<strong>${esc(rec.name || '(unnamed)')}</strong>`;
    if (field === 'class') return `<span class="pill ${rec.class==='C'?'gold':rec.class==='L'?'teal':''}">${esc(rec.class)}</span>`;
    if (field === 'role') return esc(rec.role || '');
    if (field === 'hp') return fmtStatNum(rec.stats?.maxHealth, 0);
    if (field === 'shd') return fmtStatNum(rec.stats?.maxShield, 0);
    if (field === 'cargoCapacity') return rec.cargoCapacity ? fmtStatNum(rec.cargoCapacity, 2400) : '2,400';
    if (field === 'moduleSlots') return `${esc(rec.moduleSlots || 0)}${rec.auxiliarySlots ? '+' + esc(rec.auxiliarySlots) + 'A' : ''}${rec.keystoneSlots ? '+K' : ''}`;
  }
  return esc(rec[field] ?? '');
}

function formatCellHtml(bucket, rec, field, opts = {}) {
  const inner = opts.valueHtml !== undefined ? opts.valueHtml : formatCellValueHtml(bucket, rec, field);
  const label = cellEditLabel(bucket, rec, field);
  return `<button type="button" class="cell-btn" aria-label="${esc(label)}">${inner}</button>`;
}

function cellClick(ev, td, bucket, id, field) {
  ev.stopPropagation();
  if (!td || td.classList.contains('editing')) return;
  selectRow(id);
  openInlineCell(td, bucket, id, field);
}

function openInlineCell(td, bucket, id, field) {
  const rec = getRecord(bucket, id);
  if (!rec) return;
  td.classList.add('editing');
  const tr = td.closest('tr');
  tr?.scrollIntoView({ block: 'nearest' });

  const isNum = (bucket === 'items' && (field === 'volume' || field === 'mass' || field === 'price'))
    || (bucket === 'recipes' && field === 'duration')
    || (bucket === 'hulls' && (field === 'hp' || field === 'shd' || field === 'cargoCapacity' || field === 'moduleSlots'));
  const origVal = bucket === 'items' && field === 'volume'
    ? (rec.volume ?? rec.mass ?? 0)
    : (bucket === 'modules' && field === 'class' ? (rec.class || rec.size || 'S')
      : (bucket === 'hulls' && field === 'hp' ? (rec.stats?.maxHealth ?? 0)
        : (bucket === 'hulls' && field === 'shd' ? (rec.stats?.maxShield ?? 0)
          : (bucket === 'hulls' && field === 'cargoCapacity' ? (rec.cargoCapacity ?? 2400)
            : (rec[field] ?? '')))));

  let input;
  if (bucket === 'modules' && field === 'slot') {
    input = document.createElement('select');
    input.className = 'cell-input';
    ['module', 'weapon', 'auxiliary', 'keystone'].forEach(opt => {
      const o = document.createElement('option');
      o.value = opt; o.textContent = opt;
      if (origVal === opt) o.selected = true;
      input.appendChild(o);
    });
  } else if ((bucket === 'modules' || bucket === 'hulls') && field === 'class') {
    input = document.createElement('select');
    input.className = 'cell-input';
    ['S', 'M', 'L', 'C'].forEach(opt => {
      const o = document.createElement('option');
      o.value = opt; o.textContent = opt;
      if (origVal === opt) o.selected = true;
      input.appendChild(o);
    });
  } else if (bucket === 'recipes' && field === 'class') {
    input = document.createElement('select');
    input.className = 'cell-input';
    ['Refinery', 'Factory', 'Hullworks', 'Powerplant'].forEach(opt => {
      const o = document.createElement('option');
      o.value = opt; o.textContent = recipeClassLabel(opt);
      if (origVal === opt) o.selected = true;
      input.appendChild(o);
    });
  } else {
    input = document.createElement('input');
    input.className = 'cell-input' + (isNum ? ' num' : '');
    input.type = isNum ? 'number' : 'text';
    if (isNum) input.step = 'any';
    if (bucket === 'items' && field === 'group') input.setAttribute('list', 'grpList');
    input.value = origVal;
  }
  input.setAttribute('aria-label', cellEditLabel(bucket, rec, field));

  const fieldLabels = {
    name: 'Name',
    group: 'Group',
    volume: 'Volume',
    mass: 'Mass',
    price: 'Price',
    description: 'Description',
    slot: 'Slot',
    class: bucket === 'recipes' ? 'Category' : 'Class',
    duration: 'Duration',
    role: 'Role',
    hp: 'Hull HP',
    shd: 'Shield HP',
    cargoCapacity: 'Cargo Capacity',
    moduleSlots: 'Module Slots',
  };
  const recLabel = rec.name ? `${rec.name} (#${id})` : `#${id}`;
  input.setAttribute('aria-label', `${fieldLabels[field] || field} for ${recLabel}`);

  td.innerHTML = '';
  td.appendChild(input);
  input.focus();
  if (input.select) input.select();

  let done = false;
  const applyVal = (raw) => {
    const val = isNum ? Number(raw || 0) : raw;
    const cur = { ...(DRAFT[bucket][id] || rec) };
    if (bucket === 'modules' && field === 'class') {
      if (cur.slot === 'weapon') cur.size = val;
      else cur.class = val;
    } else if (bucket === 'hulls' && field === 'hp') {
      cur.stats = { ...(cur.stats || {}), maxHealth: val };
    } else if (bucket === 'hulls' && field === 'shd') {
      cur.stats = { ...(cur.stats || {}), maxShield: val };
    } else {
      cur[field] = val;
    }
    DRAFT[bucket][id] = cur;
    if (field === 'description') syncLinkedDescription(bucket, cur);
    if (bucket === 'items') refreshItemDatalist();
    updateDraftBadges();
    if (tr) {
      tr.classList.add('dirty');
      updateRowIdCell(tr, bucket, cur, true);
    }
    // Keep side editor synced live if this row is selected
    if (STATE.selectedId === id) {
      if (bucket === 'items') renderItemForm(cur);
      else if (bucket === 'modules') renderModuleForm(cur);
      else if (bucket === 'recipes') renderRecipeForm(cur);
      else if (bucket === 'hulls') renderHullForm(cur);
    }
    return cur;
  };

  const commit = (cancel = false, restoreFocus = false) => {
    if (done) return;
    done = true;
    td.classList.remove('editing');
    if (cancel) {
      td.innerHTML = formatCellHtml(bucket, getRecord(bucket, id) || rec, field);
      if (restoreFocus) td.querySelector('button.cell-btn')?.focus();
      return;
    }
    const changed = String(input.value) !== String(origVal);
    const updated = changed ? applyVal(input.value) : (getRecord(bucket, id) || rec);
    td.innerHTML = formatCellHtml(bucket, updated, field);
    if (restoreFocus) td.querySelector('button.cell-btn')?.focus();
  };

  const moveTo = (targetTd) => {
    if (!targetTd) return;
    const targetTr = targetTd.closest('tr');
    const targetId = parseId(targetTr.dataset.id);
    const targetField = targetTd.dataset.edit;
    selectRow(targetId);
    openInlineCell(targetTd, bucket, targetId, targetField);
  };

  input.addEventListener('keydown', e => {
    if (e.key === 'Escape') {
      e.preventDefault();
      commit(true, true);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      const siblingTr = e.shiftKey ? tr?.previousElementSibling : tr?.nextElementSibling;
      const nextTd = siblingTr?.querySelector(`td.editable[data-edit="${cssEscape(field)}"]`);
      commit(false, !nextTd);
      if (nextTd) moveTo(nextTd);
    } else if (e.key === 'Tab') {
      e.preventDefault();
      const editables = [...document.querySelectorAll('tbody td.editable')];
      const idx = editables.indexOf(td);
      const nextTd = editables[idx + (e.shiftKey ? -1 : 1)];
      commit(false, !nextTd);
      if (nextTd) moveTo(nextTd);
    }
  });

  input.addEventListener('blur', () => commit(false));
  if (input.tagName === 'SELECT') {
    input.addEventListener('change', () => applyVal(input.value));
  }
}

/* ======================== DELEGATED EVENT LISTENERS ======================== */
function bindDelegatedListeners() {
  const app = document.getElementById('app');
  if (!app || app._delegatedBound) return;
  app._delegatedBound = true;

  app.addEventListener('click', e => {
    const sortBtn = e.target.closest('button.sort-btn[data-sort-key]');
    if (sortBtn) {
      sortBy(sortBtn.dataset.sortKey);
      return;
    }

    const actionEl = e.target.closest('[data-action]');
    if (actionEl) {
      const action = actionEl.dataset.action;
      if (action === 'revert') {
        const bucket = actionEl.dataset.bucket;
        const rawKey = actionEl.dataset.key;
        const key = (bucket === 'weapons' || bucket === 'docs' || bucket === 'raw') ? rawKey : parseId(rawKey);
        revertSingle(bucket, key);
      } else if (action === 'save-all') {
        saveAllDrafts();
      } else if (action === 'add-kv') {
        addKvRow(actionEl.dataset.target, actionEl.dataset.prefix, actionEl.dataset.onchange);
      } else if (action === 'remove-kv') {
        const fn = actionEl.dataset.onchange;
        actionEl.closest('.kv-row')?.remove();
        runSyncCallback(fn);
      } else if (action === 'add-io') {
        addIoRow(actionEl.dataset.target);
      } else if (action === 'remove-io') {
        actionEl.closest('.kv-row')?.remove();
        syncActiveRecipe();
      } else if (action === 'add-sock') {
        addHullSocket();
      } else if (action === 'remove-sock') {
        actionEl.closest('.sock-row')?.remove();
        syncActiveHull();
      }
      return;
    }

    const docActionEl = e.target.closest('[data-doc-action]');
    if (docActionEl) {
      const act = docActionEl.dataset.docAction;
      const fname = docActionEl.dataset.fname;
      if (act === 'select-section') {
        STATE.docSection[fname] = docActionEl.dataset.section;
        render();
      } else if (act === 'add-row') {
        docAddRow(fname, JSON.parse(docActionEl.dataset.path), JSON.parse(docActionEl.dataset.sample));
      } else if (act === 'remove-at') {
        docRemoveAt(fname, JSON.parse(docActionEl.dataset.path), Number(docActionEl.dataset.idx));
      }
      return;
    }

    const cellBtn = e.target.closest('button.cell-btn');
    if (cellBtn) {
      const editableTd = cellBtn.closest('td.editable[data-bucket][data-id][data-edit]');
      if (editableTd) {
        cellClick(e, editableTd, editableTd.dataset.bucket, parseId(editableTd.dataset.id), editableTd.dataset.edit);
        return;
      }
    }

    const rowSelectBtn = e.target.closest('button.row-select-btn[data-row-id]');
    if (rowSelectBtn) {
      selectRow(parseId(rowSelectBtn.dataset.rowId));
    }
  });

  app.addEventListener('input', e => {
    const target = e.target;

    if (target.dataset.kvInput) {
      runSyncCallback(target.dataset.kvInput);
      return;
    }
    if (target.dataset.ioInput) {
      syncActiveRecipe();
      return;
    }
    if (target.dataset.sockInput && target.tagName !== 'SELECT') {
      syncActiveHull();
      return;
    }

    const wepCard = target.closest('.wep-card[data-wkey]');
    if (wepCard && target.type !== 'checkbox') {
      syncWeaponCard(wepCard.dataset.wkey, target);
      return;
    }

    const docKind = target.dataset.docInput;
    if (docKind) {
      const fname = target.dataset.fname;
      const path = JSON.parse(target.dataset.path);
      if (docKind === 'num') {
        const scale = Number(target.dataset.scale || 1);
        const val = scale !== 1 ? Number(target.value) / scale : Number(target.value);
        docSet(fname, path, val);
      } else if (docKind === 'str') {
        docSet(fname, path, target.value);
      } else if (docKind === 'rgb') {
        docSet(fname, path, hexToRgb(target.value), true);
      }
    }
  });

  app.addEventListener('change', e => {
    const target = e.target;

    if (target.dataset.sockInput && target.tagName === 'SELECT') {
      syncActiveHull();
      return;
    }

    const wepCard = target.closest('.wep-card[data-wkey]');
    if (wepCard && target.type === 'checkbox') {
      syncWeaponCard(wepCard.dataset.wkey, target);
      return;
    }

    const docKind = target.dataset.docInput;
    if (docKind) {
      const fname = target.dataset.fname;
      const path = JSON.parse(target.dataset.path);
      if (docKind === 'bool') {
        docSet(fname, path, target.checked);
      } else if (docKind === 'num' && target.dataset.rerenderChange === '1') {
        render();
      } else if (docKind === 'json') {
        try {
          docSet(fname, path, JSON.parse(target.value));
        } catch {
          toast('Invalid JSON array', true);
        }
      }
    }
  });
}

bindDelegatedListeners();
reloadAll();
