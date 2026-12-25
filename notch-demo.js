import { schedules } from './schedules.js?v=211';
import { mountCompanion } from './assets/companions/companions.js?v=211';

// A local, deliberately fictional preview of IslandView / SessionCard / HistoryView.
// Provider colors match ProviderStyle.swift. This module never contacts an agent.
const COPY = {
  en: {
    crons: 'Schedules', contextCrons: 'Example schedules from Hermes and Codex. Expand a group to see last and next runs.',
    open: 'Open si-notch, 4 sessions', region: 'si-notch panel',
    sessions: 'Sessions', agents: 'Agents', online: '6 online', count: '4 sessions',
    all: 'All', working: 'Working', attention: 'Attention', done: 'Done', history: 'History',
    search: 'Search sessions', searchHistory: 'Search history', settings: 'Settings',
    collapse: 'Collapse panel', usage: 'Usage',
    latest: 'Latest update', result: 'Last result', task: 'Task', activity: 'Activity',
    tokens: 'Task tokens', reply: 'Reply here',
    empty: 'No matching sessions', historyEmpty: 'No matching conversations',
    waiting: 'Waiting for a reply', completed: 'Done', ended: 'Ended', idle: 'Ready',
    local: 'Local agents', remote: 'Studio Mac', remoteHint: 'SSH · 2 agents',
    available: 'Online', manage: 'Connection guide ↗', back: 'Back to history',
    user: 'You', assistant: 'Agent', command: 'Command', records: '2 conversations · 4.2 KB',
    today: 'Today, 10:42', yesterday: 'Yesterday, 16:20', usageTitle: 'Usage overview',
    usageSubtitle: 'Token usage across your tasks.', input: 'Input tokens',
    output: 'Output tokens', total: 'Total tokens', usageNote: 'Available usage details depend on the connected agent.',
    details: 'Show task details', closeDetails: 'Hide task details', greeting: 'Greet your companion',
    now: 'now', minute: '1m ago', minutes: '3m ago', taskComplete: 'Completed', taskPending: 'In progress',
    remoteDescription: 'Remote availability is separate from task status.',
  },
  ru: {
    crons: 'Кроны', contextCrons: 'Пример расписания Hermes и Codex. Раскройте группу, чтобы увидеть время запусков.',
    open: 'Открыть чёлку, 4 сессии', region: 'Панель si-notch',
    sessions: 'Сессии', agents: 'Агенты', online: '6 на связи', count: '4 сессии',
    all: 'Все', working: 'В работе', attention: 'Внимание', done: 'Готово', history: 'История',
    search: 'Поиск сессий', searchHistory: 'Поиск истории', settings: 'Настройки',
    collapse: 'Свернуть панель', usage: 'Использование',
    latest: 'Последнее обновление', result: 'Последний результат', task: 'Задача', activity: 'Активность',
    tokens: 'Токены задачи', reply: 'Ответить',
    empty: 'Подходящих сессий нет', historyEmpty: 'Подходящих диалогов нет',
    waiting: 'Ждёт ответа', completed: 'Готово', ended: 'Завершена', idle: 'Готов',
    local: 'Локальные агенты', remote: 'Studio Mac', remoteHint: 'SSH · 2 агента',
    available: 'На связи', manage: 'Инструкция по подключению ↗', back: 'Назад к истории',
    user: 'Вы', assistant: 'Агент', command: 'Команда', records: '2 диалога · 4,2 КБ',
    today: 'Сегодня, 10:42', yesterday: 'Вчера, 16:20', usageTitle: 'Обзор использования',
    usageSubtitle: 'Расход токенов по задачам.', input: 'Входящие токены',
    output: 'Исходящие токены', total: 'Всего токенов', usageNote: 'Доступная статистика зависит от подключённого агента.',
    details: 'Раскрыть подробности', closeDetails: 'Скрыть подробности', greeting: 'Поздороваться со спутником',
    now: 'сейчас', minute: '1 мин', minutes: '3 мин', taskComplete: 'Готово', taskPending: 'В работе',
    remoteDescription: 'Доступность подключения и состояние задачи показаны отдельно.',
  },
};
Object.assign(COPY.en, {
  contextAll: 'All active tasks, in one place. Open a card for updates, steps, and tool activity.',
  contextWorking: 'These agents are still working. Their status and latest update stay visible at a glance.',
  contextAttention: 'A task needs your reply. The orange status keeps it distinct from background work.',
  contextDone: 'Completed tasks keep their last result here, ready to review.',
  contextHistory: 'History keeps selected conversation text locally. Open a record to read the messages.',
  contextAgents: 'See which agents are available. Expand the SSH connection to inspect its remote profiles.',
  contextUsage: 'Task tokens describe work already done. Account limits show how much allowance remains.',
  contextScopedUsage: 'Recorded usage for the selected task or conversation.', backToTask: 'Back to task', backToConversation: 'Back to conversation',
  contextSettings: 'Adjust the panel’s appearance and behavior.',
  settingsTitle: 'Settings', appearance: 'Appearance', showCompanion: 'Show companion',
  showCompanionHelp: 'Keep a little companion in the compact notch and panel header.',
  notifications: 'Attention', attentionReveal: 'Reveal when a task needs attention',
  attentionHelp: 'Choose whether an incoming question opens the panel for you.',
  tryAttention: 'Try an attention event', attentionEnabled: 'Attention reveal is on. The waiting task opens so you can review its question.',
  attentionDisabled: 'Attention reveal is off. A task is waiting, but your current view stays in place.',
  fullSettings: 'Choose a companion', backToTasks: 'Back to sessions',
  limits: 'Codex account limits', fiveHours: '5-hour window', week: 'Weekly window',
  remaining: 'remaining', resets: 'Resets in', hours: '2h 18m', days: '4d 2h',
  limitsHelp: 'The Mac app refreshes available account limits automatically.',
  refresh: 'Refresh', refreshNote: 'Updated. Refreshing checks the allowance; it does not reset a limit.',
  refreshed: 'Updated',
});
Object.assign(COPY.ru, {
  contextAll: 'Все активные задачи в одном месте. Раскройте карточку: внутри обновления, шаги и активность инструментов.',
  contextWorking: 'Эти агенты ещё работают. Статус и последнее обновление видны одним взглядом.',
  contextAttention: 'Задача ждёт вашего ответа. Оранжевый статус отличает её от фоновой работы.',
  contextDone: 'Откройте завершённую задачу, чтобы прочитать последний ответ.',
  contextHistory: 'История хранит выбранный текст диалогов локально. Откройте запись, чтобы прочитать сообщения.',
  contextAgents: 'Здесь видна доступность агентов. Раскройте SSH-подключение, чтобы увидеть удалённые профили.',
  contextUsage: 'Токены показывают объём выполненной работы. Лимиты аккаунта показывают остаток.',
  contextScopedUsage: 'Расход только выбранной задачи или диалога.', backToTask: 'Назад к задаче', backToConversation: 'Назад к диалогу',
  contextSettings: 'Настройте оформление и поведение панели.',
  settingsTitle: 'Настройки', appearance: 'Оформление', showCompanion: 'Показывать спутника',
  showCompanionHelp: 'Маленький друг в свёрнутой чёлке и заголовке панели.',
  notifications: 'Внимание', attentionReveal: 'Раскрывать, когда задача требует внимания',
  attentionHelp: 'Выберите, должна ли панель открываться при новом вопросе агента.',
  tryAttention: 'Показать вопрос агента', attentionEnabled: 'Автораскрытие включено. Открылась задача, чтобы вы могли прочитать вопрос.',
  attentionDisabled: 'Автораскрытие выключено. Задача ждёт ответа, но текущий раздел остаётся на месте.',
  fullSettings: 'Выбрать компаньона', backToTasks: 'Назад к сессиям',
  limits: 'Лимиты аккаунта Codex', fiveHours: 'Окно 5 часов', week: 'Недельное окно',
  remaining: 'осталось', resets: 'Сброс через', hours: '2 ч 18 мин', days: '4 д 2 ч',
  limitsHelp: 'Приложение на Mac обновляет доступные лимиты аккаунта автоматически.',
  refresh: 'Обновить', refreshNote: 'Обновлено. Обновление проверяет остаток, но не сбрасывает лимит.',
  refreshed: 'Обновлено',
});
const PROVIDERS = {
  codex: { name: 'Codex', color: '#70D8C2', icon: 'code' },
  claude: { name: 'Claude Code', color: '#F29B78', icon: 'spark' },
  hermes: { name: 'Hermes', color: '#BB9AF7', icon: 'plane' },
  'pi-roam': { name: 'Pi Roam', color: '#74D4BD' },
  pi: { name: 'Pi', color: '#E8B95B', icon: 'pi' },
  opencode: { name: 'OpenCode', color: '#75C7F2', icon: 'terminal' },
};
const TASKS = [
  { id: 'settings', provider: 'pi-roam', status: 'working', project: 'si-notch', age: 'now', tool: 'edit', tokens: '18.4K',
    en: { title: 'Add search to Settings', summary: 'The search field is in place. Checking keyboard shortcuts.', prompt: 'Add a search field to the sidebar and test keyboard navigation.', message: 'The sidebar is in place. Checking search, keyboard focus, and compact window sizes.', checklist: ['Organize the sidebar', 'Check keyboard navigation', 'Review smaller windows'], events: ['Checked the settings layout', 'Updated the search results', 'Started the interface review'] },
    ru: { title: 'Добавить поиск в настройки', summary: 'Добавил поле поиска. Проверяю горячие клавиши.', prompt: 'Добавь поиск в боковую панель и проверь навигацию с клавиатуры.', message: 'Добавил поиск в боковую панель. Проверяю горячие клавиши и вид окна на небольшом экране.', checklist: ['Упорядочить боковую панель', 'Проверить горячие клавиши', 'Проверить узкие окна'], events: ['Проверена компоновка настроек', 'Обновлён поиск настроек', 'Начата проверка интерфейса'] } },
  { id: 'release', provider: 'codex', status: 'waiting', project: 'si-notch', age: 'minute', tool: '', tokens: '6.2K',
    en: { title: 'Prepare the release', summary: 'Which appearance should the screenshots use?', prompt: 'Prepare a concise preview of the new release.', message: 'The feature list is ready. Which appearance should the screenshots use: light, dark, or both?', checklist: ['Summarize the visible changes', 'Choose the screenshot appearance'], events: ['Waiting for your reply', 'Prepared the feature list'] },
    ru: { title: 'Подготовить релиз', summary: 'Какое оформление выбрать для скриншотов?', prompt: 'Подготовь короткое превью нового релиза.', message: 'Список изменений готов. Какое оформление использовать на скриншотах: светлое, тёмное или оба?', checklist: ['Собрать заметные изменения', 'Выбрать оформление скриншотов'], events: ['Ожидание вашего ответа', 'Подготовлен список изменений'] } },
  { id: 'shortcuts', provider: 'claude', status: 'completed', project: 'si-notch', age: 'minutes', tool: '', tokens: '9.8K',
    en: { title: 'Review keyboard shortcuts', summary: 'The keyboard flow is ready.', prompt: 'Review how the panel opens and closes from the keyboard.', message: 'Checked opening the panel, moving between tasks, and closing with Escape. The flow is consistent.', checklist: ['Review panel shortcuts', 'Check Escape and focus'], events: ['Review completed', 'Checked keyboard focus'] },
    ru: { title: 'Проверить горячие клавиши', summary: 'Навигация с клавиатуры готова.', prompt: 'Проверь открытие и закрытие панели с клавиатуры.', message: 'Проверены открытие панели, переходы между задачами и закрытие через Escape. Навигация последовательна.', checklist: ['Проверить сочетания клавиш', 'Проверить Escape и фокус'], events: ['Проверка завершена', 'Проверен фокус клавиатуры'] } },
  { id: 'website', provider: 'pi', status: 'working', project: 'website', age: 'now', tool: 'layout', tokens: '4.6K',
    en: { title: 'Check the website layout', summary: 'Checking the page on a smaller screen.', prompt: 'Review the page at desktop and mobile widths.', message: 'The companion section fits both sizes. Checking text wrapping and the download links next.', checklist: ['Review desktop layout', 'Review mobile layout', 'Check the download links'], events: ['Checked the companion section', 'Reviewed mobile spacing'] },
    ru: { title: 'Проверить компоновку сайта', summary: 'Проверяет страницу на небольшом экране.', prompt: 'Проверь страницу на компьютере и телефоне.', message: 'Раздел питомцев помещается на обоих экранах. Теперь проверяю переносы текста и ссылки для скачивания.', checklist: ['Проверить большой экран', 'Проверить телефон', 'Проверить ссылки скачивания'], events: ['Проверен раздел питомцев', 'Проверены мобильные отступы'] } },
];
const HISTORY = [
  { id: 'docs', provider: 'codex', status: 'completed', tokens: '7.1K', date: 'today',
    en: { title: 'Clarify the getting-started guide', messages: [['user', 'Make the first-run instructions shorter and easier to follow.'], ['command', 'Read the installation and connection guide.'], ['assistant', 'The guide now explains the three steps: install the app, open Connection settings, and connect an agent.']] },
    ru: { title: 'Упростить инструкцию запуска', messages: [['user', 'Сократи инструкцию первого запуска и сделай её понятнее.'], ['command', 'Прочитана инструкция установки и подключения.'], ['assistant', 'В инструкции теперь три шага: установить приложение, открыть настройки подключения и подключить агента.']] } },
  { id: 'notes', provider: 'claude', status: 'ended', tokens: '3.3K', date: 'yesterday',
    en: { title: 'Explore a quieter workspace', messages: [['user', 'Explore a quieter way to keep track of background tasks.'], ['assistant', 'Show progress at a glance, reserve expansion for context, and keep the user in control of notifications.']] },
    ru: { title: 'Обсудить спокойное рабочее место', messages: [['user', 'Подумай, как спокойнее следить за фоновыми задачами.'], ['assistant', 'Показывать прогресс одним взглядом, раскрывать детали по запросу и оставлять управление уведомлениями пользователю.']] } },
];
const PATHS = {
  up: 'm6 14 6-6 6 6', down: 'm6 10 6 6 6-6', right: 'm9 6 6 6-6 6', left: 'm15 6-6 6 6 6',
  list: 'M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01',
  chart: 'M5 20V10h3v10m3 0V4h3v16m3 0v-7h3v7',
  search: 'm20 20-5-5M17 10a7 7 0 1 1-14 0 7 7 0 0 1 14 0',
  gear: 'm9 3-.6 2.1-2 .9-2-.5-1.5 2.6 1.4 1.6-.2 2.3L3 13.5l1.5 2.6 2.1-.4 1.8 1.4.6 2.1h3l.6-2.1 2-1 2 .5 1.5-2.6-1.4-1.6.2-2.3L19 8.5l-1.5-2.6-2.1.4-1.8-1.2L13 3H9Zm5 8a3 3 0 1 1-6 0 3 3 0 0 1 6 0',
  terminal: 'M3 5h18v14H3V5Zm4 4 3 3-3 3m6 0h4',
  code: 'm7 6-5 6 5 6m10-12 5 6-5 6m-3-14-4 16',
  spark: 'm12 2 2.5 7.5L22 12l-7.5 2.5L12 22l-2.5-7.5L2 12l7.5-2.5L12 2Z',
  plane: 'm2 11 20-9-7 20-4-8-9-3Zm9 3L22 2',
  pi: 'M5 9h14M8 9v10m8-10v10M12 3v2M3 12h2m14 0h2M12 19v2',
  check: 'm5 12 4 4L19 6', clock: 'M12 7v5l3 2M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0',
  folder: 'M3 7V5h7l2 3h9v12H3V7Z', question: 'M9 8a3 3 0 1 1 4 3c-1 .4-1 1-1 2m0 4h.01M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0',
  stop: 'M6 6h12v12H6V6Z', network: 'M8 3h8v6H8V3ZM3 16h6v5H3v-5Zm12 0h6v5h-6v-5ZM12 9v4m-6 3v-3h12v3',
};
const icon = name => `<svg aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path d="${PATHS[name] || PATHS.terminal}"/></svg>`;
const escapeHTML = value => String(value).replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[char]));
let instanceCount = 0;

export function mountNotchDemo(container, options = {}) {
  if (!(container instanceof HTMLElement)) throw new TypeError('A notch preview container is required.');
  const prefix = `snd-${++instanceCount}`;
  let language = options.language === 'ru' ? 'ru' : 'en';
  let expanded = false, tab = 'sessions', filter = 'all', selected = null, historySelected = null;
  let answering = false, answered = false, draft = '';
  let remoteExpanded = false, usageShown = false, settingsShown = false, destroyed = false;
  let quotaExpanded = true, quotaRefreshed = false, noticeKey = '';
  let usageSelection = null, usageReturn = null;
  let cronFilter = 'all';
  const openGroups = new Set(['hermes']);
  const preferences = { companion: true, attention: true };
  let enterTimer, leaveTimer, inside = false, keyboardFocus = false, touchPinned = false, pointerType = 'mouse';
  const searches = { sessions: '', history: '' };
  const t = key => COPY[language][key] || key;
  container.classList.add('snd-mount');
  container.innerHTML = `<div class="snd-shell"><button type="button" class="snd-trigger" aria-expanded="false" aria-controls="${prefix}-panel"><canvas class="snd-compact-pet" width="40" height="40" aria-hidden="true"></canvas><span class="snd-camera" aria-hidden="true"></span><span class="snd-count" aria-hidden="true"><b>2</b><b>1</b><b>1</b></span></button><section id="${prefix}-panel" class="snd-panel" hidden inert><header class="snd-header"><button type="button" class="snd-header-pet"><canvas width="40" height="40" aria-hidden="true"></canvas></button><span class="snd-header-label"></span><div class="snd-tools"><button type="button" data-command="usage" aria-pressed="false">${icon('chart')}</button><button type="button" data-command="settings">${icon('gear')}</button><button type="button" data-command="collapse">${icon('up')}</button></div></header><div class="snd-navigation" role="tablist"><button type="button" role="tab" data-tab="sessions" id="${prefix}-sessions" aria-controls="${prefix}-content">${icon('list')}<span></span></button><button type="button" role="tab" data-tab="crons" id="${prefix}-crons" aria-controls="${prefix}-content">${icon('clock')}<span></span></button><button type="button" role="tab" data-tab="agents" id="${prefix}-agents" aria-controls="${prefix}-content">${icon('terminal')}<span></span><small></small></button></div><div class="snd-search">${icon('search')}<input type="search" autocomplete="off" spellcheck="false"></div><div class="snd-filters" role="group">${['all', 'working', 'attention', 'done', 'history'].map(key => `<button type="button" data-filter="${key}" aria-pressed="false"></button>`).join('')}</div><div class="snd-body" id="${prefix}-content" role="tabpanel" tabindex="0"></div><footer class="snd-footer"><span class="snd-footer-extra"></span></footer><span class="snd-announcement" role="status" aria-live="polite"></span></section></div>`;
  const shell = container.querySelector('.snd-shell');
  const trigger = container.querySelector('.snd-trigger');
  const panel = container.querySelector('.snd-panel');
  const body = container.querySelector('.snd-body');
  const input = container.querySelector('input');
  // Keep the same filters on small screens without hiding choices off the edge.
  const filterMenu = document.createElement('select');
  filterMenu.className = 'snd-filter-menu';
  container.querySelector('.snd-filters').after(filterMenu);
  function updateMenu(buttons, key, selected) {
    const options = Array.from(buttons, button => new Option(button.textContent, button.dataset[key]));
    filterMenu.replaceChildren(...options);
    filterMenu.value = selected;
    filterMenu.setAttribute('aria-label', language === 'ru' ? 'Фильтр по статусу' : 'Filter by status');
  }
  filterMenu.addEventListener('change', () => {
    const key = tab === 'crons' ? 'data-id' : 'data-filter';
    panel.querySelector('button[' + key + '="' + filterMenu.value + '"]')?.click();
  });
  const headerPet = container.querySelector('.snd-header-pet');
  const context = document.createElement('p'); context.className = 'snd-context';
  container.querySelector('.snd-navigation').after(context);
  const compactStatus = document.createElement('span'); compactStatus.className = 'snd-compact-status';
  compactStatus.setAttribute('aria-hidden', 'true'); compactStatus.innerHTML = icon('question'); compactStatus.hidden = true;
  trigger.querySelector('canvas').after(compactStatus);
  const companions = [mountCompanion(trigger.querySelector('canvas'), { style: 'cat', status: 'waiting' }),
    mountCompanion(headerPet.querySelector('canvas'), { button: headerPet, style: 'cat', status: 'waiting' })];

  function compactCounts() {
    const counts = trigger.querySelector('.snd-count');
    counts.innerHTML = answered ? '<b>3</b><b>1</b>' : '<b>2</b><b>1</b><b>1</b>';
    companions.forEach(pet => pet.setStatus(answered ? 'working' : 'waiting'));
  }

  // Reveal once per approach, without scrolling the document or moving focus.
  let armed = true, openedByScroll = false, frame = 0;
  const reduce = matchMedia('(prefers-reduced-motion: reduce)');
  const scene = container.closest('.desktop-scene');
  function reconcile() {
    frame = 0;
    const top = scene.getBoundingClientRect().top;
    const threshold = Math.min(innerHeight * 0.32, 260);
    if (scrollY < 8 || top > threshold + 52 || top < -scene.clientHeight) {
      armed = true;
      if (openedByScroll && !inside && !container.contains(document.activeElement)) setExpanded(false);
    } else if (armed && top > -10 && top <= threshold && scrollY > 45 && !reduce.matches && matchMedia('(hover:hover)').matches) {
      armed = false;
      if (!expanded) {
        setExpanded(true);
        openedByScroll = true;
      }
    }
  }
  function trackScroll() {
    if (!frame) frame = requestAnimationFrame(reconcile);
  }
  window.addEventListener('scroll', trackScroll, {passive:true});

  function setExpanded(value, focus = false) {
    if (destroyed) return;
    clearTimeout(enterTimer); clearTimeout(leaveTimer);
    expanded = value;
    syncScenario();
    openedByScroll = false;
    armed = false;

    shell.classList.toggle('snd-is-open', value);
    trigger.setAttribute('aria-expanded', String(value));
    trigger.hidden = value;
    panel.hidden = !value;
    panel.inert = !value;
    if (value && focus) {
      options.onOpen?.();
      const target = answering ? body.querySelector('button') : container.querySelector('[data-tab="' + tab + '"]');
      target?.focus({preventScroll:true});
    }
    if (!value) {
      draft = '';
      if (answering) { answering = false; render(); }
      touchPinned = false;
      if (focus || panel.contains(document.activeElement)) trigger.focus({ preventScroll: true });
    }
  }
  function announce(message) { container.querySelector('.snd-announcement').textContent = message; }
  function provider(providerID) {
    const value = PROVIDERS[providerID];
    return `<span class="snd-provider" style="--snd-provider:${value.color}"><img class="logo ${providerID}" src="assets/agents/${providerID}.svg" width="16" height="16" alt="">${value.name}</span>`;
  }
  function statusIcon(status) { return icon(status === 'completed' ? 'check' : status === 'waiting' ? 'question' : status === 'ended' ? 'stop' : 'terminal'); }
  function taskCard(task) {
    const data = task[language], active = selected === task.id, style = PROVIDERS[task.provider];
    const detailID = `${prefix}-detail-${task.id}`;
    const roam = task.provider === 'pi-roam';
    const activity = roam ? (language === 'ru' ? 'Редактирует файл' : 'Editing a file') : t(task.status);
    const prompt = roam && active ? `<p class="snd-summary">${escapeHTML(data.prompt)}</p>` : '';
    const completeCount = task.status === 'completed' ? data.checklist.length : 1;
    return `<article class="snd-card ${active ? 'snd-card-selected' : ''}" style="--snd-provider:${style.color}"><button type="button" class="snd-card-toggle" data-action="task" data-id="${task.id}" data-key="task-${task.id}" aria-expanded="${active}" aria-controls="${detailID}"><span class="agent-badge" aria-hidden="true"><img class="logo ${task.provider}" src="assets/agents/${task.provider}.svg" width="22" height="22" alt=""><span class="snd-status-dot snd-${task.status}"></span></span><span class="snd-card-heading"><strong>${escapeHTML(data.title)}</strong><span class="snd-card-meta"><span class="snd-provider">${style.name}</span><span class="snd-project">· ${icon('folder')}${task.project}</span><time>${t(task.age)}</time></span></span><span class="snd-chevron">${icon(active ? 'up' : 'down')}</span></button><div class="snd-task-status"><span class="snd-${task.status}">${statusIcon(task.status)}${activity}</span>${task.tool ? `<span class="snd-tool">· ${escapeHTML(task.tool)}</span>` : ''}${task.status === 'waiting' ? `<button type="button" class="snd-reply" data-action="reply" data-key="reply-${task.id}">${t('reply')} ↗</button>` : ''}${roam || task.status === 'waiting' ? '' : `<span class="snd-check-count">${completeCount}/${data.checklist.length}</span>`}</div>${prompt}${active ? '' : `<p class="snd-summary">${escapeHTML(data.summary)}</p>`}<div id="${detailID}" ${active ? '' : 'hidden'} class="snd-task-detail"><button type="button" class="snd-token-row" data-action="usage" data-usage-source="task" data-id="${task.id}" data-key="usage-${task.id}">${icon('chart')}<span>${t('tokens')}</span><strong>${task.tokens}</strong>${icon('right')}</button><div class="snd-detail-text"><h4>${t(task.status === 'completed' ? 'result' : 'latest')}</h4><p>${escapeHTML(data.message)}</p></div>${roam ? '' : `<details class="snd-prompt"><summary>${t('task')}</summary><p>${escapeHTML(data.prompt)}</p></details><ul class="snd-checklist">${data.checklist.map((item, index) => `<li class="${index < completeCount ? 'snd-complete' : ''}"><span aria-label="${t(index < completeCount ? 'taskComplete' : 'taskPending')}">${index < completeCount ? '✓' : '○'}</span>${escapeHTML(item)}</li>`).join('')}</ul>`}<div class="snd-activity"><h4>${t('activity')}</h4>${data.events.map((event, index) => `<p><time>10:${String(42 - index).padStart(2, '0')}</time><span>${escapeHTML(event)}</span></p>`).join('')}</div><p class="snd-path">${icon('folder')}~/Projects/${task.project}</p></div></article>`;
  }
  function agentRow(id, status) {
    return `<div class="snd-agent-row">${provider(id)}<span class="snd-agent-presence"><i aria-hidden="true"></i>${t('available')}</span><span class="snd-agent-activity snd-${status}">· ${t(status)}</span></div>`;
  }
  function agentsContent() {
    return `<div class="snd-agents-list"><p class="snd-group-label">${t('local')}</p>${agentRow('pi-roam', 'working')}${agentRow('codex', answered ? 'working' : 'waiting')}${agentRow('claude', 'idle')}${agentRow('pi', 'working')}<button type="button" class="snd-remote-toggle" data-action="remote" data-key="remote" aria-expanded="${remoteExpanded}" aria-controls="${prefix}-remote">${icon(remoteExpanded ? 'down' : 'right')}${icon('network')}<strong>${t('remote')}</strong><span>${t('remoteHint')}</span><i aria-hidden="true"></i></button><div class="snd-remote-children" id="${prefix}-remote" ${remoteExpanded ? '' : 'hidden'}>${agentRow('hermes', 'idle')}${agentRow('opencode', 'idle')}</div><p class="snd-agent-note">${t('remoteDescription')}</p><a class="snd-manage" href="https://github.com/eugeneb1ack/si-notch/blob/main/docs/${language === 'ru' ? 'ru/' : ''}remote-connections.md">${t('manage')}</a></div>`;
  }
  function historyContent() {
    const entry = HISTORY.find(item => item.id === historySelected);
    if (entry) {
      const data = entry[language];
      return `<div class="snd-history-detail"><button type="button" class="snd-history-back" data-action="back" data-key="history-back">${icon('left')}${t('back')}</button><h3>${escapeHTML(data.title)}</h3><div class="snd-history-meta"><span class="snd-${entry.status}">${statusIcon(entry.status)}${t(entry.status)}</span>${provider(entry.provider)}<time>${t(entry.date)}</time></div><button type="button" class="snd-token-row" data-action="usage" data-usage-source="history" data-id="${entry.id}" data-key="history-usage">${icon('chart')}<span>${t('tokens')}</span><strong>${entry.tokens}</strong>${icon('right')}</button>${data.messages.map(([role, message]) => `<section class="snd-message"><h4>${role === 'command' ? icon('terminal') : ''}${t(role)}</h4><p>${escapeHTML(message)}</p></section>`).join('')}</div>`;
    }
    const query = searches.history.toLocaleLowerCase();
    const entries = HISTORY.filter(item => (item[language].title + PROVIDERS[item.provider].name + item[language].messages.flat().join(' ')).toLocaleLowerCase().includes(query));
    return `<div class="snd-history-list">${entries.length ? entries.map(item => `<button type="button" class="snd-history-row" data-action="history" data-id="${item.id}" data-key="history-${item.id}"><span class="snd-history-symbol snd-${item.status}">${statusIcon(item.status)}</span><span class="snd-history-row-content"><strong>${escapeHTML(item[language].title)}</strong><span><span class="snd-${item.status}">${t(item.status)}</span> · ${PROVIDERS[item.provider].name}<time>${t(item.date)}</time></span></span><span class="snd-history-tokens">${item.tokens}</span>${icon('right')}</button>`).join('') : `<p class="snd-empty">${t('historyEmpty')}</p>`}</div>`;
  }
  function usageContent() {
    if (usageSelection) {
      const items = usageSelection.source === 'history' ? HISTORY : TASKS;
      const item = items.find(entry => entry.id === usageSelection.id);
      if (item) return `<div class="snd-usage"><button type="button" class="snd-history-back" data-action="usage-back" data-key="usage-back">${icon('left')}${t(usageSelection.source === 'history' ? 'backToConversation' : 'backToTask')}</button><h3>${escapeHTML(item[language].title)}</h3><div class="snd-usage-total"><span>${t('total')}</span><strong>${item.tokens}</strong></div><div class="snd-usage-provider">${provider(item.provider)}<span class="snd-${item.status}">${t(item.status)}</span></div><p class="snd-usage-note">${t('usageNote')}</p></div>`;
    }
    const windows = [['fiveHours', quotaRefreshed ? 63 : 68, 'hours'], ['week', quotaRefreshed ? 81 : 82, 'days']];
    return `<div class="snd-usage"><button type="button" class="snd-history-back" data-action="tasks" data-key="usage-back">${icon('left')}${t('backToTasks')}</button><h3>${t('usageTitle')}</h3><p>${t('usageSubtitle')}</p><section class="snd-quota"><button type="button" class="snd-quota-toggle" data-action="quota" data-key="quota" aria-expanded="${quotaExpanded}" aria-controls="${prefix}-quota">${icon('chart')}<strong>${t('limits')}</strong>${icon(quotaExpanded ? 'up' : 'down')}</button><div id="${prefix}-quota" ${quotaExpanded ? '' : 'hidden'}><p class="snd-quota-help">${t('limitsHelp')}</p>${windows.map(([label, value, reset]) => `<div class="snd-quota-window"><div><span>${t(label)}</span><strong>${value}% ${t('remaining')}</strong></div><progress max="100" value="${value}" aria-label="${t(label)}: ${value}% ${t('remaining')}"></progress><p>${t('resets')}: ${t(reset)}</p></div>`).join('')}<div class="snd-quota-actions"><button type="button" data-action="refresh" data-key="refresh">${t('refresh')}</button><span>${quotaRefreshed ? t('refreshed') : ''}</span></div></div></section><div class="snd-usage-total"><span>${t('total')}</span><strong>39.0K</strong></div><dl><div><dt>${t('input')}</dt><dd>31.2K</dd></div><div><dt>${t('output')}</dt><dd>7.8K</dd></div></dl>${TASKS.map(task => `<div class="snd-usage-provider">${provider(task.provider)}<span>${task.tokens}</span></div>`).join('')}<p class="snd-usage-note">${t('usageNote')}</p></div>`;
  }
  function settingsContent() {
    return `<div class="snd-settings"><button type="button" class="snd-history-back" data-action="tasks" data-key="settings-back">${icon('left')}${t('backToTasks')}</button><h3>${t('settingsTitle')}</h3><h4>${t('appearance')}</h4><div class="snd-setting-row"><span><strong>${t('showCompanion')}</strong><small>${t('showCompanionHelp')}</small></span><button type="button" class="snd-switch" role="switch" aria-checked="${preferences.companion}" aria-label="${t('showCompanion')}" data-action="companion" data-key="setting-companion"><span></span></button></div><h4>${t('notifications')}</h4><div class="snd-setting-row"><span><strong>${t('attentionReveal')}</strong><small>${t('attentionHelp')}</small></span><button type="button" class="snd-switch" role="switch" aria-checked="${preferences.attention}" aria-label="${t('attentionReveal')}" data-action="attention" data-key="setting-attention"><span></span></button></div><button type="button" class="snd-setting-action" data-action="simulate" data-key="simulate">${t('tryAttention')} ${icon('question')}</button><button type="button" class="snd-setting-action" data-action="usage" data-key="settings-usage">${t('usage')} ${icon('chart')}</button><button type="button" class="snd-full-settings" data-action="full-settings" data-key="full-settings">${t('fullSettings')} ↗</button></div>`;
  }
  function replyContent() {
    const ru = language === 'ru';
    if (answered) {
      return `<div class="snd-answer snd-answered" role="status">
        ${icon('check')}<h3>${ru ? 'Codex продолжает работу' : 'Codex is back at work'}</h3>
        <p>${ru ? 'В чёлке теперь три задачи в работе.' : 'Three tasks are now running in the notch.'}</p>
        <button type="button" data-action="again">${ru ? 'Попробовать ещё раз' : 'Try again'}</button>
      </div>`;
    }
    const suggestions = ru ? ['Светлая', 'Тёмная', 'Обе'] : ['Light', 'Dark', 'Both'];
    const question = ru ? 'Какую тему выбрать для скриншотов?' : 'Which theme should I use for the screenshots?';
    return `<div class="snd-answer">
      <div class="snd-answer-source">${provider('codex')} · ${ru ? 'Подготовить релиз' : 'Prepare the release'}</div>
      <label for="${prefix}-answer">${question}</label>
      <div class="snd-options">${suggestions.map(text => `<button type="button" data-action="suggest">${text}</button>`).join('')}</div>
      <textarea id="${prefix}-answer" rows="2" maxlength="1000" autocomplete="off" placeholder="${ru ? 'Свой ответ…' : 'Your own reply…'}"></textarea>
      <div class="snd-send"><span>${ru ? 'Демо. Текст остаётся в браузере.' : 'Demo only. Your text stays in this tab.'}</span>
        <button type="button" data-action="send" disabled>${ru ? 'Ответить' : 'Reply'}<kbd>⌘↵</kbd></button></div>
    </div>`;
  }

  function startReply() {
    options.onReply?.(null);
    answering = true;
    tab = 'sessions'; filter = 'all'; selected = null; noticeKey = '';
    settingsShown = usageShown = false;
    render();
    body.scrollTop = 0;
  }

  function sendReply() {
    const field = body.querySelector('textarea');
    if (!field?.value.trim()) return;
    options.onReply?.(field.value.trim().toLowerCase());
    draft = '';
    answered = true;
    render();
    body.querySelector('[data-action="again"]').focus({preventScroll:true});
  }

  function editReply(field) {
    draft = field.value;
    body.querySelector('[data-action="send"]').disabled = !draft.trim();
  }

  function sessionTasks() {
    if (!answered) return TASKS;
    return TASKS.map(task => {
      if (task.id !== 'release') return task;
      const progress = language === 'ru' ? 'Готовит снимки для релиза.' : 'Preparing the release screenshots.';
      const data = task[language];
      return {...task, status: 'working', age: 'now', [language]: {...data, summary: progress, message: progress,
        events: [progress, data.events[1]]}};
    });
  }

  function renderBody() {
    const scroll = body.scrollTop;
    const focusedKey = body.contains(document.activeElement) ? document.activeElement.dataset.key : null;
    if (answering) {
      body.innerHTML = replyContent();
      if (!answered) {
        body.querySelector('textarea').value = draft;
        body.querySelector('[data-action="send"]').disabled = !draft.trim();
      }
    }
    else if (settingsShown) body.innerHTML = settingsContent();
    else if (usageShown) body.innerHTML = usageContent();
    else if (tab === 'crons') {
      body.innerHTML = schedules(language, cronFilter, openGroups, icon);
      updateMenu(body.querySelectorAll('[data-action=cron]'), 'id', cronFilter);
      body.querySelectorAll('details').forEach(group => {
        group.ontoggle = () => {
          if (!body.contains(group)) return;
          if (group.open) openGroups.add(group.dataset.source);
          else openGroups.delete(group.dataset.source);
        };
      });
    }
    else if (tab === 'agents') body.innerHTML = agentsContent();
    else if (filter === 'history') body.innerHTML = historyContent();
    else {
      const query = searches.sessions.toLocaleLowerCase();
      const matches = sessionTasks().filter(task => (filter === 'all' || (filter === 'working' && task.status === 'working') || (filter === 'attention' && task.status === 'waiting') || (filter === 'done' && task.status === 'completed')) && (task[language].title + task[language].summary + task.project + PROVIDERS[task.provider].name).toLocaleLowerCase().includes(query));
      body.innerHTML = matches.length ? matches.map(taskCard).join('') : `<p class="snd-empty">${t('empty')}</p>`;
    }
    body.scrollTop = scroll;
    if (!answering && focusedKey) (body.querySelector(`[data-key="${focusedKey}"]`) || body.querySelector('button') || body).focus({ preventScroll: true });
  }
  function syncScenario() {
    options.onView?.(!expanded || settingsShown || usageShown ? null : answering ? 'reply' : tab === 'sessions' && filter !== 'all' ? filter : tab);
  }
  function render() {
    if (destroyed) return;
    syncScenario();
    compactCounts();
    panel.classList.toggle('snd-composing', answering);
    trigger.setAttribute('aria-label', t('open'));
    panel.setAttribute('aria-label', t('region'));
    headerPet.setAttribute('aria-label', t('greeting'));
    container.querySelector('.snd-header-label').textContent = answering ? 'Codex' : settingsShown ? t('settings') : usageShown ? t('usage') : tab === 'sessions' ? t('count') : t(tab);
    const contextKey = settingsShown ? 'contextSettings' : usageShown ? (usageSelection ? 'contextScopedUsage' : 'contextUsage') : tab === 'crons' ? 'contextCrons' : tab === 'agents' ? 'contextAgents' : `context${filter[0].toUpperCase()}${filter.slice(1)}`;
    context.textContent = t(noticeKey || contextKey);
    context.hidden = !noticeKey && !settingsShown && !usageShown;
    trigger.querySelector('canvas').hidden = !preferences.companion; compactStatus.hidden = preferences.companion;
    headerPet.hidden = !preferences.companion;
    container.querySelectorAll('[data-command]').forEach(button => {
      const label = t(button.dataset.command); button.setAttribute('aria-label', label); button.title = label;
    });
    container.querySelector('[data-command="usage"]').setAttribute('aria-pressed', String(usageShown));
    container.querySelector('[data-command="settings"]').setAttribute('aria-pressed', String(settingsShown));
    container.querySelector('.snd-navigation').setAttribute('aria-label', t('region'));
    container.querySelectorAll('[data-tab]').forEach(button => {
      button.querySelector('span').textContent = t(button.dataset.tab);
      const active = button.dataset.tab === tab;
      button.setAttribute('aria-selected', String(active)); button.tabIndex = active ? 0 : -1;
      if (button.querySelector('small')) button.querySelector('small').textContent = t('online');
    });
    if (settingsShown || usageShown) {
      body.removeAttribute('aria-labelledby'); body.setAttribute('aria-label', t(settingsShown ? 'settings' : 'usage'));
    } else {
      body.removeAttribute('aria-label'); body.setAttribute('aria-labelledby', `${prefix}-${tab}`);
    }
    const history = filter === 'history';
    container.querySelector('.snd-search').hidden = tab !== 'sessions' || usageShown || settingsShown || (history && historySelected !== null);
    input.placeholder = t(history ? 'searchHistory' : 'search'); input.setAttribute('aria-label', input.placeholder);
    input.value = searches[history ? 'history' : 'sessions'];
    container.querySelector('.snd-filters').hidden = tab !== 'sessions' || usageShown || settingsShown;
    container.querySelector('.snd-filters').setAttribute('aria-label', t('sessions'));
    container.querySelectorAll('[data-filter]').forEach(button => {
      const key = button.dataset.filter;
      button.textContent = t(key);
      const status = {working:'working',attention:'waiting',done:'completed'}[key];
      if (status) {
        const badge = document.createElement('b');
        badge.className = 'snd-' + status;
        badge.textContent = ' ' + sessionTasks().filter(item => item.status === status).length;
        button.append(badge);
      }
      button.setAttribute('aria-pressed', String(filter === key));
    });
    filterMenu.hidden = usageShown || settingsShown || answering || tab === 'agents';
    if (tab === 'sessions') updateMenu(panel.querySelectorAll('[data-filter]'), 'filter', filter);
    const showRecords = tab === 'sessions' && history && !usageShown && !settingsShown;
    container.querySelector('.snd-footer').hidden = !showRecords;
    container.querySelector('.snd-footer-extra').textContent = showRecords ? t('records') : '';
    renderBody();
  }
  function openSettings() {
    setExpanded(false);
    options.onSettings?.();
  }
  function click(event) {
    const button = event.target.closest('button');
    if (!button || !container.contains(button)) return;
    if (button === trigger) { keyboardFocus = event.detail === 0; touchPinned = pointerType === 'touch' || pointerType === 'pen'; setExpanded(true, true); return; }
    if (button.dataset.tab) { answering = false; tab = button.dataset.tab; usageShown = false; settingsShown = false; noticeKey = ''; render(); body.scrollTop = 0; return; }
    if (button.dataset.filter) { filter = button.dataset.filter; historySelected = null; noticeKey = ''; render(); body.scrollTop = 0; return; }
    const action = button.dataset.command || button.dataset.action;
    if (action === 'settings' || action === 'usage') answering = false;
    if (action === 'suggest') {
      const field = body.querySelector('textarea');
      field.value = button.textContent;
      editReply(field);
      field.focus({preventScroll: true});
      field.setSelectionRange(field.value.length, field.value.length);
      return;
    }
    if (action === 'send') { sendReply(); return; }
    if (action === 'again') {
      answered = false;
      startReply();
      body.querySelector('[data-action="suggest"]').focus({preventScroll: true});
      return;
    }
    if (action === 'cron') {
      cronFilter = button.dataset.id;
      renderBody();
      body.scrollTop = 0;
      const active = body.querySelector('[aria-pressed="true"]');
      if (active.offsetWidth) active.focus({preventScroll:true});
    }
    else if (action === 'collapse') setExpanded(false, true);
    else if (action === 'settings') { settingsShown = !settingsShown; usageShown = false; noticeKey = ''; render(); body.scrollTop = 0; }
    else if (action === 'full-settings') openSettings();
    else if (action === 'usage') {
      const source = button.dataset.usageSource;
      if (source === 'task' || source === 'history') {
        usageSelection = { source, id: button.dataset.id };
        usageReturn = { tab, filter, selected, historySelected, scroll: body.scrollTop, key: button.dataset.key };
        usageShown = true;
      } else {
        const showingOverview = usageShown && !usageSelection;
        usageSelection = null; usageReturn = null; usageShown = !showingOverview;
      }
      settingsShown = false; noticeKey = ''; render(); body.scrollTop = 0;
    }
    else if (action === 'usage-back') {
      const previous = usageReturn;
      usageShown = false; usageSelection = null; usageReturn = null; settingsShown = false; noticeKey = '';
      if (previous) { tab = previous.tab; filter = previous.filter; selected = previous.selected; historySelected = previous.historySelected; }
      render(); body.scrollTop = previous?.scroll || 0;
      if (previous?.key) body.querySelector(`[data-key="${previous.key}"]`)?.focus({ preventScroll: true });
    }
    else if (action === 'tasks') { tab = 'sessions'; usageShown = false; settingsShown = false; noticeKey = ''; render(); body.scrollTop = 0; container.querySelector('[data-tab="sessions"]').focus({ preventScroll: true }); }
    else if (action === 'quota') { quotaExpanded = !quotaExpanded; renderBody(); }
    else if (action === 'refresh') { quotaRefreshed = true; noticeKey = 'refreshNote'; render(); announce(t(noticeKey)); }
    else if (action === 'companion') { preferences.companion = !preferences.companion; noticeKey = ''; render(); }
    else if (action === 'attention') { preferences.attention = !preferences.attention; noticeKey = ''; render(); }
    else if (action === 'simulate') {
      answered = false;
      noticeKey = preferences.attention ? 'attentionEnabled' : 'attentionDisabled';
      if (preferences.attention) { startReply(); return; }
      render(); body.scrollTop = 0; announce(t(noticeKey));
    }
    else if (action === 'task') { selected = selected === button.dataset.id ? null : button.dataset.id; renderBody(); }
    else if (action === 'remote') { remoteExpanded = !remoteExpanded; renderBody(); }
    else if (action === 'history') { historySelected = button.dataset.id; render(); body.scrollTop = 0; body.querySelector('.snd-history-back')?.focus({ preventScroll: true }); }
    else if (action === 'back') { const previous = historySelected; historySelected = null; render(); body.scrollTop = 0; body.querySelector(`[data-key="history-${previous}"]`)?.focus({ preventScroll: true }); }
    else if (action === 'reply') { startReply(); body.querySelector('[data-action="suggest"]').focus({preventScroll:true}); }
  }
  function pointerEnter(event) {
    inside = true; clearTimeout(leaveTimer);
    if (event.pointerType !== 'mouse' || expanded) return;
    enterTimer = setTimeout(() => setExpanded(true), 180);
  }
  function pointerLeave(event) {
    inside = false; clearTimeout(enterTimer);
    if (event.pointerType !== 'mouse') return;
    if (!openedByScroll && !touchPinned && !keyboardFocus && !panel.contains(document.activeElement)) leaveTimer = setTimeout(() => setExpanded(false), 250);
  }
  function pointerDown(event) {
    openedByScroll = false;
    pointerType = event.pointerType; keyboardFocus = false;
    clearTimeout(enterTimer); clearTimeout(leaveTimer);
    // A touch can take over an already open hover preview without losing it on release.
    if (pointerType === 'touch' || pointerType === 'pen') touchPinned = true;
  }
  function focusOut(event) {
    if (container.contains(event.relatedTarget)) return;
    keyboardFocus = false;
    if (!inside && !touchPinned) { clearTimeout(leaveTimer); leaveTimer = setTimeout(() => setExpanded(false), 250); }
  }
  function keyDown(event) {
    if (event.target.matches('textarea') && (event.metaKey || event.ctrlKey) && event.key === 'Enter' && !event.isComposing) {
      event.preventDefault(); sendReply(); return;
    }
    keyboardFocus = true; clearTimeout(leaveTimer);
    if (event.key === 'Escape' && expanded) { event.preventDefault(); event.stopPropagation(); setExpanded(false, true); return; }
    if (event.target.matches('[data-tab]') && ['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) {
      event.preventDefault();
      answering = false;
      const tabs = ['sessions', 'crons', 'agents'];
      const next = tabs.indexOf(tab) + (event.key === 'ArrowLeft' ? -1 : 1);
      tab = event.key === 'Home' ? 'sessions' : event.key === 'End' ? 'agents' : tabs[(next + tabs.length) % tabs.length];
      body.scrollTop = 0;
      usageShown = false; settingsShown = false; noticeKey = ''; render(); container.querySelector(`[data-tab="${tab}"]`).focus();
    }
  }
  function search() { searches[filter === 'history' ? 'history' : 'sessions'] = input.value; renderBody(); body.scrollTop = 0; }
  function escapePreview(event) {
    if (expanded && event.key === 'Escape') setExpanded(false, true);
  }
  document.addEventListener('keydown', escapePreview);
  function outside(event) { if (expanded && !container.contains(event.target) && !event.target.closest('[data-scenario], #language, #theme')) setExpanded(false); }
  function visibility() { if (document.hidden) { clearTimeout(enterTimer); clearTimeout(leaveTimer); } }
  function focusIn() { clearTimeout(leaveTimer); }
  container.addEventListener('focusin', focusIn);
  container.addEventListener('click', click); container.addEventListener('pointerenter', pointerEnter);
  container.addEventListener('pointerleave', pointerLeave); container.addEventListener('pointerdown', pointerDown);
  container.addEventListener('focusout', focusOut); container.addEventListener('keydown', keyDown);
  const handleInput = event => { if (event.target.matches('textarea')) editReply(event.target); };
  body.addEventListener('input', handleInput);
  input.addEventListener('input', search); document.addEventListener('pointerdown', outside);
  document.addEventListener('visibilitychange', visibility);
  render();
  return {
    choose(style) {
      preferences.companion = true;
      companions.forEach(pet => pet.setStyle(style));
      render();
    },
    close() { setExpanded(false); },
    open(view = 'sessions') {
      answering = false;
      tab = ['agents','crons'].includes(view) ? view : 'sessions';
      if (tab === 'agents') remoteExpanded = true;
      filter = ['working','done','history'].includes(view) ? view : 'all';
      settingsShown = usageShown = false; selected = historySelected = null; searches.history = '';
      searches.sessions = noticeKey = ''; touchPinned = keyboardFocus = true;
      if (view === 'crons') { openGroups.add('codex'); openGroups.add('hermes'); }
      if (view === 'reply') { answered = false; startReply(); }
      else { cronFilter = 'all'; render(); }
      body.scrollTop = 0;
      setExpanded(true, true);
    },
    setLanguage(value) { if (!destroyed) { language = value === 'ru' ? 'ru' : 'en'; announce(''); render(); } },
    destroy() {
      if (destroyed) return; destroyed = true;
      document.removeEventListener('keydown', escapePreview);
      clearTimeout(enterTimer); clearTimeout(leaveTimer); companions.forEach(companion => companion.destroy());
      window.removeEventListener('scroll', trackScroll);
      cancelAnimationFrame(frame);
      container.removeEventListener('focusin', focusIn);
      container.removeEventListener('click', click); container.removeEventListener('pointerenter', pointerEnter);
      container.removeEventListener('pointerleave', pointerLeave); container.removeEventListener('pointerdown', pointerDown);
      container.removeEventListener('focusout', focusOut); container.removeEventListener('keydown', keyDown);
      body.removeEventListener('input', handleInput);
      input.removeEventListener('input', search); document.removeEventListener('pointerdown', outside);
      document.removeEventListener('visibilitychange', visibility); container.replaceChildren(); container.classList.remove('snd-mount');
    },
  };
}
