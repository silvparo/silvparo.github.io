// Align each full-width rule's center to the nearest mesh intersection row.
const rules = [...document.querySelectorAll('header, footer, .section, fieldset')];
function alignGrid(){
  for(const el of rules){
    const r=el.getBoundingClientRect();
    const header=el.tagName==='HEADER';
    const field=el.tagName==='FIELDSET';
    const y=window.scrollY+(header?r.bottom:field?r.top+el.clientTop:r.top)+.5;
    const shift=Math.round(y/32)*32-y;
    el.style.setProperty('--grid-shift',`${shift}px`);
  }
}
const observer=new ResizeObserver(alignGrid);
observer.observe(document.body);
rules.forEach(el=>observer.observe(el));
window.addEventListener('resize',alignGrid);
window.addEventListener('load',alignGrid);
document.fonts?.ready.then(alignGrid);
alignGrid();
