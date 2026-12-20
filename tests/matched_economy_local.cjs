// Maker-free check of MatchedBattle mesos settlement, reconnect resend, and FactionWar town balance read (#161). Run:
//   node tests/matched_economy_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { load } = require('./player_skill_lowering.cjs');
const read = (path) => readFileSync(join(__dirname, path), 'utf8').replace(/\r\n/g, '\n');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(`local ok, failure = xpcall(function()
${load('FormationSchema', 'Formations')}
${load('PlayerEconomyRules', 'Combat')}
${load('PlayerEconomyStorage', 'Combat')}
${load('MatchedBattle', 'Matchmaking')}
${load('FactionWar', 'Formations')}
do\n${read('matched_economy_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
