const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #157: Town skill management reuses SkillManagementGroup, PlayerSkillManagement, PlayerSkillLoadout,
// and the single PlayerSkillCatalog / PlayerSkillLoadoutV1 store without overlapping town HUDs or maps.
const read = (path) => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`method \\w+ ${name}\\([^]*?(?=\\n    @|\\n    method|\\nend)`))?.[0] || '';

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
  const skillUi = UIBuilder.read('ui/SkillManagementGroup.ui');
  const warUi = UIBuilder.read('ui/FactionWarGroup.ui');
  const mapUi = UIBuilder.read('ui/WorldMapGroup.ui');

  const townBtn = skillUi.find('TownOpen');
  assert.ok(townBtn, 'TownOpen exists in ui/SkillManagementGroup.ui');
  assert.equal(townBtn.jsonString.enable, false, 'TownOpen starts hidden until PlayerSkillManagement enables it in towns');
  assert.ok(skillUi.hasComponent('TownOpen', 'MOD.Core.ButtonComponent'), 'TownOpen is a clickable button');
  assert.equal(skillUi.getComponent('TownOpen', 'MOD.Core.TextGUIRendererComponent').Text, '技能管理');

  // Keep original lobby button intact for formationlobby.
  assert.ok(skillUi.find('Open'), 'Open remains for formationlobby');
  assert.equal(skillUi.find('Open').jsonString.enable, false);

  const townRect = worldRect(skillUi, 'TownOpen');
  assert.ok(townRect.maxX - townRect.minX >= 88 && townRect.maxY - townRect.minY >= 88, 'TownOpen satisfies touch target minimum');
  assert.ok(townRect.minX >= -960 && townRect.maxX <= 960 && townRect.minY >= -540 && townRect.maxY <= 540, 'TownOpen fits within 1920x1080');

  const openButtonRect = worldRect(mapUi, 'OpenButton');
  const teamButtonRect = worldRect(warUi, 'TeamButton');
  const townHudRect = worldRect(warUi, 'TownHUD');
  const noticeRect = worldRect(warUi, 'TownHUD/Notice');
  const siegeRect = worldRect(warUi, 'SiegePanel');
  const mswCoreTopRight = { minX: 800, minY: 440, maxX: 960, maxY: 540 };

  for (const [label, rect] of [
    ['WorldMapGroup/OpenButton', openButtonRect],
    ['FactionWarGroup/TeamButton', teamButtonRect],
    ['FactionWarGroup/TownHUD', townHudRect],
    ['FactionWarGroup/TownHUD/Notice', noticeRect],
    ['FactionWarGroup/SiegePanel', siegeRect],
    ['MSW top-right UI', mswCoreTopRight],
  ]) {
    assert.equal(overlaps(townRect, rect), false, `TownOpen does not overlap ${label}`);
  }

  // Vertical spacing check against WorldMapGroup/OpenButton directly above it (top-right stack).
  assert.ok(openButtonRect.minY - townRect.maxY >= 16, 'TownOpen maintains at least 16px gap below OpenButton');

  // Maker takes screen UI draw order from serialized siblings, not the displayOrder field.
  const entities = skillUi.build().ContentProto.Entities;
  const townIndex = entities.findIndex(entity => entity.id === skillUi.getId('TownOpen'));
  const overlayIndex = entities.findIndex(entity => entity.id === skillUi.getId('Overlay'));
  assert.ok(townIndex >= 0 && overlayIndex > townIndex, 'TownOpen is serialized before Overlay so Overlay dims it');

  const mgmt = read('RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua');
  assert.ok(mgmt.includes(`property Entity townButton = "${skillUi.getId('TownOpen')}"`), 'PlayerSkillManagement binds TownOpen UUID');
});

test('#157 lobby and town share PlayerSkillLoadout storage, catalog, UI, and mutual HUD visibility', () => {
  const loadout = read('RootDesk/MyDesk/Combat/PlayerSkillLoadout.mlua');
  assert.match(loadout, /property string StorageKey = "PlayerSkillLoadoutV1"/);
  assert.match(loadout, /method boolean SupportsMap\(string mapName\)/);
  assert.match(loadout, /method any ResolveCatalog\(Entity player\)/);
  assert.match(body(loadout, 'ResolveCatalog'), /GetEntityByPath\("\/maps\/" \.\. self\.LobbyMap\)/, 'falls back to shared lobby catalog in towns');
  assert.match(body(loadout, 'LobbyPlayer'), /self:SupportsMap\(player\.CurrentMapName\)/);

  const mgmt = read('RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua');
  assert.match(body(mgmt, 'OnBeginPlay'), /townBtn\s*=\s*self:UiEntity\(self\.townButton\)/);
  assert.match(body(mgmt, 'OnBeginPlay'), /self:Bind\(townBtn, ButtonClickEvent, self\.Open\)/);
  assert.match(body(mgmt, 'OnUpdate'), /SupportsMap/);
  assert.match(body(mgmt, 'Open'), /SupportsMap/);
  assert.match(mgmt, /method boolean IsOpen\(\)/);

  // Town HUD overlays & WorldMap/Team preview mutually hide/block when SkillManagement is open.
  const warUi = read('RootDesk/MyDesk/Formations/FactionWarUI.mlua');
  const warTeam = read('RootDesk/MyDesk/Formations/FactionWarTeam.mlua');
  const warMap = read('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
  assert.match(warUi, /_PlayerSkillManagement:IsOpen\(\)/, 'FactionWarUI hides HUD/Siege while SkillManagement is open');
  assert.match(warTeam, /_PlayerSkillManagement:IsOpen\(\)/, 'FactionWarTeam hides TeamButton while SkillManagement is open');
  assert.match(warMap, /_PlayerSkillManagement:IsOpen\(\)/, 'FactionWarMapUI blocks Open while SkillManagement is open');
});

test('#157 faction war confirmation and attack queue enforce the same skill readiness gate without adding unrelated war rules', () => {
  const attack = read('RootDesk/MyDesk/Formations/FactionWarAttack.mlua');
  const mapUi = read('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
  const mapSession = read('RootDesk/MyDesk/Formations/FactionWarMapSession.mlua');
  const flow = read('RootDesk/MyDesk/Matchmaking/MatchFlow.mlua');
  const handoff = read('RootDesk/MyDesk/Formations/FormationHandoff.mlua');

  assert.match(body(attack, 'AttackFor'), /_PlayerSkillLoadout:IsBusyForUser\(userId\)/, 'AttackFor blocks busy/unconfirmed skill loadout before queueing');
  assert.match(body(attack, 'AttackFor'), /"SKILL_LOADOUT_PENDING"/);
  assert.match(body(mapSession, 'AttackReply'), /SKILL_LOADOUT_PENDING/);
  assert.match(body(mapSession, 'Selection'), /SKILL_LOADOUT_PENDING/);
  assert.match(body(mapUi, 'ConfirmAttack'), /SkillBlockState\(\)/);
  assert.match(body(mapUi, 'RenderConfirm'), /confirm\.blocked/);
  assert.match(body(flow, 'QueueForWar'), /self:QueueTicket\(userId, \{ origin = origin, target = target \}\)/);
  assert.match(body(handoff, 'Reserve'), /_PlayerSkillLoadout:ReadConfirmed\(/);
});

test('#157 guard battles disallow player skills for guards and preserve absent humans sealed ticket loadouts for late arrival', () => {
  const matched = read('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua');
  const handoff = read('RootDesk/MyDesk/Formations/FormationHandoff.mlua');
  const session = read('RootDesk/MyDesk/Combat/BattleSession.mlua');

  assert.match(body(matched, 'StartMatch'), /if admission\.guard then awayLoadout = \{ "", "", "", "" \}/, 'guard away side binds empty 4-slot loadout');
  assert.doesNotMatch(session, /_FactionWarGuard/, 'guard-specific policy stays in the matched battle coordinator');
  assert.match(body(handoff, 'LoadAbsentRoster'), /decoded\.skillLoadout/, 'absent human copy extracts sealed skillLoadout');
  assert.match(body(matched, 'HoldForAbsent'), /slot\.skillLoadout = skillLoadout/, 'HoldForAbsent keeps absent human skillLoadout for StartMatch');
  assert.match(body(matched, 'StartMatch'), /absentLoadout/, 'StartMatch binds absent humans locked loadout');
});
