-- Run on the Maker client while standing in a town. Synthetic replies exercise the real UI without writing storage.
local ok, failure = pcall(function()
    local ui, session = _FactionWarMapUI, _FactionWarMapSession
    local origin = _UserService.LocalPlayer.CurrentMapName
    assert(_FactionWarMapSession:CanOpenMap(), "enter a town first")
    local target = origin == "gushan" and "zuoying" or "gushan"
    local doc, name = _FactionWarTownDocument, _FactionWarTownDocument.TownNames[target]
    local rows = "Overlay/Window/Side/Rows/"
    local function board(owner, strength)
        local towns = {}
        for _, id in ipairs(doc.TownOrder) do
            table.insert(towns, { id = id, owner = id == target and owner or "A",
                strength = id == target and strength or 100, capital = doc:IsCapital(id) })
        end
        return { towns = towns, links = {{ a = origin, b = target }} }
    end
    local function text(path) return ui:Ui(path).TextGUIRendererComponent.Text end
    local function reply(snapshot, targets)
        ui:ShowSelect(origin, "READY", { town = origin, faction = "A" }, targets, snapshot)
    end
    if session:View().open then ui:Close() end
    local before = board("B", 80)
    reply(before, {{ town = target }})
    assert(ui:Ui("Overlay").Enable and session:View().mode == "select" and text(rows .. target .. "/Value") == "80/100")
    ui:ReceiveViewFaction("B")
    assert(session:View().faction == "A", "late view faction cannot replace selection faction")
    ui:SetMapView(4, Vector2(0, 0))
    assert(session:View().zoom == 4, "zoom updates the same state")
    local path = ui.ViewPath .. "/Content/Links/Link1"
    local first, second = ui:Ui(path .. "/First"), ui:Ui(path .. "/Second")
    assert(first.Enable and second.Enable, "opposing linked towns split the bar")
    local function share()
        local a, b = first.UITransformComponent.RectSize.x, second.UITransformComponent.RectSize.x
        return a / (a + b)
    end
    assert(math.abs(share() - 100 / 180) < 0.001, "initial frontage")
    ui:Pick(target)
    assert(ui:Ui("Confirm").Enable and text("Confirm/Window/Target") == "目標城 <color=#D64A3D>" .. name .. "</color>　兵力 80 / 100")
    local damage = board("B", 60)
    ui:ShowBoard(damage.towns, damage.links)
    assert(text(rows .. target .. "/Value") == "60/100" and math.abs(share() - 100 / 160) < 0.001)
    assert(text("Confirm/Window/Target"):find("60 / 100", 1, true) and not session:View().refreshing)

    local flipped = board("A", 100)
    -- Drive the relist decision directly, then supply its answer; no actual attack, and no dependency on the stored board.
    assert(session:ObserveBoard(flipped.towns, flipped.links, true, DateTime.UtcNow.Elapsed), "capture requests a relist")
    reply(flipped, {})
    assert(not ui:Ui("Confirm").Enable and not second.Enable and text(rows .. target .. "/Value") == "100/100")
    assert(text("Overlay/Window/Side/Notice") == "<color=#4580E0>" .. name .. "</color> 已不能進攻")
    assert(session:ObserveBoard(before.towns, before.links, true, DateTime.UtcNow.Elapsed), "a second ownership change requests a relist")
    ui:Close()
    ui:Open()
    reply(flipped, {})
    assert(ui:Ui("Overlay").Enable and session:View().mode == "view" and not ui:Ui("Confirm").Enable,
        "late relist must not turn a reopened view into selection")
    ui:Close()
    log("[VRF][FactionWarProjectionProbe] MAP PASS rows, links, confirmation, capture notice and late relist")

    local absent = _AbsentResultUI
    local popup, warPath = absent:Ui("Popup"), "Popup/Window/War/"
    local receipt = { status = "SAVED", origin = "zuoying", target = "gushan", originAfter = 90, targetBefore = 10,
        targetAfter = 100, capturedTown = "gushan", conclusion = "奪城：鼓山 改為 A 方" }
    local view = doc:PresentResult(receipt)
    assert(view.rows[1] == "<color=#4580E0>左營</color>　兵力 — → 90")
    -- Feed the battle renderer the same receipt a matched room would send. Its UI nodes are real.
    local live = _BattleUIController
    local profile = _UserService.LocalPlayer.PlayerComponent.ProfileCode
    local matchKey = "projection-probe"
    receipt.profile, receipt.matchId, receipt.revision = profile, matchKey, 1
    local matched = { WarResultReceipt = receipt }
    local battle = { MatchKey = matchKey, BattleMode = function() return "MATCHED" end }
    local map = { GetFirstChildComponentByTypeName = function() return matched end }
    local previous = live.OwnResult
    live.OwnResult = "WIN"
    live:RenderWarResult(battle, map, profile)
    assert(live.warResult.Enable and live.warOrigin.Enable and live.warTarget.Enable)
    absent:Render(popup, { kind = "WAR", id = matchKey, result = "WIN", war = receipt })
    assert(popup.Enable and absent:Ui(warPath .. "Origin").TextGUIRendererComponent.Text == view.rows[1])
    assert(absent:Ui(warPath .. "Target").TextGUIRendererComponent.Text == "<color=#D64A3D>鼓山</color>　兵力 10 → 100")
    assert(absent:Ui(warPath .. "Conclusion").TextGUIRendererComponent.Text == "奪城：<color=#4580E0>鼓山</color> 改為 A 方")
    for _, field in ipairs({ { live.warOrigin, "Origin" }, { live.warTarget, "Target" }, { live.warConclusion, "Conclusion" } }) do
        assert(field[1].TextGUIRendererComponent.Text == absent:Ui(warPath .. field[2]).TextGUIRendererComponent.Text,
            "both renderers show identical " .. field[2])
    end
    local pending = { profile = profile, matchId = matchKey, revision = 2, status = "PENDING", conclusion = "戰果結算中…" }
    local pendingMap = { GetFirstChildComponentByTypeName = function() return { WarResultReceipt = pending } end }
    live.OwnResult = "WIN"
    live:RenderWarResult(battle, pendingMap, profile)
    assert(live.warResult.Enable and not live.warOrigin.Enable and not live.warTarget.Enable
        and live.warConclusion.TextGUIRendererComponent.Text == pending.conclusion, "live result uses the pending layout")
    absent:Render(popup, { kind = "WAR", id = matchKey, result = "WIN", war = pending })
    assert(not absent:Ui(warPath .. "Origin").Enable and not absent:Ui(warPath .. "Target").Enable)
    assert(absent:Ui(warPath .. "Conclusion").TextGUIRendererComponent.Text == pending.conclusion)
    live.OwnResult = "WIN"
    live:RenderWarResult(battle, pendingMap, "another-profile")
    assert(not live.warResult.Enable, "the battle window hides another profile's receipt")
    live.OwnResult = previous
    popup:SetEnable(false)
    log("[VRF][FactionWarProjectionProbe] BOTH_RESULT_SCREENS_PASS saved capture, missing strength and pending layout")
end)
if not ok then log_error("[VRF][FactionWarProjectionProbe] FAIL " .. tostring(failure)) end
