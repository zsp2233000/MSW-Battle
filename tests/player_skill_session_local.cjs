// Maker-free check of the player skills inside the production BattleSession (#135). Run (use `set -o pipefail` in Bash):
//   node tests/player_skill_session_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// The production Lua bodies of BattleSession, PlayerSkillCaster and PlayerSkillCatalog run against fake users, fake battle units that take the damage they are
// handed and the shipped PlayerSkillData.csv. StepSimulation, QueueDamage, QueueSkillDamage, ResolveDamageBatch, NotifyDeath and the cast entry are the
// shipped ones; only the monsters' attacks are scripted (they call the same QueueDamage the native HitEvent handler calls). This is not Maker; the Maker
// probe (player_skill_runtime_probe.lua) plays real matches.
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

const csv = read('../RootDesk/MyDesk/Data/PlayerSkillData.csv').replace(/^\uFEFF/, '').trim().split('\n').map(line => line.split(','));
const luaString = (value) => JSON.stringify(value);
const columns = csv[0];
const rows = csv.slice(1).map(cells => `{ ${columns.map((name, i) => `[${luaString(name)}] = ${luaString(cells[i] || '')}`).join(', ')} }`);
const shipped = `{ columns = { ${columns.map(luaString).join(', ')} }, rows = { ${rows.join(', ')} } }`;

process.stdout.write(`local ok, failure = xpcall(function()
Vector2 = function(x, y) return { x = x, y = y } end
SHIPPED = ${shipped}
${['PlayerSkillCatalog', 'PlayerSkillCaster', 'BattleSession'].map(name => load(name)).join('\n')}
do\n${read('player_skill_session_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
