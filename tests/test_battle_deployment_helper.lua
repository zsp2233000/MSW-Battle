-- Shared Maker/local deployment helper for GM TestBattle client probes (#150).
-- Drives only the authored GM UI controls (Left/Right/Start, Cards, HandleBattlefieldClick, RightClick)
-- and waits boundedly on replicated BattleSession/TestBattleRoom/BattleUnit state.
do
    local M = {}
    local STEP_SECONDS = 0.05
    local DEFAULT_TIMEOUT_SECONDS = 8
    local DEFAULT_TOLERANCE = 0.15

    local function formatPoint(x, y)
        return string.format("(%.2f, %.2f)", x or 0, y or 0)
    end

    local function resolveTimeoutSeconds(ctx, seconds)
        if seconds ~= nil then return seconds end
        if ctx ~= nil and ctx.timeoutSeconds ~= nil then return ctx.timeoutSeconds end
        return DEFAULT_TIMEOUT_SECONDS
    end

    function M.await(ctx, description, predicate, seconds)
        local limitSeconds = resolveTimeoutSeconds(ctx, seconds)
        local steps = math.max(1, math.ceil(limitSeconds / STEP_SECONDS))
        for _ = 1, steps do
            if predicate() then return true end
            wait(STEP_SECONDS)
        end
        if predicate() then return true end
        local detail = type(description) == "function" and description() or tostring(description)
        error(detail, 2)
    end

    function M.click(entity, label)
        assert(isvalid(entity), (label or "button") .. " entity is invalid")
        assert(entity.EnabledInHierarchy, (label or entity.Name) .. " is not enabled in hierarchy")
        assert(isvalid(entity.ButtonComponent) and entity.ButtonComponent.Enable,
            (label or entity.Name) .. " ButtonComponent is disabled")
        entity:SendEvent(ButtonClickEvent())
    end

    function M.control(ctx, name)
        local child = ctx.dock:GetChildByName(name)
        assert(isvalid(child), "missing Deployment/" .. tostring(name))
        return child
    end

    function M.summaryText(ctx)
        local summary = M.control(ctx, "Summary")
        return summary.TextGUIRendererComponent and summary.TextGUIRendererComponent.Text or ""
    end

    local function readUnitSnapshot(unit)
        local ok, snap = pcall(function()
            if not isvalid(unit) or not isvalid(unit.Entity) or not isvalid(unit.Entity.TransformComponent) then
                return nil
            end
            local order = unit.DeploymentOrder
            local monsterId = unit.MonsterId
            local faction = unit.Faction
            local level = unit.Level
            local hp = unit.Hp
            local maxHp = unit.MaxHp
            local pos = unit.Entity.TransformComponent.WorldPosition
            if type(order) ~= "number" or order <= 0
                or type(monsterId) ~= "string" or monsterId == ""
                or (faction ~= "PLAYER" and faction ~= "ENEMY")
                or type(level) ~= "number"
                or type(hp) ~= "number" or hp <= 0
                or type(maxHp) ~= "number"
                or unit.IsDead == true
                or unit.Entity.Enable == false
                or pos == nil then
                return nil
            end
            if type(unit.IsAlive) == "function" and not unit:IsAlive() then
                return nil
            end
            return {
                unit = unit,
                order = order,
                monsterId = monsterId,
                faction = faction,
                level = level,
                hp = hp,
                maxHp = maxHp,
                x = pos.x,
                y = pos.y,
            }
        end)
        if not ok then return nil end
        return snap
    end

    function M.unitSnapshots(ctx, faction)
        local entries = {}
        for _, unit in ipairs(ctx.map:GetChildComponentsByTypeName("script.BattleUnit", false) or {}) do
            local snap = readUnitSnapshot(unit)
            if snap ~= nil and (faction == nil or snap.faction == faction) then
                table.insert(entries, snap)
            end
        end
        table.sort(entries, function(a, b) return a.order < b.order end)
        return entries
    end

    function M.units(ctx, faction)
        local found = {}
        for _, snap in ipairs(M.unitSnapshots(ctx, faction)) do
            table.insert(found, snap.unit)
        end
        return found
    end

    local function describeFactionUnits(ctx, faction)
        local list = M.unitSnapshots(ctx, faction)
        if #list == 0 then return "none" end
        local parts = {}
        for _, snap in ipairs(list) do
            table.insert(parts, tostring(snap.monsterId) .. "@" .. formatPoint(snap.x, snap.y))
        end
        return table.concat(parts, ", ")
    end

    function M.formatDiagnostic(ctx, prefix, faction, monsterId, x, y, extra)
        local factionLabel = (faction ~= nil and faction ~= "") and tostring(faction) or "UNSELECTED"
        local parts = {
            prefix,
            "faction=" .. factionLabel,
            "monster=" .. tostring(monsterId or ""),
        }
        if x ~= nil and y ~= nil then
            table.insert(parts, "spot=" .. formatPoint(x, y))
        end
        table.insert(parts, "phase=" .. tostring(ctx.battle.Phase))
        table.insert(parts, "counts=" .. tostring(ctx.battle.PlayerAlive) .. "/" .. tostring(ctx.battle.EnemyAlive))
        table.insert(parts, "feedback=" .. tostring(ctx.room.DeploymentFeedback))
        if faction == "PLAYER" or faction == "ENEMY" then
            table.insert(parts, "units=" .. describeFactionUnits(ctx, faction))
        else
            table.insert(parts, "left=" .. describeFactionUnits(ctx, "PLAYER"))
            table.insert(parts, "right=" .. describeFactionUnits(ctx, "ENEMY"))
        end
        if extra ~= nil and extra ~= "" then
            table.insert(parts, extra)
        end
        return table.concat(parts, " ")
    end

    function M.catalogOptions(ctx)
        if ctx.room.DeploymentCatalog == "" then return {} end
        return _HttpService:JSONDecode(ctx.room.DeploymentCatalog) or {}
    end

    function M.resolveMonsterOption(ctx, monsterIdOrLabel)
        for _, option in ipairs(M.catalogOptions(ctx)) do
            if option.id == monsterIdOrLabel or option.label == monsterIdOrLabel then
                return option
            end
        end
        return nil
    end

    function M.resolveMonsterId(ctx, monsterIdOrLabel)
        local option = M.resolveMonsterOption(ctx, monsterIdOrLabel)
        return option and option.id or tostring(monsterIdOrLabel), option
    end

    function M.cards(ctx)
        local container = M.control(ctx, "Cards")
        local template = container:GetChildByName("Template")
        assert(isvalid(template) and not template.Enable, "Deployment/Cards/Template must exist and remain disabled")
        local result = {}
        for _, child in ipairs(container.Children:ToTable()) do
            if isvalid(child) and child.Name ~= "Template" and child.Enable and child.EnabledInHierarchy then
                table.insert(result, child)
            end
        end
        return result
    end

    function M.findCard(ctx, monsterIdOrLabel)
        local option = M.resolveMonsterOption(ctx, monsterIdOrLabel)
        local targetLabel = option and option.label or monsterIdOrLabel
        for _, card in ipairs(M.cards(ctx)) do
            local label = card.TextGUIRendererComponent and card.TextGUIRendererComponent.Text or ""
            if label == targetLabel then
                return card, option
            end
        end
        for _, card in ipairs(M.cards(ctx)) do
            local label = card.TextGUIRendererComponent and card.TextGUIRendererComponent.Text or ""
            if string.find(label, targetLabel, 1, true) then
                return card, option
            end
        end
        return nil, option
    end

    function M.selectedCard(ctx)
        local chosen = nil
        for _, card in ipairs(M.cards(ctx)) do
            local selected = card:GetChildByName("Selected")
            if isvalid(selected) and selected.EnabledInHierarchy then
                assert(chosen == nil, "multiple deployment cards highlighted simultaneously")
                chosen = card
            end
        end
        return chosen
    end

    function M.connect(options)
        options = options or {}
        assert(Environment:IsMakerPlay(), "Maker only")
        local player = _UserService.LocalPlayer
        assert(isvalid(player) and player.CurrentMapName == "testbattle", "run inside testbattle")
        local map = player.CurrentMap
        local battle = map:GetComponent("script.BattleSession")
        local room = map:GetComponent("script.TestBattleRoom")
        assert(isvalid(battle) and isvalid(room), "testbattle components missing")
        local ctx = {
            player = player,
            map = map,
            battle = battle,
            room = room,
            ui = _TestBattleUI,
            dock = nil,
            timeoutSeconds = options.timeoutSeconds or DEFAULT_TIMEOUT_SECONDS,
            tolerance = options.tolerance or DEFAULT_TOLERANCE,
        }
        M.await(ctx, function()
            return "testbattle deployment not ready: state=" .. tostring(room.SessionState)
                .. " phase=" .. tostring(battle.Phase)
                .. " gen=" .. tostring(battle.SessionGeneration)
        end, function()
            local dock = _EntityService:GetEntityByPath("/ui/TestBattleGroup/Deployment")
            if not (room.SessionState == "READY" and battle.Phase == "DEPLOYMENT" and battle.SessionGeneration > 0
                and room.DeploymentCatalog ~= "" and isvalid(dock) and dock.EnabledInHierarchy) then
                return false
            end
            ctx.dock = dock
            local cards = dock:GetChildByName("Cards")
            if not isvalid(cards) then return false end
            for _, child in ipairs(cards.Children:ToTable()) do
                if isvalid(child) and child.Name ~= "Template" and child.Enable and child.EnabledInHierarchy then
                    return true
                end
            end
            return false
        end)
        return ctx
    end

    function M.selectSide(ctx, faction)
        assert(faction == "PLAYER" or faction == "ENEMY", "unknown faction: " .. tostring(faction))
        local sideButton = M.control(ctx, faction == "PLAYER" and "Left" or "Right")
        M.click(sideButton, faction)
        ctx.activeFaction = faction
        if M.selectedCard(ctx) ~= nil then
            local expectedLabel = faction == "PLAYER" and "左方部署" or "右方部署"
            M.await(ctx, function()
                return M.formatDiagnostic(ctx, "timeout waiting for side selection UI", faction, "", nil, nil,
                    "summary=" .. M.summaryText(ctx))
            end, function()
                return string.find(M.summaryText(ctx), expectedLabel, 1, true) ~= nil
            end)
        else
            wait(STEP_SECONDS)
        end
    end

    function M.selectCard(ctx, monsterIdOrLabel)
        local card, option = M.findCard(ctx, monsterIdOrLabel)
        local monsterId = option and option.id or tostring(monsterIdOrLabel)
        assert(isvalid(card), M.formatDiagnostic(ctx, "card not found in Deployment/Cards",
            ctx.activeFaction, monsterId, nil, nil, ""))
        M.click(card, "Card(" .. monsterId .. ")")
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for card highlight",
                ctx.activeFaction, monsterId, nil, nil, "summary=" .. M.summaryText(ctx))
        end, function()
            local selected = card:GetChildByName("Selected")
            return isvalid(selected) and selected.EnabledInHierarchy and M.selectedCard(ctx) == card
        end)
        return card, option
    end

    local function countForFaction(ctx, faction)
        return faction == "PLAYER" and ctx.battle.PlayerAlive or ctx.battle.EnemyAlive
    end

    local function findMatchIndex(snapList, used, monsterId, x, y, tolerance)
        local tolSq = tolerance * tolerance
        for idx, snap in ipairs(snapList) do
            if not used[idx] and snap.monsterId == monsterId then
                local dx, dy = snap.x - x, snap.y - y
                if dx * dx + dy * dy <= tolSq then
                    return idx
                end
            end
        end
        return nil
    end

    function M.verifyRoster(ctx, faction, expectedEntries)
        local list = M.unitSnapshots(ctx, faction)
        if #list ~= #expectedEntries then return false end
        if countForFaction(ctx, faction) ~= #expectedEntries then return false end
        local used = {}
        for _, entry in ipairs(expectedEntries) do
            local monsterId = M.resolveMonsterId(ctx, entry.monster)
            local idx = findMatchIndex(list, used, monsterId, entry.x, entry.y, ctx.tolerance)
            if idx == nil then return false end
            local snap = list[idx]
            if snap.level ~= 1 or snap.hp ~= snap.maxHp then return false end
            used[idx] = true
        end
        return true
    end

    function M.placeUnit(ctx, faction, monsterIdOrLabel, x, y, existingEntries)
        M.selectSide(ctx, faction)
        local _, option = M.selectCard(ctx, monsterIdOrLabel)
        local monsterId = option and option.id or tostring(monsterIdOrLabel)
        local beforeUnits = M.unitSnapshots(ctx, faction)
        local expected = {}
        if existingEntries ~= nil then
            for _, item in ipairs(existingEntries) do table.insert(expected, item) end
        else
            for _, snap in ipairs(beforeUnits) do
                table.insert(expected, { monster = snap.monsterId, x = snap.x, y = snap.y })
            end
        end
        table.insert(expected, { monster = monsterId, x = x, y = y })
        ctx.ui:HandleBattlefieldClick(x, y)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for placed unit", faction, monsterId, x, y,
                "expectedCount=" .. tostring(#expected) .. " replicated=" .. tostring(#M.units(ctx, faction)))
        end, function()
            return M.verifyRoster(ctx, faction, expected)
        end)
        return expected
    end

    function M.clickField(ctx, x, y)
        ctx.ui:HandleBattlefieldClick(x, y)
    end

    function M.expectFeedback(ctx, status, seconds, diag)
        if type(seconds) == "table" and diag == nil then
            diag = seconds
            seconds = nil
        end
        M.await(ctx, function()
            local d = diag or {}
            return M.formatDiagnostic(ctx, "timeout waiting for deployment feedback=" .. tostring(status),
                d.faction ~= nil and d.faction or ctx.activeFaction,
                d.monster or "", d.x, d.y, "")
        end, function()
            return ctx.room.DeploymentFeedback == status
        end, seconds)
    end

    function M.isUnarmed(ctx)
        return M.selectedCard(ctx) == nil and string.find(M.summaryText(ctx), "左鍵選取移位", 1, true) ~= nil
    end

    function M.cancelPreview(ctx, x, y)
        local beforeLeft = countForFaction(ctx, "PLAYER")
        local beforeRight = countForFaction(ctx, "ENEMY")
        ctx.ui:RightClick(x or 0, y or 0)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for preview cancel",
                ctx.activeFaction, "", x, y, "summary=" .. M.summaryText(ctx))
        end, function()
            return M.isUnarmed(ctx)
        end)
        assert(countForFaction(ctx, "PLAYER") == beforeLeft and countForFaction(ctx, "ENEMY") == beforeRight,
            M.formatDiagnostic(ctx, "cancelPreview altered deployed counts",
                ctx.activeFaction, "", x, y, "before=" .. tostring(beforeLeft) .. "/" .. tostring(beforeRight)))
    end

    function M.ensureUnarmed(ctx)
        if not M.isUnarmed(ctx) then
            M.cancelPreview(ctx, 0, 0)
        end
    end

    local function snapshotEntriesExceptSpot(ctx, faction, monsterId, targetX, targetY)
        local list = M.unitSnapshots(ctx, faction)
        local tolSq = ctx.tolerance * ctx.tolerance
        local matchedIdx = nil
        local bestDist = tolSq
        for idx, snap in ipairs(list) do
            if snap.monsterId == monsterId then
                local dx, dy = snap.x - targetX, snap.y - targetY
                local dist = dx * dx + dy * dy
                if dist <= bestDist then
                    matchedIdx = idx
                    bestDist = dist
                end
            end
        end
        assert(matchedIdx ~= nil, M.formatDiagnostic(ctx, "target unit not found at spot", faction, monsterId, targetX, targetY, ""))
        local remaining = {}
        for idx, snap in ipairs(list) do
            if idx ~= matchedIdx then
                table.insert(remaining, { monster = snap.monsterId, x = snap.x, y = snap.y })
            end
        end
        return remaining
    end

    function M.selectUnitAt(ctx, faction, monsterIdOrLabel, x, y)
        local monsterId = M.resolveMonsterId(ctx, monsterIdOrLabel)
        snapshotEntriesExceptSpot(ctx, faction, monsterId, x, y)
        M.ensureUnarmed(ctx)
        ctx.ui:HandleBattlefieldClick(x, y)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for unit move selection", faction, monsterId, x, y,
                "summary=" .. M.summaryText(ctx))
        end, function()
            return string.find(M.summaryText(ctx), "左鍵移到新站位", 1, true) ~= nil
        end)
    end

    function M.moveUnit(ctx, faction, monsterIdOrLabel, fromX, fromY, toX, toY)
        local monsterId = M.resolveMonsterId(ctx, monsterIdOrLabel)
        local expected = snapshotEntriesExceptSpot(ctx, faction, monsterId, fromX, fromY)
        table.insert(expected, { monster = monsterId, x = toX, y = toY })
        M.selectUnitAt(ctx, faction, monsterId, fromX, fromY)
        ctx.ui:HandleBattlefieldClick(toX, toY)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for moved unit", faction, monsterId, toX, toY,
                "from=" .. formatPoint(fromX, fromY))
        end, function()
            return M.verifyRoster(ctx, faction, expected)
        end)
        M.ensureUnarmed(ctx)
    end

    function M.removeUnitAt(ctx, faction, monsterIdOrLabel, x, y)
        local monsterId = M.resolveMonsterId(ctx, monsterIdOrLabel)
        local expected = snapshotEntriesExceptSpot(ctx, faction, monsterId, x, y)
        M.ensureUnarmed(ctx)
        ctx.ui:RightClick(x, y)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for unit removal", faction, monsterId, x, y,
                "expectedRemaining=" .. tostring(#expected))
        end, function()
            return M.verifyRoster(ctx, faction, expected)
        end)
    end

    function M.clickStart(ctx)
        local startBtn = M.control(ctx, "Start")
        M.click(startBtn, "Deployment/Start")
    end

    function M.configureTeams(ctx, spec)
        local leftEntries = spec.left or {}
        local rightEntries = spec.right or {}
        local deployedLeft = {}
        for _, item in ipairs(leftEntries) do
            deployedLeft = M.placeUnit(ctx, "PLAYER", item.monster, item.x, item.y, deployedLeft)
        end
        local deployedRight = {}
        for _, item in ipairs(rightEntries) do
            deployedRight = M.placeUnit(ctx, "ENEMY", item.monster, item.x, item.y, deployedRight)
        end
        M.ensureUnarmed(ctx)
        M.await(ctx, function()
            return M.formatDiagnostic(ctx, "timeout waiting for configured teams readiness", "PLAYER/ENEMY", "", nil, nil,
                "leftExpected=" .. tostring(#leftEntries) .. " rightExpected=" .. tostring(#rightEntries))
        end, function()
            local start = M.control(ctx, "Start")
            return M.verifyRoster(ctx, "PLAYER", leftEntries)
                and M.verifyRoster(ctx, "ENEMY", rightEntries)
                and (#leftEntries == 0 or #rightEntries == 0 or start.ButtonComponent.Enable)
        end)
    end

    if _TestBattleUI ~= nil and _TestBattleUI._T ~= nil then
        _TestBattleUI._T._probeDeployHelper = M
    end
end
