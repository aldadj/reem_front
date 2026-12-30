// /media/reem/... : lu dans R2 (liaison « MEDIA »). Un ancien fichier encore chez
// Backblaze est copié dans R2 à sa première lecture.
const ORIGIN = 'https://f005.backblazeb2.com/file/reem-media/';

export async function onRequestGet({ request, env }) {
  const path = new URL(request.url).pathname.replace(/^\/media\//, '');
  if (!path.startsWith('reem/')) return new Response('Introuvable', { status: 404 });
  if (!env.MEDIA) return fetch(ORIGIN + path, request); // liaison pas encore configurée

  if (!(await env.MEDIA.head(path))) {
    const old = await fetch(ORIGIN + path);
    if (!old.ok) return new Response('Fichier indisponible', { status: old.status });
    await env.MEDIA.put(path, old.body, { httpMetadata: old.headers });
  }

  const wantsRange = request.headers.has('range');
  const object = await env.MEDIA.get(path, wantsRange ? { range: request.headers } : {});
  if (!object) return new Response('Introuvable', { status: 404 });

  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set('etag', object.httpEtag);
  headers.set('Accept-Ranges', 'bytes');
  headers.set('Cache-Control', 'public, max-age=2592000');
  headers.set('Access-Control-Allow-Origin', '*');

  if (wantsRange && object.range) {
    const r = object.range;
    const start = r.suffix !== undefined ? object.size - r.suffix : (r.offset ?? 0);
    const length = r.suffix ?? r.length ?? object.size - start;
    headers.set('Content-Range', `bytes ${start}-${start + length - 1}/${object.size}`);
    headers.set('Content-Length', String(length));
    return new Response(object.body, { status: 206, headers });
  }
  headers.set('Content-Length', String(object.size));
  return new Response(object.body, { headers });
}
