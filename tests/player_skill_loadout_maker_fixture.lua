-- Execute in server_main during Maker Play, before opening the skill screen.
-- This creates no dataset entry and uses an isolated per-user key. See tests/README.md for cleanup.
local l = _PlayerSkillLoadout
assert(Environment:IsMakerPlay(), "Maker Play only")
l.StorageKey = "Issue153Probe" .. tostring(math.floor(_UtilLogic.ServerElapsedSeconds))
for _, p in ipairs(_UserService.UserEntities.Values) do
  _TeleportService:TeleportToMapPosition(p, Vector3(0, 0, 0), "formationlobby")
end
local map = _EntityService:GetEntityByPath("/maps/formationlobby")
local catalog = map:GetComponent("script.PlayerSkillCatalog")
local data = _DataService:GetTable("SkillData")
local fixture = {
  Columns = data.Columns,
  GetColumn = function(_, n) return data:GetColumn(n) end,
  GetRowCount = function() return data:GetRowCount()+1 end,
  GetRow = function(_, i)
    if i <= data:GetRowCount() then return data:GetRow(i) end
    return { GetItem = function(_, n)
      if n == "SkillId" then return "fixture_fifth" end
      if n == "DisplayName" then return "測試第五招" end
      if n == "Slot" then return "" end
      return data:GetRow(1):GetItem(n)
    end }
  end
}
assert(catalog:LoadFrom(fixture),catalog.ErrorMessage)
log("[VRF][Issue153] fixture ready key="..l.StorageKey)
