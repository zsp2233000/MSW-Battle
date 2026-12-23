const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const { ModelBuilder } = require('../.agents/skills/msw-general/scripts/model/msw_model_builder.cjs');

const read = (path) => fs.readFileSync(path, 'utf8').replace(/\r\n/g, '\n');
const COPPER_DROP_RUID = 'a724200c454c4fcf878b0a3cdbb706d6';
const ALLOWED_VISUAL_COMPONENTS = new Set([
  'MOD.Core.TransformComponent',
  'MOD.Core.SpriteRendererComponent',
  'MOD.Core.TextRendererComponent',
]);

test('#162 MesoDropVisual model is collision-free with copper coin default and AmountText child', () => {
  const model = ModelBuilder.read('RootDesk/MyDesk/Models/MapObjects/MesoDropVisual.model');
  assert.deepEqual(model.validate(), []);
  assert.deepEqual(
    model.listComponents().sort(),
    ['MOD.Core.SpriteRendererComponent', 'MOD.Core.TransformComponent'],
  );
  assert.equal(model.getValue('MOD.Core.SpriteRendererComponent', 'SpriteRUID', ''), COPPER_DROP_RUID);
  assert.equal(model.getValue('MOD.Core.SpriteRendererComponent', 'SortingLayer', ''), 'MapLayer0');
  assert.ok(model.getValue('MOD.Core.SpriteRendererComponent', 'OrderInLayer', 0) > 2, 'renders above battle units');

  const children = model.listChildren();
  assert.equal(children.length, 1, 'only AmountText child belongs on the drop visual');
  const textChild = model.getChild('AmountText');
  assert.ok(textChild, 'AmountText child exists');
  assert.deepEqual(
    textChild.Model.Components.slice().sort(),
    ['MOD.Core.TextRendererComponent', 'MOD.Core.TransformComponent'],
  );
  for (const type of [...model.listComponents(), ...textChild.Model.Components]) {
    assert.ok(ALLOWED_VISUAL_COMPONENTS.has(type), `${type} must not collide, fight, or intercept input`);
  }
  assert.equal(model.getChildValue('AmountText', 'MOD.Core.TextRendererComponent', 'SortingLayer', ''), 'MapLayer0');
  assert.ok(
    model.getChildValue('AmountText', 'MOD.Core.TextRendererComponent', 'OrderInLayer', 0)
      > model.getValue('MOD.Core.SpriteRendererComponent', 'OrderInLayer', 0),
    'AmountText renders above the coin sprite',
  );
  const fontSize = model.getChildValue('AmountText', 'MOD.Core.TextRendererComponent', 'FontSize', 0);
  assert.ok(fontSize >= 2.0 && fontSize <= 4.0, `world-space FontSize should stay compact (got ${fontSize})`);
});

test('#162 BattleView drop presentation is client-only, multicast-triggered only from MATCHED deaths, and never mutates economy storage', () => {
  const view = read('RootDesk/MyDesk/Combat/BattleView.mlua');
  const session = read('RootDesk/MyDesk/Combat/BattleSession.mlua');
  assert.doesNotMatch(view, /_PlayerEconomyStorage|ResultDeaths|_MonsterLevelStorage/, 'presentation never mutates server accounting');
  assert.match(view, /@ExecSpace\("Multicast"\)\n    method void PresentMesosDrop\(/);
  for (const name of ['ResetMesosDropState', 'ResolveMesosDrop', 'UpdateMesosDrop', 'DestroyMesosDrop', 'ClearMesosDrops']) {
    assert.match(view, new RegExp(`@ExecSpace\\("ClientOnly"\\)\\n    method \\w+ ${name}\\(`), `${name} is ClientOnly`);
  }
  assert.match(view, /_PlayerEconomyRules:KillReward\(isGuard\)/, 'shares canonical kill reward rules');
  assert.match(view, /_PlayerEconomyRules:DropAnimationRUID\(reward\)/, 'shares canonical drop tier mapping');
  assert.match(view, /_TweenLogic:MakeTween\(/, 'uses _TweenLogic for bounce and fade');
  const notify = session.match(/method void NotifyDeath\([^]*?(?=\n    @|\n    method|\nend)/)?.[0] || '';
  assert.match(notify, /self:BattleMode\(\) == "MATCHED"[^]*view:PresentMesosDrop\(/);
});
