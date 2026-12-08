// Short HLS playlist references for authorized playback. No token refresh or access override.
const TTL_MS = 2 * 60 * 60 * 1000;
const MAX_REFS = 256;
const MAX_URL = 16384;

export class ShortPlaylistRefs {
  constructor(state) { this.storage = state.storage; }
  async fetch(request) {
    const path = new URL(request.url).pathname;
    if (path === '/store' && request.method === 'POST') {
      if (await this.storage.get('entry')) return new Response(null, {status:409});
      const refs = await request.json();
      if (!Array.isArray(refs) || !refs.length || refs.length > MAX_REFS ||
          refs.some(x => typeof x !== 'string' || x.length > MAX_URL || !/^https?:\/\//.test(x))) {
        return new Response(null, {status:400});
      }
      const expires = Date.now() + TTL_MS;
      await this.storage.put('entry', {refs, expires});
      await this.storage.setAlarm(expires);
      return new Response(null, {status:204});
    }
    const match = path.match(/^\/ref\/(\d{1,3})$/);
    if (match && request.method === 'GET') {
      const entry = await this.storage.get('entry');
      const ref = entry && entry.expires > Date.now() ? entry.refs[Number(match[1])] : null;
      return ref ? new Response(ref) : new Response(null, {status:410});
    }
    return new Response(null, {status:404});
  }
  async alarm() { await this.storage.deleteAll(); await this.storage.deleteAlarm(); }
}

export async function compactPlaylist(rewrite, manifest, base, origin, namespace) {
  if (!namespace) return rewrite(manifest, base, {origin});
  const id = namespace.newUniqueId();
  const refs = [], indexes = new Map();
  const result = rewrite(manifest, base, {origin, mapPlaylist: url => {
    if (!indexes.has(url)) {
      if (refs.length >= MAX_REFS || url.length > MAX_URL) throw new Error('Limite de referências HLS');
      indexes.set(url, refs.length);
      refs.push(url);
    }
    return origin + '/hls/' + id.toString() + '/' + indexes.get(url) + '.m3u8';
  }});
  if (refs.length) {
    const response = await namespace.get(id).fetch('https://internal.invalid/store', {
      method:'POST', headers:{'content-type':'application/json'}, body:JSON.stringify(refs)
    });
    if (!response.ok) throw new Error('Não foi possível salvar referências HLS');
  }
  return result;
}

export async function resolveCompactRef(namespace, id, index) {
  const response = await namespace.get(namespace.idFromString(id)).fetch('https://internal.invalid/ref/' + index);
  if (!response.ok) return null;
  return response.text();
}
