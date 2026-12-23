const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #157: Town skill management reuses SkillManagementGroup, PlayerSkillManagement, PlayerSkillLoadout,
// and the single PlayerSkillCatalog / PlayerSkillLoadoutV1 store without overlapping town HUDs or maps.
const read = (path) => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`method \\w+ ${name}\\([^]*?(?=\\n    @|\\n    method|\\nend)`))?.[0] || '';

test('#165 skill management keeps a single current-stat line per row, no upgrade controls, and a retry action', () => {
  const ui = UIBuilder.read('ui/SkillManagementGroup.ui');
  const window = 'Overlay/Window';
  assert.ok(ui.getComponent(window + '/Retry', 'MOD.Core.ButtonComponent'));
  for (let i = 1; i <= 4; i++) {
    const row = window + '/Library/Row' + i;
    const children = ui.entities.filter(e => e.path.startsWith('/ui/SkillManagementGroup/' + row + '/'));
    assert.deepEqual(children.map(e => e.path.split('/').pop()).sort(), ['Badge', 'Detail', 'Icon', 'Name']);
    for (const label of ['Name', 'Detail']) {
      assert.ok(ui.getComponent(row + '/' + label, 'MOD.Core.TextGUIRendererComponent'));
    }
  }
});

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
    if (amin.x === 0 && amin.y === 0 && amax.x === 1 && amax.y === 1) {
      continue;
    }
    const ax = rect.minX + amin.x * pw + pos.x;
    const ay = rect.minY + amin.y * ph + pos.y;
    const minX = ax - size.x * pivot.x;
    const minY = ay - size.y * pivot.y;
    rect = { minX, minY, maxX: minX + size.x, maxY: minY + size.y };
  }
  return rect;
}

const overlaps = (a, b) => a.minX < b.maxX && a.maxX > b.minX && a.minY < b.maxY && a.maxY > b.minY;

test('#157 town skill button sits cleanly on normal town HUD without overlapping HUD, siege, or MSW UI', () => {
  const entryUi = UIBuilder.read('ui/SkillManagementEntryGroup.ui');
  const skillUi = UIBuilder.read('ui/SkillManagementGroup.ui');
  const warUi = UIBuilder.read('ui/FactionWarGroup.ui');
  const mapUi = UIBuilder.read('ui/WorldMapGroup.ui');
  const gmUi = UIBuilder.read('ui/GMPanelGroup.ui');

  const townBtn = entryUi.find('TownOpen');
  assert.ok(townBtn, 'TownOpen exists in ui/SkillManagementEntryGroup.ui');
  assert.equal(townBtn.jsonString.enable, false, 'TownOpen starts hidden until PlayerSkillManagement enables it in towns');
  assert.ok(entryUi.hasComponent('TownOpen', 'MOD.Core.ButtonComponent'), 'TownOpen is a clickable button');
  assert.equal(entryUi.getComponent('TownOpen', 'MOD.Core.TextGUIRendererComponent').Text, '技能管理');

  // Keep original lobby button intact for formationlobby inside the entry HUD group.
  assert.ok(entryUi.find('Open'), 'Open remains for formationlobby');
  assert.equal(entryUi.find('Open').jsonString.enable, false);
  assert.equal(skillUi.find('Open'), null, 'SkillManagementGroup owns only the modal editor and cursor ghost');
  assert.equal(skillUi.find('TownOpen'), null, 'TownOpen lives in SkillManagementEntryGroup, separate from modal Overlay');

  const entryOrder = entryUi.getComponent('SkillManagementEntryGroup', 'MOD.Core.UIGroupComponent').GroupOrder;
  const modalOrder = skillUi.getComponent('SkillManagementGroup', 'MOD.Core.UIGroupComponent').GroupOrder;
  const formationOrder = UIBuilder.read('ui/FormationGroup.ui').getComponent('FormationGroup', 'MOD.Core.UIGroupComponent').GroupOrder;
  const gmOrder = gmUi.getComponent('GMPanelGroup', 'MOD.Core.UIGroupComponent').GroupOrder;
  assert.ok(entryOrder > formationOrder && modalOrder > entryOrder && modalOrder > gmOrder,
    'entry HUD draws above FormationGroup opaque lobby backdrop while modal Overlay sits above entry and GM panels');
  const sharedHudGroupOrders = fs.readdirSync('ui')
    .filter((name) => name.endsWith('.ui') && name !== 'SkillManagementEntryGroup.ui' && name !== 'SkillManagementGroup.ui')
    .map((name) => UIBuilder.read(`ui/${name}`).find('/').jsonString['@components'].find((c) => /UIGroup/.test(c['@type'])))
    .filter((group) => group && group.GroupType === 1)
    .map((group) => group.GroupOrder);
  assert.equal(sharedHudGroupOrders.includes(entryOrder), false, 'SkillManagementEntryGroup GroupOrder does not collide');
  assert.equal(sharedHudGroupOrders.includes(modalOrder), false, 'SkillManagementGroup GroupOrder does not collide');

  const overlayTransform = skillUi.getComponent('Overlay', 'MOD.Core.UITransformComponent');
  assert.equal(overlayTransform.AlignmentOption, 15, 'modal Overlay stretches to full viewport');

  const townRect = worldRect(entryUi, 'TownOpen');
  assert.ok(townRect.maxX - townRect.minX >= 88 && townRect.maxY - townRect.minY >= 88, 'TownOpen satisfies touch target minimum');
  assert.ok(townRect.minX >= -960 && townRect.maxX <= 960 && townRect.minY >= -540 && townRect.maxY <= 540, 'TownOpen fits within 1920x1080');

  const openButtonRect = worldRect(mapUi, 'OpenButton');
  const teamButtonRect = worldRect(warUi, 'TeamButton');
  const gmTownRect = worldRect(gmUi, 'TownEntry');
  const townHudRect = worldRect(warUi, 'TownHUD');
  const noticeRect = worldRect(warUi, 'TownHUD/Notice');
  const siegeRect = worldRect(warUi, 'SiegePanel');
  const mswCoreTopRight = { minX: 800, minY: 440, maxX: 960, maxY: 540 };

  for (const [label, rect] of [
    ['WorldMapGroup/OpenButton', openButtonRect],
    ['FactionWarGroup/TeamButton', teamButtonRect],
    ['GMPanelGroup/TownEntry', gmTownRect],
    ['FactionWarGroup/TownHUD', townHudRect],
    ['FactionWarGroup/TownHUD/Notice', noticeRect],
    ['FactionWarGroup/SiegePanel', siegeRect],
    ['MSW top-right UI', mswCoreTopRight],
  ]) {
    assert.equal(overlaps(townRect, rect), false, `TownOpen does not overlap ${label}`);
  }

  // Keep touch-target breathing room against nearby top-right HUD buttons.
  assert.ok(teamButtonRect.minY - townRect.maxY >= 16, 'TownOpen maintains at least 16px gap below TeamButton');
  assert.ok(gmTownRect.minX - townRect.maxX >= 16, 'TownOpen maintains at least 16px horizontal gap beside GMPanelGroup/TownEntry');

  // Verify Lobby entry button placement against ToastGroup, FormationGroup, GMPanelGroup, MatchGroup, and MSW reserved UI.
  const formUi = UIBuilder.read('ui/FormationGroup.ui');
  const matchUi = UIBuilder.read('ui/MatchGroup.ui');
  const toastUi = UIBuilder.read('ui/ToastGroup.ui');
  const lobbyOpenRect = worldRect(entryUi, 'Open');
  assert.ok(lobbyOpenRect.maxX - lobbyOpenRect.minX >= 88 && lobbyOpenRect.maxY - lobbyOpenRect.minY >= 88, 'Open satisfies touch target minimum');
  assert.ok(lobbyOpenRect.minX >= -960 && lobbyOpenRect.maxX <= 960 && lobbyOpenRect.minY >= -540 && lobbyOpenRect.maxY <= 540, 'Open fits within 1920x1080');
  const lobbyEditRect = worldRect(formUi, 'Lobby/Edit');
  const lobbySlotsRect = worldRect(formUi, 'Lobby/Slots');
  for (const [label, rect] of [
    ['ToastGroup/Toast_message', worldRect(toastUi, 'Toast_message')],
    ['FormationGroup/Lobby/Title', worldRect(formUi, 'Lobby/Title')],
    ['FormationGroup/Lobby/Identity', worldRect(formUi, 'Lobby/Identity')],
    ['FormationGroup/Lobby/Summary', worldRect(formUi, 'Lobby/Summary')],
    ['FormationGroup/Lobby/Command', worldRect(formUi, 'Lobby/Command')],
    ['FormationGroup/Lobby/Slots', lobbySlotsRect],
    ['FormationGroup/Lobby/Edit', lobbyEditRect],
    ['FormationGroup/Lobby/MonsterDex', worldRect(formUi, 'Lobby/MonsterDex')],
    ['FormationGroup/Retry', worldRect(formUi, 'Retry')],
    ['FormationGroup/ReturnLobby', worldRect(formUi, 'ReturnLobby')],
    ['GMPanelGroup/LobbyEntry', worldRect(gmUi, 'LobbyEntry')],
    ['MatchGroup/Match', worldRect(matchUi, 'Match')],
    ['MSW top-left UI', { minX: -960, minY: 370, maxX: -700, maxY: 540 }],
    ['MSW top-right UI', { minX: 740, minY: 410, maxX: 960, maxY: 540 }],
  ]) {
    assert.equal(overlaps(lobbyOpenRect, rect), false, `Open does not overlap ${label}`);
  }
  assert.ok(lobbyEditRect.minX - lobbyOpenRect.maxX >= 16, 'Open maintains at least 16px gap left of Lobby/Edit');
  assert.ok(lobbySlotsRect.minY - lobbyOpenRect.maxY >= 16, 'Open maintains at least 16px gap below Lobby/Slots');

  const mgmt = read('RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua');
  assert.ok(mgmt.includes(`property Entity openButton = "${entryUi.getId('Open')}"`), 'PlayerSkillManagement binds Open UUID');
  assert.ok(mgmt.includes(`property Entity townButton = "${entryUi.getId('TownOpen')}"`), 'PlayerSkillManagement binds TownOpen UUID');
  assert.ok(mgmt.includes(`property Entity overlay = "${skillUi.getId('Overlay')}"`), 'PlayerSkillManagement binds Overlay UUID');
});

test('#157 lobby and town share PlayerSkillLoadout storage, catalog, UI, and mutual HUD visibility', () => {
  const loadout = read('RootDesk/MyDesk/Combat/PlayerSkillLoadout.mlua');
  assert.match(loadout, /property string StorageKey = "PlayerSkillLoadoutV1"/);
  assert.match(loadout, /method boolean SupportsMap\(string mapName\)/);
  assert.match(loadout, /method any ResolveCatalog\(Entity player\)/);
  assert.match(body(loadout, 'ResolveCatalog'), /GetEntityByPath\("\/maps\/" \.\. self\.LobbyMap\)/, 'falls back to shared lobby catalog in towns');
  assert.match(body(loadout, 'EditablePlayer'), /self:SupportsMap\(player\.CurrentMapName\)/);

  const mgmt = read('RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua');
  assert.match(body(mgmt, 'OnBeginPlay'), /townBtn\s*=\s*self:UiEntity\(self\.townButton\)/);
  assert.match(body(mgmt, 'OnBeginPlay'), /self:BindButton\(townBtn,\s*function\(\)\s*self:Open\(\)\s*end\)/);
  assert.match(body(mgmt, 'OnUpdate'), /SupportsMap/);
  assert.match(body(mgmt, 'Open'), /SupportsMap/);
  assert.match(mgmt, /_PlayerSkillManagementState:IsOpen\(\)/);
  assert.doesNotMatch(mgmt, /method boolean IsOpen\(\)/);
  const probe = read('tests/town_skill_loadout_runtime_probe.lua');
  assert.match(probe, /local editor = _PlayerSkillManagementState[^]*editor:ReceiveServerState\(state\)[^]*editor:ReceiveServerState\(""\)/);
  assert.doesNotMatch(probe, /_T\.serverState/);

  // Town HUD overlays & WorldMap/Team preview mutually hide/block when SkillManagement is open.
  const warUi = read('RootDesk/MyDesk/Formations/FactionWarUI.mlua');
  const warTeam = read('RootDesk/MyDesk/Formations/FactionWarTeam.mlua');
  const warMap = read('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
  assert.match(warUi, /self:SiegeActive\(map, snapshot\) and _OverlayCoordinator:HudVisible\(\)/, 'FactionWarUI hides HUD/Siege while SkillManagement is open');
  assert.match(warTeam, /_OverlayCoordinator:CanOpen\(_OverlayCoordinator\.TeamLayer\)/, 'FactionWarTeam hides TeamButton while SkillManagement is open');
  assert.match(warMap, /_OverlayCoordinator:CanOpen\(_OverlayCoordinator\.MapLayer\)/, 'FactionWarMapUI blocks Open while SkillManagement is open');
});

test('#157 faction war confirmation and attack queue enforce the same skill readiness gate without adding unrelated war rules', () => {
  const attack = read('RootDesk/MyDesk/Formations/FactionWarAttack.mlua');
  const mapUi = read('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
  const mapSession = read('RootDesk/MyDesk/Formations/FactionWarMapSession.mlua');
  const flow = read('RootDesk/MyDesk/Matchmaking/MatchFlow.mlua');
  const handoff = read('RootDesk/MyDesk/Formations/FormationHandoff.mlua');

  assert.match(body(attack, 'AttackFor'), /_StandbyGuard:BlockedBy\(userId, _StandbyGuard\.AttackAction[^]*_StandbyGuard:BlockedBy\(userId, _StandbyGuard\.AttackAction/);
  assert.match(body(read('RootDesk/MyDesk/Formations/StandbyGuard.mlua'), 'BlockedBy'), /_PlayerSkillLoadout:IsBusyForUser\(userId\)/, 'AttackFor blocks busy/unconfirmed skill loadout before queueing');
  assert.match(body(attack, 'AttackFor'), /"SKILL_LOADOUT_PENDING"/);
  assert.match(body(mapSession, 'AttackReply'), /_PlayerSkillManagementState:Message\(result\)/);
  assert.match(body(mapSession, 'Selection'), /_PlayerSkillManagementState:Message\(note\)/);
  assert.match(body(mapUi, 'ConfirmAttack'), /_PlayerSkillManagementState:Readiness\(\)[^]*if skills.blocked then/);
  assert.match(body(mapUi, 'RenderConfirm'), /confirm\.blocked/);
  assert.match(body(flow, 'QueueForWar'), /self:QueueTicket\(userId, \{ origin = origin, target = target \}\)/);
  assert.match(body(handoff, 'Reserve'), /_PlayerSkillLoadout:SealEntry\(/);
});

test('#157 guard battles disallow player skills for guards and preserve absent humans sealed ticket loadouts for late arrival', () => {
  const matched = read('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua');
  const handoff = read('RootDesk/MyDesk/Formations/FormationHandoff.mlua');
  const session = read('RootDesk/MyDesk/Combat/BattleSession.mlua');

  assert.match(body(matched, 'StartMatch'), /if admission\.guard then awaySkills = \{ loadout = \{ "", "", "", "" \} \}/, 'guard away side binds empty 4-slot loadout');
  assert.doesNotMatch(session, /_FactionWarGuard/, 'guard-specific policy stays in the matched battle coordinator');
  assert.match(body(handoff, 'LoadAbsentRoster'), /decoded\.skillLoadout[^]*decoded\.skillLevels/, 'absent human copy extracts the sealed configuration and levels');
  assert.match(body(matched, 'HoldForAbsent'), /slot\.skills = \{ loadout = skillLoadout, levels = skillLevels \}/, 'HoldForAbsent keeps both for StartMatch');
  assert.match(body(matched, 'StartMatch'), /absentSkills/, 'StartMatch binds absent humans locked loadout and levels');
});
