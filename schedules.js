// Local demo only. The app reads schedules from the original agent.
const jobs = [
  ['hermes', 'active', 'API error report', 'Сводка по ошибкам API', '*/15 * * * *', '10:45', '11:00'],
  ['hermes', 'active', 'Database backup', 'Резервная копия базы', '0 0 * * *', '00:00', '00:00'],
  ['codex', 'attention', 'Build the nightly release', 'Ночная сборка', '0 2 * * *', '02:00', '02:00'],
  ['codex', 'paused', 'Review translations', 'Проверка переводов', '0 9 * * 1', '09:00', null],
  ['codex', 'completed', 'Prepare release notes', 'Список изменений', '', '09:30', null],
];
const labels = {
  en: ['All', 'Active', 'Attention', 'Paused', 'Completed', 'Last run', 'Next run', 'Failed', 'Scheduled', 'Succeeded'],
  ru: ['Все', 'Активные', 'Внимание', 'На паузе', 'Готово', 'Последний запуск', 'Далее', 'Ошибка', 'По расписанию', 'Успешно'],
};
const states = ['all', 'active', 'attention', 'paused', 'completed'];

export function schedules(lang, filter, open, icon) {
  const words = labels[lang];
  const tabs = states.map((s,i) => `<button type="button" data-action="cron" data-id="${s}" data-key="cron-${s}" aria-pressed="${s === filter}">${words[i]}</button>`).join('');
  const groups = ['hermes','codex'].map(provider => {
    const rows = jobs.filter(job => job[0] === provider && (filter === 'all' || job[1] === filter));
    if (!rows.length) return '';
    const list = rows.map(([,state,en,ru,rule,last,next]) => {
      const label = state === 'active' ? words[8] : state === 'attention' ? words[7] : words[states.indexOf(state)];
      return `<div class="snd-job" data-state="${state}"><strong>${lang === 'ru' ? ru : en}<span>${label}</span></strong>
        ${next ? `<p>${rule} · UTC · ${words[6]} ${next}</p>` : ''}
        <p>${words[5]} ${last} · ${state === 'attention' ? words[7] : words[9]}</p></div>`;
    }).join('');
    return `<details class="snd-cron" data-source="${provider}" ${open.has(provider) ? 'open' : ''}>
      <summary>${icon('right')}<img class="logo ${provider}" src="assets/agents/${provider}.svg" width="18" height="18" alt="">${provider === 'hermes' ? 'Hermes <span>Studio Mac · SSH</span>' : 'Codex <span>MacBook Pro</span>'}<b>${rows.length}</b></summary>${list}</details>`;
  }).join('');
  return `<div role="group" aria-label="${lang === 'ru' ? 'Статус' : 'Status'}" class="snd-nav-crons">${tabs}</div>${groups}`;
}
