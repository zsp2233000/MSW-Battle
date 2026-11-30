const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #135: the first player skill. The rules run in player_skill_local.cjs (fengari) and the match in player_skill_runtime_probe.lua (Maker);
// these tests pin what only the files can say: who may call the cast entry, where the skills join the combat step, what ends them, and the HUD wiring.
const source = path => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`method \\w+ ${name}\\([^]*?(?=\\n    @|\\n    method|\\nend)`))?.[0] || '';
const SESSION = 'RootDesk/MyDesk/Combat/BattleSession.mlua';
const INPUT = 'RootDesk/MyDesk/Combat/PlayerSkillInput.mlua';

test('the client request names no player: the sender is the caster, and the formal entry is the only way to cast', () => {
  const session = source(SESSION);
  assert.match(session, /@ExecSpace\("Server"\)\n    method void RequestCastPlayerSkill\(integer slot\)/);
  assert.match(body(session, 'RequestCastPlayerSkill'), /self:TryCastPlayerSkillForUser\(senderUserId, slot\)/);
  const entry = body(session, 'TryCastPlayerSkillForUser');
  assert.match(session, /@ExecSpace\("ServerOnly"\)\n    method table TryCastPlayerSkillForUser\(string userId, integer slot\)/);
  assert.match(entry, /self\.RequireMatchedFormations/, 'only matched battles carry skills');
  assert.match(entry, /self:ParticipantProfileForUser\(userId\)/, 'the caster is a participant resolved from the user');
  assert.match(entry, /self\._T\.skillCaster:TryCast\(profile, slot\)/, 'the rules live in the caster');
  assert.match(entry, /self\._T\.skillCaster:Reject\("NOT_PARTICIPANT"/, 'a refusal has one shape and one log line, the caster\'s');
  const who = body(session, 'ParticipantProfileForUser');
  assert.match(who, /GetUserEntityByUserId\(userId\)/);
  assert.match(who, /player\.CurrentMap ~= self:GetMapEntity\(\)/, 'the player stands in this match room');
  assert.match(who, /self:ParticipantSide\(profile\) == ""/, 'a side of this match, by its sealed profile and not by entry order or screen side');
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

test('skills load for matched battles only, a bad table stops the match like MonsterData does, and every end of a match drops the state', () => {
  const session = source(SESSION);
  const load = body(session, 'LoadRosterFromMap');
  assert.match(load, /self\.RequireMatchedFormations and self:LoadPlayerSkills\(\) == false/);
  assert.ok(load.indexOf('LoadMonsterData') < load.indexOf('LoadPlayerSkills'), 'after the monster table, whose effect offsets the skills use');
  const loader = body(session, 'LoadPlayerSkills');
  assert.match(loader, /catalog:Load\(self\.PlayerSkillDataSetName\) == false then return self:FailConfiguration\(catalog\.ErrorMessage\)/);
  assert.match(loader, /catalog:ResolveEffectOffsets\(self\._T\.monsterCatalog\)/);
  assert.match(loader, /caster:Configure\(catalog, self\)/);
  assert.match(session, /property string PlayerSkillDataSetName = "PlayerSkillData"/);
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
  const cast = body(caster, 'Send');
  assert.match(body(caster, 'TryCast'), /self:Send\(profile, slot, nil\)/, 'a field skill is sent with no centre');
  assert.match(body(caster, 'TryCastAt'), /self:Send\(profile, slot, \{ x = x, y = y \}\)/, 'a point skill is sent with its centre');
  const spend = cast.indexOf('state.usesLeft = state.usesLeft - 1');
  const own = cast.indexOf('state.readyAt = self._T.clock + skill.CooldownSeconds');
  const shared = cast.indexOf('player.sharedReadyAt = self._T.clock + self.SharedCooldownSeconds');
  const queued = cast.indexOf('self._T.pending[self._T.sequence] =');
  for (const refusal of ['NOT_BATTLE', 'NOT_PARTICIPANT', 'NO_SKILL', 'UNSUPPORTED', 'NEEDS_POINT', 'NOT_POINT_SKILL', 'BAD_POINT', 'NO_USES', 'SHARED_COOLDOWN', 'SKILL_COOLDOWN']) {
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
  assert.match(cast, /self:GetCastableSession\(\)/);
  assert.match(body(input, 'PressSlot'), /view == nil or view\.canRequest == false then return \{ kind = "IGNORE" \}/, 'a used-up or empty slot sends nothing');
  assert.match(cast, /self:PressSlot\(slot, session\.MatchKey\)/, 'the key and the button go through the one press');
  assert.match(cast, /action\.kind == "CAST_FIELD"[^]*session:RequestCastPlayerSkill\(slot\)/, 'only a field skill is sent by the press');
  assert.doesNotMatch(cast, /usesLeft|UsesLeft/, 'the press deducts nothing: the bar changes only when the server publishes');
  const gate = body(input, 'GetCastableSession');
  for (const term of ['RequireMatchedFormations', 'session.Phase ~= "BATTLE"', 'session.Result ~= ""', 'ParticipantSide(player.PlayerComponent.ProfileCode) == ""']) {
    assert.ok(gate.includes(term), `the client gate checks ${term}`);
  }
  assert.match(input, /ConnectEvent\(KeyDownEvent, self\.HandleKey\)/);
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(KeyDownEvent/, 'the key is released with the session');
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(ButtonClickEvent/, 'and the buttons too');
  assert.match(body(input, 'OnUpdate'), /SetBarEnabled\(session ~= nil\)/);
  assert.match(body(input, 'OnUpdate'), /self:Refresh\(session\)/);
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
    for (const part of ['Aim', 'Slot', 'Icon', 'Mask', 'Cd', 'Name', 'Count', 'Key', 'Tag']) assert.ok(battle.find(`${groupPath}/${part}${slot}`), `${part}${slot} exists under SlotGroup${slot}`);
    // Only the leaf button takes clicks: every sibling part lets clicks fall through to the slot button / battlefield.
    for (const part of ['Aim', 'Icon', 'Mask', 'Key', 'Tag', 'Name', 'Count', 'Cd']) assert.equal(battle.getComponent(`${groupPath}/${part}${slot}`, 'MOD.Core.SpriteGUIRendererComponent').RaycastTarget, false, `${part}${slot} does not take clicks`);
    for (const part of ['Aim', 'Icon', 'Mask', 'Tag', 'Count', 'Cd']) assert.equal(battle.find(`${groupPath}/${part}${slot}`).jsonString.enable, false, `${part}${slot} starts hidden`);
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
  assert.match(view, /@ExecSpace\("Multicast"\)\n    method void PlayCastEffect\(string profile, string effectRUID, number offsetX, number offsetY\)/);
  const play = body(view, 'PlayCastEffect');
  assert.match(play, /effectRUID == ""[^\n]*then return end/, 'a blank RUID is skipped');
  assert.match(play, /session:ParticipantSide\(profile\)/, 'the one side rule, never a comparison with the two profiles');
  assert.match(play, /self\._T\.avatars/, 'the avatar of this viewer, not the authoritative player');
  assert.match(play, /mine == "ENEMY" then screenX = -screenX/, 'the mirrored viewer sees the offset mirrored');
  assert.match(play, /_EffectService:PlayEffect\(effectRUID, record\.entity, Vector3\(origin\.x \+ screenX.*Vector3\(1, 1, 1\)/, 'upright and at full size where the avatar stands, not attached to a mirrored parent');
  assert.match(body(source(SESSION), 'PlaySkillCastEffect'), /view:PlayCastEffect\(profile, effectRUID, offsetX, offsetY\)/);
});

test('the catalog asks for every column of the table, so a column added to the CSV cannot be missed by the loader', () => {
  const header = fs.readFileSync('RootDesk/MyDesk/Data/PlayerSkillData.csv', 'utf8').replace(/^\uFEFF/, '').split(/\r?\n/)[0].split(',');
  const loader = source('RootDesk/MyDesk/Combat/PlayerSkillCatalog.mlua').match(/local requiredColumns = \{([^]*?)\}/)[1];
  const required = [...loader.matchAll(/"(\w+)"/g)].map(match => match[1]);
  assert.deepEqual([...required].sort(), [...header].sort());
});


test('the server publishes the slots once and its own state after its accepted cast, and the client draws only from those texts', () => {
  const session = source(SESSION);
  for (const name of ['SkillBarDefinition', 'HomeSkillState', 'AwaySkillState']) assert.match(session, new RegExp(`@Sync property string ${name} = ""`));
  assert.match(body(session, 'LoadPlayerSkills'), /self\.SkillBarDefinition = caster:BuildBarDefinition\(\)/);
  assert.match(body(session, 'PublishSkillState'), /side == "PLAYER" then self\.HomeSkillState = text elseif side == "ENEMY" then self\.AwaySkillState = text/);
  assert.match(body(session, 'ResetPlayerSkills'), /self\.HomeSkillState = ""[^]*self\.AwaySkillState = ""/);
  const caster = source('RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua');
  const accepted = caster.slice(caster.indexOf('-- Accepted:'), caster.indexOf('return { accepted = true'));
  assert.match(accepted, /self:PublishState\(profile\)/);
  const reject = body(caster, 'Reject');
  assert.doesNotMatch(reject, /PublishSkillState/, 'a refusal publishes nothing');
  const refresh = body(source(INPUT), 'Refresh');
  assert.match(refresh, /ProfileCode/, 'a client reads the state of its own profile');
  assert.match(refresh, /_UtilLogic\.ServerElapsedSeconds/, 'the wait runs on the server clock');
});

test('the bar helpers carry their execution space, the client reads its side through the session, and a drift is re-announced from the battle step', () => {
  const caster = source('RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua');
  for (const name of ['IsCastable', 'BuildBarDefinition', 'BuildStateRows', 'BuildStateText', 'PublishState', 'Resync']) {
    assert.match(caster, new RegExp(`@ExecSpace\\("ServerOnly"\\)\\n    method \\w+ ${name}\\(`), `${name} is server only`);
  }
  assert.match(body(caster, 'Advance'), /self:Resync\(\)/, 'the battle step checks for drift');
  assert.match(body(caster, 'Send'), /not self:IsCastable\(skill\)/, 'one rule says what can be cast, for the refusal and for the bar');
  const input = source(INPUT);
  for (const name of ['SplitText', 'ParseBarDefinition', 'ParseBarState', 'BuildSlotView']) {
    assert.match(input, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\n    method \\w+ ${name}\\(`), `${name} is client only`);
  }
  assert.match(body(input, 'Refresh'), /session:SkillStateForProfile\(profile\)/);
  assert.match(body(input, 'Refresh'), /\[VRF\]\[PlayerSkillInput\] bar state=/, 'a changed state leaves a trace');
});

test('the cover sits under the texts, a hidden bar forgets the last match, and a missing part is looked for again', () => {
  const battle = UIBuilder.read('ui/BattleGroup.ui');
  for (const slot of [1, 2, 3, 4]) {
    const order = ['Aim', 'Slot', 'Icon', 'Mask', 'Key', 'Tag', 'Count', 'Name', 'Cd'].map(part => battle.find(`SkillBar/SlotGroup${slot}/${part}${slot}`).jsonString.displayOrder);
    assert.deepEqual(order, [...order].sort((a, b) => a - b), `slot ${slot}: aim glow behind button, icon, cover, then badges/labels, the countdown last`);
  }
  const input = source(INPUT);
  const hide = body(input, 'SetBarEnabled');
  assert.match(hide, /if not enabled then[^]*self\._T\.views = \{\}[^]*self\._T\.stateText = nil/, 'a hidden bar drops the views and texts of the last match');
  assert.match(body(input, 'PressSlot'), /view == nil or view\.canRequest == false then return/, 'a press before the bar has drawn the new match sends nothing');
  assert.match(body(input, 'Refresh'), /self:EnsureParts\(\)/, 'parts missing at the start are looked for again');
  assert.match(body(input, 'EnsureParts'), /self\._T\.partsReady = ready/);
  const session = source(SESSION);
  assert.match(body(session, 'PublishSkillState'), /ParticipantSide\(profile\)/, 'the side comes from the one place that knows it');
});

test('the point skill: the click belongs to the client, the judgement to the server, and both ask the one rule of the field', () => {
  const session = source(SESSION);
  assert.match(session, /@ExecSpace\("Server"\)\n    method void RequestCastPlayerSkillAt\(integer slot, number x, number y, integer serial\)/);
  const request = body(session, 'RequestCastPlayerSkillAt');
  assert.match(request, /self:TryCastPlayerSkillAtForUser\(senderUserId, slot, x, y\)/, 'who casts is the sender, never an argument');
  assert.match(request, /self:ReceiveCastReply\(self\.MatchKey, serial, result\.accepted, result\.reason, senderUserId\)/, 'the sender is answered with the match and the serial it sent');
  assert.match(session, /@ExecSpace\("Client"\)\n    method void ReceiveCastReply\(string matchKey, integer serial, boolean accepted, string reason\)/);
  assert.match(body(session, 'ReceiveCastReply'), /_PlayerSkillInput:OnCastReply\(matchKey, serial, accepted, reason\)/);
  assert.match(session, /@ExecSpace\("ServerOnly"\)\n    method table TryCastPlayerSkillAtForUser/);
  assert.match(body(session, 'TryCastPlayerSkillAtForUser'), /ParticipantProfileForUser\(userId\)[^]*TryCastAt\(profile, slot, x, y\)/);
  assert.match(body(session, 'CheckSkillPoint'), /_FormationMapLayout:CheckPlacement\(x, y, \{\}, "ARENA", self:GetRectTileMapComponent\(\)\)\.reason/, 'the field\'s placement rule over its native ground: no spacing, no side');
  assert.match(session, /@ExecSpace\("ServerOnly"\)\n    method void PlaySkillPointEffect/);
  const view = source('RootDesk/MyDesk/Combat/BattleView.mlua');
  assert.match(view, /@ExecSpace\("Multicast"\)\n    method void PlayPointEffect\(number x, number y, string effectRUID, number offsetX, number offsetY\)/);
  assert.match(body(view, 'PlayPointEffect'), /_FormationMapLayout:MirrorX\(x\)/, 'the away viewer sees the point mirrored');

  const caster = source('RootDesk/MyDesk/Combat/PlayerSkillCaster.mlua');
  assert.match(body(caster, 'Send'), /session:CheckSkillPoint\(point\.x, point\.y\) ~= ""/, 'the server judges the centre with the same rule the preview uses');
  assert.match(body(caster, 'IsInsideCircle'), /<= radius \* radius \+ self\.PointTolerance/, 'the line counts');
  assert.doesNotMatch(body(caster, 'IsInsideCircle'), /Size|Bound|Collider|Sprite/, 'the picture never decides a hit');

  const input = source(INPUT);
  assert.match(body(input, 'JudgeCursor'), /session:CheckSkillPoint\(point\.x, point\.y\)/, 'the preview asks the same rule as the server');
  assert.match(body(input, 'ConfirmAt'), /aim\.mode = "CONFIRMING"[^]*aim\.serial = self\._T\.serial/, 'a click fixes the point, takes the next serial and waits');
  const touch = body(input, 'HandleScreenTouch');
  assert.match(touch, /event\.TouchId ~= 1/, 'the first touch only');
  assert.match(touch, /IsPointerOverUI\(event\.TouchId\)/, 'a click on the HUD is never a point');
  assert.match(touch, /session:RequestCastPlayerSkillAt\(action\.slot, action\.x, action\.y, action\.serial\)/);
  assert.match(touch, /GetLocalFaction\(session\)/, 'the click is turned back into field coordinates for the away side');
  assert.match(input, /ConnectEvent\(ScreenTouchEvent, self\.HandleScreenTouch\)/);
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(ScreenTouchEvent/, 'the click is released with the session');
  const keys = body(input, 'HandleKey');
  assert.match(keys, /KeyboardKey\.Escape or key == KeyboardKey\.Mouse1[^]*self:Cancel\(\)/, 'Esc and the right button cancel');
  assert.match(body(input, 'OnUpdate'), /self:SyncAim\(session\)[^]*self:ExpireAim\([^)]*\)[^]*self:ApplyAim\(session\)/, 'leaving the battle ends the pointing every frame');
  assert.match(body(input, 'ApplyAim'), /self:SetAiming\(slot, aim\.mode ~= "NONE" and aim\.slot == slot\)/, 'the aimed slot is lit');
  assert.match(body(input, 'ShowRing'), /view\.radius \* 2/, 'the ring is the skill\'s diameter in world units, not a fixed size');
  for (const name of ['FieldPoint', 'JudgeCursor', 'GetAim', 'PressSlot', 'Cancel', 'ConfirmAt', 'OnCastReply', 'ExpireAim', 'SyncAim', 'ApplyAim', 'ShowRing', 'EnsureRing', 'DestroyRing', 'HandleScreenTouch']) {
    assert.match(input, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\n    method \\w+ ${name}\\(`), `${name} is client only`);
  }
});
