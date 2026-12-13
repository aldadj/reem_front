// Cloudflare Pages Function : aperçu riche (miniature + titre) quand un lien REEM https://reem-front.pages.dev/?v=ID
// est partagé sur WhatsApp, Facebook, Telegram... L'appli, elle, se charge normalement.
const API = 'https://reem-api-igdv.onrender.com/api';

const esc = (s) =>
  String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/"/g, '&quot;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');

export async function onRequest(context) {
  const url = new URL(context.request.url);
  const id = url.searchParams.get('v');
  const response = await context.next();

  if (!id || !/^\d+$/.test(id) || url.pathname !== '/') return response;
  if (!(response.headers.get('content-type') || '').includes('text/html')) return response;

  let title = 'Vidéo sur REEM';
  let description = 'Regarde cette vidéo sur REEM.';
  let image = `${url.origin}/icons/Icon-512.png`;

  try {
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), 4000);
    const r = await fetch(`${API}/videos/${id}`, { signal: ctrl.signal, headers: { Accept: 'application/json' } });
    clearTimeout(timer);
    if (r.ok) {
      let v = await r.json();
      if (v && typeof v.data === 'object' && v.data) v = v.data;
      const author = v && v.user && v.user.name ? v.user.name : '';
      if (v && v.title) title = author ? `${v.title} · ${author}` : v.title;
      else if (author) title = `Vidéo de ${author} sur REEM`;
      if (v && v.description) description = String(v.description).slice(0, 180);
      const path = v && v.video_path ? String(v.video_path).replace(/\\/g, '/') : '';
      if (path.includes('/video/upload/')) {
        image = path
          .replace('/video/upload/', '/video/upload/so_0,w_720,h_1280,c_fill,q_auto/')
          .replace(/\.[a-z0-9]+(\?.*)?$/i, '.jpg');
      }
    }
  } catch (e) {
    // API endormie ou lente : on garde l'aperçu générique
  }

  const tags = `
<title>${esc(title)}</title>
<meta property="og:site_name" content="REEM">
<meta property="og:type" content="website">
<meta property="og:title" content="${esc(title)}">
<meta property="og:description" content="${esc(description)}">
<meta property="og:image" content="${esc(image)}">
<meta property="og:url" content="${esc(url.href)}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:title" content="${esc(title)}">
<meta name="twitter:image" content="${esc(image)}">`;

  return new HTMLRewriter()
    .on('head', {
      element(el) {
        el.prepend(tags, { html: true });
      },
    })
    .transform(response);
}
