import test from 'node:test'
import assert from 'node:assert/strict'
import { project, server } from '../server.mjs'

const time = Date.parse('2026-12-12T18:45:00Z')
const now = new Date(time).toISOString()
const sample = () => ({
  type:'snapshot', now, ears:{quiet:false}, state:{presenting:false, settings:{signals:'all'}},
  families:[
    {id:'c',lane:'done',state:'done',unread:true,since:now, title:{text:'hidden title'}},
    {id:'z',lane:'needs',state:'failed'},
    {id:'b',lane:'working',state:'running',members:[{state:'failed'}]},
    {id:'e',lane:'done',state:'done',unread:true,since:'2020-01-01T00:00:00Z'},
    {id:'j',lane:'done',state:'done',unread:false,since:now}
  ],
  requests:[{id:'q',familyId:'a',kind:'question',threadId:'child-secret', text:'hidden prompt'}]
})

test('only ordered signals survive and a hoisted request wins over concurrent failure', () => {
  const s = sample()
  const first = project(s)
  assert.deepEqual(first.frame,{states:['request','work','done','fail'],quiet:false})
  s.requests.push(s.requests[0],{id:'2',familyId:'z',kind:'approval'})
  s.families.reverse()
  assert.deepEqual(project(s).frame.states,['request','work','done','request'])
  s.now = new Date(time+1900000).toISOString()
  assert.deepEqual(project(s,first.results).frame.states,['request','work','done','request'])
  assert.deepEqual(project(s).frame.states,['request','work','request'])
})
test('privacy, silence and stale data',()=>{
  const s = sample()
  s.state.presenting=true
  assert.deepEqual(project(s).frame,{states:[],quiet:true,hidden:true})
  s.state.presenting=false
  s.ears.quiet=true
  assert.equal(project(s).frame.quiet,true)
  assert.throws(()=>project({}))
  assert.throws(()=>project({...s,now:'?'}))
})
test('read-only HTTP API, no private text or token and no stale fallback', async t=>{
  let good = true
  const app = server(async()=> { if(!good) throw Error('private data'); return sample() }, 0)
  await new Promise(resolve=>app.listen(0,'127.0.0.1',resolve))
  t.after(()=>app.close())
  const url='http://127.0.0.1:'+app.address().port
  const response = await fetch(url+'/state')
  assert.deepEqual(await response.json(),{states:['request','work','done','fail'],quiet:false})
  assert.equal(response.headers.get('cache-control'),'no-store')
  assert.equal((await fetch(url+'/server.mjs')).status,404)
  assert.equal((await fetch(url+'/state',{method:'POST'})).status,405)
  assert.equal((await fetch(url+'/state',{headers:{'Sec-Fetch-Site':'cross-site'}})).status,403)
  good=false
  const offline=await fetch(url+'/state')
  assert.equal(offline.status,503)
  assert.doesNotMatch(await offline.text(),/private/)
})
