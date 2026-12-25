// Native 40 × 40 sprites, twelve frames per status, in the same order as the picker.
export const styles = ['fox','octopus','penguin','frog','owl','dragon','cat','ghost','robot','sprout'];
const moods = ['idle','working','waiting','completed','failed'];
const sheet = new Image();
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const visible = new Map();
const painters = new WeakMap();
let timer;
function sync() {
  clearInterval(timer);
  if (document.hidden || !visible.size || !sheet.naturalWidth) return;
  const tick = () => {
    const now = reduced.matches ? 0 : Math.floor(performance.now() * .006);
    visible.forEach(paint => paint(now));
  };
  tick();
  if (!reduced.matches) timer = setInterval(tick,1000/6);
}
const observer = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (isIntersecting && painters.has(target)) visible.set(target, painters.get(target));
    else visible.delete(target);
  }
  sync();
});
document.addEventListener('visibilitychange',sync);
reduced.addEventListener('change',sync);
sheet.addEventListener('load',sync);
sheet.src = new URL('pixels.png',import.meta.url).href;

function sparkle(ctx,x,y,bright,color) {
  ctx.fillStyle = color;
  ctx.fillRect(x,y,1,1);
  if (bright) {
    ctx.fillRect(x-1,y,3,1);
    ctx.fillRect(x,y-1,1,3);
  }
}

// PixelCat's seated pose at (9,26) in the 40 × 40 sprite. Dots keep the source pixels.
const catPaws = [
  '.D###SM........MS###D.',
  'D#####SMM....MMS#####D',
  'D#S##MMSMMMMMMSMM##S#D',
  'D#S#TMMMSMMMMSMMMT#S#D',
  'D##SMMMMMSMMSMMMMMS##D',
  '.D#SMSMSMSMMSMSMSMS#D.',
  '.D##SSSSS#MM#SSSSS##D.',
  '..DDDD#MMMMMMMM#DDDD..',
  '.DHMMMMD######DMMMMHD.',
  '.DMFMFMD##DD##DMFMFMD.',
  '..DDDDD.DD..DD.DDDDD..'
];
const catFur = { D:'#37302b', S:'#6c5e54', '#':'#c5ab98', M:'#faebc9', T:'#fafaf0', H:'#dfd1c7', F:'#e8ad82' };
function drawCatPaws(ctx,lift) {
  catPaws.forEach((row,y) => {
    for (let x = 0; x < row.length; x++) {
      if (row[x] === '.') continue;
      ctx.fillStyle = catFur[row[x]];
      ctx.fillRect(11+x,28+y-lift,1,1);
    }
  });
}

export function mountCompanion(canvas,{style,status,button,onError,hero = false}) {
  const ctx = canvas.getContext('2d');
  // Leave two transparent pixels per edge for the greeting and status marks.
  canvas.width = canvas.height = 44;
  ctx.imageSmoothingEnabled = false;
  let greeting, mood = status, previous;
  function paint(tick = Math.floor(performance.now() * .006)) {
    if (!sheet.naturalWidth) return;
    const index = styles.indexOf(style);
    const row = index*moods.length + moods.indexOf(mood);
    if (index < 0 || row < 0) return;
    const phase = reduced.matches ? 0 : (tick + index*5) % 18;
    // Only the typing row has distinct source frames. Keep paws and ears together.
    const frame = mood === 'working' && !reduced.matches ? (tick + index) % 12 : 0;
    let lift = 0, mark = 0;
    if (!reduced.matches) {
      if (mood === 'idle') lift = phase >= 8 && phase < 13 ? 1 : 0;
      if (mood === 'waiting') mark = phase < 4 ? 2 : phase < 6 ? 1 : 0;
      if (mood === 'completed') {
        lift = phase < 5 ? [1,2,2,1,0][phase] : 0;
        mark = phase < 7 ? (phase < 3 ? 2 : 1) : 0;
      }
      if (mood === 'failed') mark = phase < 7 ? (phase < 3 ? 2 : 1) : 0;
    }
    const key = ((row*12+frame)*3+lift)*3+mark;
    if (key === previous) return;
    previous = key;
    ctx.clearRect(0,0,44,44);
    ctx.drawImage(sheet,frame*40,row*40,40,40,2,2-lift,40,40);
    if (hero && style === 'cat' && mood === 'idle') drawCatPaws(ctx,lift);
    if (mood === 'waiting') {
      // Ghost, robot and sprout omit the mark. Reuse the fox's question glyph.
      const embedded = !['ghost','robot','sprout'].includes(style);
      if (embedded) ctx.clearRect(38,4,3,5);
      ctx.drawImage(sheet,36,2*40+2,3,5,embedded ? 38 : 40,4-mark,3,5);
    }
    if (mood === 'completed' && mark) {
      sparkle(ctx,3,7-lift,mark===2,'#ffe278');
      sparkle(ctx,39,4,mark===1,'#fff5ac');
    }
    if (mood === 'failed' && mark) {
      ctx.fillStyle = mark===2 ? '#ff6b68' : '#e06669';
      ctx.fillRect(39,5-mark,2,4);
      ctx.fillRect(39,10-mark,2,2);
    }
  }
  function greet() {
    clearTimeout(greeting);
    mood = 'completed';
    paint();
    greeting = setTimeout(()=>{ mood=status; paint(); },900);
  }
  function firstPaint() { paint(); }
  if (sheet.naturalWidth) firstPaint();
  else if (sheet.complete) onError?.();
  else sheet.addEventListener('load',firstPaint,{once:true});
  if (onError) sheet.addEventListener('error',onError,{once:true});
  painters.set(canvas,paint);
  observer.observe(canvas);
  button?.addEventListener('click',greet);
  return {
    setStatus(value) {
      if (!moods.includes(value)) return;
      clearTimeout(greeting);
      status = mood = value;
      paint();
    },
    setStyle(next) { if (styles.includes(next)) { style=next; paint(); } },
    destroy() {
      clearTimeout(greeting);
      button?.removeEventListener('click',greet);
      sheet.removeEventListener('load',firstPaint);
      if (onError) sheet.removeEventListener('error',onError);
      observer.unobserve(canvas);
      painters.delete(canvas);
      visible.delete(canvas);
      sync();
    }
  };
}
