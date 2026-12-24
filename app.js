import { mountLake } from './lake.js?v=20';
import { styles, mountCompanion } from './assets/companions/companions.js?v=20';
import { mountNotchDemo } from './notch-demo.js?v=20';
import { mountUsageDemo } from './usage-demo.js?v=200';
import { mountMacDesktop } from './mac-desktop.js?v=20';

const lake = mountLake(document.querySelector('#lake'));
const copy = {
  en: {},
  ru: {
    skip:'Перейти к содержимому', navFeatures:'Возможности', navUsage:'Расходы', navPets:'Спутники', install:'Установка',
    downloadShort:'Скачать', eyebrow:'Вышла si-notch 2.0 ↗', heroTitle:'Все AI-агенты<br><em>в чёлке Mac.</em>',
    heroCopy:'Следите за задачами, отвечайте агентам и оценивайте расходы на API. <br>Локально и по SSH.',
    download:'Скачать для Mac', meetLink:'Открыть демо ↓', compatibility:'macOS 14+ · Apple Silicon · Бесплатно',
    openSource:'Код на GitHub', notchHint:'Наведите курсор на чёлку или нажмите',
    agentsTitle:'Поддержка агентов', agentsFootnote:'Своего агента можно подключить через локальный API.',
    featuresKicker:'Приложение', featuresTitle:'Что внутри чёлки', featuresCopy:'Выберите раздел. Нажмите на снимок, чтобы рассмотреть детали.',
    tabSessions:'Сессии', tabCrons:'Расписание', tabSettings:'Настройки', tabReport:'Отчёт', tabCompanions:'Спутники',
    screenshotCaption:'Снимок приложения', enlarge:'Увеличить ↗',
    nativeTitle:'Для macOS',nativeCopy:'Управляйте чёлкой с клавиатуры и выберите экран, на котором она появится.',
    connectTitle:'На Mac и по SSH',connectCopy:'Следите за локальными и удалёнными задачами. После сна чёлка восстановит соединение.',
    historyTitle:'Личная история',historyCopy:'Ищите запросы и ответы на Mac. Ограничьте размер архива или отключите запись.',
    usageKicker:'Статистика',usageTitle:'Сколько стоит задача?',usageCopy:'Сравните проекты за 30 дней или откройте одну задачу, чтобы увидеть токены, вызовы инструментов и оценку стоимости API.',
    usageFootnote:'В демо использованы примеры. Оценка стоимости учитывает текстовые токены по стандартным тарифам API. На лимиты аккаунта влияют и параллельные задачи.',
    petsKicker:'Пиксельные спутники',petsTitle:'Кто сегодня с вами?',petsCopy:'Переключите состояние и нажмите на спутника, чтобы поселить его в демо-чёлке.',
    stateIdle:'Отдых',stateWorking:'Работа',stateWait:'Вопрос',stateDone:'Готово',stateFail:'Ошибка',
    viewPet:'Посмотреть в чёлке ↑',custom:'Создать своего ↗',sound:'Послушать звуки',petsFootnote:'Импортируйте своего спутника из JSON. В приложении можно изменить имя и рисунок или удалить персонажа.',
    downloadKicker:'Установка', downloadTitle:'si-notch для вашего Mac',downloadCopy:'Приложение бесплатно. История сессий хранится на вашем Mac.',
    downloadMeta:'Версия 2.0.0 · Apple Silicon · macOS 14+', releases:'Последний релиз на GitHub ↗',
    stepOne:'Откройте скачанный DMG.',stepTwo:'Перетащите si-notch в папку «Программы».',
    stepThree:'Откройте «Настройки → Подключение» и выберите агентов.',
    installSummary: 'Небольшая заметка об установке',
    installNote: 'Текущая сборка имеет локальную подпись и пока не нотарифицирована Apple. macOS может попросить разрешить запуск в разделе «Конфиденциальность и безопасность». Скачивайте приложение только из официальных GitHub Releases. Для установки нужен Mac с Apple Silicon.',
    readInstall: 'Подробнее об установке ↗', footerCare: 'С заботой от',
    source: 'GitHub', setup: 'Подключение агентов', license: 'Лицензия'
  }
};
document.querySelectorAll('[data-i18n]').forEach(el => { copy.en[el.dataset.i18n] = el.innerHTML; });

const features = {
  sessions: {
    image: 'sessions', number: '01',
    en: { title:'Every session<br>in view.',text:'See active tasks, questions and errors together. Paste a multiline reply or edit a suggested answer when the agent supports it.',tags:['Live status','⌘V','⌘↵'],alt:'Task list with live session status'},
    ru: { title:'Все сессии<br>перед глазами',text:'Видно, кто работает, ждёт ответа или столкнулся с ошибкой. Если агент поддерживает ответы, вставьте свой текст или дополните подсказку.',tags:['Статусы','⌘V','⌘↵'],alt:'Сессии и состояния задач'}
  },
  crons: {
    image: 'crons', number: '02',
    en: { title: 'When does it <br>run again?', text: 'Check the last result and next run for Hermes and Codex on your Mac or connected servers. Filter by state to find failed or paused jobs.', tags: ['Schedules', 'Read-only'], alt: 'Two scheduled tasks showing their last and next runs in Hermes' },
    ru: { title: 'Когда следующий <br>запуск?', text: 'Проверьте расписание и результат последнего запуска Hermes и Codex на Mac и серверах. Фильтры помогут найти задачи с ошибкой и на паузе.', tags: ['Расписание', 'Только просмотр'], alt: 'Две задачи Hermes с датами предыдущего и следующего запуска' }
  },
  settings: {
    image: 'settings-general', number: '03',
    en: { title: 'Your Mac. <br>Your kind of quiet.', text: 'Find a setting in a few keystrokes. Choose how the notch appears, what deserves your attention, and how much stays on screen.', tags: ['Searchable settings', 'Native macOS controls'], alt: 'The redesigned si-notch General settings with search and native controls' },
    ru: { title: 'Ваш Mac. <br>Ваш ритм.', text: 'Пара нажатий — и нужная настройка найдена. Выбирайте, как чёлка появляется, что заслуживает внимания и сколько деталей показывать.', tags: ['Поиск настроек', 'Нативный интерфейс'], alt: 'Обновлённые основные настройки si-notch с поиском и нативными элементами управления' }
  },
  report: {
    image:'report', number:'04',
    en:{title:'One task,<br>down to the tools.',text:'See each step under its session title, with estimated API costs, tests, skills and MCP calls. Five-hour and weekly percentages include concurrent activity on the account.',tags:['USD','Tokens','MCP'],alt:'A task report with estimated costs and account limit readings'},
    ru:{title:'Задача<br>в деталях',text:'Под названием сессии виден конкретный шаг. В отчёте собраны оценка стоимости, тесты, навыки и вызовы MCP. Проценты за пять часов и неделю учитывают параллельную работу в аккаунте.',tags:['USD','Токены','MCP'],alt:'Отчёт о стоимости задачи и изменении лимитов аккаунта'}
  },
  companions: {
    image:'settings-companions',number:'05',
    en:{title:'Meet the<br>whole crew.',text:'Preview ten characters, see how they react to your tasks or import one drawn by your agent.',tags:['10 companions','Custom JSON'],alt:'Companion gallery in si-notch 2.0'},
    ru:{title:'Вся команда<br>в сборе',text:'Посмотрите, как десять персонажей реагируют на задачи. Импортируйте спутника, которого нарисует ваш агент.',tags:['10 спутников','Свой JSON'],alt:'Галерея спутников в si-notch 2.0'}
  }
};

let language = 'en';
try { language = localStorage.getItem('si-notch-language') || (navigator.language.startsWith('ru') ? 'ru' : 'en'); } catch { /* Storage is optional. */ }
const langParam = new URLSearchParams(location.search).get('lang');
if (['en','ru'].includes(langParam)) language = langParam;
if (!['en','ru'].includes(language)) language = 'en';
let selectedFeature = 'sessions';
const featureImage = document.querySelector('#feature-shot');
const dialog = document.querySelector('#image-dialog');
const petNames = {
  en:['Fox','Octopus','Penguin','Frog','Owl','Dragon','Cat','Ghost','Robot','Sprout'],
  ru:['Лисёнок','Осьминог','Пингвин','Лягушонок','Совёнок','Дракончик','Кот','Призрак','Робот','Росток']
};
const grid = document.querySelector('.pet-grid');
for(const style of styles){
  const button = document.createElement('button');
  button.className='pet'; button.type='button'; button.dataset.pet=style;
  button.setAttribute('aria-pressed',String(style==='fox'));
  button.innerHTML='<canvas aria-hidden="true"></canvas><span class="pet-name"></span>';
  grid.append(button);
}
document.querySelectorAll('[data-actor]').forEach(canvas=>mountCompanion(canvas,{style:canvas.dataset.actor,status:canvas.dataset.actor==='fox'?'working':'idle'}));
const coarsePointer = matchMedia('(hover: none)');
const notchDemo = mountNotchDemo(document.querySelector('#notch-demo'), {
  language,
  onSettings() {
    showFeature('settings');
    document.querySelector('#tab-settings').focus({preventScroll: true});
    document.querySelector('#features').scrollIntoView({behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'instant' : 'smooth', block: 'start'});
  }
});
const usageDemo = mountUsageDemo(document.querySelector('#usage-demo'), {language});
const macDesktop = mountMacDesktop(document.querySelector('.desktop-scene'), {language});
document.querySelector('.try').addEventListener('click',()=>{
  notchDemo.open();
  document.querySelector('.desktop-scene').scrollIntoView({block:'center',behavior:matchMedia('(prefers-reduced-motion:reduce)').matches?'instant':'smooth'});
});
const sounds=['completion','attention','working','sessionStart','expand','collapse','failure'];
const soundLabels={en:['Done','Question','Working','Session started','Open','Close','Error'],ru:['Готово','Вопрос','В работе','Начало сессии','Открытие','Закрытие','Ошибка']};
let soundIndex=0;
const player=new Audio();
document.querySelector('#sound').addEventListener('click',async()=>{
  const caption=document.querySelector('#sound-caption');
  const index=soundIndex++%sounds.length;
  player.src=new URL('./assets/sounds/event-'+sounds[index]+'.wav',import.meta.url).href;
  caption.textContent=(index+1)+' / 7 · '+soundLabels[language][index];
  try { await player.play(); } catch(error) {
    if(error.name!=='AbortError') caption.textContent=language==='ru'?'Звук недоступен':'Sound unavailable';
  }
});
const petButtons = [...document.querySelectorAll('.pet')];
const pets = petButtons.map((button, index) => {
  button.addEventListener('click', () => {
    petButtons.forEach(item=>item.setAttribute('aria-pressed',String(item===button)));
    notchDemo.choose(button.dataset.pet);
    document.querySelector('#pet-return').hidden = false;
    button.classList.add('is-greeting');
    clearTimeout(button.greetingTimer);
    button.greetingTimer = setTimeout(() => button.classList.remove('is-greeting'), 900);
    document.querySelector('#pet-announcement').textContent = language === 'ru'
      ? 'В демо-чёлке теперь '+petNames.ru[index] : petNames.en[index]+' is now in the demo notch.';
  });
  return mountCompanion(button.querySelector('canvas'), {
    button, style: button.dataset.pet, status: 'working',
    onError: () => { button.querySelector('.pet-name').textContent = language === 'ru' ? 'Не удалось загрузить питомца.' : 'The companion could not load.'; }
  });
});

document.querySelectorAll('[data-pet-state]').forEach(button => {
  button.addEventListener('click', () => {
    document.querySelectorAll('[data-pet-state]').forEach(other => other.setAttribute('aria-pressed', String(other === button)));
    pets.forEach(pet => pet.setStatus(button.dataset.petState));
  });
});

function showFeature(key) {
  selectedFeature = key;
  const feature = features[key];
  const translated = feature[language];
  document.querySelectorAll('[data-feature]').forEach(button => {
    const selected = button.dataset.feature === key;
    button.setAttribute('aria-selected', String(selected));
    button.tabIndex = selected ? 0 : -1;
  });
  document.querySelector('#feature-panel').setAttribute('aria-labelledby', `tab-${key}`);
  document.querySelector('#feature-number').textContent = feature.number;
  document.querySelector('#feature-title').replaceChildren(...translated.title.split('<br>').map(line => {
    const span = document.createElement('span'); span.className = 'heading-line'; span.textContent = line.trim(); return span;
  }));
  document.querySelector('#feature-copy').textContent = translated.text;
  document.querySelector('#feature-tags').replaceChildren(...translated.tags.map(text => {
    const span = document.createElement('span'); span.textContent = text; return span;
  }));
  featureImage.src = `assets/showcase-${feature.image}-${language}.png?v=200`;
  featureImage.alt = translated.alt;
  featureImage.width = key === 'sessions' ? 680 : 920;
  featureImage.height = key === 'sessions' ? 470 : 748;
}
document.querySelectorAll('[data-feature]').forEach(button => {
  button.addEventListener('click', () => showFeature(button.dataset.feature));
  button.addEventListener('keydown', event => {
    const keys = Object.keys(features);
    let index = keys.indexOf(selectedFeature);
    if (event.key === 'ArrowRight') index = (index + 1) % keys.length;
    else if (event.key === 'ArrowLeft') index = (index + keys.length - 1) % keys.length;
    else if (event.key === 'Home') index = 0;
    else if (event.key === 'End') index = keys.length - 1;
    else return;
    event.preventDefault(); showFeature(keys[index]); document.querySelector(`#tab-${keys[index]}`).focus();
  });
});

const theme = document.querySelector('#theme');
const appearance = matchMedia('(prefers-color-scheme: dark)');
let manualTheme = ['dark', 'light'].includes(choice);
function setTheme(dark) {
  document.documentElement.dataset.theme = dark ? 'dark' : 'light'; lake();
  theme.setAttribute('aria-pressed', String(dark));
  theme.setAttribute('aria-label', language === 'ru' ? 'Тёмная тема' : 'Dark theme');
  document.querySelector('meta[name="theme-color"]').content = dark ? '#101115' : '#faf9f6';
}
theme.addEventListener('click', () => {
  manualTheme = true;
  setTheme(document.documentElement.dataset.theme !== 'dark');
  try { localStorage.setItem('si-notch-theme', document.documentElement.dataset.theme); } catch {}
});
appearance.addEventListener('change', event => { if (!manualTheme) setTheme(event.matches); });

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
  if (coarsePointer.matches) document.querySelector('[data-i18n="notchHint"]').textContent = value === 'ru' ? 'Нажмите на чёлку. Она откроется.' : 'Give the notch a tap. There’s more inside.';
  document.querySelector('#expand-screenshot').setAttribute('aria-label', value === 'ru' ? 'Увеличить снимок приложения' : 'Enlarge app screenshot');
  document.querySelector('.dialog-close').setAttribute('aria-label', value === 'ru' ? 'Закрыть снимок' : 'Close screenshot');
  document.querySelector('nav').setAttribute('aria-label', value === 'ru' ? 'Основная навигация' : 'Main navigation');
  document.querySelector('.feature-tabs').setAttribute('aria-label', value === 'ru' ? 'Возможности si-notch' : 'Explore si-notch');
  document.querySelector('.pet-state-picker').setAttribute('aria-label', value === 'ru' ? 'Настроение питомцев' : 'Companion mood');
  dialog.setAttribute('aria-label', value === 'ru' ? 'Увеличенный снимок приложения' : 'Enlarged app screenshot');
  document.querySelector('.site-header .wordmark').setAttribute('aria-label', value === 'ru' ? 'si-notch — главная' : 'si-notch home');
  document.querySelector('nav a[href="https://disroot.website/"]').setAttribute('aria-label', value === 'ru' ? 'Сайт разработчика dis/root' : 'Developer dis/root website');
  petButtons.forEach((button, index) => {
    button.querySelector('.pet-name').textContent = petNames[value][index];
    button.setAttribute('aria-label', value === 'ru' ? 'Выбрать спутника · '+petNames.ru[index] : 'Choose '+petNames.en[index]);
  });
  document.querySelector('#sound-caption').textContent='';
  document.title = value === 'ru' ? 'si-notch 2.0 — AI-агенты в чёлке Mac' : 'si-notch 2.0 — AI agents in your Mac’s notch';
  showFeature(selectedFeature);
  try { localStorage.setItem('si-notch-language', value); } catch { /* Keep working without storage. */ }
}
document.querySelector('#language').addEventListener('click', () => {
  setLanguage(language === 'en' ? 'ru' : 'en');
  const url=new URL(location.href);
  url.searchParams.set('lang',language);
  history.replaceState(null,'',url);
});
document.querySelector('#expand-screenshot').addEventListener('click', () => {
  const image = document.querySelector('#dialog-image'); image.src = featureImage.src; image.alt = featureImage.alt;
  dialog.showModal();
});
document.querySelector('.dialog-close').addEventListener('click', () => dialog.close());
dialog.addEventListener('click', event => { if (event.target === dialog && (event.clientX < dialog.getBoundingClientRect().left || event.clientX > dialog.getBoundingClientRect().right || event.clientY < dialog.getBoundingClientRect().top || event.clientY > dialog.getBoundingClientRect().bottom)) dialog.close(); });
document.addEventListener('visibilitychange', () => { if (document.hidden) petButtons.forEach(button => { clearTimeout(button.greetingTimer); button.classList.remove('is-greeting'); }); });
setLanguage(language);
