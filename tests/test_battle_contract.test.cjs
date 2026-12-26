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
  assert.match(travel, /_StandbyGuard:BlockedBy\(senderUserId, _StandbyGuard\.TravelAction/);
  assert.match(body(read('RootDesk/MyDesk/Formations/StandbyGuard.mlua'), 'BlockedBy'), /_RoomService:IsInstanceRoom\(\)/);
  assert.match(travel, /player\.CurrentMapName == "testbattle"/);

  assert.match(body(fService, 'GetCatalog'), /self:ResolveCatalog\(false\)/);
  assert.match(body(fService, 'ResolveCatalog'), /\/maps\/testbattle/);
  assert.match(body(read('RootDesk/MyDesk/Formations/FormationMapLayout.mlua'), 'ReferenceTiles'), /\/maps\/testbattle/);
  assert.match(body(read('RootDesk/MyDesk/Combat/BattleSession.mlua'), 'InitializeTestBattle'), /SessionGeneration/);
});

test('TestBattleService enforces server GM identity, standby state, room isolation, and zero persistent writes', () => {
  const src = read('RootDesk/MyDesk/TestBattle/TestBattleService.mlua');
  assert.equal((src.match(/@ExecSpace\("Server"\)/g) || []).length, 1);
  assert.doesNotMatch(src, /IsMakerPlay|IsMakerEdit|IsPublishedPlay/);
  assert.doesNotMatch(src, /_DataStorageService|_FormationStorage|_MonsterLevelStorage|_FormationHandoff:Reserve|_FormationHandoff:Commit|_MatchFlow:Queue/);

  const standby = read('RootDesk/MyDesk/Formations/StandbyGuard.mlua');
  const validate = ['CheckGM','TravelBlock','BlockedBy'].map(name => body(standby, name)).join('\n');
  assert.match(body(standby, 'RunGM'), /self:CheckGM[^]*perform\(lease\)/);
  assert.match(validate, /_GMCommandService:IsGM\(profile or ""\)/);
  for (const guard of [
    '_RoomService:IsInstanceRoom\\(\\)',
    '"formationsim"',
    '"matchprobe"',
    '"testbattle"',
    '"formationlobby"',
    '_FactionWar:IsTown\\(origin\\)',
    '_MatchFlow:IsOffline\\(userId\\)',
    '_MatchFlow:IsBusyForUser\\(userId\\)',
    '_FormationHandoff:IsLockedForUser\\(userId\\)',
    '_FactionWarAttack:IsResolving\\(userId\\)',
    '_FactionWarLanding:IsJudging\\(userId\\)',
    '_FormationService:StandbyBusy\\(userId',
    '_PlayerSkillLoadout:IsBusyForUser\\(userId\\)',
  ]) {
    assert.match(validate, new RegExp(guard), `ValidateEnter checks ${guard}`);
  }

  const enter = body(src, 'RequestEnterTestBattle') + body(src, 'EnterRoom');
  assert.match(enter, /_StandbyGuard:RunGM[^]*self:EnterRoom[^]*local function recheck[^]*:CheckGM[^]*seal.current/);
  assert.match(enter, /local userId = senderUserId/);
  assert.match(enter, /_RoomService:CreateInstanceRoom\(roomKey/);
  const createPos = enter.indexOf('CreateInstanceRoom(');
  const recheckPos = enter.indexOf('blocked = recheck()', createPos);
  const movePos = enter.indexOf('room:MoveUser(', createPos);
  assert.ok(createPos > 0 && recheckPos > createPos && movePos > recheckPos, 're-checks standby state before MoveUser');
  assert.match(body(src, 'ReadSharedVariable'), /_RoomService:GetSharedMemory/);
  assert.match(body(src, 'WriteSharedVariable'), /_RoomService:GetSharedMemory/);
});

test('TestBattleRoom isolates ownership, ejects intruders safely, reclaims rooms, and resolves return destination', () => {
  const src = read('RootDesk/MyDesk/TestBattle/TestBattleRoom.mlua');
  const requests = [...src.matchAll(/@ExecSpace\("Server"\)\s+method void (\w+)\(/g)].map((match) => match[1]);
  assert.deepEqual(requests.sort(), ['RequestDeployment', 'RequestLeave', 'RequestRealtime', 'RequestRoundAction', 'RequestSummon']);
  assert.match(body(src, 'RequestSummon'), /self:Summon\(senderUserId, "PLAYER", monsterId, x, y, generation, sequence\)/);
  assert.match(body(src, 'RequestSummon'), /self\.SummonFeedback = status/);
  assert.doesNotMatch(body(src, 'RequestSummon'), /DeploymentFeedback/, 'in-battle summon feedback stays separate from pre-battle DeploymentFeedback');
  assert.doesNotMatch(src, /property number MidfieldX/, 'midfield X lives in FormationMapLayout, not duplicated in TestBattleRoom');
  assert.match(body(src, 'Summon'), /self:BattleForOwner\(ownerId\)/);
  const realtime = body(src, 'RequestRealtime');
  assert.match(realtime, /BattleForOwner\(senderUserId\)/);
  assert.match(realtime, /battle\.SessionGeneration ~= generation/);
  assert.match(realtime, /not battle:IsDeploymentOpen\(\)/);
  assert.match(realtime, /battle:ValidateRealtimeDeck\(selection\)/);
  assert.doesNotMatch(read('RootDesk/MyDesk/Combat/BattleSession.mlua'), /@ExecSpace\("ServerOnly"\)\s+method string CheckSummonPoint\(/,
    'CheckSummonPoint runs on both client preview and server validation');
  assert.doesNotMatch(src, /@ExecSpace\("ServerOnly"\)\s+method string CheckDeploymentPoint\(/,
    'CheckDeploymentPoint runs on both client preview and server validation');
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
  assert.match(body(flow, 'IsBusyForUser'), /state\.phase ~= nil/);
  assert.match(body(flow, 'PlaceAtLogin'), /_TestBattleService:ConsumeLobbyReturn\(userId\)/);
  for (const name of ['Recover', 'RequestStatus', 'ReturnForUser']) {
    assert.match(body(flow, name), /_MatchRuntime:IsInstanceRoom\(\) and self:MatchMap\(\) == nil/, `${name} ignores non-match instance rooms`);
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
    'TEST_BATTLE_LANDING_BUSY', 'TEST_BATTLE_FORMATION_BUSY', 'TEST_BATTLE_SKILL_BUSY',
    'TEST_BATTLE_UNAVAILABLE', 'TEST_BATTLE_ROOM_FAILED', 'TEST_BATTLE_MOVE_FAILED',
  ];
  for (const code of statusCodes) {
    assert.ok(textSrc.includes(code), `GMPanelText defines ${code}`);
    if (code !== 'TEST_BATTLE_ENTERING') assert.ok(styleSrc.includes(code), `GMPanelStyle defines ${code}`);
  }
});

test('TestBattleGroup.ui and TestBattleUI.mlua expose card deployment, round actions, and leave HUD below AbsentResultGroup', () => {
  const ui = UIBuilder.read(path.join(root, 'ui/TestBattleGroup.ui'));
  const absent = UIBuilder.read(path.join(root, 'ui/AbsentResultGroup.ui'));
  const group = ui.find('/').jsonString['@components'].find((c) => /UIGroup/.test(c['@type']));
  const absentGroup = absent.find('/').jsonString['@components'].find((c) => /UIGroup/.test(c['@type']));
  assert.equal(group.DefaultShow, true);
  assert.equal(group.GroupType, 1);
  assert.ok(group.GroupOrder < absentGroup.GroupOrder, 'draws below AbsentResultGroup');

  const rectInParent = (parentPath, childPath, parentBox) => {
    const parentSize = parentBox
      ? { x: parentBox.width, y: parentBox.height }
      : ui.getComponent(parentPath, 'MOD.Core.UITransformComponent').RectSize;
    const t = ui.getComponent(childPath, 'MOD.Core.UITransformComponent');
    const left = t.AnchorsMin.x === t.AnchorsMax.x
      ? t.AnchorsMin.x * parentSize.x + t.anchoredPosition.x - t.RectSize.x * t.Pivot.x
      : t.AnchorsMin.x * parentSize.x + t.OffsetMin.x;
    const right = t.AnchorsMin.x === t.AnchorsMax.x
      ? left + t.RectSize.x
      : t.AnchorsMax.x * parentSize.x + t.OffsetMax.x;
    const bottom = t.AnchorsMin.y === t.AnchorsMax.y
      ? t.AnchorsMin.y * parentSize.y + t.anchoredPosition.y - t.RectSize.y * t.Pivot.y
      : t.AnchorsMin.y * parentSize.y + t.OffsetMin.y;
    const top = t.AnchorsMin.y === t.AnchorsMax.y
      ? bottom + t.RectSize.y
      : t.AnchorsMax.y * parentSize.y + t.OffsetMax.y;
    return { left, right, bottom, top, width: right - left, height: top - bottom };
  };
  const rectInRoot = (entityPath) => {
    const clean = entityPath === '/' ? '' : entityPath.replace(/^\/ui\/TestBattleGroup\/?/, '');
    if (!clean) {
      const rootSize = ui.getComponent('/', 'MOD.Core.UITransformComponent').RectSize;
      return { left: 0, right: rootSize.x, bottom: 0, top: rootSize.y, width: rootSize.x, height: rootSize.y };
    }
    const parts = clean.split('/');
    let box = rectInRoot('/');
    let current = '/';
    for (const part of parts) {
      const next = current === '/' ? part : `${current}/${part}`;
      const local = rectInParent(current, next, box);
      box = {
        left: box.left + local.left,
        right: box.left + local.right,
        bottom: box.bottom + local.bottom,
        top: box.bottom + local.top,
        width: local.width,
        height: local.height,
      };
      current = next;
    }
    return box;
  };
  const boxesOverlap = (a, b) => !(a.right <= b.left || b.right <= a.left || a.top <= b.bottom || b.top <= a.bottom);
  const assertClickableButton = (entityPath) => {
    const t = ui.getComponent(entityPath, 'MOD.Core.UITransformComponent');
    const btn = ui.getComponent(entityPath, 'MOD.Core.ButtonComponent');
    const sprite = ui.getComponent(entityPath, 'MOD.Core.SpriteGUIRendererComponent');
    assert.ok(t, `${entityPath} has UITransformComponent`);
    assert.ok(t.RectSize.x >= 88 && t.RectSize.y >= 88, `${entityPath} touch target >= 88x88`);
    assert.ok(btn && btn.Enable === true, `${entityPath} ButtonComponent is enabled`);
    assert.ok(sprite && sprite.RaycastTarget === true, `${entityPath} receives raycasts`);
  };
  const assertNonBlocking = (entityPath) => {
    const sprite = ui.getComponent(entityPath, 'MOD.Core.SpriteGUIRendererComponent');
    assert.ok(sprite && sprite.RaycastTarget === false, `${entityPath} does not intercept clicks`);
  };

  for (const hiddenRoot of ['Hud', 'Deployment', 'CursorPreview']) {
    assert.equal(ui.find(hiddenRoot).jsonString.enable, false, `${hiddenRoot} starts hidden`);
  }
  assertNonBlocking('CursorPreview');

  assert.equal(ui.find('Hud/Leave').jsonString.enable, true);
  assertClickableButton('Hud/Leave');
  assertNonBlocking('Hud/Frame');
  assertNonBlocking('Hud/Status');
  const frameOrder = ui.find('Hud/Frame').jsonString.displayOrder;
  for (const name of ['Stop', 'Replay', 'Edit']) {
    assert.equal(ui.find('Hud/' + name).jsonString.enable, false, `Hud/${name} starts hidden`);
    assertClickableButton('Hud/' + name);
    assert.ok(ui.find('Hud/' + name).jsonString.displayOrder > frameOrder, `Hud/${name} draws above Hud/Frame`);
  }
  assert.ok(ui.find('Hud/Leave').jsonString.displayOrder > frameOrder, 'Hud/Leave draws above Hud/Frame');

  const leaveBox = rectInParent('Hud', 'Hud/Leave');
  for (const name of ['Stop', 'Replay']) {
    const box = rectInParent('Hud', 'Hud/' + name);
    assert.ok(leaveBox.bottom - box.top >= 16, name + ' is separated from Leave');
  }
  const replayBox = rectInParent('Hud', 'Hud/Replay');
  const editBox = rectInParent('Hud', 'Hud/Edit');
  assert.ok(replayBox.bottom - editBox.top >= 16, 'both result actions have separate touch targets');
  assert.ok(leaveBox.bottom - editBox.top >= 16, 'Edit is separated from Leave');

  assert.ok(ui.getComponent('Deployment/Cards', 'MOD.Core.ScrollLayoutGroupComponent'), 'Deployment/Cards has ScrollLayoutGroupComponent');
  assert.equal(ui.find('Deployment/Cards/Template').jsonString.enable, false, 'card template starts hidden');
  assertClickableButton('Deployment/Cards/Template');
  assert.ok(ui.getComponent('Deployment/Cards/Template', 'MOD.Core.TextGUIRendererComponent'), 'card template shows monster name');
  assertNonBlocking('Deployment/Cards/Template/Portrait');
  assert.equal(ui.find('Deployment/Cards/Template/Selected').jsonString.enable, false, 'template selected marker starts hidden');
  assertNonBlocking('Deployment/Cards/Template/Selected');

  for (const label of ['Deployment/Summary', 'Deployment/Feedback']) {
    assert.ok(ui.getComponent(label, 'MOD.Core.TextGUIRendererComponent'), `${label} has TextGUIRendererComponent`);
    assertNonBlocking(label);
  }
  for (const removed of ['Catalog', 'Prev', 'Next', 'Move', 'Remove']) {
    assert.equal(ui.find('Deployment/' + removed), null, `retired control Deployment/${removed} removed`);
  }
  for (const name of ['Left', 'Right', 'Start']) {
    assert.equal(ui.find('Deployment/' + name).jsonString.enable, true, `Deployment/${name} starts enabled`);
    assertClickableButton('Deployment/' + name);
  }
  const deploymentInteractive = ['Deployment/Cards', 'Deployment/Left', 'Deployment/Right', 'Deployment/Start']
    .map((p) => ({ path: p, box: rectInRoot(p) }));
  const hudInteractive = ['Hud/Leave', 'Hud/Stop', 'Hud/Replay', 'Hud/Edit']
    .map((p) => ({ path: p, box: rectInRoot(p) }));
  for (let i = 0; i < deploymentInteractive.length; i += 1) {
    for (let j = i + 1; j < deploymentInteractive.length; j += 1) {
      assert.equal(
        boxesOverlap(deploymentInteractive[i].box, deploymentInteractive[j].box),
        false,
        `${deploymentInteractive[i].path} does not occlude ${deploymentInteractive[j].path}`
      );
    }
  }
  for (const h of hudInteractive) {
    for (const d of deploymentInteractive) {
      assert.equal(boxesOverlap(h.box, d.box), false, `${h.path} does not overlap ${d.path}`);
    }
  }
  const allowedRaycastPaths = new Set([
    '/',
    'Hud',
    'Deployment',
    'Deployment/Cards',
    'Deployment/Cards/Template',
    ...deploymentInteractive.map((item) => item.path),
    ...hudInteractive.map((item) => item.path),
  ]);
  for (const entity of ui.listEntities()) {
    const relPath = entity.path === '/ui/TestBattleGroup'
      ? '/'
      : entity.path.replace('/ui/TestBattleGroup/', '');
    if (allowedRaycastPaths.has(relPath)) continue;
    const sprite = ui.getComponent(entity.path, 'MOD.Core.SpriteGUIRendererComponent');
    if (sprite && sprite.RaycastTarget === true) {
      const rayBox = rectInRoot(relPath);
      for (const target of [...deploymentInteractive, ...hudInteractive]) {
        assert.equal(
          boxesOverlap(rayBox, target.box),
          false,
          `extra raycast element ${relPath} must not occlude ${target.path}`
        );
      }
    }
  }

  const script = read('RootDesk/MyDesk/TestBattle/TestBattleUI.mlua');
  for (const method of script.matchAll(/method \S+ (\w+)\(/g)) {
    assert.match(script, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\s+method \\S+ ${method[1]}\\(`));
  }
  const bindings = [...script.matchAll(/property (Entity|ButtonComponent|TextGUIRendererComponent|SpriteGUIRendererComponent|ScrollLayoutGroupComponent) (\w+) = "([^"]*)"/g)];
  const bindingMap = new Map(bindings.map((m) => [m[2], { type: m[1], uuid: m[3] }]));
  for (const [propName, expectedType, expectedPath] of [
    ['hud', 'Entity', '/ui/TestBattleGroup/Hud'],
    ['leaveButton', 'ButtonComponent', '/ui/TestBattleGroup/Hud/Leave'],
    ['statusText', 'TextGUIRendererComponent', '/ui/TestBattleGroup/Hud/Status'],
    ['deployment', 'Entity', '/ui/TestBattleGroup/Deployment'],
    ['cursorPreview', 'Entity', '/ui/TestBattleGroup/CursorPreview'],
    ['stopButton', 'ButtonComponent', '/ui/TestBattleGroup/Hud/Stop'],
    ['replayButton', 'ButtonComponent', '/ui/TestBattleGroup/Hud/Replay'],
    ['editButton', 'ButtonComponent', '/ui/TestBattleGroup/Hud/Edit'],
  ]) {
    const binding = bindingMap.get(propName);
    assert.ok(binding, `required UI binding ${propName} exists`);
    assert.equal(binding.type, expectedType, `${propName} declares ${expectedType}`);
    assert.equal(binding.uuid, ui.getId(expectedPath), `${propName} binds to ${expectedPath}`);
  }
  for (const m of bindings) {
    const ent = ui.listEntities().find((e) => ui.getId(e.path) === m[3]);
    assert.ok(ent, `${m[2]} resolves in TestBattleGroup.ui`);
    if (m[1] !== 'Entity') assert.ok(ui.getComponent(ent.path, 'MOD.Core.' + m[1]), `${m[2]} has ${m[1]}`);
  }
  assert.match(script, /ConnectEvent\(ButtonClickEvent/);
  assert.match(script, /DisconnectEvent\(ButtonClickEvent/);
  assert.match(script, /Left\s*=\s*function\(\)\s*self:SelectSide\("PLAYER"\)\s*end/);
  assert.match(script, /Right\s*=\s*function\(\)\s*self:SelectSide\("ENEMY"\)\s*end/);
  assert.match(script, /Start\s*=\s*function\(\)[\s\S]*?RequestDeployment\("START"/);
  assert.match(script, /self\.deployment:GetChildByName\(key\)[\s\S]*?ConnectEvent\(ButtonClickEvent/);
  assert.match(script, /method void BuildCards\(/);
  assert.match(script, /method void HandleBattlefieldClick\(/);
  assert.match(script, /method void RightClick\(/);
  assert.match(script, /room:RequestLeave\(\)/);

  const realtimeHudScript = read('RootDesk/MyDesk/TestBattle/TestBattleRealtimeHUD.mlua');
  for (const method of realtimeHudScript.matchAll(/method \S+ (\w+)\(/g)) {
    assert.match(realtimeHudScript, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\s+method \\S+ ${method[1]}\\(`));
  }
  assert.match(realtimeHudScript, new RegExp(`property Entity realtimeHud = "${ui.getId('/ui/TestBattleGroup/RealtimeHud')}"`));
  assert.match(realtimeHudScript, /_PlayerSkillInput:SetSummonCanceller\(/);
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

test('README documents #150 card deployment probe workflow and observations', () => {
  const readme = read('tests/README.md');
  assert.match(readme, /#150/);
  assert.match(readme, /test_battle_deployment_helper\.lua/);
  assert.match(readme, /test_battle_probe\.cjs/);
  assert.match(readme, /test_battle_deployment_probe_local\.cjs/);
  assert.match(readme, /--use-keys/);
  assert.match(readme, /\[VRF\]\[TestBattleDeploymentProbe\]/);
  assert.match(readme, /\[VRF\]\[TestBattleSkillsProbe\]/);
  assert.match(readme, /\[VRF\]\[TestBattleRoundsProbe\]/);
});

test('card deployment helper and three Maker client probes share UI deployment without retired controls', () => {
  const helper = read('tests/test_battle_deployment_helper.lua');
  assert.match(helper, /SendEvent\(ButtonClickEvent\(\)\)/, 'helper clicks authored buttons');
  assert.match(helper, /ctx\.ui:HandleBattlefieldClick\(/, 'helper places/moves via battlefield click');
  assert.match(helper, /ctx\.ui:RightClick\(/, 'helper cancels/removes via right-click');
  assert.doesNotMatch(helper, /RequestDeployment\(/, 'helper never bypasses UI with server deployment RPCs');
  assert.doesNotMatch(helper, /\.(?:Phase|PlayerAlive|EnemyAlive)\s*=[^=]/, 'helper never writes phase or counts');
  assert.match(helper, /function M\.configureTeams\(/);
  assert.match(helper, /function M\.formatDiagnostic\(/);

  const deploymentProbe = read('tests/test_battle_deployment_client_runtime_probe.lua');
  const skillsProbe = read('tests/test_battle_skills_client_runtime_probe.lua');
  const roundsProbe = read('tests/test_battle_rounds_client_runtime_probe.lua');

  for (const [name, src] of [
    ['deployment', deploymentProbe],
    ['skills', skillsProbe],
    ['rounds', roundsProbe],
  ]) {
    assert.match(src, /_probeDeployHelper/, `${name} probe uses shared deployment helper`);
    assert.doesNotMatch(src, /button\(['"](?:Catalog|Prev|Next|Move|Remove)['"]\)|GetChildByName\(['"](?:Catalog|Prev|Next|Move|Remove)['"]\)/,
      `${name} probe no longer reads retired controls`);
  }

  const beforeCombat = deploymentProbe.slice(0, deploymentProbe.indexOf('deploy.clickStart(ctx)'));
  assert.doesNotMatch(beforeCombat, /send\(['"]ADD['"],\s*['"](?:PLAYER|ENEMY)['"],\s*['"]monster_/,
    'deployment probe deploys valid monsters only through UI gestures before battle starts');

  for (const [name, src] of [['skills', skillsProbe], ['rounds', roundsProbe]]) {
    assert.doesNotMatch(src, /RequestDeployment|send\(/, `${name} probe never calls deployment RPCs directly`);
    assert.match(src, /deploy\.configureTeams\(/, `${name} probe configures teams via shared helper`);
    assert.match(src, /deploy\.clickStart\(/, `${name} probe starts battle via Start button helper`);
    assert.doesNotMatch(src, /Cards|Template|Selected|HandleBattlefieldClick|RightClick/,
      `${name} probe does not touch card UI nodes or raw field handlers`);
  }

  assert.equal((roundsProbe.match(/deploy\.configureTeams\(/g) || []).length, 1,
    'rounds probe configures teams only once before the initial round');
  assert.ok(roundsProbe.indexOf('deploy.configureTeams(') < roundsProbe.indexOf("click(stop)"),
    'rounds probe configures only before first start/stop');

  assert.match(deploymentProbe, /deploy\.selectCard\(/, 'deployment probe directly tests card selection');
  assert.match(deploymentProbe, /deploy\.cancelPreview\(/, 'deployment probe directly tests right-click cancel');
  assert.match(deploymentProbe, /deploy\.moveUnit\(/, 'deployment probe directly tests move gesture');
  assert.match(deploymentProbe, /deploy\.removeUnitAt\(/, 'deployment probe directly tests remove gesture');
  assert.match(deploymentProbe, /NOT_DEPLOYABLE[\s\S]*OUT_OF_BOUNDS[\s\S]*BLOCKED[\s\S]*NO_MONSTER[\s\S]*TOO_CLOSE[\s\S]*TEAM_FULL/,
    'deployment probe retains illegal placement, spacing, and team cap checks');

  const composer = require(path.join(root, 'tests/test_battle_probe.cjs'));
  const probeMarkers = {
    deployment: 'TestBattleDeploymentProbe',
    skills: 'TestBattleSkillsProbe',
    rounds: 'TestBattleRoundsProbe',
    realtime: 'RealtimeProbe',
  };
  for (const [key, marker] of Object.entries(probeMarkers)) {
    const composed = composer.composeProbe(key);
    assert.ok(composed.includes('_probeDeployHelper'), `${key} composed script embeds helper`);
    assert.ok(composed.includes(marker), `${key} composed script embeds target probe`);
  }

  const storageProbe = read('tests/test_battle_deployment_storage_runtime_probe.lua');
  for (const storageKey of [
    '_FormationService.StorageKey',
    '_PlayerSkillLoadout.StorageKey',
    '_MonsterLevelStorage.StorageKey',
    '_PlayerEconomyStorage.StorageKey',
    '_FormationHandoff.StorageKey',
    '_AbsentResult.StorageKey',
    '_FactionWarTownDocument:ReadTownsRaw',
  ]) {
    assert.ok(storageProbe.includes(storageKey), `storage probe snapshots ${storageKey}`);
  }
});
