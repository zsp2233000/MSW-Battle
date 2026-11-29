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
  const damage = body(source(SESSION), 'QueueSkillDamage');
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
  const cast = body(caster, 'TryCast');
  const spend = cast.indexOf('state.usesLeft = state.usesLeft - 1');
  const own = cast.indexOf('state.readyAt = self._T.clock + skill.CooldownSeconds');
  const shared = cast.indexOf('player.sharedReadyAt = self._T.clock + self.SharedCooldownSeconds');
  const queued = cast.indexOf('self._T.pending[self._T.sequence] =');
  for (const refusal of ['NOT_BATTLE', 'NOT_PARTICIPANT', 'NO_SKILL', 'UNSUPPORTED', 'NO_USES', 'SHARED_COOLDOWN', 'SKILL_COOLDOWN']) {
    assert.ok(cast.indexOf(`"${refusal}"`) > 0 && cast.indexOf(`"${refusal}"`) < spend, `${refusal} is refused before anything is spent`);
  }
  assert.ok(spend > 0 && own > spend && shared > own && queued > shared, 'one accepted cast spends, starts both cooldowns and queues the hit');
  assert.match(body(caster, 'Advance'), /IsBattleActive\(\)[^]*self\._T\.pending = \{\}/, 'the battle ending drops what was waiting');
});

test('the bottom button and the 1 key are one operation, and the bar shows only while this client can cast', () => {
  const input = source(INPUT);
  assert.match(body(input, 'HandleSkill1Click'), /self:Cast\(1\)/);
  assert.match(body(input, 'HandleKey'), /KeyboardKey\.Alpha1[^\n]*KeyboardKey\.Keypad1[^\n]*self:Cast\(1\)/);
  const cast = body(input, 'Cast');
  assert.match(cast, /self:GetCastableSession\(\)/);
  assert.match(cast, /session:RequestCastPlayerSkill\(slot\)/);
  const gate = body(input, 'GetCastableSession');
  for (const term of ['RequireMatchedFormations', 'session.Phase ~= "BATTLE"', 'session.Result ~= ""', 'ParticipantSide(player.PlayerComponent.ProfileCode) == ""']) {
    assert.ok(gate.includes(term), `the client gate checks ${term}`);
  }
  assert.match(input, /ConnectEvent\(KeyDownEvent, self\.HandleKey\)/);
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(KeyDownEvent/, 'the key is released with the session');
  assert.match(body(input, 'OnEndPlay'), /DisconnectEvent\(ButtonClickEvent/, 'and the button too');
  assert.match(body(input, 'OnUpdate'), /SetBarEnabled\(session ~= nil\)/);
});

test('the authored bar sits at the bottom with a touch-sized first button, and the script points at exactly those entities', () => {
  const battle = UIBuilder.read('ui/BattleGroup.ui');
  const bar = battle.find('SkillBar');
  assert.ok(bar, 'SkillBar exists');
  assert.equal(bar.jsonString.enable, false, 'hidden until the script finds a castable battle');
  const frame = battle.getComponent('SkillBar', 'MOD.Core.UITransformComponent');
  assert.deepEqual([frame.AnchorsMin.y, frame.AnchorsMax.y], [0, 0], 'anchored to the bottom edge');
  const button = battle.getComponent('SkillBar/Skill1', 'MOD.Core.UITransformComponent');
  assert.ok(button.RectSize.x >= 88 && button.RectSize.y >= 88, 'a touch-sized button');
  assert.ok(battle.hasComponent('SkillBar/Skill1', 'MOD.Core.ButtonComponent'));
  assert.equal(battle.getComponent('SkillBar/Skill1', 'MOD.Core.TextGUIRendererComponent').Text, '1', 'it names its key');
  const input = source(INPUT);
  assert.ok(input.includes(`property Entity skillBar = "${battle.getId('SkillBar')}"`), 'skillBar is the bar');
  assert.ok(input.includes(`property Entity skill1Button = "${battle.getId('SkillBar/Skill1')}"`), 'skill1Button is the first button');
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


test('the first skill icon travels to the clients as a synced property and fills the button face, a blank one leaves the default', () => {
  const session = source(SESSION);
  assert.match(session, /@Sync property string Skill1IconRUID = ""/);
  assert.match(body(session, 'LoadPlayerSkills'), /self.Skill1IconRUID = /, 'the server publishes the slot 1 icon when it loads the table');
  const input = source(INPUT);
  assert.match(body(input, 'ApplyIcon'), /skill1Button\.SpriteGUIRendererComponent\.ImageRUID = /);
  assert.match(body(input, 'ApplyIcon'), /icon == ""/, 'a blank icon keeps the authored face');
  assert.match(body(input, 'OnUpdate'), /self:ApplyIcon\(/);
});
