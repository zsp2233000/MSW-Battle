// Maker-free check of MatchedBattle mesos settlement, reconnect resend, and FactionWar town balance read (#161). Run:
//   node tests/matched_economy_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { load } = require('./player_skill_lowering.cjs');
const read = (path) => readFileSync(join(__dirname, path), 'utf8').replace(/\r\n/g, '\n');

const loadTab = (name, folder = 'Combat') => read(`../RootDesk/MyDesk/${folder}/${name}.mlua`)
  .replace(/^@(?:Logic|Component)\nscript .* extends (?:Logic|Component)\n/, `_${name} = { _T = {} }\n`)
  .replace(/^\t@\w+\([^\n]*\)\n/gm, '')
  .replace(/^\t(?:@\w+ )?property (?:Color|table|Entity|string|integer|number|boolean|any) (\w+ = .+)(?:\n\t\t.+\n\t\})?/gm, (match, decl) => {
    if (match.includes('\n')) return `_${name}.${decl.split('=')[0].trim()} = {}`;
    return `_${name}.${decl}`;
  })
  .replace(/^\t(?:method \w+ |handler )(\w+)\(([^)]*)\)$/gm, (_, method, params) =>
    `function _${name}:${method}(${params.replace(/\b\w+ (\w+)/g, '$1')})`)
  .replace(/\tmethod void UpdateCardLevelUps\(\)[\s\S]*?\n\tend/, 'function _BattleUIController:UpdateCardLevelUps() end')
  .replace(/function _BattleUIController:UpdateCardLevelUps\(\)[\s\S]*?\n\tend/, 'function _BattleUIController:UpdateCardLevelUps() end')
  .replace(/\nend\s*$/, '\n');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(`local ok, failure = xpcall(function()
Vector2 = function(x, y) return { x = x, y = y } end
Vector3 = function(x, y, z) return { x = x, y = y, z = z } end
Color = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end
${read('json_codec_support.lua')}
${load('FormationSchema', 'Formations')}
${load('PlayerEconomyRules', 'Combat')}
${load('PlayerEconomyStorage', 'Combat')}
${load('MatchedBattle', 'Matchmaking')}
${loadTab('BattleUIController', 'Combat')}
${load('FactionWar', 'Formations')}
${load('FactionWarUI', 'Formations')}
do\n${read('matched_economy_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
