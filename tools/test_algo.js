#!/usr/bin/env node
/* 濹瑶调度 · 算法自测（从 webroot/index.html 提取 Algo 对象后跑用例）
   用法: node tools/test_algo.js [webroot/index.html]
*/
const fs = require('fs');
const path = require('path');

const htmlPath = process.argv[2] || path.join(__dirname, '..', 'webroot', 'index.html');
const html = fs.readFileSync(htmlPath, 'utf8');

const m = html.match(/const Algo = \{[\s\S]*?\n\};/);
if (!m) { console.error('未能从 HTML 提取 Algo 对象'); process.exit(1); }
const Algo = (new Function('return ' + m[0].replace(/^const Algo = /, '').replace(/;$/, '') + ';'))();

let pass = 0, fail = 0;
function ok(name, cond, info) {
  if (cond) { pass++; console.log('  ✓', name, info ? '— ' + info : ''); }
  else { fail++; console.log('  ✗', name, info ? '— ' + info : ''); }
}
function near(a, b, tol) { return Math.abs(a - b) <= (tol || 0.01); }

console.log('='.repeat(60));
console.log('濹瑶调度 算法自测');
console.log('='.repeat(60));

/* ---------- 1. 容量估计：IQR 剔除 + 加权中位数 ---------- */
console.log('\n[1] 容量估计');
const rounds = [
  { round: 1, cap_uah: 4820000, dod: 95, samples: 300, conf: 90, temp_dc: 310 },
  { round: 2, cap_uah: 4795000, dod: 93, samples: 280, conf: 85, temp_dc: 305 },
  { round: 3, cap_uah: 1200000, dod: 95, samples: 300, conf: 90, temp_dc: 310 }, // 异常（应被剔除）
  { round: 4, cap_uah: 4850000, dod: 96, samples: 320, conf: 92, temp_dc: 300 },
  { round: 5, cap_uah: 4770000, dod: 80, samples: 200, conf: 70, temp_dc: 330 }
];
const cap = Algo.capacity(rounds);
ok('返回有效结果', cap.ok === true);
ok('容量落在 4.7~4.9Ah', cap.cap_uah > 4700000 && cap.cap_uah < 4900000,
   (cap.cap_uah / 1000).toFixed(0) + ' mAh');
ok('异常轮被剔除', cap.n < rounds.length, `有效 ${cap.n}/${cap.total}`);
ok('置信区间包含点估计', cap.lo_uah <= cap.cap_uah && cap.cap_uah <= cap.hi_uah,
   `${(cap.lo_uah/1000).toFixed(0)}~${(cap.hi_uah/1000).toFixed(0)}`);
ok('可信度为 0-100', cap.conf >= 0 && cap.conf <= 100, cap.conf + ' 分');
ok('空输入安全', Algo.capacity([]).ok === false);
const capPrior = Algo.capacity(rounds, 5000000);
ok('贝叶斯收缩生效', capPrior.shrink > 0 && capPrior.raw_uah !== capPrior.cap_uah,
   'shrink=' + capPrior.shrink + ' raw=' + (capPrior.raw_uah/1000).toFixed(0) + ' → ' + capPrior.cap_mah);

/* ---------- 2. 循环当量 ---------- */
console.log('\n[2] 循环当量');
const cycPts = [];
let soc = 100;
for (let i = 0; i < 100; i++) { soc -= 1; cycPts.push([1700000000 + i * 60, soc, -800, 3000, 30, 2000, 500, 4.1]); }
const ceq = Algo.cycleEquivalent(cycPts);
ok('100%→0% 视为 1 等效循环', near(ceq, 1.0, 0.02), ceq + ' 次');
ok('空数组为 0', Algo.cycleEquivalent([]) === 0);

/* ---------- 3. 内阻：ΔV/ΔI ---------- */
console.log('\n[3] 内阻估算');
const rPts = [];
for (let i = 0; i < 20; i++) {
  // 交替 1.0A 与 2.0A，电压差 60mV，温度 30℃ → R=60mΩ
  const curr = i % 2 === 0 ? -1000 : -2000;
  const volt = i % 2 === 0 ? 4.100 : 4.040;
  rPts.push([1700000000 + i * 60, 60, curr, 4000, 30, 2000, 500, volt]);
}
const r = Algo.resistance(rPts);
ok('检出 R', r.ok === true, r.n + ' 样本');
ok('R 接近 60mΩ', near(r.r_mohm, 60, 3), r.r_mohm + ' mΩ');
ok('R25 已温度补偿', r.r25_mohm > 0, r.r25_mohm + ' mΩ');
ok('样本不足时安全', Algo.resistance([[0, 50, -1000, 1, 30, 1, 1, 4.0]]).ok === false);

/* ---------- 4. 衰减拟合 ---------- */
console.log('\n[4] 衰减预测');
const decayRounds = [];
for (let c = 0; c <= 400; c += 50) {
  decayRounds.push({ round: c / 50 + 1, cycle: c, cap_uah: 5000000 * (1 - 0.00025 * c) });
}
const d = Algo.decay(decayRounds, 5000000);
ok('拟合成功', d.ok === true, 'model=' + d.model + ' R²=' + d.r2);
ok('线性优于幂律或等价', d.model === 'linear' || d.r2 > 0.95, d.model);
ok('500 循环容量合理', d.at500 > 4200000 && d.at500 < 4600000, (d.at500/1000).toFixed(0) + ' mAh');
ok('给出 80% 循环数', d.cyclesTo80 > 0 && d.cyclesTo80 < 3000, d.cyclesTo80);
ok('点数不足时拒绝', Algo.decay([{ cycle: 1, cap_uah: 1 }], 1).ok === false);

/* ---------- 5. 可信度 ---------- */
console.log('\n[5] 数据可信度');
const c1 = Algo.confidence({ samples: 1440, hours: 24, tempOut: 0, noiseMah: 10, roundsN: 20, evOk: true, days: 7, consistency: 1 });
const c2 = Algo.confidence({ samples: 100, hours: 24, tempOut: 0.5, noiseMah: 90, roundsN: 0, evOk: false, days: 0, consistency: 0 });
ok('满配接近满分', c1.score >= 90, c1.score + ' 分');
ok('残缺显著扣分', c2.score <= 50, c2.score + ' 分');
ok('分项共 7 个', c1.parts.length === 7);
ok('分数在 0-100', c1.score >= 0 && c1.score <= 100 && c2.score >= 0 && c2.score <= 100);

/* ---------- 6. 使用时长预测 ---------- */
console.log('\n[6] 使用时长预测');
const uPts = [];
for (let i = 0; i < 48 * 12; i++) {
  uPts.push([1700000000 + i * 1800, 80 - (i % 40), -1000, 3800, 30, 2000, 500, 3.9]);
}
const u = Algo.predictUsage(uPts, 4800000, 80);
ok('预测成功', u.ok === true, (u.hours) + ' h');
ok('时长在 1~24h 之间', u.hours > 1 && u.hours < 24, u.hours + 'h');
ok('给出 24 小时分桶', Array.isArray(u.hourly_mw) && u.hourly_mw.length === 24);

/* ---------- 7. 功耗统计 ---------- */
console.log('\n[7] 功耗统计');
const pPts = [];
for (let i = 0; i < 100; i++) pPts.push([1700000000 + i * 60, 70, -1000, 1000 + i * 10, 30, 2000, 500, 4.0]);
const ps = Algo.powerStats(pPts, 800000);
ok('统计成功', ps.ok === true, ps.n + ' 点');
ok('最小 ≤ 平均 ≤ 最大', ps.min_mw <= ps.avg_mw && ps.avg_mw <= ps.max_mw,
   `${ps.min_mw} / ${ps.avg_mw} / ${ps.max_mw} mW`);
ok('P95 ≤ 最大', ps.p95_mw <= ps.max_mw, ps.p95_mw + ' mW');
ok('芯片估算 ≤ 整机', ps.chip_avg_mw <= ps.avg_mw, ps.chip_avg_mw + ' mW');

/* ---------- 8. 健康度 ---------- */
console.log('\n[8] 健康评分');
const hs = Algo.healthScore(4800000, 5000000, 200, 55, 320);
ok('SOH 正确', near(hs.soh, 96.0, 0.1), hs.soh + '%');
ok('评分 0-100', hs.score >= 0 && hs.score <= 100, hs.score + ' 分');
ok('无数据时返回 null', Algo.healthScore(0, 0, 0, 0, 0) === null);

/* ---------- 9. 稳健统计 ---------- */
console.log('\n[9] 稳健统计');
ok('median 正确', Algo.median([1,2,3,4,5]) === 3);
ok('quantile 正确', near(Algo.quantile([1,2,3,4,5], 0.25), 2, 0.001));
ok('IQR 剔除异常', Algo.iqrFilter([1,1,1,1,1,100]).length === 5);
ok('weightedMedian 正确', Algo.weightedMedian([{v:1,w:1},{v:2,w:10},{v:3,w:1}]) === 2);

console.log('\n' + '='.repeat(60));
console.log(`结果：通过 ${pass}   失败 ${fail}`);
console.log('='.repeat(60));
process.exit(fail === 0 ? 0 : 1);
