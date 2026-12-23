// Maker-free integration check for #156 matched battle skill loadouts. Run:
//   node tests/matched_skill_loadout_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { chunk } = require('./player_skill_lowering.cjs');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(chunk([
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
  ['MatchFlowState', 'Matchmaking'],
  ['MatchRuntime', 'Matchmaking'],
  ['MatchQueueLocal', 'Matchmaking'],
  ['MatchFlow', 'Matchmaking'],
  ['MatchFlowInput', 'Matchmaking'],
  ['MatchedBattle', 'Matchmaking'],
], 'matched_skill_loadout_rules.lua'));
