// Maker-free check of PlayerEconomyRules and PlayerEconomyStorage (#161). Run:
//   node tests/player_economy_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
// Uses the real FormationStorage CAS, MemoryDocumentStorage, StorageFaults, and a real JSON encoder/decoder
// so byte lengths, empty JSON shapes, integer formatting, and corrupt-byte fail-closed paths are verified end-to-end.
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { load } = require('./player_skill_lowering.cjs');
const read = (path) => readFileSync(join(__dirname, path), 'utf8').replace(/\r\n/g, '\n');

process.stdout.write(require('./refactor_fixture.cjs').fixture());
process.stdout.write(`local ok, failure = xpcall(function()
${read('json_codec_support.lua')}
${load('FormationSchema', 'Formations')}
${load('PlayerEconomyRules', 'Combat')}
${load('PlayerEconomyStorage', 'Combat')}
${load('SkillUpgrade', 'Formations')}
do\n${read('player_economy_rules.lua')}\nend
end, debug.traceback)
if not ok then io.stderr:write(failure, "\\n"); os.exit(1) end\n`);
