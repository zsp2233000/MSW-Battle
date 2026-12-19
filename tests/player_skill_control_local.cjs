// The real simulation is needed here for native-movement and attack timing boundaries.
const { run, modules } = require('./player_skill_session_local.cjs');
const unrelated = new Set(['PlayerSkillBarState', 'PlayerSkillInput', 'TestBattleRoom', 'FormationSchema', 'FormationHandoff']);
run('player_skill_control_rules.lua', modules.filter(([name]) => !unrelated.has(name)));
