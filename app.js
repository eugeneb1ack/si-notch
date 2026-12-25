import { styles, mountCompanion } from './assets/companions/companions.js?v=21';
import { mountNotchDemo } from './notch-demo.js?v=21';
import { mountUsageDemo } from './usage-demo.js?v=21';
import { mountMacDesktop } from './mac-desktop.js?v=21';

const copy = {
  en: {},
  ru: {
    skip:'Перейти к содержимому', navFeatures:'Демо', navUsage:'Расходы', navPets:'Компаньоны',
    downloadShort:'Скачать', eyebrow:'si-notch 2.0 для macOS', heroTitle:'Все агенты<br><em>в чёлке Mac.</em>',
    heroCopy:'Следите за задачами AI-агентов, отвечайте на вопросы<br> и проверяйте расходы. На Mac и по SSH.',
    download:'Скачать для Mac', meetLink:'Попробовать', compatibility:'macOS 14+ · Apple Silicon · Бесплатно',
    openSource:'Код на GitHub', notchHint:'Наведите курсор на чёлку или нажмите',
    agentsTitle:'Поддерживаемые агенты', agentsFootnote:'Своего агента можно подключить через локальный API.',
    demoSessions:'Задачи',demoReply:'Ответить',demoCrons:'Расписание',demoAgents:'SSH',
    usageKicker:'Интерактивный отчёт',usageTitle:'Сколько стоила<br>задача?',usageCopy:'Посмотрите, во сколько обошёлся релиз. Откройте любой шаг, чтобы увидеть расход токенов и лимитов, вызовы инструментов и запуски тестов.',
    usageFootnote:'Пример расчёта по тарифам API за текстовые токены. В расход лимитов входят параллельные задачи.',
    petsKicker:'Десять персонажей',petsTitle:'Выберите компаньона.',petsCopy:'Выберите персонажа для чёлки и посмотрите, как он реагирует на ход работы.',
    stateIdle:'Отдых',stateWorking:'Работа',stateWait:'Вопрос',stateDone:'Готово',stateFail:'Ошибка',
    viewPet:'Показать в чёлке ↑',custom:'Создать своего ↗',petsFootnote:'Попросите агента нарисовать вашего персонажа и добавьте его в приложение.',
    downloadKicker:'Установка', downloadTitle:'Установите si-notch.',downloadCopy:'Бесплатно, с открытым кодом. История сессий остаётся на вашем Mac.',
    downloadMeta:'Версия 2.0.0 · Apple Silicon · macOS 14+', releases:'Последний релиз на GitHub ↗',
    stepOne:'Откройте скачанный DMG.',stepTwo:'Перетащите si-notch в папку «Программы».',
    stepThree:'Откройте «Настройки → Подключение» и выберите агентов.',
    installSummary: 'Что важно при первом запуске',
    installNote: 'Текущая сборка имеет локальную подпись и пока не нотарифицирована Apple. macOS может попросить разрешить запуск в разделе «Конфиденциальность и безопасность». Скачивайте приложение только из официальных GitHub Releases. Для установки нужен Mac с Apple Silicon.',
    readInstall: 'Подробнее об установке ↗', footerCare: 'С заботой от',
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
  button.setAttribute('aria-pressed',String(style==='fox'));
  button.innerHTML='<canvas aria-hidden="true"></canvas><span class="pet-name"></span>';
  grid.append(button);
}
const coarsePointer = matchMedia('(hover: none)');
const notchDemo = mountNotchDemo(document.querySelector('#notch-demo'), {
  language,
  onOpen: revealDemo,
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
  const scene = document.getElementById('features');
  const rect = scene.getBoundingClientRect();
  if (rect.top < 0 || rect.bottom > innerHeight) {
    scene.scrollIntoView({block:rect.height > innerHeight ? 'start' : 'center'});
  }
}
document.querySelector('.try').addEventListener('click', () => notchDemo.open('sessions'));
document.querySelectorAll('[data-scenario]').forEach(button => {
  button.addEventListener('click', () => {
    if (button.getAttribute('aria-pressed') === 'true') notchDemo.close();
    else notchDemo.open(button.dataset.scenario);
  });
});
const petPreview = mountCompanion(document.getElementById('chosen-pet'), {style:'fox',status:'working'});
let petIndex = 0;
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
    refreshPet();
    notchDemo.choose(button.dataset.pet);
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
  theme.setAttribute('aria-pressed', String(dark));
  theme.setAttribute('aria-label', language === 'ru' ? 'Тёмная тема' : 'Dark theme');
  document.querySelector('meta[name="theme-color"]').content = dark ? '#17161b' : '#f7f6f3';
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
  if (coarsePointer.matches) document.querySelector('[data-i18n="notchHint"]').textContent = value === 'ru' ? 'Коснитесь чёлки, чтобы открыть' : 'Tap the notch to open it';
  document.querySelector('nav').setAttribute('aria-label', value === 'ru' ? 'Основная навигация' : 'Main navigation');
  document.querySelector('.scenarios').setAttribute('aria-label', value === 'ru' ? 'Сценарии демо' : 'Interactive demo');
  document.querySelector('.pet-state-picker').setAttribute('aria-label', value === 'ru' ? 'Настроение питомцев' : 'Companion mood');
  document.querySelector('.site-header .wordmark').setAttribute('aria-label', value === 'ru' ? 'si-notch — главная' : 'si-notch home');
  document.querySelector('nav a[href="https://disroot.website/"]').setAttribute('aria-label', value === 'ru' ? 'Сайт разработчика dis/root' : 'Developer dis/root website');
  petButtons.forEach((button, index) => {
    button.querySelector('.pet-name').textContent = petNames[value][index];
    button.setAttribute('aria-label', value === 'ru' ? 'Выбрать спутника · '+petNames.ru[index] : 'Choose '+petNames.en[index]);
  });
  document.title = value === 'ru' ? 'si-notch 2.0 — AI-агенты в чёлке Mac' : 'si-notch 2.0 — AI agents in your Mac’s notch';
  refreshPet();
  try { localStorage.setItem('si-notch-language', value); } catch { /* Keep working without storage. */ }
}
document.querySelector('#language').addEventListener('click', () => {
  setLanguage(language === 'en' ? 'ru' : 'en');
  const url=new URL(location.href);
  url.searchParams.set('lang',language);
  history.replaceState(null,'',url);
});
document.addEventListener('visibilitychange', () => { if (document.hidden) petButtons.forEach(button => { clearTimeout(button.greetingTimer); button.classList.remove('is-greeting'); }); });
setLanguage(language);
