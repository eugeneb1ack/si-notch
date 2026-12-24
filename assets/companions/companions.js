// Native si-notch frames. Each row is a two-second loop, twelve 40 × 40 cells.
export const styles = ['fox','octopus','penguin','frog','owl','dragon','cat','ghost','robot','sprout'];
const moods = ['idle','working','waiting','completed','failed'];
const sheet = new Image();
sheet.src = new URL('pixels.png', import.meta.url).href;
const reduced = matchMedia('(prefers-reduced-motion: reduce)');
const active = new Map();
let timer;
function sync() {
  clearInterval(timer);
  if (document.hidden || !active.size) return;
  const draw = () => active.forEach(fn => fn(reduced.matches ? 0 : Math.floor(performance.now()*0.006)%12));
  draw();
  if (!reduced.matches) timer = setInterval(draw, 1000/6);
}
const painters = new WeakMap();
const observer = new IntersectionObserver(entries => {
  for (const {target, isIntersecting} of entries) {
    if (isIntersecting && painters.has(target)) active.set(target, painters.get(target));
    else active.delete(target);
  }
  sync();
});
document.addEventListener('visibilitychange',sync);
reduced.addEventListener('change',sync);
sheet.addEventListener('load',sync);
export function mountCompanion(canvas, {style, status, button, onError}) {
  const ctx=canvas.getContext('2d');
  canvas.width=canvas.height=40;
  let greeting, mood=status;
  function paint(frame=0) {
    if (!sheet.naturalWidth) return;
    const row=styles.indexOf(style)*moods.length+Math.max(moods.indexOf(mood),0);
    ctx.clearRect(0,0,40,40);
    ctx.drawImage(sheet,frame*40,row*40,40,40,0,0,40,40);
  }
  function greet() {
    clearTimeout(greeting);
    mood='completed'; paint();
    greeting=setTimeout(()=>{ mood=status; paint(); },900);
  }
  if (sheet.complete) paint(); else sheet.addEventListener('load',()=>paint(),{once:true});
  painters.set(canvas,paint); observer.observe(canvas);
  if(onError) sheet.addEventListener('error',onError,{once:true});
  button?.addEventListener('click',greet);
  return {
    setStatus(value){ clearTimeout(greeting); status=mood=value; paint(); },
    setStyle(next){ if(styles.includes(next)) {style=next; paint();} },
    destroy(){clearTimeout(greeting); button?.removeEventListener('click',greet);
      painters.delete(canvas); observer.unobserve(canvas); active.delete(canvas); sync();}
  };
}
