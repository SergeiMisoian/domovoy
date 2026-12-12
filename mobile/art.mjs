// Export the two existing Swift pixel poses for WebKit and the iOS widget without the macOS view tree.
import { readFileSync, writeFileSync } from 'node:fs'
import { crc32, deflateSync } from 'node:zlib'
const swift = readFileSync(new URL('../native/Sources/Views/Compact/PixelHero.swift',import.meta.url),'utf8')
const ink = new Map([...swift.matchAll(/"(.)": 0x([A-F0-9]{6})/g)].map(([,k,v])=>[k,Buffer.from(v,'hex')]))
const u32 = n => {const b=Buffer.alloc(4);b.writeUInt32BE(n);return b}
function chunk(type,payload) {
  const block = Buffer.concat([Buffer.from(type),payload])
  return Buffer.concat([u32(payload.length),block,u32(crc32(block))])
}
function draw(file,pose,scale,icon=false) {
  const rows = [...swift.split('let '+pose+' = [')[1].split(']')[0].matchAll(/"([.A-Za-z]+)"/g)].map(m=>m[1])
  if(rows.length!==20 || rows.some(r=>r.length!==23)) throw Error('Unexpected sprite')
  const w = icon?1024:23*scale, h = icon?1024:20*scale
  const channels=icon?3:4, stride=1+w*channels
  const data = Buffer.alloc(h*stride)
  const black=Buffer.from('090a10','hex')
  for(let y=0;y<h;y++)for(let x=0;x<w;x++){
    const row=rows[Math.floor((y-(h-20*scale)/2)/scale)]
    const c=ink.get(row?.[Math.floor((x-(w-23*scale)/2)/scale)])
    const offset=y*stride+1+x*channels
    if(icon || c) (c??black).copy(data,offset)
    if(!icon && c) data[offset+3]=255
  }
  writeFileSync(new URL('web/'+file,import.meta.url),Buffer.concat([
    Buffer.from('89504e470d0a1a0a','hex'),
    chunk('IHDR',Buffer.concat([u32(w),u32(h),Buffer.from([8,icon?2:6,0,0,0])])),
    chunk('IDAT',deflateSync(data)),chunk('IEND',Buffer.alloc(0))]))
}
draw('hero.png','standing',3)
draw('jump.png','flying',3)
draw('icon.png','standing',36,true)
