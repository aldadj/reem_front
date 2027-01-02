// Caméra AR Reem : l'image affichée EST l'image enregistrée (couleurs + effets).
(function () {
  const MP = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14';
  const MODEL = 'https://storage.googleapis.com/mediapipe-models/face_landmarker/face_landmarker/float16/1/face_landmarker.task';
  // matrice 3x3 (par lignes) puis décalage
  const ID = [1,0,0, 0,1,0, 0,0,1];
  const FILTERS = [
    {id:'none', name:'Aucun', cat:'color', m:ID, o:[0,0,0]},
    {id:'warm', name:'Chaud', cat:'color', m:[1.12,0,0, 0,1.02,0, 0,0,.86], o:[.03,.01,0]},
    {id:'cold', name:'Froid', cat:'color', m:[.88,0,0, 0,1,0, 0,0,1.16], o:[0,0,.03]},
    {id:'bw', name:'Noir & blanc', cat:'color', m:[.3,.59,.11, .3,.59,.11, .3,.59,.11], o:[0,0,0]},
    {id:'vintage', name:'Vintage', cat:'color', m:[.6,.5,.1, .2,.75,.1, .2,.3,.5], o:[.05,.03,0]},
    {id:'cine', name:'Cinéma', cat:'color', m:[1.15,0,0, 0,1.05,0, 0,0,1.1], o:[-.08,-.06,-.02]},
    {id:'vivid', name:'Vif', cat:'color', m:[1.35,-.25,-.1, -.1,1.25,-.15, -.1,-.25,1.35], o:[0,0,0]},
    {id:'glow', name:'Éclat', cat:'color', m:[1.06,0,0, 0,1.05,0, 0,0,1.05], o:[.07,.06,.06]},
    {id:'glasses', name:'Lunettes', cat:'face', icon:'🕶️'},
    {id:'crown', name:'Couronne', cat:'face', icon:'👑'},
    {id:'dog', name:'Toutou', cat:'face', icon:'🐶'},
    {id:'love', name:'Yeux cœur', cat:'face', icon:'😍'},
    {id:'big', name:'Grands yeux', cat:'face', icon:'👀'},
    {id:'snow', name:'Neige', cat:'world', icon:'❄️'},
    {id:'hearts', name:'Cœurs', cat:'world', icon:'💜'},
    {id:'stars', name:'Étoiles', cat:'world', icon:'✨'},
  ];
  const CATS = [['fav','Favoris'],['all','Pour toi'],['color','Couleurs'],['face','Visage'],['world','Ambiance']];

  window.reemCamera = { open: (effect) => new Promise(ok => run(ok, effect)) };

  async function run(resolve, effect) {
    const root = document.createElement('div');
    root.style.cssText = 'position:fixed;inset:0;z-index:100000;background:#000;font-family:sans-serif;color:#fff;touch-action:manipulation;user-select:none;-webkit-user-select:none';
    root.innerHTML = `<canvas id="rc-out" style="width:100%;height:100%;object-fit:cover"></canvas>
      <div style="position:absolute;top:calc(env(safe-area-inset-top) + 12px);left:12px"><button id="rc-x">✕</button></div>
      <div style="position:absolute;top:calc(env(safe-area-inset-top) + 12px);right:12px;display:flex;flex-direction:column;gap:12px">
        <button id="rc-flip">🔄</button><button id="rc-fav">♡</button></div>
      <div id="rc-msg" style="position:absolute;top:18%;width:100%;text-align:center;text-shadow:0 1px 4px #000"></div>
      <div style="position:absolute;bottom:calc(env(safe-area-inset-bottom) + 10px);width:100%;text-align:center">
        <div id="rc-name" style="font-weight:700;margin-bottom:6px;text-shadow:0 1px 4px #000"></div>
        <div id="rc-row" style="display:flex;align-items:center;gap:14px;overflow-x:auto;padding:6px calc(50% - 40px);scrollbar-width:none"></div>
        <div id="rc-cats" style="display:flex;gap:6px;justify-content:center;flex-wrap:wrap;margin-top:8px"></div>
        <div style="font-size:12px;opacity:.8;margin-top:6px">Appui : photo · Appui long : vidéo</div></div>`;
    document.body.appendChild(root);
    const $ = (s) => root.querySelector(s);
    root.querySelectorAll('button').forEach(b => b.style.cssText = 'width:44px;height:44px;border-radius:50%;border:0;background:rgba(0,0,0,.45);color:#fff;font-size:20px');

    const out = $('#rc-out'), ctx = out.getContext('2d');
    const glc = document.createElement('canvas');
    const gl = glc.getContext('webgl', {preserveDrawingBuffer:true});
    const video = document.createElement('video');
    video.muted = true; video.playsInline = true;

    const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
    const prog = gl.createProgram();
    gl.attachShader(prog, sh(gl.VERTEX_SHADER, 'attribute vec2 p;uniform float mx;varying vec2 v;void main(){v=vec2(.5+p.x*.5*mx,.5-p.y*.5);gl_Position=vec4(p,0,1);}'));
    gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, 'precision mediump float;varying vec2 v;uniform sampler2D t;uniform mat3 m;uniform vec3 o;void main(){gl_FragColor=vec4(m*texture2D(t,v).rgb+o,1.);}'));
    gl.linkProgram(prog); gl.useProgram(prog);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1,-1,1,-1,-1,1,1,1]), gl.STATIC_DRAW);
    const loc = gl.getAttribLocation(prog, 'p');
    gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
    for (const [k, v] of [[gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE],[gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE],[gl.TEXTURE_MIN_FILTER, gl.LINEAR]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    const U = (n) => gl.getUniformLocation(prog, n);

    let stream, front = true, current = FILTERS[0], cat = 'all', marker = null, loadingFace = null;
    let recorder = null, chunks = [], alive = true;
    let favs = [];
    try { favs = JSON.parse(localStorage.getItem('reemFavs') || '[]'); } catch (e) {}

    function finish(result) {
      alive = false;
      if (stream) stream.getTracks().forEach(t => t.stop());
      if (marker) marker.close();
      root.remove();
      resolve(result);
    }

    async function startCamera() {
      if (stream) stream.getTracks().forEach(t => t.stop());
      stream = await navigator.mediaDevices.getUserMedia({
        video: {facingMode: front ? 'user' : 'environment', width: {ideal: 1280}, height: {ideal: 720}}, audio: true});
      if (!alive) return stream.getTracks().forEach(t => t.stop());
      video.srcObject = stream;
      await video.play();
    }

    function colour(f) {
      const m = f.m || ID, o = f.o || [0,0,0];
      gl.uniformMatrix3fv(U('m'), false, [m[0],m[3],m[6], m[1],m[4],m[7], m[2],m[5],m[8]]);
      gl.uniform3fv(U('o'), o);
      gl.uniform1f(U('mx'), front ? -1 : 1);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, video);
      gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
    }

    function loadFace() {
      if (marker || loadingFace) return loadingFace;
      $('#rc-msg').textContent = 'Chargement de l’effet…';
      loadingFace = (async () => {
        try {
          const vision = await import(MP + '/vision_bundle.mjs');
          const files = await vision.FilesetResolver.forVisionTasks(MP + '/wasm');
          marker = await vision.FaceLandmarker.createFromOptions(files,
            {baseOptions: {modelAssetPath: MODEL, delegate: 'GPU'}, runningMode: 'VIDEO', numFaces: 2});
          $('#rc-msg').textContent = '';
        } catch (e) {
          loadingFace = null;
          $('#rc-msg').textContent = 'Effet de visage indisponible (connexion ?).';
        }
      })();
      return loadingFace;
    }

    function emoji(c, x, y, size, angle) {
      ctx.save(); ctx.translate(x, y); ctx.rotate(angle);
      ctx.font = size + 'px sans-serif'; ctx.textAlign = 'center'; ctx.textBaseline = 'middle';
      ctx.fillText(c, 0, 0); ctx.restore();
    }

    function drawFace(id, pts) {
      const P = (i) => [pts[i].x * out.width, pts[i].y * out.height];
      let a = P(33), b = P(263);
      if (a[0] > b[0]) [a, b] = [b, a];
      const d = Math.hypot(b[0]-a[0], b[1]-a[1]), ang = Math.atan2(b[1]-a[1], b[0]-a[0]);
      const mid = [(a[0]+b[0])/2, (a[1]+b[1])/2], top = P(10);
      const up = [Math.sin(ang), -Math.cos(ang)];
      if (id === 'glasses') emoji('🕶️', mid[0], mid[1], d*1.55, ang);
      if (id === 'crown') emoji('👑', top[0]+up[0]*d*.55, top[1]+up[1]*d*.55, d*1.4, ang);
      if (id === 'love') [a, b].forEach((e, i) => emoji('❤️', e[0]+(i ? -1 : 1)*d*.1, e[1], d*.5, ang));
      if (id === 'dog') {
        ctx.fillStyle = '#7a4a2a';
        [-1, 1].forEach(s => {
          ctx.beginPath();
          ctx.ellipse(top[0]+s*d*.85*Math.cos(ang), top[1]+s*d*.85*Math.sin(ang), d*.25, d*.52, ang - s*.45, 0, 7);
          ctx.fill();
        });
        const n = P(1);
        ctx.fillStyle = '#1b1212'; ctx.beginPath(); ctx.ellipse(n[0], n[1], d*.22, d*.16, ang, 0, 7); ctx.fill();
      }
      if (id === 'big') [[33,133],[362,263]].forEach(([i, j]) => {
        const p = P(i), q = P(j), x = (p[0]+q[0])/2, y = (p[1]+q[1])/2;
        const r = Math.hypot(q[0]-p[0], q[1]-p[1]) * .78;
        ctx.save(); ctx.beginPath(); ctx.ellipse(x, y, r*1.25, r, ang, 0, 7); ctx.clip();
        ctx.drawImage(glc, x-r/1.15, y-r/1.15, r*2/1.15, r*2/1.15, x-r*1.35, y-r*1.35, r*2.7, r*2.7);
        ctx.restore();
      });
    }

    const bits = Array.from({length: 60}, () => ({x: Math.random(), y: Math.random(), s: Math.random()}));
    function loop() {
      if (!alive) return;
      requestAnimationFrame(loop);
      if (video.readyState < 2) return;
      const w = video.videoWidth, h = video.videoHeight;
      if (glc.width !== w) { glc.width = w; glc.height = h; gl.viewport(0, 0, w, h); }
      if ((out.width !== w || out.height !== h) && !recorder) { out.width = w; out.height = h; }
      colour(current);
      ctx.drawImage(glc, 0, 0, out.width, out.height);
      if (current.cat === 'face' && marker) {
        const found = marker.detectForVideo(glc, performance.now());
        found.faceLandmarks.forEach(p => drawFace(current.id, p));
      }
      if (current.cat === 'world') bits.forEach(p => {
        p.y = (p.y + (current.id === 'hearts' ? -.003 : .002 + p.s*.004) + 1) % 1;
        emoji(current.icon, (p.x + Math.sin(p.y*9 + p.s*6)*.02) * out.width, p.y*out.height, out.width*(.02 + p.s*.035), 0);
      });
    }

    const list = () => FILTERS.filter(f => f.id === 'none' || cat === 'all' || (cat === 'fav' ? favs.includes(f.id) : f.cat === cat));
    const thumbs = {};
    function makeThumbs() {
      const side = Math.min(video.videoWidth, video.videoHeight);
      for (const f of FILTERS) {
        colour(f);
        const c = document.createElement('canvas'); c.width = c.height = 128;
        const g = c.getContext('2d');
        g.drawImage(glc, (glc.width-side)/2, (glc.height-side)/2, side, side, 0, 0, 128, 128);
        if (f.icon) { g.font = '62px sans-serif'; g.textAlign = 'center'; g.textBaseline = 'middle'; g.fillText(f.icon, 64, 70); }
        thumbs[f.id] = c.toDataURL('image/jpeg', .7);
      }
    }

    function choose(f) {
      current = f;
      if (f.cat === 'face') loadFace();
      render();
    }

    function render() {
      $('#rc-name').textContent = current.name;
      $('#rc-fav').textContent = favs.includes(current.id) ? '♥' : '♡';
      const row = $('#rc-row'); row.innerHTML = '';
      for (const f of list()) {
        const on = f === current, s = on ? 80 : 56;
        const b = document.createElement('div');
        b.style.cssText = `flex:0 0 ${s}px;height:${s}px;border-radius:50%;background:url(${thumbs[f.id]}) center/cover;border:${on ? '5px solid #fff' : '2px solid rgba(255,255,255,.7)'};box-shadow:${on ? '0 0 0 3px #7B2CF0' : 'none'};box-sizing:border-box;transition:.2s;-webkit-touch-callout:none;touch-action:${on ? "none" : "pan-x"}`;
        if (on) { b.id = 'rc-shot'; bindShutter(b); } else b.onclick = () => choose(f);
        row.appendChild(b);
      }
      const shot = $('#rc-shot');
      if (shot) row.scrollLeft = shot.offsetLeft - row.clientWidth/2 + 40;
      const cats = $('#rc-cats'); cats.innerHTML = '';
      for (const [id, name] of CATS) {
        const t = document.createElement('span');
        t.textContent = name;
        t.style.cssText = `padding:6px 11px;border-radius:20px;font-size:13px;background:${id === cat ? 'linear-gradient(90deg,#7B2CF0,#FF7A1A)' : 'rgba(0,0,0,.4)'}`;
        t.onclick = () => { cat = id; render(); };
        cats.appendChild(t);
      }
    }

    function startVideo(button) {
      const type = ['video/mp4;codecs=avc1.42E01E,mp4a.40.2', 'video/mp4', 'video/webm;codecs=vp8,opus', 'video/webm']
        .find(t => window.MediaRecorder && MediaRecorder.isTypeSupported(t));
      if (!type) { $('#rc-msg').textContent = 'Ce navigateur ne permet pas de filmer.'; return; }
      const mix = out.captureStream(30);
      stream.getAudioTracks().forEach(t => mix.addTrack(t));
      chunks = [];
      recorder = new MediaRecorder(mix, {mimeType: type, videoBitsPerSecond: 3500000});
      recorder.ondataavailable = (e) => e.data.size && chunks.push(e.data);
      recorder.onstop = async () => {
        const blob = new Blob(chunks, {type});
        if (alive) finish({bytes: new Uint8Array(await blob.arrayBuffer()), name: 'reem_ar.' + (type.includes('mp4') ? 'mp4' : 'webm')});
      };
      recorder.start(500);
      button.style.borderColor = '#ff2d55';
      let n = 0;
      const timer = setInterval(() => {
        if (!recorder || recorder.state !== 'recording') return clearInterval(timer);
        $('#rc-msg').textContent = '● ' + (++n) + ' s';
        if (n >= 60) recorder.stop();
      }, 1000);
    }

    function bindShutter(b) {
      let hold = null, long = false;
      b.onpointerdown = (e) => {
        e.preventDefault();
        if (recorder) return;
        b.setPointerCapture(e.pointerId);
        long = false;
        hold = setTimeout(() => { long = true; startVideo(b); }, 350);
      };
      b.onpointerup = () => {
        clearTimeout(hold);
        if (recorder) { if (recorder.state === 'recording') recorder.stop(); return; }
        if (long) return;
        out.toBlob(async (blob) => finish({bytes: new Uint8Array(await blob.arrayBuffer()), name: 'reem_ar.jpg'}), 'image/jpeg', .92);
      };
      b.onpointercancel = () => clearTimeout(hold);
      b.oncontextmenu = (e) => e.preventDefault();
    }

    $('#rc-x').onclick = () => finish(null);
    $('#rc-flip').onclick = async () => {
      if (recorder) return;
      front = !front;
      try { await startCamera(); } catch (e) { $('#rc-msg').textContent = 'Caméra indisponible.'; }
    };
    $('#rc-fav').onclick = () => {
      favs = favs.includes(current.id) ? favs.filter(i => i !== current.id) : [...favs, current.id];
      try { localStorage.setItem('reemFavs', JSON.stringify(favs)); } catch (e) {}
      render();
    };

    try {
      await startCamera();
      loop();
      setTimeout(() => { if (alive) { makeThumbs(); const f = FILTERS.find(x => x.id === effect); if (f) choose(f); else render(); } }, 700);
    } catch (e) {
      $('#rc-msg').textContent = 'Autorise la caméra et le micro, puis rouvre les filtres.';
    }
  }
})();
