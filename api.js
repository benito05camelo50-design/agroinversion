'use strict';
// Capa de datos: traduce las rutas de la interfaz a funciones RPC de Supabase.
const CFG = window.AGRO_CONFIG || {};
const CONFIGURED = !!(CFG.SUPABASE_URL && CFG.SUPABASE_ANON_KEY && !/TU-PROYECTO|TU_LLAVE/.test(CFG.SUPABASE_URL + CFG.SUPABASE_ANON_KEY));
const sb = (CONFIGURED && window.supabase)
  ? window.supabase.createClient(CFG.SUPABASE_URL, CFG.SUPABASE_ANON_KEY, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } })
  : null;
window.sb = sb;
if (sb) sb.auth.onAuthStateChange(ev => { if (ev === 'PASSWORD_RECOVERY') { window.__recovery = true; window.dispatchEvent(new Event('agro-recovery')); } });

let TOKEN = '';
try { TOKEN = localStorage.getItem('agro_token') || ''; localStorage.removeItem('agro_phone'); } catch (e) {}
const digits = s => String(s || '').replace(/\D/g, '');
const setToken = t => { TOKEN = t || ''; try { t ? localStorage.setItem('agro_token', t) : localStorage.removeItem('agro_token'); } catch (e) {} };

function friendly(err) {
  const m = String((err && err.message) || err || '');
  if (/failed to fetch|networkerror|load failed/i.test(m)) return 'No hay conexión con el servidor. Revisa tu internet.';
  if (/jwt expired/i.test(m)) return 'Tu sesión expiró. Vuelve a ingresar.';
  if (/permission denied/i.test(m)) return 'No tienes permiso para hacer esto.';
  return m || 'Error de servidor';
}

async function rpc(fn, args) {
  const { data, error } = await sb.rpc(fn, args || {});
  if (error) throw new Error(friendly(error));
  if (data && typeof data === 'object' && data.fail) throw new Error(data.fail);
  return data;
}

async function uploadMedia(blob) {
  const path = (crypto.randomUUID ? crypto.randomUUID() : Date.now() + '-' + Math.random().toString(16).slice(2)) + '.jpg';
  const { error } = await sb.storage.from('media').upload(path, blob, { contentType: 'image/jpeg', cacheControl: '31536000', upsert: false });
  if (error) throw new Error(friendly(error));
  return sb.storage.from('media').getPublicUrl(path).data.publicUrl;
}
const blobToDataUrl = b => new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(r.result); r.onerror = () => no(new Error('No se pudo leer la imagen')); r.readAsDataURL(b); });

const ph = () => ({ p_token: TOKEN });
const R = [
  ['GET', /^\/invite\/(.+)$/, (b, c) => rpc('client_invite_check', { p_code: decodeURIComponent(c) })],
  ['POST', /^\/register$/, async b => { const r = await rpc('client_register', { p_name: b.name, p_phone: b.phone, p_ref: b.ref, p_password: b.password, p_wd_pass: b.wd_pass }); setToken(r.token); return { ok: true }; }],
  ['POST', /^\/login$/, async b => { const r = await rpc('client_login', { p_phone: b.phone, p_password: b.password }); setToken(r.token); return { ok: true }; }],
  ['POST', /^\/logout$/, async () => { const t = TOKEN; setToken(''); if (sb) { try { if (t) await sb.rpc('client_logout', { p_token: t }); } catch (e) {} await sb.auth.signOut(); } return { ok: true }; }],
  ['POST', /^\/password$/, b => rpc('client_change_password', { ...ph(), p_current: b.current, p_new: b.password })],
  ['POST', /^\/recovery\/login$/, b => rpc('client_pw_reset_request', { p_phone: b.phone })],
  ['POST', /^\/recovery\/login\/complete$/, b => rpc('client_pw_reset_complete', { p_phone: b.phone, p_code: b.code, p_password: b.password, p_confirm: b.confirm })],
  ['GET', /^\/tasks\/today$/, () => rpc('client_tasks_today', ph())],
  ['POST', /^\/tasks\/(\d+)\/answer$/, (b, id) => rpc('client_task_answer', { ...ph(), p_id: +id, p_answer: b.answer })],
  ['POST', /^\/deposits$/, b => rpc('client_deposit', { ...ph(), p_amount: b.amount, p_ref: b.ref })],
  ['POST', /^\/buy$/, b => rpc('client_buy', { ...ph(), p_project_id: +b.project_id, p_ha: b.ha, p_source: b.source })],
  ['POST', /^\/withdrawals$/, b => rpc('client_withdraw', { ...ph(), p_amount: b.amount, p_bank: b.bank, p_wd_password: b.wd_password })],
  ['POST', /^\/recovery\/withdraw$/, () => rpc('client_wd_reset_request', ph())],
  ['POST', /^\/recovery\/withdraw\/complete$/, b => rpc('client_wd_reset_complete', { ...ph(), p_code: b.code, p_wd_password: b.wd_password, p_wd_confirm: b.wd_confirm })],
  ['POST', /^\/news\/(\d+)\/seen$/, (b, id) => rpc('client_news_seen', { ...ph(), p_id: +id })],

  ['POST', /^\/admin\/deposits\/(\d+)\/(approve|reject)$/, (b, id, act) => rpc('admin_deposit_action', { p_id: +id, p_do: act })],
  ['POST', /^\/admin\/withdrawals\/(\d+)\/(pay|reject)$/, (b, id, act) => rpc('admin_withdrawal_action', { p_id: +id, p_do: act })],
  ['POST', /^\/admin\/resets\/(\d+)\/(issue|reject)$/, (b, id, act) => rpc('admin_reset_action', { p_id: +id, p_do: act })],
  ['POST', /^\/admin\/projects$/, b => rpc('admin_project_save', { p: b })],
  ['POST', /^\/admin\/projects\/(\d+)\/payout$/, (b, id) => rpc('admin_payout', { p_id: +id, p_kind: b.kind, p_per_ha: b.per_ha, p_note: b.note })],
  ['POST', /^\/admin\/updates$/, b => rpc('admin_update_post', { p_project_id: +b.project_id, p_stage: b.stage, p_body: b.body })],
  ['POST', /^\/admin\/settings$/, b => rpc('admin_settings', { p_withdraw_hours: b.withdraw_hours, p_min_withdraw: b.min_withdraw, p_capital_to_earned: b.capital_to_earned })],
  ['POST', /^\/admin\/fee-tiers$/, b => rpc('admin_fee_tier_save', { p_min: b.min, p_pct: b.pct, p_fixed: b.fixed })],
  ['POST', /^\/admin\/fee-tiers\/(\d+)\/delete$/, (b, id) => rpc('admin_fee_tier_delete', { p_id: +id })],
  ['POST', /^\/admin\/refcode$/, () => rpc('admin_new_invite_code')],
  ['POST', /^\/admin\/tasks-config$/, b => rpc('admin_tasks_config', { p_start: b.start, p_end: b.end, p_required: b.required, p_valid_days: b.valid_days, p_enabled: b.enabled })],
  ['POST', /^\/admin\/news$/, b => rpc('admin_news_save', { p_kind: b.kind, p_title: b.title, p_body: b.body, p_every_login: b.every_login, p_days: b.days ? +b.days : 0 })],
  ['POST', /^\/admin\/news\/(\d+)\/toggle$/, (b, id) => rpc('admin_news_toggle', { p_id: +id })],
  ['POST', /^\/admin\/staff$/, b => rpc('admin_staff_add', { p_email: b.email, p_name: b.name, p_role: b.role })],
  ['POST', /^\/admin\/staff\/set$/, b => rpc('admin_staff_set', { p_email: b.email, p_role: b.role, p_active: b.active === '1' })]
];

async function api(path, body) {
  const m = body !== undefined ? 'POST' : 'GET';
  for (const [meth, re, fn] of R) {
    if (meth !== m) continue;
    const x = path.match(re);
    if (x) return fn(body || {}, ...x.slice(1));
  }
  throw new Error('Operación no disponible');
}
