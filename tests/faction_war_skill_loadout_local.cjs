// Maker-free integration check for #157 Faction War entry, guard/real matches, and combat loadouts. Run:
//   node tests/faction_war_skill_loadout_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { chunk } = require('./player_skill_lowering.cjs');

const body = chunk([
  ['SkillWireCodec'],
  ['PlayerSkillCatalog'],
  ['PlayerEconomyRules'],
  ['PlayerEconomyStorage'],
  ['PlayerSkillLoadout'],
  ['PlayerSkillManagement'],
  ['PlayerSkillCaster'],
  ['PlayerSkillBarState'],
  ['PlayerSkillInput'],
  ['MonsterProgression'],
  ['MonsterLevelStorage'],
  ['BattleUnit'],
  ['BattleUnitMotion'],
  ['BattleAttackComposition'],
  ['BattleView'],
  ['BattleSession'],
  ['FormationMapLayout', 'Formations'],
  ['FormationSchema', 'Formations'],
  ['FormationHandoff', 'Formations'],
  ['FactionWarTownDocument', 'Formations'],
  ['FactionWar', 'Formations'],
  ['FactionWarGuard', 'Formations'],
  ['FactionWarAttack', 'Formations'],
  ['FactionWarMap', 'Formations'],
  ['FactionWarMapSession', 'Formations'],
  ['FactionWarMapUI', 'Formations'],
  ['MatchFlowState', 'Matchmaking'],
  ['MatchRuntime', 'Matchmaking'],
  ['MatchQueueLocal', 'Matchmaking'],
  ['MatchFlow', 'Matchmaking'],
  ['MatchFlowInput', 'Matchmaking'],
  ['MatchedBattle', 'Matchmaking'],
], 'faction_war_skill_loadout_rules.lua');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(body.replace(
  'Vector2 = function(x, y)',
  'Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end\nVector2 = function(x, y)'
));
