const assert = require('node:assert/strict');
const test = require('node:test');
const { MapBuilder } = require('../.agents/skills/msw-general/scripts/map/msw_map_builder.cjs');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

test('one accessible skill trainer per town, none in the lobby', () => {
  for (const town of ['nanzih', 'gushan', 'zuoying', 'yancheng', 'formationlobby']) {
    const map = MapBuilder.read(`map/${town}.map`);
    const trainers = map.listEntities().filter(e => e.modelId === 'skillupgradenpc');
    assert.equal(trainers.length, town === 'formationlobby' ? 0 : 1, town);
    if (!trainers.length) continue;
    assert.equal(trainers[0].name, 'SkillUpgradeNpc');
    assert.equal(map.component('SkillUpgradeNpc', 'MOD.Core.InteractionComponent').ActionName, '技能強化');
    const pos = name => map.component(name, 'MOD.Core.TransformComponent').Position;
    const { x, y } = pos('SkillUpgradeNpc');
    assert.ok(map.getFootholds().some(f => f.StartPoint.x <= x && x <= f.EndPoint.x && Math.abs(y - f.StartPoint.y) < .2));
    for (const e of map.listEntities().filter(e => /^(LobbyNpc|WarNpc|Gate_)/.test(e.name)))
      assert.ok(Math.abs(pos(e.name).x - x) > 1.7);
  }
});

test('upgrade overlay starts hidden with fixed balance, four rows and touch-sized controls', () => {
  const ui = UIBuilder.read('ui/SkillUpgradeGroup.ui');
  assert.equal(ui.find('Overlay').jsonString.enable, false);
  assert.equal(ui.getComponent('Overlay/Window/Coin', 'MOD.Core.SpriteGUIRendererComponent').ImageRUID.DataId, '184093654538492ea60617c0e3dd5c51');
  const paths = ui.listEntities();
  for (const name of ['Balance', 'Status', 'Close', 'Reload', 'Prev', 'Next'])
    assert.ok(ui.find('Overlay/Window/' + name), name);
  for (let i = 1; i <= 4; i++)
    for (const field of ['Icon', 'Name', 'Level', 'Damage', 'Cost', 'Buy'])
      assert.ok(ui.find(`Overlay/Window/Row${i}/${field}`), field);
  for (let i = 1; i <= 4; i++) {
    const row = `Overlay/Window/Row${i}`;
    const sprite = path => ui.getComponent(row + '/' + path, 'MOD.Core.SpriteGUIRendererComponent');
    assert.equal(sprite('Coin').ImageRUID.DataId, '184093654538492ea60617c0e3dd5c51');
    for (let level = 1; level <= 10; level++) {
      const pip = sprite('Pip' + level);
      assert.ok(pip.ImageRUID.DataId && !pip.RaycastTarget, 'level dots do not intercept input');
    }
  }
  for (const item of paths.filter(p => ['Buy', 'Close', 'Reload', 'Prev', 'Next'].includes(p.name))) {
    assert.ok(ui.hasComponent(item.path.replace('/ui/SkillUpgradeGroup/', ''), 'MOD.Core.ButtonComponent'));
    assert.ok(Math.min(...item.size) >= 88);
  }
});
