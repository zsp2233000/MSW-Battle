// Maker-free integration & balance comparison suite for GM Realtime Trial (#176 / #167). Run:
//   node tests/realtime_trial_integration_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// Loads shipped MonsterData.csv + SkillData.csv and runs production BattleSession, TestBattleRoom,
// BattleUnit, BattleUnitMotion, BattleAttackComposition, and PlayerSkillCaster across comparative
// reserve-vs-starved matches and full server lifecycle checks. (Frame delays approximate 1/60s per
// frame before the impact/effect frame; real Maker clip frame delays are verified in Maker Play.)
const fs = require('node:fs');
const path = require('node:path');
const { chunk } = require('./player_skill_lowering.cjs');
const { modules } = require('./player_skill_session_local.cjs');

const root = path.resolve(__dirname, '..');

function parseMonsterCsv(csvPath) {
  const lines = fs.readFileSync(csvPath, 'utf8').replace(/^\uFEFF/, '').trim().split(/\r?\n/);
  const headers = lines[0].split(',');
  return lines.slice(1).map((line) => {
    const cells = line.split(',');
    const row = {};
    headers.forEach((h, i) => { row[h] = cells[i] ?? ''; });
    return row;
  });
}

function luaString(value) {
  return JSON.stringify(String(value));
}

function monsterDataPrelude() {
  const rows = parseMonsterCsv(path.join(root, 'RootDesk/MyDesk/Data/MonsterData.csv'));
  const lines = ['SHIPPED_MONSTERS = {'];
  for (const row of rows) {
    // Match MonsterCatalog.mlua: frame 1 is 0s delay; frames 1..(frame-1) accumulate before impact/effect.
    const impactSec = Math.max(0, Number(row.AttackDamageFrame || 1) - 1) / 60;
    const effectSec = Math.max(0, Number(row.AttackEffectFrame || 1) - 1) / 60;
    lines.push(`  [${luaString(row.MonsterId)}] = {`
      + ` ModelId = ${luaString(row.ModelId)},`
      + ` MonsterId = ${luaString(row.MonsterId)},`
      + ` MonsterName = ${luaString(row.MonsterName)},`
      + ` MonsterType = ${luaString(row.MonsterType)},`
      + ` MaxHp = ${Number(row.MaxHp)},`
      + ` MaxHpGrowthRate = ${Number(row.MaxHpGrowthRate)},`
      + ` MoveSpeed = ${Number(row.MoveSpeed)},`
      + ` AttackDamageMin = ${Number(row.AttackDamageMin)},`
      + ` AttackDamageMax = ${Number(row.AttackDamageMax)},`
      + ` AttackDamageGrowthRate = ${Number(row.AttackDamageGrowthRate)},`
      + ` AttackIntervalSeconds = ${Number(row.AttackIntervalSeconds)},`
      + ` AttackRange = ${Number(row.AttackRange)},`
      + ` AttackRangeY = ${Number(row.AttackRangeY)},`
      + ` ImpactDelaySeconds = ${impactSec},`
      + ` AttackEffectDelaySeconds = ${effectSec},`
      + ` RetargetIntervalSeconds = ${Number(row.RetargetIntervalSeconds)},`
      + ` HitStopDurationSeconds = ${Number(row.HitStopDurationSeconds)},`
      + ` KnockbackDistance = ${Number(row.KnockbackDistance || 0)},`
      + ` ProjectileRUID = ${luaString(row.ProjectileRUID || '')},`
      + ` ProjectileSpeed = ${Number(row.ProjectileSpeed || 0)},`
      + ` StandAnimationRUID = ${luaString(row.StandAnimationRUID || '')},`
      + ` MoveAnimationRUID = ${luaString(row.MoveAnimationRUID || '')},`
      + ` AttackAnimationRUID = ${luaString(row.AttackAnimationRUID || '')},`
      + ` HurtAnimationRUID = ${luaString(row.HurtAnimationRUID || '')},`
      + ` DieAnimationRUID = ${luaString(row.DieAnimationRUID || '')},`
      + ` AttackEffectRUID = ${luaString(row.AttackEffectRUID || '')},`
      + ` HitEffectRUID = ${luaString(row.HitEffectRUID || '')},`
      + ` AttackSoundRUID = ${luaString(row.AttackSoundRUID || '')},`
      + ` HurtSoundRUID = ${luaString(row.HurtSoundRUID || '')},`
      + ` DieSoundRUID = ${luaString(row.DieSoundRUID || '')},`
      + ` AttackAnimationDurationSeconds = 0.5,`
      + ` HitAnimationDurationSeconds = 0.3`
      + ' },');
  }
  lines.push('}');
  return `${lines.join('\n')}\n`;
}

if (require.main === module) {
  process.stdout.write(require('./refactor_fixture.cjs').fixture());
  process.stdout.write(monsterDataPrelude());
  process.stdout.write(chunk(modules, ['player_skill_session_fixture.lua', 'realtime_trial_integration_rules.lua']));
}

module.exports = { monsterDataPrelude };
