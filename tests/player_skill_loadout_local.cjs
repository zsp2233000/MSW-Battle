// node tests/player_skill_loadout_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { chunk } = require('./player_skill_lowering.cjs');
process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(chunk([['PlayerEconomyRules'], ['PlayerSkillCatalog'], ['SkillWireCodec'], ['PlayerSkillLoadout']], 'player_skill_loadout_rules.lua'));
