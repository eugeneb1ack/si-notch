import { styles, mountCompanion } from './assets/companions/companions.js?v=220';
import { mountNotchDemo } from './notch-demo.js?v=220';
import { mountUsageDemo } from './usage-demo.js?v=220';
import { mountMacDesktop } from './mac-desktop.js?v=211';

const copy = {
  en: {},
  ru: {
    skip:'Перейти к содержимому', navFeatures:'Демо', navAgents:'Агенты',navUsage:'Расходы', navPets:'Компаньоны',navInstall:'Установка',
    api:'Свой API',credits:'Авторы иконок',heroCopy:'Сессии агентов в чёлке MacBook.',
    download:'Скачать для Mac', meetLink:'Открыть чёлку', compatibility:'Бесплатно · macOS 14+ · Apple Silicon',
    agentsTitle:'Подключение агентов', agentDocs:'Как подключить ↗',
    demoLabel:'Интерактивное демо на примере тестовых сессий',hover:'Наведите на чёлку',tap:'Нажмите на чёлку',
    view_sessions:'Сессии', view_working:'В работе', view_done:'Готово', view_history:'История', view_crons:'Кроны', view_agents:'Агенты и SSH', view_reply:'Ответ',
    usageKicker:'Расходы',usageTitle:'Токены и расходы',usageCopy:'Откройте задачу, чтобы увидеть вызовы инструментов и расход токенов по агентам.',
    usageFootnote:'Данные для примера. Оценка по тарифам API может отличаться от счёта. Лимиты учитывают и параллельные задачи.',
    petsKicker:'Компаньоны',petsTitle:'Компаньоны',petsCopy:'Выберите персонажа, проверьте его реакции и послушайте звуки.',
    listen:'Послушать звук',
    stateIdle:'Отдых',stateWorking:'Работа',stateWait:'Вопрос',stateDone:'Готово',stateFail:'Ошибка',
    viewPet:'Показать в чёлке ↑',custom:'Создать своего ↗',petsFootnote:'Можно импортировать своего пиксельного персонажа.',
    downloadKicker:'Установка', downloadTitle:'Установка si-notch',downloadCopy:'История хранится на вашем Mac. В настройках её можно очистить или отключить.',
    downloadMeta:'Версия 2.2.0 · Apple Silicon · macOS 14+', releases:'Последний релиз на GitHub ↗',
    stepOne:'Откройте скачанный DMG.',stepTwo:'Перетащите si-notch в папку «Программы».',
    stepThree:'Откройте «Настройки → Подключение» и выберите агентов.',
    installSummary: 'Что важно при первом запуске',
    installNote: 'У приложения локальная подпись. Оно не проходило проверку Apple (нотаризацию). macOS может попросить разрешить запуск в разделе «Конфиденциальность и безопасность». Скачивайте приложение только из официальных GitHub Releases. Для установки нужен Mac с Apple Silicon.',
    readInstall: 'Подробнее об установке ↗', footerCare: 'Автор:',
    source: 'GitHub', setup: 'Подключение агентов', license: 'Лицензия'
  }
};
document.querySelectorAll('[data-i18n]').forEach(el => { copy.en[el.dataset.i18n] = el.innerHTML; });

let language = 'en';
try { language = localStorage.getItem('si-notch-language') || (navigator.language.startsWith('ru') ? 'ru' : 'en'); } catch { /* Storage is optional. */ }
const langParam = new URLSearchParams(location.search).get('lang');
if (['en','ru'].includes(langParam)) language = langParam;
if (!['en','ru'].includes(language)) language = 'en';
const petNames = {
  en:['Fox','Octopus','Penguin','Frog','Owl','Dragon','Cat','Ghost','Robot','Sprout'],
  ru:['Лисёнок','Осьминог','Пингвин','Лягушонок','Совёнок','Дракончик','Кот','Призрак','Робот','Росток']
};
const grid = document.querySelector('.pet-grid');
for(const style of styles){
  const button = document.createElement('button');
  button.className='pet'; button.type='button'; button.dataset.pet=style;
  button.setAttribute('aria-pressed',String(style==='cat'));
  button.innerHTML='<canvas aria-hidden="true"></canvas><span class="pet-name"></span>';
  grid.append(button);
}
const notchDemo = mountNotchDemo(document.querySelector('#notch-demo'), {
  language,
  onOpen: revealDemo,
  onReply(answer) {
    const scene = document.getElementById('playground');
    if (['dark', 'тёмная', 'темная'].includes(answer)) scene.dataset.sky = 'night';
    else if (['light', 'светлая'].includes(answer)) scene.dataset.sky = 'day';
    else if (['both','обе'].includes(answer)) scene.dataset.sky = document.documentElement.dataset.theme === 'dark' ? 'day' : 'night';
    else delete scene.dataset.sky;
  },
  onSettings() {
    document.getElementById('companions').scrollIntoView({block:'start'});
    document.querySelector('.pet[aria-pressed="true"]').focus({preventScroll:true});
  },
  onView(view) {
    document.querySelectorAll('[data-scenario]').forEach(button => {
      button.setAttribute('aria-pressed', String(button.dataset.scenario === view));
    });
  }
});
const usageDemo = mountUsageDemo(document.querySelector('#usage-demo'), {language});
const macDesktop = mountMacDesktop(document.querySelector('.desktop-scene'), {language});
function revealDemo() {
  const scene = document.querySelector('.bezel');
  const rect = scene.getBoundingClientRect();
  if (rect.top < 0 || rect.bottom > innerHeight) {
    scene.scrollIntoView({block:rect.height > innerHeight ? 'start' : 'center'});
  }
}
document.querySelectorAll('.try, .notch-hint, nav a[href="#features"]').forEach(link => {
  link.addEventListener('click', event => {
    event.preventDefault();
    notchDemo.open('sessions');
  });
});
document.querySelectorAll('[data-scenario]').forEach(button => {
  button.addEventListener('click', () => {
    if (button.getAttribute('aria-pressed') === 'true') notchDemo.close();
    else notchDemo.open(button.dataset.scenario);
  });
});
const petPreview = mountCompanion(document.getElementById('chosen-pet'), {style:'cat',status:'working'});
const jettyPet = mountCompanion(document.querySelector('.jetty canvas'), {style:'cat',status:'working'});
const quickPet = mountCompanion(document.querySelector('.pick-pet canvas'), {style:'cat',status:'idle',hero:true});
let petIndex = styles.indexOf('cat');
let mood = 'working';
function refreshPet() {
  const message = {
    ru:{idle:'Ждёт новую задачу', working:'Агент работает', waiting:'Агент ждёт ответа', completed:'Задача выполнена', failed:'Задача остановилась с ошибкой'},
    en:{idle:'Waiting for a task', working:'Agent at work', waiting:'Your reply is needed', completed:'Task completed', failed:'Task failed'}
  };
  document.getElementById('chosen-name').textContent = petNames[language][petIndex];
  document.getElementById('chosen-action').textContent = message[language][mood];
}
const petButtons = [...document.querySelectorAll('.pet')];
const pets = petButtons.map((button, index) => {
  button.addEventListener('click', () => {
    petButtons.forEach(item=>item.setAttribute('aria-pressed',String(item===button)));
    petIndex = index;
    petPreview.setStyle(button.dataset.pet);
    quickPet.setStyle(button.dataset.pet);
    jettyPet.setStyle(button.dataset.pet);
    document.querySelector('.jetty').dataset.style = button.dataset.pet;
    refreshPet();
    notchDemo.choose(button.dataset.pet);
    document.querySelector('#pet-announcement').textContent = language === 'ru'
      ? 'В демо-чёлке теперь '+petNames.ru[index] : petNames.en[index]+' is now in the demo notch.';
  });
  return mountCompanion(button.querySelector('canvas'), {
    style: button.dataset.pet, status: mood,
    onError: () => { button.querySelector('.pet-name').textContent = language === 'ru' ? 'Не удалось загрузить питомца.' : 'The companion could not load.'; }
  });
});

document.querySelectorAll('[data-pet-state]').forEach(button => {
  button.addEventListener('click', () => {
    document.querySelectorAll('[data-pet-state]').forEach(other => other.setAttribute('aria-pressed', String(other === button)));
    mood = button.dataset.petState;
    petPreview.setStatus(mood);
    refreshPet();
    pets.forEach(pet => pet.setStatus(mood));
  });
});

const theme = document.querySelector('#theme');
const appearance = matchMedia('(prefers-color-scheme: dark)');
let manualTheme = ['dark', 'light'].includes(choice);
function setTheme(dark) {
  document.documentElement.dataset.theme = dark ? 'dark' : 'light';
  if (manualTheme) delete document.getElementById('playground').dataset.sky;
  theme.setAttribute('aria-pressed', String(dark));
  theme.setAttribute('aria-label', language === 'ru' ? 'Тёмная тема' : 'Dark theme');
  document.querySelector('meta[name="theme-color"]').content = dark ? '#16162d' : '#b0dff4';
}
theme.addEventListener('click', () => {
  manualTheme = true;
  setTheme(document.documentElement.dataset.theme !== 'dark');
  try { localStorage.setItem('si-notch-theme', document.documentElement.dataset.theme); } catch {}
});
appearance.addEventListener('change', event => { if (!manualTheme) setTheme(event.matches); });

const connections = {
  'pi-roam': ['Turn on Pi Roam in Settings → Connection to follow local sessions, subagents and token usage. Reply in Pi Roam.',
    'Включите Pi Roam в настройках подключения. В чёлке появятся задачи, подагенты и расход токенов. Отвечайте в Pi Roam.'],
  codex: ['Follow Codex Desktop sessions automatically. Answer supported questions in the notch. You can connect the CLI separately.',
    'Сессии Codex Desktop появляются автоматически. На поддерживаемые вопросы можно ответить из чёлки. CLI подключается отдельно.'],
  pi: ['Connect Pi in Settings, then run /reload in the session. When Pi needs your input, jump back to the terminal.',
    'Подключите Pi в настройках и выполните /reload в сессии. Чтобы ответить на вопрос, вернитесь в терминал.'],
  opencode: ['Connect the bundled plugin in Settings and restart OpenCode. Keep track of active tasks from the notch.',
    'Подключите встроенный плагин в настройках и перезапустите OpenCode. Активные задачи появятся в чёлке.'],
  hermes: ['Enable the Hermes plugin to follow sessions and review schedules. Answer requests in the original chat.',
    'Включите плагин Hermes, чтобы видеть сессии и расписание. Отвечайте на запросы в исходном чате.'],
  claude: ['Connect Claude Code in Settings to follow activity. The optional permission bridge has its own setup.',
    'Подключите Claude Code в настройках, чтобы видеть активность. Подтверждение разрешений настраивается отдельно.'],
  hooks: ['Choose {name} in Settings → Connection to follow activity. Permissions stay in the agent.',
    'Выберите {name} в настройках подключения, чтобы видеть активность. Подтверждайте разрешения в самом агенте.']
};
let agent = 'pi-roam';
const agentButtons = document.querySelectorAll('[data-agent]');
function showAgent(id) {
  agent = id;
  agentButtons.forEach(button => {
    const active = button.dataset.agent === id;
    button.setAttribute('aria-pressed', String(active));
    if (active) document.querySelector('#agent-copy').textContent = (connections[id] || connections.hooks)[language === 'ru' ? 1 : 0].replace('{name}',button.textContent);
  });
  const anchors = language === 'ru' ? ['codex-и-pi','pi-roam','opencode-и-hermes','claude-code-gemini-cli-copilot-cli-и-cursor'] :
    ['codex-and-pi','pi-roam','opencode-and-hermes','claude-code-gemini-cli-copilot-cli-and-cursor'];
  const section = ['codex','pi'].includes(id) ? 0 : id === 'pi-roam' ? 1 : ['opencode','hermes'].includes(id) ? 2 : 3;
  document.querySelector('.agents-footnote').href = document.querySelector('[data-i18n="setup"]').href + '#' + anchors[section];
}
agentButtons.forEach(button => button.addEventListener('click', () => showAgent(button.dataset.agent)));

const sounds = {idle:'collapse',working:'working',waiting:'attention',completed:'completion',failed:'failure'};
const player = new Audio();
const listen = document.getElementById('listen');
listen.addEventListener('click', async () => {
  player.pause();
  player.src = `assets/sounds/event-${sounds[mood]}.wav`;
  try { await player.play(); }
  catch (error) {
    if (error.name !== 'AbortError') {
      listen.querySelector('span').textContent = language === 'ru' ? 'Звук недоступен' : 'Sound unavailable';
    }
  }
});

function setLanguage(value) {
  language = value;
  document.documentElement.lang = value;
  setTheme(document.documentElement.dataset.theme === 'dark');
  document.querySelectorAll('[data-i18n]').forEach(el => { el.innerHTML = copy[value][el.dataset.i18n] ?? copy.en[el.dataset.i18n]; });
  const repo = 'https://github.com/eugeneb1ack/si-notch';
  document.querySelector('[data-i18n="setup"]').href = repo+'/blob/main/docs/'+(value==='ru'?'ru/':'')+'agent-integrations.md';
  document.querySelector('[data-i18n="readInstall"]').href = repo+(value==='ru'?'/blob/main/README.ru.md#установка':'#install');
  const toggle = document.querySelector('#language');
  toggle.textContent = value === 'ru' ? 'EN' : 'RU';
  toggle.setAttribute('aria-label', value === 'ru' ? 'Switch to English' : 'Переключить на русский');
  notchDemo.setLanguage(value);
  usageDemo.setLanguage(value);
  macDesktop.setLanguage(value);
  document.querySelector('nav').setAttribute('aria-label', value === 'ru' ? 'Основная навигация' : 'Main navigation');
  document.querySelector('.scenarios').setAttribute('aria-label', value === 'ru' ? 'Сценарии демо' : 'Interactive demo');
  document.querySelector('.pet-state-picker').setAttribute('aria-label', value === 'ru' ? 'Настроение питомцев' : 'Companion mood');
  document.querySelector('.site-header .wordmark').setAttribute('aria-label', value === 'ru' ? 'si-notch, главная' : 'si-notch home');
  document.querySelector('[data-i18n="api"]').href = repo + '/blob/main/docs/' + (value === 'ru' ? 'ru/' : '') + 'custom-agents.md';
  showAgent(agent);
  petButtons.forEach((button, index) => {
    button.querySelector('.pet-name').textContent = petNames[value][index];
    button.setAttribute('aria-label', value === 'ru' ? 'Выбрать компаньона · '+petNames.ru[index] : 'Choose '+petNames.en[index]);
  });
  document.title = value === 'ru' ? 'si-notch 2.2 | AI-агенты в чёлке Mac' : 'si-notch 2.2 | AI agents in your Mac’s notch';
  refreshPet();
  for (const el of document.querySelectorAll('.pick-pet,.jetty')) el.setAttribute('aria-label', value === 'ru' ? 'Выбрать компаньона' : 'Choose a companion');
  try { localStorage.setItem('si-notch-language', value); } catch { /* Keep working without storage. */ }
}
document.querySelector('#language').addEventListener('click', () => {
  setLanguage(language === 'en' ? 'ru' : 'en');
  const url=new URL(location.href);
  url.searchParams.set('lang',language);
  history.replaceState(null,'',url);
});
document.getElementById('pet-return').addEventListener('click', () => notchDemo.close());
setLanguage(language);
