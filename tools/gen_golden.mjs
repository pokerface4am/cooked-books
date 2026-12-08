// 从 HTML 原型提取参考实现，生成 GDScript 移植用的「求值黄金用例」。
// 原型是唯一真源：CARDS / evaluate / mulberry32 / shuffle 均从原型脚本文本中执行得到，不手抄。
// 用法：node tools/gen_golden.mjs   （无 npm 依赖，输出确定性）
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SOURCE_REL = 'prototype/cooked-books-demo.html';
const OUT_DIR = path.join(ROOT, 'tests', 'golden');
const MARK_BEGIN = '// ====================== 数据';
const MARK_END = '// ====================== 格式';
const RANDOM_COUNT = 2000;
const CLAMP_MAX = 1e300;

// ---------- 1. 从原型加载参考实现 ----------
function loadPrototype() {
  const html = fs.readFileSync(path.join(ROOT, SOURCE_REL), 'utf8');
  const a = html.indexOf(MARK_BEGIN);
  const b = html.indexOf(MARK_END);
  if (a < 0 || b < 0 || b <= a) throw new Error(`找不到脚本区间标记：${MARK_BEGIN} … ${MARK_END}`);
  const src = html.slice(a, b);
  for (const name of ['const CARDS', 'function evaluate', 'function mulberry32', 'function shuffle', 'const isAudit', 'function has']) {
    if (!src.includes(name)) throw new Error(`原型脚本区间内缺少定义：${name}`);
  }
  // 区间内自带 `let S=null`、isAudit、has；执行完定义后把 S 换成桩（无宏、非审计季）。
  const body = `'use strict';\n${src}\nS={seasonIdx:0,auditRule:null,macros:[]};\nreturn {COLS,ROWS,N,CARDS,evaluate,mulberry32,shuffle};`;
  const api = new Function(body)();
  if (api.COLS !== 5 || api.ROWS !== 4 || api.N !== 20) throw new Error(`盘面尺寸与预期不符：${api.COLS}x${api.ROWS}`);
  if (api.CARDS.length !== 30) throw new Error(`CARDS 数量与预期不符：${api.CARDS.length}`);
  return api;
}

const P = loadPrototype();
const { COLS, N, CARDS } = P;
const CARD_IDS = CARDS.map(c => c.id);
const ROLE_OF = Object.fromEntries(CARDS.map(c => [c.id, c.role]));

// ---------- 2. 求值与校验 ----------
function cellIndex(name) { // 'A1' -> 0, 'E4' -> 19
  const c = 'ABCDE'.indexOf(name[0]);
  const r = Number(name.slice(1)) - 1;
  if (c < 0 || r < 0 || r >= N / COLS) throw new Error(`非法格名：${name}`);
  return r * COLS + c;
}

function boardFrom(spec) { // spec: { A1:'retail', ... }
  const board = Array(N).fill(null);
  for (const [name, id] of Object.entries(spec)) {
    if (!CARD_IDS.includes(id)) throw new Error(`未知牌 id：${id}`);
    board[cellIndex(name)] = id;
  }
  return board;
}

function runCase(name, seed, board) {
  const values = P.evaluate(board.map(id => (id === null ? null : { cardId: id })));
  let profit = 0;
  for (let i = 0; i < N; i++) {
    const v = values[i];
    if ((board[i] === null) !== (v === null)) throw new Error(`${name}: 第 ${i} 格空/非空与盘面不一致`);
    if (v === null) continue;
    if (!Number.isFinite(v)) throw new Error(`${name}: 第 ${i} 格值非有限数 ${v}`);
    profit += v;
  }
  if (!Number.isFinite(profit)) throw new Error(`${name}: profit 非有限数`);
  return { name, seed, board, values, profit };
}

// ---------- 3. 手工边界用例 ----------
const ROW1_OVERREPORT = { A1: 'subsidy', B1: 'overreport', C1: 'overreport', D1: 'overreport', E1: 'overreport' };
// 逐格贪心取最大值得到的盘面（全部运算对输入单调不减，故为该规则下各格可达上界）
const MAX_BOARD_ROW = ['selfdeal', 'cross', 'cross', 'cross', 'cross'];
const maxBoard = ['inflate', 'phantom', 'phantom', 'phantom', 'phantom', ...MAX_BOARD_ROW, ...MAX_BOARD_ROW, ...MAX_BOARD_ROW];

const EDGE_CASES = [
  ['empty', {}],
  ['colA_only_values', { A1: 'retail', A2: 'compound', A3: 'annual', A4: 'tier' }],
  ['colA_only_left_refs_empty', { A1: 'markup', A2: 'rowsum', A3: 'fullrow', A4: 'champ' }],
  ['row1_only_up_refs_empty', { A1: 'retail', B1: 'markup', C1: 'compound', D1: 'colsum', E1: 'fullcol' }],
  ['row1_only_ul_refs_empty', { A1: 'subsidy', B1: 'diag', C1: 'tip', D1: 'annual', E1: 'selfdeal' }],
  ['selfdeal_stack_colE', { ...ROW1_OVERREPORT, E2: 'selfdeal', E3: 'selfdeal', E4: 'selfdeal' }],
  ['max_magnitude_board', null], // 用 maxBoard 填充
  ['fullrow_true', { A1: 'retail', B1: 'retail', C1: 'retail', D1: 'retail', E1: 'fullrow' }],
  ['fullrow_false_gap', { A1: 'retail', C1: 'retail', D1: 'retail', E1: 'fullrow' }],
  ['fullcol_true', { A1: 'retail', A2: 'retail', A3: 'retail', A4: 'fullcol' }],
  ['fullcol_false_gap', { A1: 'retail', A3: 'retail', A4: 'fullcol' }],
  ['champ_left_gt_up', { B1: 'retail', A2: 'wholesale', B2: 'champ' }],
  ['champ_left_eq_up', { B1: 'retail', A2: 'retail', B2: 'champ' }],
  ['champ_left_lt_up', { B1: 'wholesale', A2: 'retail', B2: 'champ' }],
  ['champ_left_empty', { B1: 'retail', B2: 'champ' }],
  ['champ_both_empty', { C3: 'champ' }],
  ['tier_ge_100', { A1: 'subsidy', B1: 'overtime', C1: 'tier' }],
  ['tier_lt_100', { A1: 'subsidy', B1: 'tier' }],
  ['tier_eq_100_boundary', { A1: 'wholesale', B1: 'markup', C1: 'tier' }],
  ['count_with_gaps', { A1: 'retail', C1: 'retail', D1: 'headcount', E1: 'ghost' }],
  ['fractional_auditfee_cross', { A1: 'retail', B1: 'overtime', C1: 'auditfee', D1: 'auditfee', E1: 'auditfee', A2: 'retail', B2: 'cross', C2: 'cross', D2: 'cross', E2: 'cross' }],
  ['ul_refs_related_tip', { A1: 'subsidy', B1: 'retail', A2: 'retail', B2: 'related', C3: 'tip', C2: 'diag' }],
  ['full_board_cards_0_19', null],
  ['full_board_cards_10_29', null],
];

function buildEdgeCases() {
  return EDGE_CASES.map(([name, spec]) => {
    let board;
    if (name === 'max_magnitude_board') board = maxBoard.slice();
    else if (name === 'full_board_cards_0_19') board = CARD_IDS.slice(0, 20);
    else if (name === 'full_board_cards_10_29') board = CARD_IDS.slice(10, 30);
    else board = boardFrom(spec);
    return runCase(name, null, board);
  });
}

// ---------- 4. 随机用例 ----------
function randomBoard(seed) {
  const rng = P.mulberry32(seed);
  const density = 0.2 + rng() * 0.8; // 20%~100%
  const board = Array(N).fill(null);
  for (let i = 0; i < N; i++) {
    if (rng() < density) board[i] = CARD_IDS[Math.floor(rng() * CARD_IDS.length)];
  }
  return board;
}

function buildRandomCases() {
  const out = [];
  for (let seed = 1; seed <= RANDOM_COUNT; seed++) {
    out.push(runCase(`rand_${String(seed).padStart(4, '0')}`, seed, randomBoard(seed)));
  }
  return out;
}

// ---------- 5. RNG 对账数据 ----------
function buildRng() {
  const streams = [1, 42, 123456].map(seed => {
    const rng = P.mulberry32(seed);
    const floats = Array.from({ length: 10 }, () => rng());
    return { seed, floats, uint32: floats.map(f => f * 4294967296) };
  });
  const input = Array.from({ length: 10 }, (_, i) => i);
  return {
    source: SOURCE_REL,
    mulberry32: streams,
    shuffle: [{ seed: 7, input, output: P.shuffle(input, P.mulberry32(7)) }],
  };
}

// ---------- 6. 覆盖统计（只打印，不写文件） ----------
function coverage(cases) {
  const cardCount = Object.fromEntries(CARD_IDS.map(id => [id, 0]));
  const roleCount = {};
  const branch = { tier_ge: 0, tier_lt: 0, champ_hit: 0, champ_miss: 0, champ_left_empty: 0, fullrow_300: 0, fullrow_0: 0, fullcol_hit: 0, fullcol_0: 0 };
  let clampHits = 0, maxVal = 0, maxName = '';
  for (const k of cases) {
    k.board.forEach((id, i) => {
      if (id === null) return;
      cardCount[id]++;
      roleCount[ROLE_OF[id]] = (roleCount[ROLE_OF[id]] || 0) + 1;
      const v = k.values[i], c = i % COLS, r = Math.floor(i / COLS);
      const left = c > 0 ? k.values[i - 1] : null;
      if (id === 'tier') branch[(left ?? 0) >= 100 ? 'tier_ge' : 'tier_lt']++;
      if (id === 'champ') {
        const up = r > 0 ? k.values[i - COLS] : null;
        branch[left === null ? 'champ_left_empty' : left >= (up ?? 0) ? 'champ_hit' : 'champ_miss']++;
      }
      if (id === 'fullrow') branch[v === 300 ? 'fullrow_300' : 'fullrow_0']++;
      if (id === 'fullcol') branch[r > 0 && k.board.slice(0, i).filter((_, j) => j % COLS === c).every(x => x !== null) ? 'fullcol_hit' : 'fullcol_0']++;
      if (v === CLAMP_MAX) clampHits++;
      if (v > maxVal) { maxVal = v; maxName = `${k.name}@${'ABCDE'[c]}${r + 1}`; }
    });
  }
  return { cardCount, roleCount, branch, clampHits, maxVal, maxName };
}

// ---------- 主流程 ----------
function main() {
  const cases = [...buildEdgeCases(), ...buildRandomCases()];
  const evalJson = { source: SOURCE_REL, count: cases.length, cases };
  fs.mkdirSync(OUT_DIR, { recursive: true });
  fs.writeFileSync(path.join(OUT_DIR, 'eval.json'), JSON.stringify(evalJson) + '\n');
  fs.writeFileSync(path.join(OUT_DIR, 'rng.json'), JSON.stringify(buildRng(), null, 2) + '\n');

  const cov = coverage(cases);
  const missing = CARD_IDS.filter(id => cov.cardCount[id] === 0);
  console.log(`cases: ${cases.length} (edge ${EDGE_CASES.length} + random ${RANDOM_COUNT})`);
  console.log('card counts:', JSON.stringify(cov.cardCount));
  console.log('role counts:', JSON.stringify(cov.roleCount));
  console.log('branches:', JSON.stringify(cov.branch));
  console.log(`clamp(1e300) hits: ${cov.clampHits}; max value: ${cov.maxVal.toExponential(3)} at ${cov.maxName}`);
  if (missing.length) throw new Error(`以下牌未被覆盖：${missing.join(',')}`);
}

main();
