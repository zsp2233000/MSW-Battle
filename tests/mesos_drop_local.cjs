// Maker-free check of mesos drop tier mapping, viewer/mode boundaries, mirroring, tween lifecycle, and cleanup (#162). Run:
//   node tests/mesos_drop_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { load } = require('./player_skill_lowering.cjs');
const read = (path) => readFileSync(join(__dirname, path), 'utf8').replace(/\r\n/g, '\n');

process.stdout.write(`local ok, failure = xpcall(function()
Vector2 = function(x, y) return { x = x, y = y } end
Vector3 = function(x, y, z) return { x = x, y = y, z = z } end
Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
EaseType = { Linear = 0, QuadEaseIn = 2 }
FontStyleType = { Normal = 0, Bold = 1 }
TextHorizontalAlignmentOption = { Center = 2 }
TextVerticalAlignmentOption = { Middle = 512 }
TextOverflowMode = { Overflow = 0 }
${load('FormationMapLayout', 'Formations')}
${load('PlayerEconomyRules', 'Combat')}
${load('BattleView', 'Combat')}
${load('BattleSession', 'Combat')}
do\n${read('mesos_drop_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
