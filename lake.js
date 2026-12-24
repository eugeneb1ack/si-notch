// A responsive pixel landscape based on the companion gallery in the Mac app.
// Repaint only on resize or theme change. All coordinates share the same pixel grid.
export function mountLake(canvas) {
  const ctx=canvas.getContext('2d');
  let key;
  function render(){
    const dark=document.documentElement.dataset.theme==='dark';
    const unit=canvas.clientWidth<550?2:3;
    const w=Math.ceil(canvas.clientWidth/unit), h=Math.ceil(canvas.clientHeight/unit);
    if(!w||!h||key===[dark,w,h].join()) return;
    key=[dark,w,h].join();
    canvas.width=w; canvas.height=h;
    let seed=117;
    const random=()=> (seed=(seed*16807)%2147483647)/2147483647;
    function block(color,x,y,width=1,height=1) {
      ctx.fillStyle=color;
      ctx.fillRect(Math.floor(x),Math.floor(y),Math.ceil(width),Math.ceil(height));
    }
    const horizon=Math.floor(h*.676), sunX=Math.floor(w*(w<250 ? .81:.77)), sunY=Math.floor(h*(w<250 ? .495:.39));
    const sky=ctx.createLinearGradient(0,0,0,horizon);
    const stops=dark?['#101435','#35337b','#965fa8','#ee928d','#ffcc98']:['#7174c9','#b7a2ed','#f4b6c6','#ffcb9c','#ffe0ad'];
    stops.forEach((color,i)=>sky.addColorStop(i/4,color));
    block(sky,0,0,w,horizon);
    const light=dark?'#fff2cd':'#fffbd9';
    const glow=ctx.createRadialGradient(sunX,sunY,9,sunX,sunY,53);
    glow.addColorStop(0,'#ffd18f96');glow.addColorStop(1,'#ffc18500');
    block(glow,0,0,w,horizon);
    for(let i=0;i<w*.26;i++){
      let x=random()*w,y=random()*h*.44;
      block('#ffefd989',x,y);
      if(i%11===0){block('#ffefd9a0',x-1,y,3);block('#ffefd9d0',x,y-1,1,3);}
    }
    const rad=Math.min(14,Math.round(w*.052));
    for(let y=-rad;y<=rad;y++){
      const r=Math.round(Math.sqrt((rad+.35)**2-y*y));
      block(light,sunX-r,sunY+y,r*2+1);
    }
    for(let i=0;i<17;i++){
      const x=random()*w, y=h*(.21+random()*.35), d=6+random()*23;
      if(Math.abs(x-sunX)<rad*1.5)continue;
      block('#ffe2bf63',x-d,y,2*d);block('#ffe8cf4d',x-d*.6,y-1,d);
      block('#fff1df40',x-d*.4,y-2,d*.55);block('#ffd5c374',x-4-d,y+2,d*.72);
    }
    function pine(color,x,y,size) {
      block(color,x,y-size,1,size);
      for(let j=2;j<size-1;j++) {
        const half=Math.floor((j*.18+.8)*(1-(j%5)*.09));
        block(color,x-half,y-size+j,2*half+1,1);
      }
    }
    const tones=dark?['#855094','#563e87','#302c63','#211e4b','#131431']:['#c17cab','#8c69af','#554989','#36336c','#211e4c'];
    function ridge(y,span,depth,color,trees){
      let height, next;
      for(let x=0;x<w;x++){
        if(x%span===0){height=next??random();next=random();}
        const slope=height+(next-height)*(x%span)/span;
        const top=Math.floor(y-(slope*depth + Math.sin(x/7)*1.5 + random()*.95) * (.55+Math.abs(x/w-.68)));
        block(color,x,top,1,horizon-top+1);
        if(trees&&random()<.45) pine(color,x,top+2,3+Math.floor(random()*trees));
      }
    }
    ridge(horizon-10,23,h*.28,tones[0],0);
    ridge(horizon-6,38,h*.245,tones[1],0);
    ridge(horizon-2,29,h*.142,tones[2],6);
    const lake=ctx.createLinearGradient(0,horizon,0,h);
    [stops[2],tones[1],tones[2],tones[3]].forEach((c,i)=>lake.addColorStop(i/3,c));
    block(lake,0,horizon,w,h-horizon);
    for(let i=0;i<w;i++) block(random()<.5?'#ffc5ce54':'#25195047',random()*w,horizon+random()*h*.28,1+random()*10);
    for(let i=0;i<h*.27;i++){
      const d=rad*(.65+.4*Math.sin(i*3))+random()*5;
      block(i%3?'#ffceacb0':'#fff1c2',sunX-d+random()*7-3,horizon+i,2*d);
    }
    for(let i=0;i<w;i++){
      const k=Math.max(.34-i/w,i/w-.88);
      if(k>0){
        const y=horizon-Math.floor(k*50+random()*2);
        block(tones[3],i,y,1,horizon-y+3+Math.floor(k*12));
        if(random()<.38)pine(tones[3],i,y+1,4+Math.round(random()*k*90));
      }
    }
    for(let x=0;x<w;x++){
      const edge=Math.max(0,.23-x/w,x/w-.83);
      const base=Math.min(h-1,Math.floor(h*.924 + 1.8*Math.sin(x*.074)-edge*76+random()*2));
      block(tones[4],x,base,1,h-base);
      if(edge>0&&random()<.14)pine(tones[4],x,base+4,Math.floor(10+edge*random()*280));
      if(random()<.38){block(tones[4],x,base-2,1,3);if(random()<.3)block(random()<.5?'#ffc397':'#baa9fc',x,base-3);}
    }
  }
  new ResizeObserver(render).observe(canvas);
  render(); return render;
}
