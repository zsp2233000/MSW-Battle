// Maker-free check of the player skills inside the production BattleSession (#135). Run (use `set -o pipefail` in Bash):
//   node tests/player_skill_session_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// The production Lua bodies of BattleSession, BattleView, PlayerSkillCaster, PlayerSkillCatalog, MonsterLevelStorage and MonsterProgression run against fake
// users, fake battle units that take the damage they are handed, an in-memory storage and the shipped SkillData.csv. The slow, stun and knockback
// scenarios (#138, #139, #140) also run the shipped BattleUnit, BattleUnitMotion and BattleAttackComposition, with only the native attack, collider overlap
// and the RectTile body (velocity times SpeedFactor, no tile stop of its own) faked. StepSimulation, QueueDamage,
// QueueSkillHit, ResolveDamageBatch, NotifyDeath, the cast entry, the settlement of monster experience and the cast effect are the shipped ones; only the
// monsters' attacks are scripted (they call the same QueueDamage the native HitEvent handler calls). This is not Maker; the Maker probe
// (player_skill_runtime_probe.lua) plays real matches.
const { chunk } = require('./player_skill_lowering.cjs');

const modules = [
  ['PlayerSkillCatalog'], ['PlayerSkillCaster'], ['SkillWireCodec'], ['PlayerSkillBarState'], ['PlayerSkillInput'], ['PlayerSkillLoadout'], ['MonsterProgression'], ['MonsterLevelStorage'], ['PlayerEconomyRules'], ['PlayerEconomyStorage'], ['BattleSession'], ['RealtimeTrialConfig', 'TestBattle'], ['RealtimeTrialAI', 'TestBattle'], ['TestBattleRoom', 'TestBattle'], ['MatchedBattle', 'Matchmaking'], ['BattleUnit'], ['BattleUnitMotion'], ['AttackGeometry'], ['BattleAttackComposition'], ['BattleView'], ['FormationMapLayout', 'Formations'], ['FormationSchema', 'Formations'], ['FormationHandoff', 'Formations'],
];

function run(rules, selectedModules = modules) {
  process.stdout.write(require('./refactor_fixture.cjs').fixture());
  process.stdout.write(chunk(selectedModules, ['player_skill_session_fixture.lua', rules]));
}

if (require.main === module) run('player_skill_session_rules.lua');
module.exports = { run, modules };
