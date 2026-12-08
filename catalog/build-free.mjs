import fs from 'node:fs/promises';
const seed=JSON.parse(await fs.readFile('catalog/candidates.json','utf8'));
const allowed=s=>/^https?:\/\/(?:www\.)?creativecommons\.org\/(?:publicdomain\/(?:zero|mark)\/1\.0|licenses\/(?:by|by-sa)\/[1-4]\.0)\/?(?:deed\.[a-z-]+)?$/i.test(String(s||'').trim());
const safe=s=>String(s||'').replace(/[\r\n",]/g,' ').trim().slice(0,250);
const json=async u=>{const r=await fetch(u,{signal:AbortSignal.timeout(12000)});if(!r.ok)throw Error('HTTP '+r.status);return r.json()};
const all=new Map(seed.map(x=>[x.id,x]));
try{
 const q=new URLSearchParams({q:'mediatype:movies AND (collection:feature_films OR collection:opensource_movies) AND (language:por OR language:Portuguese OR language:pt) AND licenseurl:*creativecommons.org*',rows:'250',output:'json'});q.append('fl[]','identifier');
 for(const x of (await json('https://archive.org/advancedsearch.php?'+q)).response?.docs||[])if(x.identifier&&!all.has(x.identifier))all.set(x.identifier,{id:x.identifier,group:'Cinema em português',source:'Internet Archive'});
}catch(e){console.log('Busca adicional indisponível: '+e.message)}
const queue=[...all.values()],valid=[],failures={};const fail=k=>{failures[k]=(failures[k]||0)+1};
async function check(x){try{
 const d=await json('https://archive.org/metadata/'+encodeURIComponent(x.id)),m=d.metadata||{};
 const license=[].concat(m.licenseurl||[]).find(allowed);if(!license)return fail('licença não declarada');
 if([true,'true','1'].includes(m.access_restricted_item)||[true,'true','1'].includes(m.hidden))return fail('restrito');
 const files=(d.files||[]).filter(f=>typeof f.name==='string'&&/\.(mp4|m4v)$/i.test(f.name)&&!f.private&&/(h\.264|mpeg4|512kb|h264)/i.test(f.format+' '+f.name)&&Number(f.size)>1000000);
 const rank=f=>(/(512kb|320p|360p|480p)/i.test(f.name+' '+f.format)?0:1)*1e12+Number(f.size);
 files.sort((a,b)=>rank(a)-rank(b));if(!files.length)return fail('sem MP4');
 const f=files[0],url='https://archive.org/download/'+encodeURIComponent(x.id)+'/'+f.name.split('/').map(encodeURIComponent).join('/');
 const r=await fetch(url,{headers:{Range:'bytes=0-1023'},signal:AbortSignal.timeout(12000)}),type=r.headers.get('content-type')||'';await r.body?.cancel();if(r.status!==206||!/(video\/|application\/octet-stream)/i.test(type))return fail('sem Range');
 const title=safe(m.title);if(!title)return fail('sem título');
 const pt=[].concat(m.language||[]).some(v=>/^(pt|por|pt-br|pt-pt|portuguese|português)$/i.test(String(v)));
 valid.push({id:x.id,title,group:pt?'Em português':safe(x.group)||'Cinema livre',url,logo:'https://archive.org/services/img/'+encodeURIComponent(x.id),language:pt?'pt':'não confirmado',license,source:x.source});
}catch{fail('rede ou metadata')}}
await Promise.all(Array.from({length:6},async()=>{while(queue.length)await check(queue.shift())}));
valid.sort((a,b)=>(a.language==='pt'?0:1)-(b.language==='pt'?0:1)||a.title.localeCompare(b.title,'pt-BR'));
const seen=new Set(),entries=valid.filter(v=>{let k=v.title.toLowerCase().replace(/[^\p{L}\p{N}]/gu,'');if(seen.has(k))return false;seen.add(k);return true});
const report={checked:all.size,total:entries.length,portuguese:entries.filter(x=>x.language==='pt').length,failures,entries};await fs.writeFile('catalog/relatorio.json',JSON.stringify(report,null,2)+'\n');console.log(JSON.stringify({checked:report.checked,total:report.total,portuguese:report.portuguese,failures}));
if(!entries.length)throw Error('Nenhum filme validado; lista anterior preservada');
const lines=['#EXTM3U','#PLAYLIST:Media Lite - Filmes livres'];for(const x of entries)lines.push('#EXTSIZE:medium','#EXTINF:-1 tvg-id="'+safe(x.id)+'" tvg-logo="'+x.logo+'" group-title="'+safe(x.group)+'" content-type="video",'+x.title,x.url);
await fs.writeFile('playlist/medialite-filmes-livres.m3u',lines.join('\n')+'\n');
