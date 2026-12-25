// node tests/battle_projection_local.cjs | npm exec --package=fengari-node-cli@0.1.0 -- fengari -
const fs = require('node:fs');
const path = require('node:path');
const { lowerMlua } = require('./test_battle_local.cjs');

const scripts = [
  'Combat/BattleSession', 'Combat/BattleView', 'Combat/BattleHPBar', 'Combat/BattleHitEffectPresentation',
  'Combat/BattleProjectilePresentation', 'TestBattle/RealtimeTrialConfig', 'TestBattle/RealtimeTrialAI',
  'TestBattle/TestBattleRoom', 'Formations/FormationMapLayout',
];
const prelude = `
function Vector2(x, y) return { x = x, y = y } end
function Vector3(x, y, z) return { x = x, y = y, z = z } end
function Color(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function isvalid(value) return value ~= nil and not value.destroyed end
function log() end
`;
process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write([
  prelude,
  ...scripts.map(script => lowerMlua(`RootDesk/MyDesk/${script}.mlua`)),
  'local ok, failure = xpcall(function()',
  fs.readFileSync(path.join(__dirname, 'battle_projection_rules.lua'), 'utf8'),
  'end, debug.traceback)',
  'if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end',
].join('\n'));
