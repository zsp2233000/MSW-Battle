// node tests/placement_preview_local.cjs | npm exec --package=fengari-node-cli@0.1.0 -- fengari -
const fs = require('node:fs');
const path = require('node:path');
const { lowerMlua } = require('./test_battle_local.cjs');
const scripts = ['Combat/AttackGeometry', 'Formations/PlacementPreview', 'Formations/FormationMapLayout', 'TestBattle/TestBattleRoom'];
process.stdout.write([
  ...scripts.map(name => lowerMlua(`RootDesk/MyDesk/${name}.mlua`)),
  'local ok, failure = xpcall(function()',
  fs.readFileSync(path.join(__dirname, 'placement_preview_rules.lua'), 'utf8'),
  'end, debug.traceback)',
  'if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end',
].join('\n'));
