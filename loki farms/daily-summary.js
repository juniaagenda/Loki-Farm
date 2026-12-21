// Scheduled daily email (see netlify.toml): today's eggs, deaths, sales, cash, debts.
const { get, sendMail, money } = require('./_lib');
exports.handler = async () => {
  const day = new Date().toISOString().slice(0, 10);
  for (const farm of await get('farms?select=id,name')) {
    const f = `farm_id=eq.${farm.id}`, d = `date=eq.${day}&voided_at=is.null`;
    const sum = (a, k) => a.reduce((t, x) => t + Number(x[k]), 0);
    const [eg, mo, sa, pu, ow, st, [set]] = await Promise.all([
      get(`egg_collections?${f}&${d}&select=good,cracked,rejected`), get(`mortality_records?${f}&${d}&select=deaths,culls`),
      get(`sales?${f}&${d}&select=total_amount`), get(`purchases?${f}&${d}&select=total_amount`),
      get(`customer_balances?${f}&balance_owed=gt.0&select=balance_owed`), get(`flock_stock?${f}&status=eq.active&select=live_birds`),
      get(`settings?${f}&select=report_recipients`)]);
    let to = (set && set.report_recipients || []).map((email) => ({ email }));
    if (!to.length) to = (await get(`profiles?${f}&role=eq.owner&active=eq.true&select=email`)).map((p) => ({ email: p.email }));
    if (!to.length) continue;
    const html = `<h2>${farm.name}: ${day}</h2><ul><li>Eggs: ${sum(eg, 'good')} good, ${sum(eg, 'cracked')} cracked, ${sum(eg, 'rejected')} rejected</li>
      <li>Deaths ${sum(mo, 'deaths')}, culls ${sum(mo, 'culls')}; live birds ${sum(st, 'live_birds')}</li>
      <li>Sales ${money(sum(sa, 'total_amount'))}; purchases ${money(sum(pu, 'total_amount'))}</li>
      <li>Owed by customers ${money(sum(ow, 'balance_owed'))}</li></ul>`;
    try { await sendMail(farm.id, to, `${farm.name} daily summary ${day}`, html); } catch (e) { console.log(e.message); }
  }
  return { statusCode: 200 };
};
