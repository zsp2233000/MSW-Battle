// Maker-free integration check for #157 town skill management and faction war entry. Run:
//   node tests/town_skill_loadout_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { chunk } = require('./player_skill_lowering.cjs');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(chunk([
  ['SkillWireCodec'],
  ['PlayerSkillCatalog'],
  ['PlayerEconomyRules'],
  ['PlayerSkillLoadout'],
  ['PlayerSkillManagement'],
  ['FactionWarTownDocument', 'Formations'],
], 'town_skill_loadout_rules.lua'));
