// Load real policies before each scenario supplies its engine ports. Only the
// asynchronous byte operations vary (held writes, stale reads, lost replies).
const { load } = require('./player_skill_lowering.cjs');
const modules = {
  Formations: ['DocumentCodes', 'NativeDocumentStorage', 'FormationStorage', 'MemoryDocumentStorage', 'StorageFaults',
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
    for _, name in ipairs({ "Write", "Swap" }) do
        local write = port[name]
        if write then
            port[name] = function(self, owner, key, expected, raw, done)
                write(self, owner, key, expected, raw, function(code, retained)
                    done(_DocumentCodes:Status(code), retained)
                end)
            end
        end
    end
    function port:Read(owner, key, done)
        read(self, owner, key, function(code, loadedKey, raw)
            done(_DocumentCodes:ReadStatus(code, raw), loadedKey, raw)
        end)
    end
    return setmetatable(port, { __index = storagePolicy })
end
`;
}
module.exports = { fixture };
