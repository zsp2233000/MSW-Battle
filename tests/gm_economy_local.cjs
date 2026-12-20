// Run the public GM commands against real document locks, codec and audit ring.
const { readFileSync } = require('node:fs');
const { load } = require('./player_skill_lowering.cjs');
const read = name => readFileSync(__dirname + '/' + name, 'utf8');
process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(`local ok, failure = xpcall(function()
${read('json_codec_support.lua')}
${load('FormationSchema', 'Formations')}
${load('PlayerEconomyRules')}
${load('PlayerEconomyStorage')}
${load('GMOperationLog', 'GM')}
${load('GMCommandService', 'GM')}
${read('gm_economy_rules.lua')}
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
