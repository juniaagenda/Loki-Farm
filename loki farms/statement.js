// Emails a customer statement. Manager or owner only.
const { json, get, caller, sendMail, money } = require('./_lib');
exports.handler = async (event) => {
  try {
    const me = await caller(event);
    if (!me || !['manager', 'owner'].includes(me.role)) return json(403, { error: 'Managers and the owner only.' });
    const { customer_id } = JSON.parse(event.body || '{}');
    const [c] = await get(`customers?id=eq.${customer_id}&farm_id=eq.${me.farm_id}&select=name,email`);
    if (!c || !c.email) return json(400, { error: 'This customer has no email address.' });
    const [farm] = await get(`farms?id=eq.${me.farm_id}&select=name`);
    const sales = await get(`sales?customer_id=eq.${customer_id}&voided_at=is.null&select=date,total_amount`);
    const pays = await get(`payments?customer_id=eq.${customer_id}&voided_at=is.null&select=date,amount`);
    const lines = [...sales.map((s) => ({ d: s.date, t: 'Sale', a: +s.total_amount })), ...pays.map((p) => ({ d: p.date, t: 'Payment', a: -p.amount }))]
      .sort((x, y) => x.d.localeCompare(y.d));
    let bal = 0;
    const rows = lines.map((l) => { bal += l.a; return `<tr><td>${l.d}</td><td>${l.t}</td><td align="right">${money(Math.abs(l.a))}</td><td align="right">${money(bal)}</td></tr>`; }).join('');
    const html = `<h2>${farm.name}: statement for ${c.name}</h2><table cellpadding="6" width="100%"><tr><th align="left">Date</th><th align="left">Entry</th><th align="right">Amount</th><th align="right">Balance</th></tr>${rows}</table><p><b>Balance owed: ${money(bal)}</b></p>`;
    await sendMail(me.farm_id, [{ email: c.email, name: c.name }], `${farm.name} statement`, html);
    return json(200, { ok: true });
  } catch (e) { return json(500, { error: e.message }); }
};
