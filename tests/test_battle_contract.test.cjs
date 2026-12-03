const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = path.resolve(__dirname, '..');
const { MapBuilder } = require(path.join(root, '.agents/skills/msw-general/scripts/map/msw_map_builder.cjs'));
const { UIBuilder } = require(path.join(root, '.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs'));

const read = (rel) => fs.readFileSync(path.join(root, rel), 'utf8').replace(/\r?\n/g, '\n');
const body = (source, name) => {
  const m = source.match(new RegExp(`method \\w+ ${name}\\([^)]*\\)([\\s\\S]*?)\\n    end\\b`));
  assert.ok(m, `${name} method exists`);
  return m[1];
};

test('testbattle.map clones RectTile terrain as an isolated instance map without legacy deployment or fixed enemies', () => {
  const template = MapBuilder.read(path.join(root, 'map/template.map'));
  const battle = MapBuilder.read(path.join(root, 'map/testbattle.map'));
  const tInfo = template.getMapInfo();
  const bInfo = battle.getMapInfo();

  assert.equal(bInfo.TileMapMode, 1);
  assert.equal(bInfo.IsInstanceMap, true);
  assert.equal(battle.build().Usage, 1, 'Maker-registered instance map can be used by CreateInstanceRoom');
  assert.equal(bInfo.tileCount, tInfo.tileCount);
  assert.equal(battle.getTiles().length, template.getTiles().length);

  const rootEntity = battle.listEntities().find((e) => e.path === '/maps/testbattle');
  assert.ok(rootEntity, '/maps/testbattle root exists');
  for (const comp of ['script.BattleSession', 'script.BattleFixedCamera', 'script.BattleView', 'script.TestBattleRoom']) {
    assert.ok(rootEntity.componentNames.includes(comp), `missing ${comp}`);
  }
  for (const forbidden of ['script.LegacyBattleDeployment', 'script.BattleDeploymentInput']) {
    assert.ok(!rootEntity.componentNames.includes(forbidden), `unexpected ${forbidden}`);
  }
  const bs = battle.component('/maps/testbattle', 'script.BattleSession');
  assert.equal(bs.RequireMatchedFormations, false);

  const names = battle.listEntities().map((e) => e.name);
  assert.ok(names.includes('BattleCameraAnchor'));
  assert.ok(names.includes('RectTileMap'));
  assert.equal(names.some((n) => n.startsWith('M1_Enemy')), false, 'no pre-placed M1_Enemy* entities');
});

test('old POC lobby entry is removed and RequestTravel rejects testbattle and instance rooms', () => {
  const formationUi = UIBuilder.read(path.join(root, 'ui/FormationGroup.ui'));
  assert.equal(formationUi.find('Lobby/Legacy'), null);

  const lobby = read('RootDesk/MyDesk/Formations/FormationLobby.mlua');
  assert.doesNotMatch(lobby, /Lobby\/Legacy/);
  assert.match(lobby, /player\.CurrentMapName == "testbattle"/);

  const fService = read('RootDesk/MyDesk/Formations/FormationService.mlua');
  const travel = body(fService, 'RequestTravel');
  assert.match(travel, /destination ~= "formationlobby" and destination ~= "formationsim"/);
  assert.match(travel, /_RoomService:IsInstanceRoom\(\)/);
  assert.match(travel, /player\.CurrentMapName == "testbattle"/);

  assert.match(body(fService, 'GetCatalog'), /\/maps\/testbattle/);
  assert.match(body(read('RootDesk/MyDesk/Formations/FormationMapLayout.mlua'), 'ReferenceTiles'), /\/maps\/testbattle/);
  assert.match(body(read('RootDesk/MyDesk/Combat/BattleSession.mlua'), 'InitializeTestBattle'), /SessionGeneration/);
});

test('TestBattleService enforces server GM identity, standby state, room isolation, and zero persistent writes', () => {
  const src = read('RootDesk/MyDesk/TestBattle/TestBattleService.mlua');
  assert.equal((src.match(/@ExecSpace\("Server"\)/g) || []).length, 1);
  assert.doesNotMatch(src, /IsMakerPlay|IsMakerEdit|IsPublishedPlay/);
  assert.doesNotMatch(src, /_DataStorageService|_FormationStorage|_MonsterLevelStorage|_FormationHandoff:Reserve|_FormationHandoff:Commit|_MatchFlow:Queue/);

  const validate = body(src, 'ValidateEnter');
  assert.match(validate, /_GMCommandService:IsGM\(profile\)/);
  for (const guard of [
    '_RoomService:IsInstanceRoom\\(\\)',
    '"formationsim"',
    '"matchprobe"',
    'self\\.TestBattleMapName',
    'self\\.LobbyMapName',
    '_FactionWar:IsTown\\(mapName\\)',
    '_MatchFlow:IsOffline\\(userId\\)',
    '_MatchFlow:IsBusyForUser\\(userId\\)',
    '_FormationHandoff:IsLockedForUser\\(userId\\)',
    '_FactionWarAttack:IsEngaged\\(userId\\)',
    '_FactionWarLanding:IsJudging\\(userId\\)',
    '_FormationService:GetSession\\(userId\\)',
  ]) {
    assert.match(validate, new RegExp(guard), `ValidateEnter checks ${guard}`);
  }

  const enter = body(src, 'RequestEnterTestBattle');
  assert.match(enter, /local userId = senderUserId/);
  assert.match(enter, /_RoomService:CreateInstanceRoom\(roomKey/);
  const createPos = enter.indexOf('CreateInstanceRoom(');
  const recheckPos = enter.indexOf('self:ValidateEnter(userId)', createPos);
  const movePos = enter.indexOf('room:MoveUser(', createPos);
  assert.ok(createPos > 0 && recheckPos > createPos && movePos > recheckPos, 're-checks standby state before MoveUser');
  assert.match(body(src, 'ReadSharedVariable'), /_RoomService:GetSharedMemory/);
  assert.match(body(src, 'WriteSharedVariable'), /_RoomService:GetSharedMemory/);
});

test('TestBattleRoom isolates ownership, ejects intruders safely, reclaims rooms, and resolves return destination', () => {
  const src = read('RootDesk/MyDesk/TestBattle/TestBattleRoom.mlua');
  const requests = [...src.matchAll(/@ExecSpace\("Server"\)\s+method void (\w+)\(/g)].map((match) => match[1]);
  assert.deepEqual(requests.sort(), ['RequestDeployment', 'RequestLeave', 'RequestRoundAction']);
  assert.doesNotMatch(src, /IsMakerPlay|IsMakerEdit|IsPublishedPlay|_DataStorageService|_FormationStorage|_MonsterLevelStorage/);

  assert.match(body(src, 'EnsureSessionLoaded'), /not self\._T\.loadingSession or self\._T\.sessionLoaded == true/);
  assert.match(body(src, 'IsAuthorizedUser'), /_GMCommandService:IsGM\(profile\)/);
  assert.match(body(src, 'IsAuthorizedUser'), /userId ~= self\._T\.session\.ownerUserId/);
  assert.doesNotMatch(body(src, 'EjectUser'), /ReclaimSession/);

  const leave = body(src, 'RequestLeave');
  assert.match(leave, /local userId = senderUserId/);
  assert.match(leave, /self:IsAuthorizedUser\(userId\)/);
  assert.match(leave, /self:WriteLobbyReturn\(true\)[^]*_MatchTransfer:MoveToLobby\(userId\)[^]*if not moved then\s+self:WriteLobbyReturn\(false\)/);
  assert.match(leave, /_FactionWarLanding:ResolveTownReturn\(userId, session\.ownerProfile, origin\)/);
  assert.match(leave, /_MatchTransfer:MoveToTown\(userId, destination\)/);
  assert.match(leave, /self:ReclaimSession\(\)/);
  assert.match(body(src, 'OnEndPlay'), /self:ReclaimSession\(\)/);

  const flow = read('RootDesk/MyDesk/Matchmaking/MatchFlow.mlua');
  assert.match(body(flow, 'IsBusyForUser'), /self\._T\.records/);
  assert.match(body(flow, 'PlaceAtLogin'), /_TestBattleService:ConsumeLobbyReturn\(userId\)/);
  for (const name of ['Recover', 'RequestStatus', 'ReturnForUser']) {
    assert.match(body(flow, name), /_RoomService:IsInstanceRoom\(\) and self:MatchMap\(\) == nil/, `${name} ignores non-match instance rooms`);
  }
  const landing = read('RootDesk/MyDesk/Formations/FactionWarLanding.mlua');
  assert.match(body(landing, 'ResolveTownReturn'), /_FactionWarTownDocument:Landing\(faction, origin, board\)/);
});

test('GM panel exposes the test battle entry with full status text, styling, and client-only binding', () => {
  const ui = UIBuilder.read(path.join(root, 'ui/GMPanelGroup.ui'));
  const btnComp = ui.getComponent('Panel/Window/TestBattle', 'MOD.Core.ButtonComponent');
  const btnTransform = ui.getComponent('Panel/Window/TestBattle', 'MOD.Core.UITransformComponent');
  const btnText = ui.getComponent('Panel/Window/TestBattle', 'MOD.Core.TextGUIRendererComponent');
  assert.ok(btnComp, 'Panel/Window/TestBattle button exists');
  assert.ok(btnTransform.RectSize.x >= 88 && btnTransform.RectSize.y >= 88, 'touch target >= 88x88');
  assert.equal(btnText.Text, '測試戰場');

  const panel = read('RootDesk/MyDesk/GM/GMPanel.mlua');
  const testBattleId = ui.getId('Panel/Window/TestBattle');
  assert.match(panel, new RegExp(`property ButtonComponent testBattleButton = "${testBattleId}"`));
  assert.match(body(panel, 'EnterTestBattle'), /_TestBattleService:RequestEnterTestBattle\(\)/);
  assert.match(body(panel, 'ObserveTestBattle'), /status == "NOT_GM"/);
  assert.match(body(panel, 'EnterTestBattle'), /self:ShowTestBattleStatus\("TEST_BATTLE_ENTERING"\)/);
  assert.doesNotMatch(body(panel, 'ShowTestBattleStatus'), /self:Render\(|self\._T\.status\s*=/, 'entry banner does not change the maintenance view or its status');

  const textSrc = read('RootDesk/MyDesk/GM/GMPanelText.mlua');
  const styleSrc = read('RootDesk/MyDesk/GM/GMPanelStyle.mlua');
  const statusCodes = [
    'TEST_BATTLE_ENTERING', 'TEST_BATTLE_BUSY', 'TEST_BATTLE_IN_EDITOR', 'TEST_BATTLE_IN_BATTLE',
    'TEST_BATTLE_INVALID_MAP', 'TEST_BATTLE_MATCH_BUSY', 'TEST_BATTLE_WAR_BUSY',
    'TEST_BATTLE_LANDING_BUSY', 'TEST_BATTLE_FORMATION_BUSY',
    'TEST_BATTLE_UNAVAILABLE', 'TEST_BATTLE_ROOM_FAILED', 'TEST_BATTLE_MOVE_FAILED',
  ];
  for (const code of statusCodes) {
    assert.ok(textSrc.includes(code), `GMPanelText defines ${code}`);
    if (code !== 'TEST_BATTLE_ENTERING') assert.ok(styleSrc.includes(code), `GMPanelStyle defines ${code}`);
  }
});

test('TestBattleGroup.ui and TestBattleUI.mlua expose a client-only leave HUD below AbsentResultGroup', () => {
  const ui = UIBuilder.read(path.join(root, 'ui/TestBattleGroup.ui'));
  const absent = UIBuilder.read(path.join(root, 'ui/AbsentResultGroup.ui'));
  const group = ui.find('/').jsonString['@components'].find((c) => /UIGroup/.test(c['@type']));
  const absentGroup = absent.find('/').jsonString['@components'].find((c) => /UIGroup/.test(c['@type']));
  assert.equal(group.DefaultShow, true);
  assert.ok(group.GroupOrder < absentGroup.GroupOrder, 'draws below AbsentResultGroup');

  assert.equal(ui.find('Hud').jsonString.enable, false);
  const leaveTransform = ui.getComponent('Hud/Leave', 'MOD.Core.UITransformComponent');
  assert.ok(leaveTransform.RectSize.x >= 88 && leaveTransform.RectSize.y >= 88, 'leave button >= 88x88');

  const script = read('RootDesk/MyDesk/TestBattle/TestBattleUI.mlua');
  for (const method of script.matchAll(/method \S+ (\w+)\(/g)) {
    assert.match(script, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\s+method \\S+ ${method[1]}\\(`));
  }
  const bindings = [...script.matchAll(/property (Entity|ButtonComponent|TextGUIRendererComponent) (\w+) = "([^"]*)"/g)];
  assert.equal(bindings.length, 7);
  const hudHeight = ui.getComponent('Hud', 'MOD.Core.UITransformComponent').RectSize.y;
  const hudSpan = (name) => {
    const t = ui.getComponent('Hud/' + name, 'MOD.Core.UITransformComponent');
    assert.ok(t.RectSize.x >= 88 && t.RectSize.y >= 88, name + ' touch target >= 88x88');
    const bottom = t.AnchorsMin.y * hudHeight + t.anchoredPosition.y - t.RectSize.y * t.Pivot.y;
    return { bottom, top: bottom + t.RectSize.y };
  };
  for (const name of ['Stop', 'Replay']) {
    assert.equal(ui.find('Hud/' + name).jsonString.enable, false);
    assert.ok(hudSpan('Leave').bottom - hudSpan(name).top >= 16, name + ' is separated from Leave');
  }
  assert.equal(ui.find('Hud/Edit').jsonString.enable, false);
  assert.ok(hudSpan('Replay').bottom - hudSpan('Edit').top >= 16, 'both result actions have separate touch targets');
  assert.equal(ui.find('Deployment').jsonString.enable, false);
  for (const name of ['Prev', 'Next', 'Left', 'Right', 'Move', 'Remove', 'Start']) {
    const control = ui.getComponent('Deployment/' + name, 'MOD.Core.UITransformComponent');
    assert.ok(control.RectSize.x >= 88 && control.RectSize.y >= 88, name + ' touch target >= 88x88');
  }
  for (const m of bindings) {
    const ent = ui.listEntities().find((e) => ui.getId(e.path) === m[3]);
    assert.ok(ent, `${m[2]} resolves in TestBattleGroup.ui`);
    if (m[1] !== 'Entity') assert.ok(ui.getComponent(ent.path, 'MOD.Core.' + m[1]));
  }
  assert.match(script, /ConnectEvent\(ButtonClickEvent/);
  assert.match(script, /DisconnectEvent\(ButtonClickEvent/);
  assert.match(script, /room:RequestLeave\(\)/);
});

test('Maker probes and README document #146 checks and published smoke disclaimer', () => {
  for (const file of [
    'tests/test_battle_runtime_probe.lua',
    'tests/test_battle_room_runtime_probe.lua',
  ]) {
    const src = read(file);
    assert.match(src, /Environment:IsMakerPlay\(\)/);
    assert.match(src, /\[VRF\]\[TestBattle/);
  }
  assert.match(read('tests/test_battle_client_runtime_probe.lua'), /\[VRF\]\[TestBattleClientProbe\]/);
  const readme = read('tests/README.md');
  assert.match(readme, /#146/);
  assert.match(readme, /test_battle_contract\.test\.cjs/);
  assert.match(readme, /test_battle_local\.cjs/);
  assert.match(readme, /發佈後冒煙|發布後冒煙|不可取代已發布/);
});
