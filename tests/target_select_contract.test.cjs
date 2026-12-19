const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

// #124: the world map's target selection replaces the attack panel. The rules run in target_select_local.cjs (fengari); these tests pin what only the
// files can say: the authored window and row buttons, who may call what, that the retired panel is gone, and that the scripts bind paths that exist.
const source = path => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const body = (text, name) => text.match(new RegExp(`(?:method \\w+|handler) ${name}\\([^]*?(?=\\n    @|\\n    method|\\n    handler|\\nend)`))?.[0] || '';
const annotation = (text, name) => text.match(new RegExp(`((?:    @[^\\n]+\\n)+)    (?:method \\w+|handler) ${name}\\(`))?.[1] || '';
const attack = () => source('RootDesk/MyDesk/Formations/FactionWarAttack.mlua');
const mapServer = () => source('RootDesk/MyDesk/Formations/FactionWarMap.mlua');
const mapClient = () => source('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
const townClient = () => source('RootDesk/MyDesk/Formations/FactionWarUI.mlua');
const ui = () => UIBuilder.read('ui/WorldMapGroup.ui');
const TOWNS = ['nanzih', 'zuoying', 'gushan', 'yancheng'];
const sprite = 'MOD.Core.SpriteGUIRendererComponent';
const button = 'MOD.Core.ButtonComponent';
const textComponent = 'MOD.Core.TextGUIRendererComponent';
const CARD_BUTTON = '9505617fb63c447c8ff9c15c18d88064';
const BASE_FRAME = 'ac319875b43f40ea86a069c468a1a26e';

test('every side-list row has a Cardgame pick button (hidden, touch sized, last in the row) and a veil', () => {
  const file = ui();
  for (const id of TOWNS) {
    const row = `Overlay/Window/Side/Rows/${id}`;
    assert.ok(file.hasComponent(`${row}/Pick`, button), `${id} has a pick button`);
    assert.equal(file.getComponent(`${row}/Pick`, sprite).ImageRUID.DataId, CARD_BUTTON, `${id} pick is a Cardgame button`);
    assert.equal(file.getComponent(`${row}/Pick`, button).Transition, 2, `${id} pick swaps sprites on hover and press`);
    assert.equal(file.find(`${row}/Pick`).jsonString.enable, false, `${id} pick waits for the server's list`);
    const size = file.getComponent(`${row}/Pick`, 'MOD.Core.UITransformComponent').RectSize;
    assert.ok(size.x >= 88 && size.y >= 88, `${id} pick is a full touch target`);
    assert.ok(file.find(`${row}/Dim`), `${id} has a veil`);
    assert.equal(file.find(`${row}/Dim`).jsonString.enable, false, `${id} veil waits for the selection mode`);
    assert.equal(file.getComponent(`${row}/Dim`, sprite).RaycastTarget, false, `${id} veil takes no click (the row under it is not a control)`);
    const order = name => file.find(`${row}/${name}`).jsonString.displayOrder;
    for (const earlier of ['Name', 'Here', 'Owner', 'Value', 'Bar']) assert.ok(order('Pick') > order(earlier), `${id}/Pick is drawn above ${earlier}, so it receives the click`);
    for (const part of ['Name', 'Owner', 'Value', 'Bar']) assert.ok(file.find(`${row}/${part}`), `${id}/${part} (the view) is untouched`);
  }
});

test('the confirmation window is a Cardgame dialog above the map: title, both strengths, capital note, status, 是 and 否, nothing outside closes it', () => {
  const file = ui();
  assert.ok(file.find('Confirm'), 'Confirm exists');
  assert.equal(file.find('Confirm').jsonString.enable, false, 'closed by default');
  assert.equal(file.getComponent('Confirm', sprite).RaycastTarget, true, 'the dimmer blocks the map behind it');
  assert.equal(file.hasComponent('Confirm', button), false, 'and has no handler: a click outside the window does nothing');
  const order = name => file.find(name).jsonString.displayOrder;
  assert.ok(order('Confirm') > order('Overlay') && order('Confirm') > order('OpenButton'), 'drawn above the map window');
  const inFile = file.build().ContentProto.Entities.map(entity => entity.path.replace('/ui/WorldMapGroup/', ''));
  assert.ok(inFile.every((path, index) => !path.startsWith('Overlay/') || index < inFile.indexOf('Confirm')), 'the confirmation follows the entire map subtree in render order');
  assert.equal(file.getComponent('Confirm/Window', sprite).RaycastTarget, true, 'the window takes the click itself');
  assert.equal(file.getComponent('Confirm/Window/Frame', sprite).ImageRUID.DataId, BASE_FRAME, 'the hollow Base_4 frame');
  assert.equal(file.getComponent('Confirm/Window/Frame', sprite).FillCenter, false, 'it only draws the border');
  for (const part of ['Title', 'Origin', 'Target', 'Note', 'Status']) assert.ok(file.hasComponent(`Confirm/Window/${part}`, textComponent), `${part} is a text`);
  for (const [name, label] of [['Yes', '是'], ['No', '否']]) {
    const path = `Confirm/Window/${name}`;
    assert.ok(file.hasComponent(path, button), `${name} is a button`);
    assert.equal(file.getComponent(path, textComponent).Text, label, `${name} says ${label}`);
    assert.equal(file.getComponent(path, sprite).ImageRUID.DataId, CARD_BUTTON, `${name} is a Cardgame button`);
    const size = file.getComponent(path, 'MOD.Core.UITransformComponent').RectSize;
    assert.ok(size.x >= 88 && size.y >= 88, `${name} is a full touch target`);
  }
  const controls = file.listEntities().filter(node => node.path.startsWith('/ui/WorldMapGroup/Confirm') && file.hasComponent(node.path, button));
  assert.deepEqual(controls.map(node => node.path.split('/').pop()).sort(), ['No', 'Yes'], 'the only controls are 是 and 否');
  const texts = file.listEntities().filter(node => node.path.includes('/Confirm') && file.hasComponent(node.path, textComponent)).map(node => file.getComponent(node.path, textComponent).Text);
  assert.ok(texts.every(value => !value.includes('編隊')), 'the glossary says 隊伍, never 編隊');
});

test('the map and the view are unchanged and the retired attack panel is gone from the authored UI', () => {
  const file = ui();
  assert.equal(file.find('Overlay').jsonString.enable, false, 'the map starts closed');
  assert.equal(file.find('OpenButton').jsonString.enable, false, 'the button appears only in towns');
  for (const id of TOWNS) assert.ok(file.find(`Overlay/Window/Map/Content/Towns/${id}/Crest`), `${id} crest`);
  assert.equal(UIBuilder.read('ui/FactionWarGroup.ui').find('AttackPanel'), null, 'no AttackPanel');
});

test('the NPC press asks the server, which answers once with the whole selection', () => {
  const text = attack();
  assert.match(annotation(text, 'RequestSelect'), /@ExecSpace\("Server"\)/, 'RequestSelect is the Server RPC');
  assert.match(body(text, 'RequestSelect'), /self:SelectFor\(senderUserId\)/, 'it identifies the caller on the server');
  assert.match(annotation(text, 'ReceiveSelect'), /@ExecSpace\("Client"\)/);
  assert.match(text, /method void ReceiveSelect\(string town, string status, table header, table targets, table board\)/, 'the reply carries status, header, targets and the map board');
  assert.match(body(text, 'ReceiveSelect'), /_FactionWarMapUI:ShowSelect\(town, status, header, targets, board\)/);
  const select = body(text, 'SelectFor');
  assert.equal((select.match(/_FactionWarTownDocument:Read|self:Resolve\(/g) || []).length, 1, 'the town table is read once, through Resolve');
  assert.match(select, /self:Targets\(town, faction, towns\)/, 'the targets are the server\'s Targets');
  assert.match(select, /_FactionWarMap:Board\(towns\)/, 'the map board is built from the same read');
  assert.match(select, /\{ towns = board\.towns, links = board\.links \}/, 'with its links');
  const ready = select.slice(select.indexOf('else\n                    local board'));
  assert.match(ready, /"READY"[^]*_FactionWarMap:WatchMap\(userId, player\)/, 'only READY registers the map viewer');
  assert.equal((select.match(/WatchMap/g) || []).length, 1, 'and nothing else does');
  for (const status of ['UNAVAILABLE', 'NOT_OWNED', 'NO_TARGETS']) {
    assert.match(select, new RegExp(`ReceiveSelect\\(town, "${status}", \\{\\}, \\{\\}, \\{\\}, userId\\)`), `${status} answers with the status alone`);
  }
  assert.match(select, /ReceiveSelect\(town, "ENGAGED", \{ target = _MatchFlow:TargetForUser\(userId\) \}, \{\}, \{\}, userId\)/, 'ENGAGED also names the town being attacked (#127)');
  assert.match(select, /local targets = self:Targets\(town, faction, towns\)\s+if #targets == 0 then\s+[^\n]*\n\s+self:ReceiveSelect\(town, "NO_TARGETS", \{\}, \{\}, \{\}, userId\)\s+else/, 'an owner with no adjacent enemy town gets NO_TARGETS, not an empty map (#127)');
  assert.ok(select.indexOf('"NO_TARGETS"') < select.indexOf('"READY"'), 'and it is decided before READY registers the viewer');
  assert.equal((select.match(/self:Targets\(/g) || []).length, 1, 'from the one list that READY then carries');
  assert.match(select, /_FactionWarLanding:Judge\(userId, \{ kind = "CHECK", town = town, board = towns \}\)/, 'a fallen departure town still sends the player to their capital');
  assert.match(body(text, 'CanTarget'), /self:Targets\(origin, faction, towns\)/, 'the attack check uses the same list');
  assert.match(body(text, 'AttackFor'), /self:CanTarget\(origin, target, faction, towns\)/, 'and repeats it on the server');
  assert.match(annotation(text, 'ReceiveAttackResult'), /@ExecSpace\("Client"\)/);
  assert.match(body(text, 'ReceiveAttackResult'), /_FactionWarMapUI:ShowAttackResult\(result\)/, 'the result goes to the map');
});

test('the attack panel, its request and the panel viewers are gone; the viewers are the map\'s and the siege panel\'s', () => {
  const retired = /RequestOptions|ReceiveOptions|OptionsFor|ShowAttackOptions|ShowAttackBoard|CloseAttack|RenderAttack|AttackStatusText|WatchPanel|RequestPanelClose|ReceivePanelBoard|panelViewers|PushStrengths|AttackPanel/;
  const walk = dir => fs.readdirSync(dir, { withFileTypes: true }).flatMap(entry => entry.isDirectory() ? walk(`${dir}/${entry.name}`) : [`${dir}/${entry.name}`]);
  for (const file of walk('RootDesk').filter(name => name.endsWith('.mlua'))) assert.doesNotMatch(source(file), retired, `${file} names nothing of the attack panel`);
  const text = mapServer();
  assert.match(text, /self\._T\.viewers = \{\}/);
  assert.match(text, /self\._T\.siegeViewers = \{\}/);
  assert.equal((text.match(/self\._T\.\w*[vV]iewers = \{\}/g) || []).length, 2, 'two kinds of viewer: the map and the siege panel');
  assert.match(annotation(text, 'WatchMap'), /@ExecSpace\("ServerOnly"\)/, 'a script can register a viewer, a client cannot');
  assert.match(body(text, 'WatchMap'), /self:Watching\(userId, player\)[^]*self\._T\.viewers\[userId\] = \{ player = player \}/, 'only a player standing in a town, as the server knows them');
  assert.doesNotMatch(body(text, 'WatchMap'), /Refresh|Read\(/, 'it adds no read: the reply already carries the board');
  assert.match(body(text, 'BoardChanged'), /next\(self\._T\.viewers\) == nil and next\(self\._T\.siegeViewers\) == nil/, 'a room with neither kind reads nothing');
});

test('the map script binds only paths that the authored UI has, in selection mode and in the view', () => {
  const file = ui();
  const text = mapClient();
  for (const literal of new Set([...text.matchAll(/"((?:Confirm|Message|Overlay)\/[\w/]*\w)"/g)].map(match => match[1]))) {
    assert.ok(file.find(literal), `${literal} exists`);
  }
  for (const id of TOWNS) assert.ok(file.find(`Overlay/Window/Side/Rows/${id}/Pick`), `${id}/Pick exists`);
  assert.match(text, /"Overlay\/Window\/Side\/Rows\/" \.\. id \.\. "\/Pick", function\(\) self:Pick\(id\) end/, 'each pick button picks its own town');
  assert.match(text, /self:Bind\("Confirm\/Window\/Yes", function\(\) self:ConfirmAttack\(\) end\)/);
  assert.match(text, /self:Bind\("Confirm\/Window\/No", function\(\) self:Decline\(\) end\)/);
  assert.match(text, /self:Bind\("Message\/Window\/Ok", function\(\) self:DismissMessage\(\) end\)/);
  const declared = [...text.matchAll(/\n((?:    @[^\n]+\n)*)    method \w+ (\w+)\(/g)];
  for (const method of declared) assert.match(method[1], /@ExecSpace\("ClientOnly"\)/, `${method[2]} runs on the client only`);
  assert.ok(declared.length > 0, 'client methods were found');
});

test('the confirmation renders the authored fields, and READY does not make a second map subscription', () => {
  const text = mapClient();
  assert.doesNotMatch(body(text, 'ShowSelect'), /_FactionWarMap:RequestOpen\(\)/);
  const confirm = body(text, 'RenderConfirm');
  for (const [node, field] of Object.entries({ Title: 'title', Origin: 'origin', Target: 'target', Note: 'note', Status: 'status' })) {
    assert.ok(confirm.includes(`self:SetText("Confirm/Window/${node}", confirm.${field})`), node);
  }
});

test('both town NPCs and the gate authorize world input before dispatching their own command', () => {
  for (const [name, command] of [['FactionWarNpc', '_FactionWarMapSession:RequestSelection'], ['FactionWarLobbyNpc', '_FormationLobby:OpenTownPanel'], ['FactionWarGate', '_FactionWar:RequestGate']]) {
    const handler = body(source(`RootDesk/MyDesk/Formations/${name}.mlua`), 'HandleInteractionEvent');
    const gate = 'if not _OverlayCoordinator:AllowsWorldInput(event.InteractionEntity) then return end';
    assert.ok(handler.includes(gate) && handler.indexOf(command) > handler.indexOf(gate));
    assert.doesNotMatch(handler, /_FactionWarMapUI/);
  }
});

test('the message window (#127) is a Cardgame dialog above the map and the confirmation window, with one 確定 button, shown without a map', () => {
  const file = ui();
  assert.ok(file.find('Message'), 'Message exists');
  assert.equal(file.find('Message').jsonString.enable, false, 'closed by default');
  assert.equal(file.getComponent('Message', sprite).RaycastTarget, true, 'the dimmer blocks everything behind it');
  assert.equal(file.hasComponent('Message', button), false, 'and has no handler: a click outside the window does nothing');
  const inFile = file.build().ContentProto.Entities.map(entity => entity.path.replace('/ui/WorldMapGroup/', ''));
  assert.ok(inFile.every((path, index) => !/^(Overlay|Confirm)\//.test(path) || index < inFile.indexOf('Message')), 'drawn after, so above, the confirmation window and the map');
  assert.ok(file.find('Message').jsonString.displayOrder > file.find('Confirm').jsonString.displayOrder, 'with the display order to match');
  assert.equal(file.getComponent('Message/Window', sprite).RaycastTarget, true, 'the window takes the click itself');
  assert.equal(file.getComponent('Message/Window/Frame', sprite).ImageRUID.DataId, BASE_FRAME, 'the hollow Base_4 frame');
  assert.equal(file.getComponent('Message/Window/Frame', sprite).FillCenter, false);
  assert.ok(file.hasComponent('Message/Window/Text', textComponent), 'one text');
  const controls = file.listEntities().filter(node => node.path.startsWith('/ui/WorldMapGroup/Message') && file.hasComponent(node.path, button));
  assert.deepEqual(controls.map(node => node.path.split('/').pop()), ['Ok'], 'the only control is 確定');
  assert.equal(file.getComponent('Message/Window/Ok', textComponent).Text, '確定');
  assert.equal(file.getComponent('Message/Window/Ok', sprite).ImageRUID.DataId, CARD_BUTTON, 'a Cardgame button');
  const size = file.getComponent('Message/Window/Ok', 'MOD.Core.UITransformComponent').RectSize;
  assert.ok(size.x >= 88 && size.y >= 88, 'a full touch target');
  assert.equal(file.getComponent('Message/Window/Ok', sprite).Color.a, 1, 'untinted, like the other Cardgame buttons');
  assert.match(source('assets/worldmap/build_message_ui.cjs'), /messagePaths\(\)[^]*addMessageUi\(b\)/, 'a delta build script replaces only the message window');
  assert.match(source('assets/worldmap/select_ui.cjs'), /addMessageUi\(b\);\n\}/, 'and a full rebuild of the selection parts includes it, last');
});

test('the map displays the refusal returned by the session', () => {
  assert.match(body(mapClient(), 'ShowSelect'), /self:ShowMessage\(decision\.message\)/);
});

test('the #127 Maker client probe implements every step its header orders, presses the real key, and the README, ADR and glossary name the message window', () => {
  const probe = source('tests/target_select_message_client_runtime_probe.lua');
  const readme = source('tests/README.md');
  const order = probe.match(/^-- Order [^\n]*\n((?:--[^\n]*\n)+?)-- Final/m)[1];
  const header = [...order.matchAll(/(?<![#\d])\b(\d{1,2}) ([A-Z_]{4,})/g)].map(match => [Number(match[1]), match[2]]);
  assert.deepEqual(header.map(step => step[0]), Array.from({ length: 14 }, (_, index) => index + 1), 'the header numbers 14 steps from 1 without gaps');
  const implemented = [...probe.matchAll(/(?:if|elseif) STEP == "([A-Z_]+)" then/g)].map(match => match[1]);
  for (const name of new Set(header.map(step => step[1]))) {
    assert.ok(implemented.includes(name), `${name} is implemented`);
    assert.ok(probe.includes(`[VRF][TargetMessage] ${name} PASS`), `${name} ends in a PASS line`);
    assert.ok(readme.includes(`\`${name}\``), `the README names ${name}`);
  }
  assert.match(probe, /maker_keyboard_input/, 'the interaction key is a real key tap');
  assert.match(probe, /ActionKey == KeyboardKey\.E/, 'on the key the NPC answers');
  assert.match(probe, /GetChildComponentsByTypeName\(typeName, true\)/, 'beside the real NPC entities of the town');
  assert.match(probe, /if not ok then log_error\("\[VRF\]\[TargetMessage\] " \.\. STEP \.\. " FAIL "/, 'a failed step reports itself');
  assert.doesNotMatch(probe, /_FactionWarAttack\.\w+ = |_FactionWarMapUI\.\w+ = /, 'it never replaces a production method');
  const adr = source('docs/adr/0015-world-map-is-viewed-in-towns-and-pushed-by-settlement-events.md');
  for (const word of ['補記（#127）', 'NO_TARGETS', 'BeginSelect', 'AskTimeout', 'BlocksInteraction']) assert.ok(adr.includes(word), `ADR 0015 records ${word}`);
  assert.ok(source('CONTEXT.md').includes('**訊息視窗**'), 'CONTEXT.md defines the message window');
});

test('the builder scripts, ADR 0015 and the glossary agree with the code', () => {
  assert.match(source('assets/worldmap/build_ui.cjs'), /addSelectUi\(b\)/, 'a full rebuild of the map includes the selection parts');
  assert.match(source('assets/worldmap/build_select_ui.cjs'), /UIBuilder\.load\(uiFile\)[^]*addSelectUi\(b\)/, 'the delta script adds them to the existing file');
  assert.ok(fs.existsSync('assets/siege/remove_attack_panel_ui.cjs'), 'and the attack panel has a removal script');
  assert.doesNotMatch(source('assets/siege/build_siege_ui.cjs'), /AttackPanel\/Window/, 'the team preview build no longer draws the attack panel');
  const adr = source('docs/adr/0015-world-map-is-viewed-in-towns-and-pushed-by-settlement-events.md');
  for (const word of ['補記（#124）', 'RequestSelect', 'WatchMap', '選目標模式']) assert.ok(adr.includes(word), `ADR 0015 records ${word}`);
  const context = source('CONTEXT.md');
  for (const word of ['選目標模式', '確認視窗', '國戰大地圖']) assert.ok(context.includes(word), `CONTEXT.md names ${word}`);
});

test('the Maker client probe implements every step its header orders, ends each in a PASS line, and the README names them', () => {
  const probe = source('tests/target_select_client_runtime_probe.lua');
  const readme = source('tests/README.md');
  const order = probe.match(/^-- Order [^\n]*\n((?:--   [^\n]*\n)+)/m)[1];
  const header = [...order.matchAll(/(\d+) ([A-Z_]+)/g)].map(match => [Number(match[1]), match[2]]);
  assert.deepEqual(header.map(step => step[0]), Array.from({ length: 13 }, (_, index) => index + 1), 'the header numbers 13 steps from 1 without gaps');
  const implemented = [...probe.matchAll(/(?:if|elseif) STEP == "([A-Z_]+)" then/g)].map(match => match[1]);
  for (const [, name] of header) {
    assert.ok(implemented.includes(name), `${name} is implemented`);
    assert.ok(probe.includes(`[VRF][TargetSelect] ${name} PASS`), `${name} ends in a PASS line`);
    assert.ok(readme.includes(`\`${name}\``), `the README names ${name}`);
  }
  for (const extra of ['PENDING', 'PENDING_CLOSE']) assert.ok(implemented.includes(extra) && readme.includes(`\`${extra}\``), `${extra} is implemented and documented`);
  assert.match(probe, /if not ok then log_error\("\[VRF\]\[TargetSelect\] " \.\. STEP \.\. " FAIL "/, 'a failed step reports itself');
  assert.match(probe, /_OverlayCoordinator:AllowsWorldInput\(player\)[^]*_FactionWarMapSession:RequestSelection\(\)/, 'the probe uses the NPC\'s guarded command');
  const session = source('RootDesk/MyDesk/Formations/FactionWarMapSession.mlua');
  const view = source('RootDesk/MyDesk/Formations/FactionWarMapUI.mlua');
  assert.doesNotMatch(view, /MapRequestLayer|ExpireAsk/);
  assert.match(body(session, 'ReceiveSelection'), /self:ReleaseSelection\(\)[^]*self:CanOpenMap\(\)/, 'release the request before testing the new layer');
  assert.match(body(session, 'Tick'), /now <= s.deadline[^]*self:ReleaseSelection\(\)/);
  assert.match(body(session, 'OnEndPlay'), /self:ReleaseSelection\(\)/);
  assert.match(body(session, 'RequestSelection'), /:Open\(_OverlayCoordinator\.MapRequestLayer\)[^]*:BeginSelection\([^]*_FactionWarAttack:RequestSelect\(\)/, 'the pending layer is reserved before the real request');
  assert.match(probe, /SendEvent\(ButtonClickEvent\(entity\)\)/, 'and presses the real buttons');
  assert.doesNotMatch(probe, /_FactionWarAttack\.RequestAttack = /, 'it never replaces a production method');
});

test('the side panel line (#128) is a text beneath the legend and above the status, takes no click, and sits in front of both windows in the file', () => {
  const file = ui();
  const line = 'Overlay/Window/Side/Notice';
  assert.ok(file.hasComponent(line, textComponent), 'Notice is a text');
  assert.equal(file.find(line).jsonString.enable, false, 'hidden until there is something to say');
  assert.equal(file.getComponent(line, textComponent).Text, '', 'with no text');
  assert.equal(file.getComponent(line, sprite).RaycastTarget, false, 'it takes no click');
  const inFile = file.build().ContentProto.Entities.map(entity => entity.path.replace('/ui/WorldMapGroup/', ''));
  assert.ok(inFile.indexOf(line) > inFile.indexOf('Overlay/Window/Side/Status'), 'after the rest of the side panel');
  assert.ok(inFile.indexOf(line) < inFile.indexOf('Confirm') && inFile.indexOf('Confirm') < inFile.indexOf('Message'), 'and before the confirmation and message windows, which stay above it');
  const top = path => file.getComponent(`Overlay/Window/Side/${path}`, 'MOD.Core.UITransformComponent').anchoredPosition.y;
  assert.ok(top('Notice') < top('Legend'), 'notice is below the legend with the same top anchor');
  const select = source('assets/worldmap/select_ui.cjs');
  assert.match(select, /function addSelectUi\(b\) \{\n  addNoticeUi\(b\);/, 'a full rebuild adds it first, before the windows');
  assert.match(select, /noticePaths\(\)/, 'its path is listed for a rebuild');
  assert.match(source('assets/worldmap/build_notice_ui.cjs'), /noticePaths\(\)[^]*addNoticeUi\(b\)/, 'a delta build script replaces only the line');
});



test('the #128 Maker client probe implements every step its header orders, uses real settlements and the real button, and the README and ADR name them', () => {
  const probe = source('tests/target_select_invalidate_client_runtime_probe.lua');
  const readme = source('tests/README.md');
  const order = probe.match(/^-- Order [^\n]*\n((?:--   [^\n]*\n)+)/m)[1];
  const header = [...order.matchAll(/(\d+) ([A-Z_]+)/g)].map(match => [Number(match[1]), match[2]]);
  assert.deepEqual(header.map(step => step[0]), Array.from({ length: 19 }, (_, index) => index + 1), 'the header numbers 19 steps from 1 without gaps');
  const implemented = [...probe.matchAll(/(?:if|elseif) STEP == "([A-Z_]+)"(?: or STEP == "([A-Z_]+)")? then/g)].flatMap(match => [match[1], match[2]]).filter(Boolean);
  for (const name of new Set(header.map(step => step[1]))) {
    assert.ok(implemented.includes(name), `${name} is implemented`);
    assert.ok(probe.includes(`[VRF][TargetInvalidate] ${name} PASS`) || probe.includes('"[VRF][TargetInvalidate] " .. STEP .. " PASS'), `${name} ends in a PASS line`);
    assert.ok(readme.includes(`\`${name}\``), `the README names ${name}`);
  }
  assert.match(probe, /if not ok then log_error\("\[VRF\]\[TargetInvalidate\] " \.\. STEP \.\. " FAIL "/, 'a failed step reports itself');
  assert.match(probe, /_FactionWarAttack:Settle\(/, 'the board changes through a real settlement result');
  assert.match(probe, /SendEvent\(ButtonClickEvent\(entity\)\)/, 'and the buttons are pressed for real');
  assert.doesNotMatch(probe, /_FactionWarAttack\.\w+ = |_FactionWarMapUI\.\w+ = /, 'it never replaces a production method');
  for (const state of ['STALE', 'RESTORE', 'ORIGIN_LOST']) assert.match(probe, new RegExp(`STEP == "${state}"`), `${state} drives the board from the server`);
  assert.match(probe, /docs\/evidence\/issue128\//, 'the header names where the screenshots go');
  const adr = source('docs/adr/0015-world-map-is-viewed-in-towns-and-pushed-by-settlement-events.md');
  for (const word of ['補記（#128）', 'ShowNothingToPick', 'SetNotice', 'NO_TARGETS', 'NOT_OWNED']) assert.ok(adr.includes(word), `ADR 0015 records ${word}`);
  assert.ok(readme.includes('## Target invalidation while the map is open (#128'), 'the README has the section');
});

// #129: the selection opens zoomed on the departure town and a town is picked by clicking its crest. The rules run in target_select_local.cjs; these tests pin the authored
// marks behind each crest, the click path from the touch surface to Pick, the builder scripts and the Maker probe.
const MARKS = ['Frame', 'Mark'];
const townNode = id => `Overlay/Window/Map/Content/Towns/${id}`;

test('every town node has a hidden gold Mark and a hidden cyan Frame behind its crest, built from the crest sprite, taking no click', () => {
  const file = ui();
  const art = JSON.parse(source('assets/worldmap/ruids.json'));
  const order = path => file.find(path).jsonString.displayOrder;
  const inFile = file.build().ContentProto.Entities.map(entity => entity.path.replace('/ui/WorldMapGroup/', ''));
  for (const id of TOWNS) {
    const town = townNode(id);
    for (const name of MARKS) {
      const path = `${town}/${name}`;
      assert.ok(file.find(path), `${path} exists`);
      assert.equal(file.find(path).jsonString.enable, false, `${path} waits for the selection`);
      assert.equal(file.getComponent(path, sprite).ImageRUID.DataId, art.crest, `${path} is the crest sprite drawn larger, a rim around the crest`);
      assert.equal(file.getComponent(path, sprite).RaycastTarget, false, `${path} takes no click`);
      assert.equal(file.hasComponent(path, button), false, `${path} is not a control`);
    }
    const size = name => file.getComponent(`${town}/${name}`, 'MOD.Core.UITransformComponent').RectSize.x;
    assert.ok(size('Frame') > size('Mark') && size('Mark') > size('Crest'), `${id}: the frame is larger than the mark, the mark larger than the crest`);
    const gold = file.getComponent(`${town}/Mark`, sprite).Color;
    const cyan = file.getComponent(`${town}/Frame`, sprite).Color;
    assert.ok(gold.r > 0.9 && gold.g > 0.7 && gold.b < 0.4, `${id}: the mark is gold`);
    assert.ok(cyan.b > 0.9 && cyan.r < 0.6, `${id}: the frame is cyan, so it differs from the mark and from both faction colours`);
    assert.ok(order(`${town}/Frame`) < order(`${town}/Mark`) && order(`${town}/Mark`) < order(`${town}/Crest`) && order(`${town}/Crest`) < order(`${town}/Name`), `${id}: drawn Frame, Mark, Crest, then the labels`);
    assert.ok(inFile.indexOf(`${town}/Frame`) < inFile.indexOf(`${town}/Mark`) && inFile.indexOf(`${town}/Mark`) < inFile.indexOf(`${town}/Crest`), `${id}: and in that order in the file, which Maker takes the render order from`);
    for (const label of ['Name', 'Capital', 'Arrow']) assert.ok(inFile.indexOf(`${town}/Crest`) < inFile.indexOf(`${town}/${label}`), `${id}: the crest is still before ${label}`);
    const children = inFile.filter(path => path.startsWith(`${town}/`));
    assert.deepEqual(children.map(path => order(path)), children.map((_, index) => index), `${id}: the children are numbered 0.. in file order`);
  }
  // The fixed input layer is still above the moving content and still receives the touch.
  assert.ok(inFile.indexOf('Overlay/Window/Map/Input') > inFile.indexOf('Overlay/Window/Map/Content/Towns/yancheng/Arrow'), 'the input layer is above the content');
  assert.ok(file.hasComponent('Overlay/Window/Map/Input', 'MOD.Core.UITouchReceiveComponent'), 'and still receives the touch');
  const controls = file.listEntities().filter(node => node.path.includes('/Content/') && file.hasComponent(node.path, button));
  assert.deepEqual(controls, [], 'no control inside the moving map can intercept the drag');
});



test('the mark builder is a delta script, the full rebuild includes it, and both give the same children order', () => {
  const selectSource = source('assets/worldmap/select_ui.cjs');
  assert.match(source('assets/worldmap/build_mark_ui.cjs'), /UIBuilder\.load\(uiFile\)[^]*markPaths\(\)[^]*addMarkUi\(b\)/, 'a delta script replaces only the marks');
  assert.match(selectSource, /function selectPaths\(\) \{\s+return \['Confirm', \.\.\.messagePaths\(\), \.\.\.noticePaths\(\), \.\.\.markPaths\(\)/, 'the selection delta script removes the marks before adding them again');
  assert.match(selectSource, /addMarkUi\(b\);\n  addMessageUi\(b\);\n\}/, 'a full rebuild includes them, before the message window, which stays last');
  const { addMarkUi, markPaths } = require('../assets/worldmap/select_ui.cjs');
  const b = new UIBuilder('WorldMapGroup', 9, true);
  for (const parent of ['Overlay', 'Overlay/Window', 'Overlay/Window/Map']) b.empty(parent, {});
  b.empty('Overlay/Window/Map/Content', { rect_size: [740, 810] });
  b.empty('Overlay/Window/Map/Content/Towns', {});
  for (const id of TOWNS) {
    b.empty(townNode(id), {});
    for (const part of ['Crest', 'Name', 'Capital']) b.sprite(`${townNode(id)}/${part}`, {});
  }
  const quiet = console.log;
  console.log = () => {};
  try { addMarkUi(b); } finally { console.log = quiet; }
  const paths = b.build().ContentProto.Entities.map(entity => entity.path);
  for (const id of TOWNS) {
    const children = paths.filter(path => path.startsWith(`/ui/WorldMapGroup/${townNode(id)}/`)).map(path => path.split('/').pop());
    assert.deepEqual(children, ['Frame', 'Mark', 'Crest', 'Name', 'Capital'], `${id}: a build from nothing puts the marks behind the crest`);
  }
  assert.equal(markPaths().length, TOWNS.length * 2, 'two marks per town');
  assert.equal(new Set(paths).size, paths.length, 'no entity is added twice');
});

test('the #129 Maker client probe implements every step its header orders, sends real touch events, and the README and ADR name them', () => {
  const probe = source('tests/target_select_click_client_runtime_probe.lua');
  const readme = source('tests/README.md');
  const order = probe.match(/^-- Order [^\n]*\n((?:--[^\n]*\n)+?)-- Regression/m)[1];
  const header = [...order.matchAll(/(?<![#\d])\b(\d{1,2}) ([A-Z_]{4,})/g)].map(match => [Number(match[1]), match[2]]);
  assert.deepEqual(header.map(step => step[0]), Array.from({ length: 13 }, (_, index) => index + 1), 'the header numbers 13 steps from 1 without gaps');
  const implemented = [...probe.matchAll(/(?:if|elseif) STEP == "([A-Z_]+)" then/g)].map(match => match[1]);
  for (const [, name] of header) {
    assert.ok(implemented.includes(name), `${name} is implemented`);
    assert.ok(probe.includes(`[VRF][TargetClick] ${name} PASS`), `${name} ends in a PASS line`);
    assert.ok(readme.includes(`\`${name}\``), `the README names ${name}`);
  }
  assert.equal(implemented.length, header.length, 'and nothing else is implemented');
  assert.match(probe, /UITouchDownEvent\(input, -1, from\)[^]*UITouchDragEvent[^]*UITouchUpEvent/, 'the tap and the drag are touch events on the real touch surface (maker_mouse_input does not reach it)');
  assert.match(probe, /_UILogic:ScreenToLocalUIPosition\(Vector2\(0, 0\), transform\)/, 'the screen position of a crest is solved from the real conversion');
  assert.match(probe, /ui:ClickMap\(/, 'the hit reach runs through the production click handler');
  assert.match(probe, /if not ok then log_error\("\[VRF\]\[TargetClick\] " \.\. STEP \.\. " FAIL "/, 'a failed step reports itself');
  assert.doesNotMatch(probe, /_FactionWarAttack\.\w+ = |_FactionWarMapUI\.\w+ = |ui\.\w+ = /, 'it never replaces a production method or property');
  for (const shot of ['129-view-overview.png', '129-select-zoom.png', '129-click-confirm.png', '129-drag-no-pick.png']) assert.ok(probe.includes(shot) && readme.includes(shot), `the screenshot ${shot} is ordered and documented`);
  const adr = source('docs/adr/0015-world-map-is-viewed-in-towns-and-pushed-by-settlement-events.md');
  for (const word of ['補記（#129）', 'ClickMap', 'SelectZoom', 'MinHitPx', 'ClickSlopPx']) assert.ok(adr.includes(word), `ADR 0015 records ${word}`);
});

test('#128 and #129 together: one UI file holds the notice line and the crest marks, a full rebuild adds both, and each ticket keeps its README and ADR section', () => {
  const file = ui();
  assert.ok(file.find('Overlay/Window/Side/Notice'), 'the #128 notice line exists');
  for (const id of TOWNS) for (const name of MARKS) assert.ok(file.find(`${townNode(id)}/${name}`), `the #129 ${id}/${name} exists`);
  const selectSource = source('assets/worldmap/select_ui.cjs');
  assert.match(selectSource, /function addSelectUi\(b\) \{\s+addNoticeUi\(b\);[^]*addMarkUi\(b\);\n  addMessageUi\(b\);/, 'a full rebuild adds the notice, the marks and the message window');
  const { selectPaths } = require('../assets/worldmap/select_ui.cjs');
  assert.ok(selectPaths().includes('Overlay/Window/Side/Notice') && selectPaths().includes(`${townNode('zuoying')}/Mark`), 'and removes both before adding them again');
  const readme = source('tests/README.md');
  assert.ok(readme.includes('## Target invalidation while the map is open (#128') && readme.includes('## Click a city crest to pick the target, zoomed on the departure town (#129'), 'the README has one section per ticket');
  const adr = source('docs/adr/0015-world-map-is-viewed-in-towns-and-pushed-by-settlement-events.md');
  for (const word of ['補記（#128）', '補記（#129）', '補記（#128 與 #129 合併）']) assert.equal(adr.split(word).length, 2, `ADR 0015 has ${word} once`);
});
