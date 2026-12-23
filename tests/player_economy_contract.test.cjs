const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #161: mesos kill settlement, single CAS economy document, result screen status/award, and town-only HUD balance.
const read = (path) => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`(?:method \\w+|handler) ${name}\\([^]*?(?=\\n(?:    |\\t)(?:@|method|handler)|\\nend)`))?.[0] || '';
const stripComments = (source) => source.split(/\r?\n/).filter((line) => !line.trim().startsWith('--')).join('\n');

function worldRect(builder, path) {
  const parts = path.split('/').filter(Boolean);
  let cur = '';
  let rect = { minX: -960, minY: -540, maxX: 960, maxY: 540 };
  for (const part of parts) {
    cur = cur ? `${cur}/${part}` : part;
    const t = builder.getComponent(cur, 'MOD.Core.UITransformComponent');
    const pw = rect.maxX - rect.minX;
    const ph = rect.maxY - rect.minY;
    const size = t.RectSize || { x: 0, y: 0 };
    const pivot = t.Pivot || { x: 0.5, y: 0.5 };
    const amin = t.AnchorsMin || { x: 0.5, y: 0.5 };
    const amax = t.AnchorsMax || { x: 0.5, y: 0.5 };
    const pos = t.anchoredPosition || { x: 0, y: 0 };
    if (amin.x === 0 && amin.y === 0 && amax.x === 1 && amax.y === 1) continue;
    const ax = rect.minX + amin.x * pw + pos.x;
    const ay = rect.minY + amin.y * ph + pos.y;
    const minX = ax - size.x * pivot.x;
    const minY = ay - size.y * pivot.y;
    rect = { minX, minY, maxX: minX + size.x, maxY: minY + size.y };
  }
  return rect;
}
const overlaps = (a, b) => a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY;

test('#161 single versioned CAS economy document with 0 default, 1..10 skill levels, and 4,000 byte limit', () => {
  const rules = read('RootDesk/MyDesk/Combat/PlayerEconomyRules.mlua');
  const storage = read('RootDesk/MyDesk/Combat/PlayerEconomyStorage.mlua');
  assert.match(rules, /property integer DefaultMesos = 0/);
  assert.match(rules, /property integer MinSkillLevel = 1/);
  assert.match(rules, /property integer MaxSkillLevel = 10/);
  assert.match(rules, /property integer HumanKillReward = 10/);
  assert.match(rules, /property integer GuardKillReward = 5/);
  assert.match(rules, /property integer MaxSettledHistory = 20/);
  assert.match(rules, /property integer MaxDocumentBytes = 4000/);
  assert.match(rules, /schema = 1/);
  assert.match(storage, /property string StorageKey = "PlayerEconomyV1"/);
  assert.match(storage, /"schema":1/);
  assert.match(storage, /_FormationStorage:Mutate\(/);
  assert.doesNotMatch(storage, /_FormationService\.StorageKey|SetAndWait|SetAsync/);
  assert.match(body(storage, 'Read'), /InvalidStatus/);
  assert.match(body(storage, 'Decide'), /if document == nil then return \{ failed = true \} end/);
  assert.match(rules, /method any ApplySettlement\(/);
  assert.match(storage, /_PlayerEconomyRules:ApplySettlement\(/);
  assert.match(storage, /self:AnnounceUpdated\(operation\.profile\)/);
  assert.match(body(storage, 'Decide'), /MaxDocumentBytes/);
});

test('#161 MatchedBattle settles mesos once for enemy kills, skips guards, resends on reconnect, and cleans up on teardown', () => {
  const matched = read('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua');
  const settle = body(matched, 'SettleEconomy');
  assert.match(settle, /if self\._T\.economyReport ~= nil/);
  assert.match(settle, /_FactionWarGuard:IsGuardProfile\(battle\.AwayProfile\)/);
  assert.match(settle, /report\.deaths\.ENEMY, isGuardOpponent/);
  assert.match(settle, /report\.deaths\.PLAYER, false/);
  assert.match(body(matched, 'OnUpdate'), /self:SettleEconomy\(battle\)/);
  assert.match(body(matched, 'StartMatch'), /self:SettleEconomy\(battle\)/);
  assert.match(body(matched, 'PublishReceipts'), /self:ReceiveMesosResult\(mesosReceipt, userId\)/);
  assert.match(body(matched, 'HandleResultReconnect'), /self\._T\.mesosSent\[profile\] = nil/);
  assert.match(body(matched, 'OnEndPlay'), /_PlayerEconomyStorage:Finish\(operation, "FAILED"\)/);
  assert.match(matched, /method boolean IsCurrentLocalReceipt\(table receipt\)/);
  const receipt = body(matched, 'MesosReceipt');
  assert.match(receipt, /gained = operation\.gained, mesos = mesos \}/);
  assert.match(receipt, /operation\.status == "SAVED" and operation\.mesos or nil/);
  assert.doesNotMatch(receipt, /kills/);
  assert.match(body(matched, 'ReceiveMesosResult'), /receipt\.status == "PENDING"/);
  assert.match(read('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua'), /@ExecSpace\("Client"\)\n    method void ReceiveMesosResult\(table receipt\)/);
});

test('#161 battle result window shows mesos award/status only in matched mode and binds the node UUID', () => {
  const bg = UIBuilder.read('ui/BattleGroup.ui');
  const nodePath = 'BattleResultPanel/Window/MesosResult';
  const node = bg.find(nodePath);
  assert.ok(node, 'MesosResult exists inside BattleResultPanel/Window');
  assert.equal(node.jsonString.enable, false, 'hidden until a matched result displays');
  assert.ok(bg.hasComponent(nodePath, 'MOD.Core.TextGUIRendererComponent'));
  const iconPath = `${nodePath}/Icon`;
  const icon = bg.getComponent(iconPath, 'MOD.Core.SpriteGUIRendererComponent');
  assert.ok(icon, 'MesosResult/Icon exists');
  assert.equal(icon.ImageRUID.DataId, '184093654538492ea60617c0e3dd5c51');
  assert.equal(icon.Type, 0, 'static coin uses Simple sprite type');
  assert.equal(icon.PreserveSprite, 0, 'fit the square bounds without applying the item sprite offset');
  const coinSize = bg.getComponent(iconPath, 'MOD.Core.UITransformComponent').RectSize;
  assert.equal(coinSize.x, coinSize.y, 'square coin stays proportional');
  assert.equal(icon.RaycastTarget, false);
  assert.deepEqual(icon.Color, { r: 1, g: 1, b: 1, a: 1 }, 'no dark skin tint on custom coin icon');

  const windowRect = worldRect(bg, 'BattleResultPanel/Window');
  const mesosRect = worldRect(bg, nodePath);
  const matchRetRect = worldRect(UIBuilder.read('ui/MatchGroup.ui'), 'BattleResult');
  assert.ok(mesosRect.minX >= windowRect.minX && mesosRect.maxX <= windowRect.maxX, 'fits horizontally inside Window');
  assert.ok(mesosRect.maxY <= -61, 'pill clears Window visible bottom border (uiY=-61)');
  assert.ok(mesosRect.minY >= matchRetRect.maxY - 12, 'pill clears MatchGroup/BattleResult visible top border (uiY=-122)');
  for (const sibling of ['PlayerStat', 'EnemyStat']) {
    assert.equal(overlaps(mesosRect, worldRect(bg, `BattleResultPanel/Window/${sibling}`)), false, `does not overlap ${sibling}`);
  }
  assert.ok(bg.hasComponent(nodePath, 'MOD.Core.SpriteGUIRendererComponent'), 'MesosResult renders its own Cardgame pill backdrop');

  const controller = read('RootDesk/MyDesk/Combat/BattleUIController.mlua');
  assert.ok(controller.includes(`property Entity mesosResult = "${bg.getId(nodePath)}"`), 'BattleUIController binds MesosResult UUID');
  const render = body(controller, 'RenderMesosResult');
  assert.match(render, /if mode ~= "MATCHED" or self\.OwnResult == "" then/);
  assert.match(render, /本場獲得楓幣 /);
  assert.match(render, /楓幣結算處理中…/);
  assert.match(render, /楓幣結算失敗/);
});

test('#161 AbsentResult, lobby, sim, and battle HUD never display mesos balances', () => {
  const absentUi = UIBuilder.read('ui/AbsentResultGroup.ui');
  const absentNames = absentUi.listEntities().map((e) => e.name).join(' ');
  assert.doesNotMatch(absentNames, /meso|楓幣/i);
  assert.doesNotMatch(stripComments(read('RootDesk/MyDesk/Matchmaking/AbsentResult.mlua')), /meso|楓幣/i);
  assert.doesNotMatch(stripComments(read('RootDesk/MyDesk/Matchmaking/AbsentResultUI.mlua')), /meso|楓幣/i);

  const bg = UIBuilder.read('ui/BattleGroup.ui');
  const battleHudNames = bg.listEntities().filter((e) => e.path.includes('/BattleHud')).map((e) => e.name).join(' ');
  assert.doesNotMatch(battleHudNames, /meso|楓幣/i);

  for (const file of ['ui/FormationGroup.ui', 'ui/TestBattleGroup.ui']) {
    const names = UIBuilder.read(file).listEntities().map((e) => e.name).join(' ');
    assert.doesNotMatch(names, /meso|楓幣/i, `${file} carries no mesos balance node`);
  }
});

test('#161 town mesos HUD sits standalone at bottom-right and leaves TownHUD compact without overlapping UI or reserved zones', () => {
  const fwg = UIBuilder.read('ui/FactionWarGroup.ui');
  const mapUi = UIBuilder.read('ui/WorldMapGroup.ui');
  const gmUi = UIBuilder.read('ui/GMPanelGroup.ui');
  const entryUi = UIBuilder.read('ui/SkillManagementEntryGroup.ui');

  assert.equal(fwg.find('TownHUD').jsonString.enable, false, 'TownHUD hidden outside the four towns');
  for (const oldChild of ['TownHUD/Mesos', 'TownHUD/MesosIcon', 'TownHUD/MesosDivider']) {
    assert.equal(fwg.find(oldChild), null, `${oldChild} is moved out of TownHUD`);
  }
  const hudRect = worldRect(fwg, 'TownHUD');
  assert.equal(hudRect.maxX - hudRect.minX, 484, 'TownHUD restored to compact title width');
  assert.equal(hudRect.maxY - hudRect.minY, 64, 'TownHUD keeps title height');
  const strengthRect = worldRect(fwg, 'TownHUD/Strength');
  assert.equal(strengthRect.maxX - strengthRect.minX, 456, 'TownHUD/Strength restored to original width');

  const mesosHud = fwg.find('MesosHUD');
  assert.ok(mesosHud, 'MesosHUD exists as a standalone panel');
  assert.equal(mesosHud.jsonString.enable, false, 'MesosHUD hidden outside the four towns');
  assert.ok(fwg.find('MesosHUD/Value'), 'MesosHUD/Value exists');
  assert.ok(fwg.hasComponent('MesosHUD/Value', 'MOD.Core.TextGUIRendererComponent'));

  const mesosTransform = fwg.getComponent('MesosHUD', 'MOD.Core.UITransformComponent');
  assert.equal(mesosTransform.AlignmentOption, 8, 'MesosHUD anchors bottom-right');
  const mesosHudRect = worldRect(fwg, 'MesosHUD');
  const iconRect = worldRect(fwg, 'MesosHUD/Icon');
  const mesosRect = worldRect(fwg, 'MesosHUD/Value');
  const iconSprite = fwg.getComponent('MesosHUD/Icon', 'MOD.Core.SpriteGUIRendererComponent');
  assert.ok(iconSprite, 'MesosHUD/Icon exists');
  assert.equal(iconSprite.ImageRUID.DataId, '184093654538492ea60617c0e3dd5c51');
  assert.equal(iconSprite.Type, 0);
  assert.equal(iconSprite.PreserveSprite, 0, 'center the coin independently of its asset pivot');
  assert.equal(iconRect.maxX - iconRect.minX, iconRect.maxY - iconRect.minY, 'square coin stays proportional');
  assert.equal(iconSprite.RaycastTarget, false);
  assert.deepEqual(iconSprite.Color, { r: 1, g: 1, b: 1, a: 1 }, 'no dark skin tint on custom coin icon');

  assert.ok(iconRect.minX >= mesosHudRect.minX && iconRect.maxX <= mesosHudRect.maxX, 'Icon fits inside MesosHUD width');
  assert.ok(mesosRect.minX >= mesosHudRect.minX && mesosRect.maxX <= mesosHudRect.maxX, 'Value fits inside MesosHUD width');
  assert.ok(mesosRect.minY >= mesosHudRect.minY && mesosRect.maxY <= mesosHudRect.maxY, 'Value fits inside MesosHUD height');
  assert.ok(mesosRect.maxX - mesosRect.minX >= 180, 'Value label fits full safe integer balances with BestFit');
  assert.equal(overlaps(iconRect, mesosRect), false, 'MesosHUD/Icon and MesosHUD/Value do not overlap');
  const mesosText = fwg.getComponent('MesosHUD/Value', 'MOD.Core.TextGUIRendererComponent');
  assert.equal(mesosText.Overflow, 1, 'MesosHUD/Value clips safely with ellipsis if needed');
  assert.ok(mesosText.MinSize <= 14, 'MesosHUD/Value shrinks down for very long balances');
  assert.ok(mesosHud.jsonString.displayOrder < fwg.find('TeamPreview').jsonString.displayOrder, 'MesosHUD sits below modal overlays');

  for (const [label, rect] of [
    ['TownHUD', hudRect],
    ['TownHUD/Notice', worldRect(fwg, 'TownHUD/Notice')],
    ['SiegePanel', worldRect(fwg, 'SiegePanel')],
    ['TeamButton', worldRect(fwg, 'TeamButton')],
    ['WorldMapGroup/OpenButton', worldRect(mapUi, 'OpenButton')],
    ['GMPanelGroup/TownEntry', worldRect(gmUi, 'TownEntry')],
    ['SkillManagementEntryGroup/TownOpen', worldRect(entryUi, 'TownOpen')],
    ['MSW top-left reserved', { minX: -960, minY: 370, maxX: -700, maxY: 540 }],
    ['MSW top-right reserved', { minX: 740, minY: 410, maxX: 960, maxY: 540 }],
  ]) {
    assert.equal(overlaps(mesosHudRect, rect), false, `MesosHUD does not overlap ${label}`);
    if (label !== 'TownHUD') {
      assert.equal(overlaps(hudRect, rect), false, `TownHUD does not overlap ${label}`);
    }
  }

  const fw = read('RootDesk/MyDesk/Formations/FactionWar.mlua');
  const fwUi = read('RootDesk/MyDesk/Formations/FactionWarUI.mlua');
  assert.match(body(fw, 'RequestTownStatus'), /self:RequestTownMesosFor\(player, userId, town, profile\)/);
  assert.match(body(fw, 'RequestTownMesosFor'), /_PlayerEconomyStorage:Read\(profile/);
  assert.match(body(fw, 'RequestTownMesosFor'), /self\._T\.mesosSeq/);
  assert.match(body(fw, 'RequestTownMesosFor'), /if \(self\._T\.mesosSeq\[userId\] or 0\) ~= seq or not self:StillIn\(player, userId, town\) then return end/);
  assert.match(fw, /handler HandleRoomPlayerEconomyUpdated\(PlayerEconomyUpdatedEvent event\)/);
  assert.match(fw, /handler HandleInstancePlayerEconomyUpdated\(PlayerEconomyUpdatedEvent event\)/);
  assert.match(fw, /@ExecSpace\("Client"\)\n    method void ReceiveTownMesos\(string town, string mesos\)/);
  assert.match(body(fwUi, 'SyncTownPanel'), /self:Ui\("MesosHUD"\)/);
  assert.match(body(fwUi, 'SyncTownPanel'), /mesos\.Enable ~= visible then mesos:SetEnable\(visible\)/);
  assert.match(body(fwUi, 'EnterMap'), /self:ShowTownMesos\(name, "讀取中"\)/);
  assert.match(body(fwUi, 'ShowTownMesos'), /self:Ui\("MesosHUD\/Value"\)/);
  assert.match(body(fwUi, 'ShowTownMesos'), /"楓幣 " \.\. mesos/);
});

test('#161 test battle map does not attach MatchedBattle so it cannot settle mesos', () => {
  const { MapBuilder } = require('../.agents/skills/msw-general/scripts/map/msw_map_builder.cjs');
  const testMap = MapBuilder.read('map/testbattle.map');
  const hasMatched = testMap.listEntities().some((e) => (e.componentNames || '').includes('MatchedBattle'));
  assert.equal(hasMatched, false, 'testbattle.map never runs MatchedBattle settlement');
});
