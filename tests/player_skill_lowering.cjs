// Shared by player_skill_local.cjs and player_skill_session_local.cjs (#135): lowers production mLua scripts to plain Lua for fengari and builds the chunk a
// rules file runs in. The shipped SkillData.csv is read here and handed to the rules as data, so the expected values in the rules are literals from the
// ticket and never recomputed from the table. Only the declaration lines are lowered; every method body is the production text.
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

const luaString = (value) => JSON.stringify(value);

function skillTable(file) {
  const csv = read(file).replace(/^\uFEFF/, '').trim().split('\n').map(line => line.split(','));
  const columns = csv[0];
  const rows = csv.slice(1).map(cells => `{ ${columns.map((name, i) => `[${luaString(name)}] = ${luaString(cells[i] || '')}`).join(', ')} }`);
  return `{ columns = { ${columns.map(luaString).join(', ')} }, rows = { ${rows.join(', ')} } }`;
}

// modules: [name] or [name, folder]; rules: the file next to this one that holds the checks.
function chunk(modules, rules) {
  const files = Array.isArray(rules) ? rules : [rules];
  return `local ok, failure = xpcall(function()
Vector2 = function(x, y) return { x = x, y = y } end
Vector3 = function(x, y, z) return { x = x, y = y, z = z } end
SHIPPED = ${skillTable('../RootDesk/MyDesk/Data/SkillData.csv')}
SLOW_TEST = ${skillTable('fixtures/PlayerSkillSlowTestData.csv')}
STUN_TEST = ${skillTable('fixtures/PlayerSkillStunTestData.csv')}
${modules.map(([name, folder]) => load(name, folder)).join('\n')}
${read('player_skill_support.lua')}
do\n${files.map(read).join('\n')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`;
}

module.exports = { chunk, load };
