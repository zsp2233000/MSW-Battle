// Maker-free check of the player skills (#135). Run (use `set -o pipefail` in Bash):
//   node tests/player_skill_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// The production Lua bodies of PlayerSkillCatalog and PlayerSkillCaster run against a fake dataset and a small fake battlefield that applies the damage it is
// handed (player_skill_rules.lua; the lowering and the shipped table come from player_skill_lowering.cjs). This is not Maker; player_skill_runtime_probe.lua
// drives the same entry in a real match, and player_skill_session_local.cjs runs the production BattleSession around it.
const { chunk } = require('./player_skill_lowering.cjs');

process.stdout.write(chunk([['PlayerEconomyRules'], ['PlayerSkillCatalog'], ['PlayerSkillCaster'], ['SkillWireCodec'], ['PlayerSkillBarState'], ['BattleView'], ['FormationMapLayout', 'Formations']], 'player_skill_rules.lua'));
