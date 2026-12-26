const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #135: the first player skill. The rules run in player_skill_local.cjs (fengari) and the match in player_skill_runtime_probe.lua (Maker);
// these tests pin what only the files can say: who may call the cast entry, where the skills join the combat step, what ends them, and the HUD wiring.
const source = path => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`method \\w+ ${name}\\([^]*?(?=\\n    @|\\n    method|\\nend)`))?.[0] || '';
const CASTER = 'RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua';
const SESSION = 'RootDesk/MyDesk/Combat/BattleSession.mlua';
const INPUT = 'RootDesk/MyDesk/Combat/PlayerSkillInput.mlua';

test('the three RPCs authorize only the sender and delegate to server-only cast entries', () => {
  const caster = source(CASTER);
  assert.match(caster, /@ExecSpace\("Server"\)\n    method void RequestCastPlayerSkill\(integer slot, integer generation\)/);
  assert.match(caster, /@ExecSpace\("Server"\)\n    method void RequestCastRealtimeFieldSkill\(integer slot, integer serial, integer generation\)/);
  assert.match(body(caster, 'RequestCastPlayerSkill'), /if not self:AcceptsGeneration\(generation\) then return end[^]*self:TryCastSkillForUser\(senderUserId, slot,/);
  for (const name of ['RequestCastRealtimeFieldSkill', 'RequestCastPlayerSkillAt']) {
    const rpc = body(caster, name);
    assert.match(rpc, /if not self:AcceptsGeneration\(generation\) then return end[^]*self:TryCastSkillWithSerial\(senderUserId, slot,/);
    assert.doesNotMatch(rpc, /EnsurePlayerState|seenCastSerials/, `${name} keeps dedup behind ServerOnly boundary`);
  }
  assert.match(body(caster, 'RequestCastPlayerSkill'), /result.accepted == false then\s+self:ReceiveCastReply\(self:SkillRequestKey\(\), 0, false, result.reason, senderUserId\)/);
  assert.match(caster, /@ExecSpace\("ServerOnly"\)\n    method table TryCastSkillForUser\(string userId, integer slot, any point\)/);
  assert.match(body(caster, 'AuthorizeCast'), /session:SkillSideForUser\(userId\)[^]*NOT_PARTICIPANT[^]*IsBattleActive/);
  assert.match(body(caster, 'TryCastSkillForUser'), /self:AuthorizeCast\(userId, slot\)[^]*CastForParticipant/);
  assert.match(body(caster, 'TryCastSkillWithSerial'), /self:AuthorizeCast\(userId, slot\)[^]*seenCastSerials[^]*CastForParticipant/);
  assert.match(body(source(SESSION),'SkillSideForUser'), /unavailable\(userId\)[^]*GetUserEntityByUserId\(userId\)[^]*SkillSideForPlayer/);
  assert.doesNotMatch(caster, /:ParticipantSide\(/, 'the caster uses the already resolved side rather than making a new eligibility decision');
});

test('a skill joins the combat step before the damage batch, so the monsters hits and the skills settle together', () => {
  const step = body(source(SESSION), 'StepSimulation');
  const knock = step.indexOf('self:ApplyPendingKnockbacks()');
  const advance = step.indexOf('self._T.skillCaster:Advance(delta)');
  const batch = step.indexOf('self:ResolveDamageBatch()');
  const verdict = step.indexOf('local result = ""');
  assert.ok(knock > 0 && advance > knock && batch > advance && verdict > batch, 'attacks, skills, one batch, then the verdict');
  const damage = body(source(SESSION), 'QueueSkillHit');
  assert.match(damage, /self:IsBattleActive\(\)/, 'nothing is queued outside the battle');
  assert.match(damage, /table\.insert\(self\._T\.pendingDamage/, 'the same pending batch as every other hit');
  assert.match(damage, /allowHitStop = true/, 'a skill hit staggers its target like a monster hit (a unit mid-attack keeps its poise)');
  assert.match(damage, /targetUnit:IsAlive\(\)/, 'a unit that is down takes no more');
  assert.match(body(source(SESSION), 'GetLivingUnits'), /record\.dead ~= true[^\n]*record\.unit:IsAlive\(\)/, 'only units that are alive when the skill hits');
});

test('matches and dedicated test battles load the same skill table, and ending combat drops skill state', () => {
  const session = source(SESSION);
  const load = body(session, 'InitializeBattle');
  assert.match(load, /if self:LoadMonsterData\(\) then self:ModePolicy\(\).open\(self\) end/, 'initialize the mode only after monster data');
  assert.match(body(session, 'ModePolicy'), /MATCHED = \{[^]*open = function\(session\) session:OpenMatchedAdmission\(\) end/);
  assert.match(body(session, 'OpenMatchedAdmission'), /if not self:LoadPlayerSkills\(\) then return end[^]*self.Phase = "WAITING"/, 'validate skill data before admitting a matched roster');
  assert.match(body(session, 'InitializeTestBattle'), /self:LoadPlayerSkills\(\)/);
  const loader = body(session, 'LoadPlayerSkills');
  assert.match(loader, /caster:Prepare\(self, self\._T\.monsterCatalog\)[^]*self:FailConfiguration\(failure\)/);
  assert.match(body(source(CASTER),'Prepare'), /if not catalog:Load\(self.PlayerSkillDataSetName\) then return catalog.ErrorMessage end[^]*catalog:ResolveEffectOffsets\(monsters\)[^]*self:Reset/);
  assert.match(source(CASTER), /property string PlayerSkillDataSetName = "SkillData"/);
  assert.match(body(session, 'ClearUnits'), /self:ResetPlayerSkills\(\)/, 'clearing the roster drops the state, with the damage and knockbacks that are queued with it');
  for (const [name, why] of [['ResetRosterState', 'a new roster is a new match'], ['FailConfiguration', 'a stopped session'], ['OnEndPlay', 'an aborted room']]) {
    assert.match(body(session, name), /self:ClearUnits\(\)/, why);
  }
  const step = body(session, 'StepSimulation');
  assert.ok(step.indexOf('self.Phase = "RESULT"') < step.indexOf('self:ResetPlayerSkills()'), 'the result leaves no skill waiting to hit');
});

test('the caster owns the rules: shared second, own cooldown and uses start at the send, after every refusal has been checked', () => {
  const caster = source('RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua');
  assert.match(caster, /property number SharedCooldownSeconds = 1\b/);
  const cast = body(caster, 'CastForParticipant');
  const spend = cast.indexOf('state.usesLeft = state.usesLeft - 1');
  const own = cast.indexOf('state.readyAt = self._T.clock + skill.CooldownSeconds');
  const shared = cast.indexOf('player.sharedReadyAt = self._T.clock + self.SharedCooldownSeconds');
  const queued = cast.indexOf('self._T.pending[self._T.sequence] =');
  for (const refusal of ['NO_SKILL', 'UNSUPPORTED', 'NEEDS_POINT', 'NOT_POINT_SKILL', 'BAD_POINT', 'NO_USES', 'SHARED_COOLDOWN', 'SKILL_COOLDOWN']) {
    assert.ok(cast.indexOf(`"${refusal}"`) > 0 && cast.indexOf(`"${refusal}"`) < spend, `${refusal} is refused before anything is spent`);
  }
  assert.ok(spend > 0 && own > spend && shared > own && queued > shared, 'one accepted cast spends, starts both cooldowns and queues the hit');
  assert.match(body(caster, 'Advance'), /IsBattleActive\(\)[^]*self\._T\.pending = \{\}/, 'the battle ending drops what was waiting');
});

test('the slot buttons and the number keys are one operation, and the bar shows only while this client can cast', () => {
  const input = source(INPUT);
  const begin = body(input, 'OnBeginPlay');
  assert.match(begin, /self:EnsureParts\(\)/);
  assert.match(body(input, 'EnsureParts'), /parts\.Slot:ConnectEvent\(ButtonClickEvent[^\n]*self:Cast\(slot\)/, 'every slot button asks to cast its own slot');
  const keys = body(input, 'HandleKey');
  for (const slot of [1, 2, 3, 4]) {
    assert.match(keys, new RegExp(`KeyboardKey\\.Alpha${slot}[^\\n]*KeyboardKey\\.Keypad${slot}[^\\n]*self:Cast\\(${slot}\\)`), `the ${slot} key and its keypad key cast slot ${slot}`);
  }
  const cast = body(input, 'Cast');
  assert.match(body(input, 'SendIntent'), /self:GetCastableSession\(\)/);
  // Slot eligibility and the number of requests are exercised through PlayerSkillBarState in player_skill_rules.lua.
  assert.doesNotMatch(cast, /usesLeft|UsesLeft/, 'the press deducts nothing: the bar changes only when the server publishes');
  const gate = body(input, 'GetCastableSession');
  for (const term of ['player.CurrentMap', 'session:IsBattleActive()', 'session:SkillSideForPlayer(player) == ""']) {
    assert.ok(gate.includes(term), `the client gate checks ${term}`);
  }
  assert.match(input, /ConnectEvent\(KeyDownEvent, self\.HandleKey\)/);
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(KeyDownEvent/, 'the key is released with the session');
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(ButtonClickEvent/, 'and the buttons too');
  assert.match(body(input, 'OnUpdate'), /SetBarEnabled\(session ~= nil\)/);
  assert.match(body(input, 'OnUpdate'), /self:Refresh\(session,/);
});

test('the authored bar is four equal touch-sized nested slots at the bottom with tray, aim banner and tooltip, only buttons take clicks, and the script points at the bar', () => {
  const battle = UIBuilder.read('ui/BattleGroup.ui');
  const bar = battle.find('SkillBar');
  assert.ok(bar, 'SkillBar exists');
  assert.equal(bar.jsonString.enable, false, 'hidden until the script finds a castable battle');
  const frame = battle.getComponent('SkillBar', 'MOD.Core.UITransformComponent');
  assert.deepEqual([frame.AnchorsMin.y, frame.AnchorsMax.y], [0, 0], 'anchored to the bottom edge');
  assert.deepEqual([frame.AnchorsMin.x, frame.AnchorsMax.x], [0.5, 0.5], 'centred');
  assert.ok(battle.find('SkillBar/Tray'), 'tray backdrop exists');
  assert.equal(battle.getComponent('SkillBar/Tray', 'MOD.Core.SpriteGUIRendererComponent').RaycastTarget, false, 'tray does not block clicks');
  assert.ok(battle.find('SkillBar/AimBanner'), 'aim banner exists');
  assert.equal(battle.find('SkillBar/AimBanner').jsonString.enable, false, 'aim banner starts hidden');
  assert.ok(battle.hasComponent('SkillBar/AimBanner/CancelWrap/CancelAimBtn', 'MOD.Core.ButtonComponent'), 'aim banner carries a leaf cancel button');
  assert.ok(battle.find('SkillBar/Tooltip'), 'tooltip exists');
  assert.equal(battle.find('SkillBar/Tooltip').jsonString.enable, false, 'tooltip starts hidden');
  assert.equal(battle.getComponent('SkillBar/Tooltip', 'MOD.Core.SpriteGUIRendererComponent').RaycastTarget, false, 'tooltip does not steal pointer exit');
  const xs = [];
  for (const slot of [1, 2, 3, 4]) {
    const groupPath = `SkillBar/SlotGroup${slot}`;
    const slotPath = `${groupPath}/Slot${slot}`;
    const group = battle.getComponent(groupPath, 'MOD.Core.UITransformComponent');
    const button = battle.getComponent(slotPath, 'MOD.Core.UITransformComponent');
    assert.ok(button.RectSize.x >= 88 && button.RectSize.y >= 88, `slot ${slot} is touch sized`);
    assert.equal(button.RectSize.x, 108, 'every slot is the same width');
    xs.push(group.anchoredPosition ? group.anchoredPosition.x : group.AnchoredPosition.x);
    assert.ok(battle.hasComponent(slotPath, 'MOD.Core.ButtonComponent'));
    assert.equal(battle.getComponent(`${groupPath}/Key${slot}`, 'MOD.Core.TextGUIRendererComponent').Text, String(slot), 'the key is named in order');
    assert.equal(battle.getComponent(`${groupPath}/Key${slot}`, 'MOD.Core.UITransformComponent').ActivePlatform, 1, 'hotkey badge is PC-only');
    for (const part of ['Aim', 'Slot', 'Icon', 'Mask', 'Cd', 'Name', 'Count', 'Key', 'Cost']) assert.ok(battle.find(`${groupPath}/${part}${slot}`), `${part}${slot} exists under SlotGroup${slot}`);
    assert.equal(battle.find(`${groupPath}/Tag${slot}`), null, 'the tooltip replaces the slot tag');
    // Only the leaf button takes clicks: every sibling part lets clicks fall through to the slot button / battlefield.
    for (const part of ['Aim', 'Icon', 'Mask', 'Key', 'Name', 'Count', 'Cd', 'Cost']) assert.equal(battle.getComponent(`${groupPath}/${part}${slot}`, 'MOD.Core.SpriteGUIRendererComponent').RaycastTarget, false, `${part}${slot} does not take clicks`);
    for (const part of ['Aim', 'Icon', 'Mask', 'Count', 'Cd', 'Cost']) assert.equal(battle.find(`${groupPath}/${part}${slot}`).jsonString.enable, false, `${part}${slot} starts hidden`);
    assert.equal(battle.getComponent(`${groupPath}/Cost${slot}`, 'MOD.Core.UITransformComponent').ActivePlatform, 255, `Cost${slot} displays on all platforms`);
    const costText = battle.getComponent(`${groupPath}/Cost${slot}`, 'MOD.Core.TextGUIRendererComponent');
    const costRect = battle.getComponent(`${groupPath}/Cost${slot}`, 'MOD.Core.UITransformComponent').RectSize;
    assert.ok(costText.FontSize >= 18 && costText.MinSize >= 15 && costRect.x >= 66 && costRect.y >= 28, `Cost${slot} stays legible on mobile`);
  }
  assert.deepEqual(xs.map((x, i) => x - xs[0] - i * 126), [0, 0, 0, 0], 'four equal 108px slots, 18px apart, in order');
  assert.equal(battle.getComponent('SkillBar', 'MOD.Core.SpriteGUIRendererComponent'), null, 'the bar itself has no picture to catch input');
  const input = source(INPUT);
  assert.ok(input.includes(`property Entity skillBar = "${battle.getId('SkillBar')}"`), 'skillBar is the bar');
  const deployment = battle.find('DeploymentPanel').jsonString.displayOrder;
  assert.notEqual(battle.find('SkillBar').jsonString.displayOrder, deployment, 'a sibling slot of its own');
});

test('the cast effect plays on the caster avatar of each viewer, and a missing effect changes nothing', () => {
  const view = source('RootDesk/MyDesk/Combat/BattleView.mlua');
  assert.match(view, /@ExecSpace\("Multicast"\)\n    method void PlayCastEffect\(string profile, string effectRUID, number offsetX, number offsetY, integer generation\)/);
  const play = body(view, 'PlayCastEffect');
  assert.match(play, /effectRUID == ""[^\n]*then return end/, 'a blank RUID is skipped');
  assert.match(play, /session:SkillSideForProfile\(profile\)/, 'cast effects follow the authorized caster side');
  assert.match(play, /self\._T\.avatars/, 'the avatar of this viewer, not the authoritative player');
  assert.match(play, /local screenX = \(offsetX or 0\) \* sign/, 'the effect uses the same handedness as the rest of the view');
  assert.match(play, /_EffectService:PlayEffect\(effectRUID, record\.entity, Vector3\(origin\.x \+ screenX.*Vector3\(1, 1, 1\)/, 'upright and at full size where the avatar stands, not attached to a mirrored parent');
  // The caster-to-view path is checked via an accepted cast in player_skill_session_rules.lua.
});

test('the catalog recognizes every column of the skill table, including the optional pre-hit start', () => {
  const header = fs.readFileSync('RootDesk/MyDesk/Data/SkillData.csv', 'utf8').replace(/^\uFEFF/, '').split(/\r?\n/)[0].split(',');
  const loader = body(source('RootDesk/MyDesk/Combat/PlayerSkillCatalog.mlua'), 'LoadFrom');
  const required = [...loader.match(/local requiredColumns = \{([^]*?)\}/)[1].matchAll(/"(\w+)"/g)].map(match => match[1]);
  assert.match(loader, /columns:Contains\("PreHitStartFrames"\)/);
  assert.deepEqual([...required, 'PreHitStartFrames'].sort(), [...header].sort());
});


test('the server sends skill bar facts only to their authorized participant', () => {
  const caster = source(CASTER);
  assert.doesNotMatch(caster, /@Sync property|@ExecSpace\("Multicast"\)/, 'do not replicate either personal bar');
  assert.match(caster, /@ExecSpace\("Server"\)\n    method void RequestSkillBar\(/);
  assert.match(body(caster, 'RequestSkillBar'), /self:SendBar\(senderUserId, true\)/);
  assert.match(caster, /@ExecSpace\("ServerOnly"\)\n    method void SendBar\(/);
  assert.match(body(caster, 'SendBar'), /session:SkillSideForUser\(userId\)[^]*self:ReceiveSkillBar\([^\n]+, userId\)/);
  assert.match(caster, /@ExecSpace\("Client"\)\n    method void ReceiveSkillBar\(/);
  assert.match(source(INPUT), /@ExecSpace\("ClientOnly"\)\n    method table Refresh\(/);
});

test('the cover sits under the texts, a hidden bar forgets the last match, and a missing part is looked for again', () => {
  const battle = UIBuilder.read('ui/BattleGroup.ui');
  for (const slot of [1, 2, 3, 4]) {
    const order = ['Aim', 'Slot', 'Icon', 'Mask', 'Key', 'Count', 'Cost', 'Name', 'Cd'].map(part => battle.find(`SkillBar/SlotGroup${slot}/${part}${slot}`).jsonString.displayOrder);
    assert.deepEqual(order, [...order].sort((a, b) => a - b), `slot ${slot}: aim glow behind button, icon, cover, then badges/labels, the countdown last`);
  }
  const input = source(INPUT);
  // Match changes and hidden-bar input are covered through the public rules interface.
  assert.match(body(input, 'Refresh'), /self:EnsureParts\(\)/, 'parts missing at the start are looked for again');
  assert.match(body(input, 'EnsureParts'), /self\._T\.partsReady = ready/);
  assert.match(body(source(CASTER), 'PublishState'), /self:SendBar\(userId, false\)/, 'updates reuse authenticated private delivery');
});

test('the point skill: the click belongs to the client, the judgement to the server, and both ask the one rule of the field', () => {
  const session = source(CASTER);
  assert.match(session, /@ExecSpace\("Server"\)\n    method void RequestCastPlayerSkillAt\(integer slot, number x, number y, integer serial, integer generation\)/);
  const request = body(session, 'RequestCastPlayerSkillAt');
  assert.match(request, /self:TryCastSkillWithSerial\(senderUserId, slot, \{ x = x, y = y \}, serial\)/, 'who casts is the sender, never an argument');
  assert.match(request, /self:ReceiveCastReply\(self:SkillRequestKey\(\), serial, result\.accepted, result\.reason, senderUserId\)/, 'the sender is answered with the match and the serial it sent');
  assert.match(session, /@ExecSpace\("Client"\)\n    method void ReceiveCastReply\(string matchKey, integer serial, boolean accepted, string reason\)/);
  assert.match(body(session, 'ReceiveCastReply'), /_PlayerSkillInput:OnCastReply\(self, matchKey, serial, accepted, reason\)/);
  assert.match(session, /@ExecSpace\("ServerOnly"\)\n    method table TryCastSkillForUser/);
  assert.match(body(session, 'CheckSkillPoint'), /_FormationMapLayout:CheckPlacement\(x, y, \{\}, "ARENA", self\._T\.tileMap\)\.reason/, 'the field\'s placement rule over its native ground: no spacing, no side');
  const view = source('RootDesk/MyDesk/Combat/BattleView.mlua');
  assert.match(view, /@ExecSpace\("Multicast"\)\n    method void PlayPointEffect\(number x, number y, string effectRUID, number offsetX, number offsetY, integer generation\)/);
  assert.match(body(view, 'PlayPointEffect'), /self:ProjectX\(x \+ \(offsetX or 0\), sign\)/, 'point and offset use the same projection');

  const caster = source('RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua');
  assert.match(caster, /self:CheckSkillPoint\(point\.x, point\.y\) ~= ""/, 'the server judges the centre with the same rule the preview uses');
  assert.match(body(caster, 'IsInsideCircle'), /<= radius \* radius \+ self\.PointTolerance/, 'the line counts');
  assert.doesNotMatch(body(caster, 'IsInsideCircle'), /Size|Bound|Collider|Sprite/, 'the picture never decides a hit');

  const input = source(INPUT);
  const rules = source('RootDesk/MyDesk/Combat/PlayerSkillBarState.mlua');
  assert.match(body(rules, 'JudgePoint'), /battle\.caster:CheckSkillPoint\(x, shownY\)/, 'the preview asks the same rule as the server');
  // Request count, timeout and stale replies are exercised through the Lua interfaces, not by pinning assignment order.
  const touch = body(input, 'HandleScreenTouch');
  assert.match(touch, /event\.TouchId ~= 1/, 'the first touch only');
  assert.match(touch, /IsPointerOverUI\(event\.TouchId\)/, 'a click on the HUD is never a point');
  assert.match(touch, /self:ConfirmWorldPoint\(world,/);
  assert.match(body(input, 'PresentResult'), /caster:RequestCastPlayerSkillAt\(request\.slot, request\.x, request\.y, request\.serial, session\.SessionGeneration\)/);
  assert.match(input, /ConnectEvent\(ScreenTouchEvent, self\.HandleScreenTouch\)/);
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(ScreenTouchEvent/, 'the click is released with the session');
  const keys = body(input, 'HandleKey');
  assert.match(keys, /KeyboardKey\.Escape or key == KeyboardKey\.Mouse1[^]*self:CancelAiming\(\)/, 'Esc and the right button cancel');
  assert.match(body(input, 'ShowRing'), /view\.radius \* 2/, 'the ring is the skill\'s diameter in world units, not a fixed size');
  for (const name of ['OnCastReply', 'ApplyAim', 'ShowRing', 'EnsureRing', 'DestroyRing', 'HandleScreenTouch']) {
    assert.match(input, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\n    method \\w+ ${name}\\(`), `${name} is client only`);
  }
});

test('personal loadouts use private bars and preserve the read-only Lv1 TestBattle entry', () => {
  const caster = source(CASTER);
  assert.doesNotMatch(caster + source(SESSION), /SkillLoadoutActive|@Sync property string SkillBar/);
  assert.match(caster, /@ExecSpace\("ServerOnly"\)\n    method any Snapshot/);
  assert.match(body(caster, 'BindSide'), /self:BindSealedSide\(side, profile, slots, nil\)/);
  assert.match(body(source(INPUT),'ReadBattle'), /caster:InputSnapshot\(session:SkillSideForPlayer\(_UserService.LocalPlayer\)\)/);
  assert.match(body(caster, 'InputSnapshot'), /bar\.key ~= key or bar\.side ~= side/);
  const loadout = source('RootDesk/MyDesk/Combat/PlayerSkillLoadout.mlua');
  const readStorage = body(loadout, 'ReadStorageSlots');
  const readConfirmed = body(loadout, 'ReadConfirmed');
  assert.match(readStorage, /_FormationStorage:Read\(/);
  assert.match(readConfirmed, /self:ReadStorageSlots\(/);
  assert.doesNotMatch(readStorage + readConfirmed, /:Save\(|:Swap\(|:Write\(|SetAsync|SetAndWait|BatchSet/);
  assert.match(source('RootDesk/MyDesk/TestBattle/TestBattleService.mlua'), /_PlayerSkillLoadout:SealEntry\(/);
  assert.match(body(loadout,'SealEntry'), /self:ReadConfirmed[^]*self:ValidatedLoadoutRaw\(slots\)/);
  assert.match(source('RootDesk/MyDesk/TestBattle/TestBattleRoom.mlua'), /_PlayerSkillLoadout:DecodeSeal\(data\.skillLoadout\)/);
  assert.match(source('RootDesk/MyDesk/TestBattle/TestBattleRoom.mlua'), /caster:BindSide\(/);
});

test('#156 matched battle wires per-side ticket loadouts before combat with optional loadouts on each sealed side', () => {
  const session = source(SESSION);
  const matched = source('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua');
  assert.match(session, /@ExecSpace\("ServerOnly"\)\n    method boolean InitializeMatchedBattle\(string matchKey, table homeSide, table awaySide\)/);
  assert.match(body(session,'InitializeMatchedBattle'), /ReplaceRoster\([^]*BindSealedSide\("PLAYER", homeProfile, homeSide\.loadout, homeSide\.skillLevels\)[^]*BindSealedSide\("ENEMY", awayProfile, awaySide\.loadout, awaySide\.skillLevels\)[^]*TryStartBattle\(\)/);
  const startMatch = body(matched, 'StartMatch');
  assert.match(startMatch, /_FormationHandoff:SkillSnapshot\(admission\.homeTicket\)/);
  assert.match(startMatch, /_FormationHandoff:SkillSnapshot\(admission\.awayTicket\)/);
  assert.match(startMatch, /skillLevels = homeSkills\.levels[^]*skillLevels = awaySkills\.levels/);
  assert.match(startMatch, /InitializeMatchedBattle\(/);
});

test('#158 matched battles lock active/terminal BindSide and log resume state on reconnect', () => {
  const session = source(SESSION);
  const setLoadout = body(source(CASTER), 'BindSealedSide');
  assert.match(setLoadout, /session\.Phase ~= "WAITING" and session\.Phase ~= "DEPLOYMENT" then\s+log\("\[VRF\]\[PlayerSkill\] LOADOUT_LOCKED profile=".*\n\s+return false/);
  assert.match(setLoadout, /self._T.sides\[profile\] ~= nil then return false/);
  assert.match(setLoadout, /bound == side then return false/);
  const matched = source('RootDesk/MyDesk/Matchmaking/MatchedBattle.mlua');
  const reconnect = matched.match(/handler HandleResultReconnect\([^]*?(?=\n    @|\n    method|\nend)/)?.[0] || '';
  assert.match(reconnect, /\[VRF\]\[PlayerSkill\] RESUME profile=/);
  assert.doesNotMatch(reconnect, /MonsterLevelStorage|Settle/);
});

test('#174 realtime skill costs stay isolated to TestBattle, spend before cooldown/use mutation, and deduplicate field and point serials', () => {
  const caster = source(CASTER);
  const cast = body(caster, 'CastForParticipant');
  const leafSpend = cast.indexOf('session:SpendLeaves(side, leafCost)');
  const useSpend = cast.indexOf('state.usesLeft = state.usesLeft - 1');
  assert.ok(cast.indexOf('if session.Realtime then') > 0 && leafSpend > 0 && leafSpend < useSpend,
    'realtime leaf check and spend run before spending uses or starting cooldowns');
  assert.doesNotMatch(cast, /PlayerHand|queue|SummonSequence/, 'casting a skill never touches hand rotation');
  assert.match(body(caster, 'RequestCastPlayerSkill'), /session\.Realtime[^]*STALE/);
  assert.match(body(caster, 'TryCastSkillWithSerial'), /session\.Realtime[^]*seenCastSerials\[serial\][^]*STALE/);
  const input = source(INPUT);
  assert.match(body(input, 'TriggerRejectFeedback'), /reason == "SHARED_COOLDOWN" or reason == "STALE"/);
  assert.match(body(input, 'PresentResult'), /caster:RequestCastRealtimeFieldSkill\(request\.slot, request\.serial, session\.SessionGeneration\)/);
  assert.match(body(input, 'SetSummonCanceller'), /self\._T\.cancelSummonCallback = callback/);
  assert.match(body(input, 'SendIntent'), /result\.cancelSummon == true[^]*cancelSummon\(\)/);
  assert.doesNotMatch(input, /_TestBattleUI/, 'Combat/PlayerSkillInput must stay decoupled from TestBattle UI');
});
