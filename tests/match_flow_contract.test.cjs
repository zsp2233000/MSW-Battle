const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');
const read = path => fs.readFileSync(`RootDesk/MyDesk/${path}.mlua`, 'utf8');
const method = (source, name) => source.match(new RegExp(`method \\w+ ${name}\\([^]*?(?=\\n    @|\\nend)`))?.[0] || '';

test('#52 queue starts only in the lobby, including authenticated server requests', () => {
  const queue = method(read('Matchmaking/MatchFlow'), 'QueueForUser');
  assert.match(queue, /player.CurrentMapName ~= "formationlobby" then/);
  assert.doesNotMatch(queue, /CurrentMapName ~= "formationsim"/);
  const ui = UIBuilder.read('ui/MatchGroup.ui');
  assert.equal(ui.find('EditorMatch'), null);
  assert.match(method(read('Matchmaking/MatchFlowInput'), 'Click'), /CurrentMapName/);
});

test('#52 cancellation closes the handoff only after native confirmation', () => {
  const flow = read('Matchmaking/MatchFlow');
  assert.match(method(flow, 'CancelForUser'), /self:WithdrawQueue/);
  assert.match(method(flow, 'WithdrawQueue'), /self:ResolveWithdrawal/);
  assert.doesNotMatch(flow, /_MatchRuntime:Current\(|method \w+ UseRuntime\(/, 'callers do not navigate to the runtime adapter');
  const runtime = read('Matchmaking/MatchRuntime');
  assert.match(method(runtime, 'RoomKey'), /adapter:RoomKey\(\)[^]*return _RoomService\.RoomKey/);
  const probeFiles = ['formation_handoff_runtime_probe', 'formation_handoff_failure_runtime_probe',
    'formation_handoff_lifecycle_runtime_probe', 'match_cancel_disconnect_runtime_probe', 'match_flow_phase_runtime_probe'];
  for (const file of probeFiles) {
    assert.doesNotMatch(fs.readFileSync(`tests/${file}.lua`, 'utf8'),
      /:(?:BeginSave|Seal|Commit|Admit|WithdrawAdmission|BeginReturn|Restore|Close|MarkWarp)\(/,
      `${file} must use the same handoff intents as MatchFlow`);
  }
  const cancel = method(flow, 'ResolveWithdrawal');
  assert.match(cancel, /self:CancelMatching[^]*if outcome ~= true then return "CANCEL_FAILED" end[^]*if paired[^]*_FormationHandoff:CancelEntry/);
  assert.ok(cancel.indexOf('if outcome ~= true then') < cancel.indexOf('_FormationHandoff:CancelEntry'),
    'failed native cancellation must not persist a terminal ticket or release editing');
});

test('#52 lobby navigation and edits share the confirmed idle gate', () => {
  const lobby = read('Formations/FormationLobby');
  for (const name of ['Travel', 'SelectLobbySlot', 'Observe']) {
    assert.match(method(lobby, name), /AllowsFormationActions\(/, name);
  }
  assert.match(method(read('Formations/FormationEditSession'), 'Writable'), /AllowsFormationActions\(/);
  const publish = method(read('Matchmaking/MatchFlow'), 'PublishState');
  assert.doesNotMatch(publish, /string.sub\(state, 1, 7\) ~= "RESULT_"/,
    'a return failure must remain visible over repeated result observations');
});
