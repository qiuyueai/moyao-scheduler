// 濹瑶调度 · 功率图模块（多图层 + 图例开关）
// 由 tools/build_webui.py 将其内联进 index.html 的 @@INJECT:power-chart 占位处。
// 单独维护的好处：可以 node --check 本文件，不必在 2800 行主文件里正则挖洞。

function chartToggles(){
  if (!S.chartOn) S.chartOn = { pwr:true, cpu:true, gpu:true, temp:true, scr:true, chg:true };
  return S.chartOn;
}

function chartLegend(){
  const T = chartToggles();
  const mk = (k, c, lb) => h('span', {
    style: 'cursor:pointer;user-select:none;opacity:' + (T[k] ? '1' : '.32'),
    onclick: () => { T[k] = !T[k]; renderView(S.view); }
  }, h('i', { style:'background:' + c }), lb);
  return [
    mk('pwr', '#4ea1ff', '功率'),
    mk('cpu', '#3ddc84', 'CPU'),
    mk('gpu', '#8b6cff', 'GPU'),
    mk('temp', '#ff9f43', '温度'),
    mk('scr', 'rgba(78,161,255,.25)', '亮屏'),
    mk('chg', 'rgba(61,220,132,.35)', '接电')
  ];
}

function drawPower(cv, pts, hours){
  const padL = 40, padR = 42, padT = 12, padB = 18;
  const W = cv.clientWidth || 320, H = Number(cv.dataset.h) || 132;
  const dpr = window.devicePixelRatio || 1;
  cv.width = W * dpr; cv.height = H * dpr;
  cv.style.width = W + 'px'; cv.style.height = H + 'px';
  const g = cv.getContext('2d');
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  g.clearRect(0, 0, W, H);

  const T = chartToggles();

  if (!pts || !pts.length){
    g.fillStyle = 'rgba(147,164,186,.6)';
    g.font = '12px sans-serif'; g.textAlign = 'center';
    g.fillText('暂无数据', W/2, H/2);
    return;
  }
  const now = Date.now()/1000;
  const from = now - hours*3600;
  const p = pts.filter(x => x[0] >= from);
  if (!p.length){
    g.fillStyle = 'rgba(147,164,186,.6)';
    g.font = '12px sans-serif'; g.textAlign = 'center';
    g.fillText('该时段无数据', W/2, H/2);
    return;
  }

  const t0 = p[0][0], t1 = p[p.length-1][0] || (t0+1);
  const span = Math.max(1, t1 - t0);
  const X = ts => padL + (ts - t0) / span * (W - padL - padR);

  const pw  = p.map(x => Math.abs(x[3] || 0));
  const maxP = Math.max.apply(null, pw.concat([1]));
  const Yp = v => padT + (1 - v / maxP) * (H - padT - padB);

  const cpu = p.map(x => x[5] || 0);
  const gpu = p.map(x => x[6] || 0);
  const maxF = Math.max.apply(null, cpu.concat(gpu).concat([1]));
  const Yf = v => padT + (1 - v / maxF) * (H - padT - padB);

  // 亮屏背景带
  if (T.scr) {
    p.forEach((x, i) => {
      if (Number(x[10]) !== 1) return;
      const x0 = X(x[0]);
      const x1 = (i + 1 < p.length) ? X(p[i+1][0]) : (W - padR);
      g.fillStyle = 'rgba(78,161,255,.055)';
      g.fillRect(x0, padT, Math.max(1, x1 - x0), H - padT - padB);
    });
  }

  // 接电色带（第 13 列为 1 表示该时段在充电）
  if (T.chg) {
    p.forEach((x, i) => {
      if (Number(x[12]) !== 1) return;
      const x0 = X(x[0]);
      const x1 = (i + 1 < p.length) ? X(p[i+1][0]) : (W - padR);
      g.fillStyle = 'rgba(61,220,132,.12)';
      g.fillRect(x0, H - padB - 4, Math.max(1, x1 - x0), 4);
    });
  }

  // 应用占用分段
  try {
    const apps = S.seriesApps || [];
    if (apps && apps.length){
      const PALETTE = ['#4ea1ff','#8b6cff','#3ddc84','#ff9f43','#ff5d5d','#43d0ff','#c77dff'];
      let ci = 0;
      apps.forEach((a, i) => {
        const x0 = X(a.ts);
        const x1 = (i + 1 < apps.length) ? X(apps[i+1].ts) : (W - padR);
        if (x1 <= padL || x0 >= W - padR) return;
        const left = Math.max(padL, x0), right = Math.min(W - padR, x1);
        if (right - left < 2) return;
        const col = PALETTE[(ci++) % PALETTE.length];
        g.globalAlpha = 0.6;
        g.fillStyle = col;
        g.fillRect(left, padT - 6, right - left, 3);
        g.globalAlpha = 1;
        g.strokeStyle = 'rgba(255,255,255,.10)';
        g.beginPath(); g.moveTo(left, padT); g.lineTo(left, H - padB); g.stroke();
        if (right - left > 34){
          g.fillStyle = 'rgba(234,241,251,.75)';
          g.font = '8px sans-serif'; g.textAlign = 'left';
          const nm = (a.name || a.pkg || '').split('.').pop().slice(0, 8);
          g.fillText(nm, left + 2, padT - 9);
        }
      });
    }
  } catch(e){}

  // 网格
  g.strokeStyle = 'rgba(255,255,255,.06)';
  g.lineWidth = 1;
  for (let i = 0; i <= 4; i++){
    const y = padT + i * (H - padT - padB) / 4;
    g.beginPath(); g.moveTo(padL, y); g.lineTo(W - padR, y); g.stroke();
  }

  // 功率
  if (T.pwr){
    const grad = g.createLinearGradient(0, padT, 0, H - padB);
    grad.addColorStop(0, 'rgba(78,161,255,.30)');
    grad.addColorStop(1, 'rgba(78,161,255,.02)');
    g.beginPath();
    p.forEach((x, i) => {
      const px = X(x[0]), py = Yp(pw[i]);
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    });
    g.lineTo(X(p[p.length-1][0]), H - padB);
    g.lineTo(X(p[0][0]), H - padB);
    g.closePath();
    g.fillStyle = grad; g.fill();

    g.beginPath();
    p.forEach((x, i) => {
      const px = X(x[0]), py = Yp(pw[i]);
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    });
    g.strokeStyle = '#4ea1ff'; g.lineWidth = 1.6; g.stroke();
  }

  // CPU
  if (T.cpu){
    g.beginPath();
    p.forEach((x, i) => {
      const px = X(x[0]), py = Yf(cpu[i]);
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    });
    g.strokeStyle = 'rgba(61,220,132,.75)'; g.lineWidth = 1; g.stroke();
  }

  // GPU
  if (T.gpu){
    g.beginPath();
    p.forEach((x, i) => {
      const px = X(x[0]), py = Yf(gpu[i]);
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    });
    g.strokeStyle = 'rgba(139,108,255,.7)'; g.lineWidth = 1; g.stroke();
  }

  // 温度
  if (T.temp){
    g.beginPath();
    p.forEach((x, i) => {
      const tv = Math.max(0, Math.min(1, ((x[4] || 0) - 20) / 40));
      const px = X(x[0]), py = padT + (1 - tv) * (H - padT - padB);
      if (i === 0) g.moveTo(px, py); else g.lineTo(px, py);
    });
    g.strokeStyle = 'rgba(255,159,67,.55)'; g.lineWidth = 1; g.stroke();
  }

  // 刻度
  g.fillStyle = 'rgba(147,164,186,.85)';
  g.font = '9px sans-serif'; g.textAlign = 'right';
  for (let i = 0; i <= 4; i++){
    const v = maxP * (4 - i) / 4;
    const y = padT + i * (H - padT - padB) / 4;
    g.fillText(v >= 1000 ? (v/1000).toFixed(1) + 'W' : Math.round(v) + 'mW', padL - 4, y + 3);
  }
  g.fillStyle = 'rgba(61,220,132,.8)'; g.textAlign = 'left';
  for (let i = 0; i <= 2; i++){
    const v = maxF * (2 - i) / 2;
    const y = padT + i * (H - padT - padB) / 2;
    g.fillText(Math.round(v) + 'M', W - padR + 4, y + 3);
  }

  g.fillStyle = 'rgba(147,164,186,.75)'; g.textAlign = 'center';
  const fmtH = ts => { const d = new Date(ts*1000); return ('0'+d.getHours()).slice(-2) + ':' + ('0'+d.getMinutes()).slice(-2); };
  g.fillText(fmtH(t0), padL + 16, H - 5);
  g.fillText(fmtH((t0+t1)/2), (padL + W - padR) / 2, H - 5);
  g.fillText(fmtH(t1), W - padR - 16, H - 5);
}
