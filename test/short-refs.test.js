import test from 'node:test';
import assert from 'node:assert/strict';
import { rewrite, handleRequest, ShortPlaylistRefs } from '../worker/worker.js';
import { compactPlaylist, resolveCompactRef } from '../worker/short-refs.js';

function fakeNamespace() {
  let n=0;
  const objects = new Map();
  return {
    newUniqueId() { return (++n).toString(16).padStart(64,'0'); },
    idFromString(id) { return id; },
    get(id) {
      if (!objects.has(id)) {
        const data = new Map();
        const storage = {get: async k=>data.get(k),put:async(k,v)=>data.set(k,v),
          setAlarm:async()=>{},deleteAll:async()=>data.clear(),deleteAlarm:async()=>{}};
        const obj = new ShortPlaylistRefs({storage});
        objects.set(id, {fetch:(url,opts)=>obj.fetch(new Request(url,opts)), obj});
      }
      return objects.get(id);
    }
  };
}
test('HLS: link de mais de 1023 caracteres vira referência curta sem perder parâmetros', async()=>{
  const ns=fakeNamespace(), origin='https://worker.example';
  const jwt='a'.repeat(2048);
  const base='https://media.pluto.tv/master.m3u8?jwt='+jwt;
  const master='#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=500000\n360/playlist.m3u8\n';
  const legacy=rewrite(master,base,{origin});
  assert.ok(legacy.split('\n')[2].length>1023);
  const result=await compactPlaylist(rewrite,master,base,origin,ns);
  const short=result.split('\n')[2];
  assert.ok(short.length<160);
  assert.ok(!result.includes(jwt));
  const path=new URL(short).pathname.split('/');
  const id=path[2];
  assert.equal(await resolveCompactRef(ns,id,'0'),'https://media.pluto.tv/360/playlist.m3u8?jwt='+jwt);
  let requested;
  const resp=await handleRequest(new Request(short),{HLS_REFS:ns},async url=>{
    requested=url;
    return new Response('#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nhttps://media.pluto.tv/video.ts\n#EXT-X-ENDLIST\n');
  });
  assert.equal(resp.status,200);
  assert.equal(requested,'https://media.pluto.tv/360/playlist.m3u8?jwt='+jwt);
  assert.match(await resp.text(),/#EXT-X-ENDLIST/);
  await ns.get(id).obj.alarm();
  assert.equal((await handleRequest(new Request(short),{HLS_REFS:ns})).status,410);
});
test('referência não contorna bloqueio de origem ou erro HTTP',async()=>{
  const ns=fakeNamespace(), origin='https://worker.example';
  const manifest='#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nhttps://example.invalid/variant.m3u8\n';
  const short=(await compactPlaylist(rewrite,manifest,'https://media.pluto.tv/a.m3u8',origin,ns)).split('\n')[2];
  assert.equal((await handleRequest(new Request(short),{HLS_REFS:ns},()=>{throw Error('must not fetch');})).status,403);
  const good=(await compactPlaylist(rewrite,manifest.replace('example.invalid','media.pluto.tv'),'https://media.pluto.tv/a.m3u8',origin,ns)).split('\n')[2];
  assert.equal((await handleRequest(new Request(good),{HLS_REFS:ns},async()=>new Response(null,{status:403}))).status,502);
});
