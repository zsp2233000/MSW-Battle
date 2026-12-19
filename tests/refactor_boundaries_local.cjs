// Pipe to Fengari like the other *_local suites. No Maker or native storage.
const { chunk } = require('./player_skill_lowering.cjs');
process.stdout.write(chunk([
  ...['DocumentCodes', 'NativeDocumentStorage', 'FormationStorage', 'MemoryDocumentStorage', 'StorageFaults',
    'FormationHandoff', 'StandbyGuard', 'OverlayCoordinator', 'PlayerControlLeases']
    .map(name => [name, 'Formations']),
  ['MatchRuntime', 'Matchmaking'], ['GMOperationLog', 'GM'], ['GMCommandService', 'GM'], ['GMPanelText', 'GM'],
  ['PlayerSkillLoadout'], ['PlayerSkillManagementState'],
], 'refactor_boundaries_rules.lua'));
