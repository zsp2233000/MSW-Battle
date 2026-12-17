// Load real policies before each scenario supplies its engine ports. Only the
// asynchronous byte operations vary (held writes, stale reads, lost replies).
const { load } = require('./player_skill_lowering.cjs');
const modules = {
  Formations: ['DocumentCodes', 'FormationStorage', 'MemoryDocumentStorage', 'StorageFaults',
    'StandbyGuard', 'OverlayCoordinator', 'PlayerControlLeases'],
  Combat: ['PlayerSkillManagementState'],
  Matchmaking: ['MatchRuntime'],
};

function fixture() {
  return Object.entries(modules).flatMap(([folder, names]) =>
    names.map(name => load(name, folder))).join('\n') + `
log = print
log_error = print
_StandbyGuard:OnBeginPlay()
local storagePolicy = _FormationStorage
function documentFixture(port)
    local read = port.Read
    port._T = {}
    function port:Read(owner, key, done)
        read(self, owner, key, function(code, loadedKey, raw)
            local status = self:IsMissing(code, raw) and "MISSING" or _DocumentCodes:Status(code)
            done(code, loadedKey, raw, status)
        end)
    end
    return setmetatable(port, { __index = storagePolicy })
end
`;
}
module.exports = { fixture };
