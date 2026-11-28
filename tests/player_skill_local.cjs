// Maker-free check of the player skills (#135). Run (use `set -o pipefail` in Bash):
//   node tests/player_skill_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// The production Lua bodies of PlayerSkillCatalog and PlayerSkillCaster run against a fake dataset and a small fake battlefield that applies the damage it is
// handed. The shipped PlayerSkillData.csv is read here and given to the rules as data, so the expected values in player_skill_rules.lua are written out as
// literals from the ticket and never recomputed from the table. This is not Maker; player_skill_runtime_probe.lua drives the same entry in a real match.
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const read = (path) => readFileSync(join(__dirname, path), 'utf8').replace(/\r\n/g, '\n');
const load = (name, folder = 'Combat') => read(`../RootDesk/MyDesk/${folder}/${name}.mlua`)
  .replace(/^@(?:Logic|Component)\nscript .* extends (?:Logic|Component)\n/, `_${name} = { _T = {} }\n`)
  .replace(/^    @\w+\([^\n]*\)\n/gm, '')
  .replace(/^    (?:@\w+ )?property \w+ (\w+ = .+)$/gm, `_${name}.$1`)
  .replace(/^    (?:method \w+ |handler )(\w+)\(([^)]*)\)$/gm, (_, method, params) =>
    `function _${name}:${method}(${params.replace(/\b\w+ (\w+)/g, '$1')})`)
  .replace(/\nend\s*$/, '\n');

const csv = read('../RootDesk/MyDesk/Data/PlayerSkillData.csv').replace(/^﻿/, '').trim().split('\n').map(line => line.split(','));
const luaString = (value) => `"${value.replace(/\\/g, '\\\\').replace(/"/g, '\\"')}"`;
const columns = csv[0];
const rows = csv.slice(1).map(cells => `{ ${columns.map((name, i) => `[${luaString(name)}] = ${luaString(cells[i] || '')}`).join(', ')} }`);
const shipped = `{ columns = { ${columns.map(luaString).join(', ')} }, rows = { ${rows.join(', ')} } }`;

process.stdout.write(`local ok, failure = xpcall(function()
SHIPPED = ${shipped}
${['PlayerSkillCatalog', 'PlayerSkillCaster'].map(name => load(name)).join('\n')}
do\n${read('player_skill_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
