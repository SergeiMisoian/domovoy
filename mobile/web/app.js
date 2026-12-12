'use strict'
const get = id => document.getElementById(id)
const labels = {work:'В работе',request:'Нужен ответ',fail:'Ошибка',done:'Готово'}
const examples = [['work','work'],['work','request'],['work','request','fail'],['done','request','fail','work']]
let timer, controller, demo=false, sample=0
function render(frame) {
  const {states,quiet,hidden} = frame
  const pause = quiet || hidden || document.hidden
  document.body.classList.toggle('motion',!pause)
  const need = states.filter(x=>x==='request'||x==='fail').length
  get('summary').textContent = hidden ? 'Режим показа' : need ? 'Требуют внимания · '+need :
    states.length ? 'Треды · '+states.length : 'Пока всё спокойно'
  const rail = get('strips')
  rail.classList.toggle('many',states.length>24)
  rail.classList.toggle('dense',states.length>100)
  rail.replaceChildren(...states.map(s=>Object.assign(document.createElement('i'),{className:s})))
  get('rows').replaceChildren(...states.map((s,i)=>{
    const row=document.createElement('li')
    row.className=s
    const name=document.createElement('span')
    name.textContent='Тред '+String(i+1).padStart(2,'0')
    const status=document.createElement('strong')
    status.textContent=labels[s]
    row.append(name,status)
    return row
  }))
}
function postToApp(frame){
  window.webkit?.messageHandlers?.island?.postMessage(frame)
}
function abort() {
  clearTimeout(timer)
  controller?.abort()
  controller=null
}
function schedule(){
  if(!document.hidden) timer=setTimeout(update,demo?2300:8000)
}
async function update(){
  abort()
  if(document.hidden)return
  if(demo){
    render({states:examples[sample++ % examples.length],quiet:false})
    get('sync').textContent='Пример · вымышленные треды'
    schedule()
    return
  }
  get('reload').disabled=true
  const request = controller = new AbortController()
  const deadline=setTimeout(()=>request.abort(),7500)
  try {
    const response=await fetch('/state',{cache:'no-store',signal:request.signal,redirect:'error'})
    if(!response.ok)throw Error('offline')
    const frame=await response.json()
    if(controller!==request)return
    if(!Array.isArray(frame.states)||frame.states.some(x=>!Object.hasOwn(labels,x)))throw Error('format')
    render(frame)
    postToApp(frame)
    get('sync').textContent='С Mac · '+new Date().toLocaleTimeString('ru-RU')
  }catch{
    if(controller!==request)return
    render({states:[],quiet:true})
    get('sync').textContent='Нет связи с Mac'
    get('summary').textContent='Статусы недоступны'
    postToApp({offline:true})
  }finally{
    clearTimeout(deadline)
    if(controller===request){get('reload').disabled=false; schedule()}
  }
}
function expand(open){
  get('details').hidden=!open
  get('summary').setAttribute('aria-expanded',String(open))
}
get('summary').onclick=()=>expand(get('details').hidden)
get('reload').onclick=update
get('demo').onclick=()=>{
  demo=!demo
  sample=0
  expand(true)
  get('reload').disabled=false
  get('demo').setAttribute('aria-pressed',String(demo))
  get('demo').textContent=demo?'Вернуться к моим тредам':'Показать пример'
  if(demo)postToApp({offline:true})
  update()
}
if(window.webkit?.messageHandlers?.island){
  get('help').hidden=true
  get('demo').hidden=true
}
document.addEventListener('visibilitychange',()=>{
  if(document.hidden){
    abort()
    render({states:[],quiet:true})
    get('sync').textContent='Обновляю…'
  }else update()
})
update()
