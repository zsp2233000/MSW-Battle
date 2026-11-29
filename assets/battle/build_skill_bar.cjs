#!/usr/bin/env node
'use strict';

// Builds the bottom skill bar (#135, #136) in the existing BattleGroup UI file with the msw-ui-system UIBuilder, and nothing else: the HUD, the deployment panel
// and the result panel keep their entities. The bar is four equal slots, 1 to 4 left to right, hidden until PlayerSkillInput finds the local player in a running
// matched battle. Every part is a direct child of SkillBar (one level, so Maker imports it in one go), drawn in this order for each slot N:
//   AimN (a bright ring behind the slot, shown by the later aiming ticket), SlotN (the only button), IconN, MaskN (a cover while cooling, used up or not built; under the
//   texts, so the key, name and count stay readable), KeyN (top left), NameN (bottom), CountN (uses left, bottom right), CdN (the seconds left, or the used-up word).
// Only SlotN takes clicks: SkillBar and every other part let the battlefield input through. The look is the deployment panel's start button face, untinted.
//
//   node assets/battle/build_skill_bar.cjs
//
// Run it again after a change here: it removes the bar and adds it again, and injects SkillBar's id into PlayerSkillInput. Maker imports a new subtree
// one level per refresh (tests/README.md, #117): after the script, refresh, bump a sibling's display order through the builder, refresh again, and so on
// until /ui/BattleGroup/SkillBar/Slot4 exists (look at the tree in Play before running the probe).

const path = require('node:path');
const { UIBuilder } = require('../../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

const uiFile = path.join(__dirname, '..', '..', 'ui', 'BattleGroup.ui');
const script = path.join(__dirname, '..', '..', 'RootDesk', 'MyDesk', 'Combat', 'PlayerSkillInput.mlua');
const SLOT = 96;
const GAP = 8;
const SLOTS = 4;
const WIDTH = SLOT * SLOTS + GAP * (SLOTS - 1);

const b = UIBuilder.load(uiFile);
const start = 'DeploymentPanel/Actions/BtnStart';
const face = b.getComponent(start, 'MOD.Core.SpriteGUIRendererComponent');
const label = b.getComponent(start, 'MOD.Core.TextGUIRendererComponent');
const button = b.getComponent(start, 'MOD.Core.ButtonComponent');
if (b.find('SkillBar')) b.remove('SkillBar');

b.empty('SkillBar', { anchor: 'bottom-center', pos: [0, 24], rect_size: [WIDTH, SLOT], enable: false });

const white = { r: 1, g: 1, b: 1, a: 1 };
const textOptions = { outline: true, outline_color: '#000000', color: '#FFFFFF' };
for (let slot = 1; slot <= SLOTS; slot++) {
  const x = (slot - 1) * (SLOT + GAP);
  const at = (dx, dy) => ({ anchor: 'middle-left', pos: [x + dx, dy] });
  b.sprite(`SkillBar/Aim${slot}`, { ...at(-4, 0), rect_size: [SLOT + 8, SLOT + 8], color: '#FFD54A', raycast: false, enable: false });
  b.button(`SkillBar/Slot${slot}`, '', {
    ...at(0, 0), rect_size: [SLOT, SLOT], font_size: 24,
    image_ruid: face.ImageRUID.DataId, bg_color: '#FFFFFF', color: label.FontColor,
  });
  // The button shows its picture as it is: no tint in any state.
  b.patchComponent(`SkillBar/Slot${slot}`, 'MOD.Core.ButtonComponent', {
    Colors: { ...button.Colors, NormalColor: white, HighlightedColor: white, PressedColor: white, SelectedColor: white, DisabledColor: white, ColorMultiplier: 1 },
  });
  b.sprite(`SkillBar/Icon${slot}`, { ...at(16, 6), rect_size: [64, 64], raycast: false, enable: false });
  b.sprite(`SkillBar/Mask${slot}`, { ...at(0, 0), rect_size: [SLOT, SLOT], color: '#000000', alpha: 0.6, raycast: false, enable: false });
  b.text(`SkillBar/Key${slot}`, String(slot), { ...at(6, 34), rect_size: [26, 26], size: 24, bold: true, alignment: 4, ...textOptions });
  b.text(`SkillBar/Name${slot}`, `技能 ${slot}`, { ...at(0, -37), rect_size: [SLOT, 22], size: 16, alignment: 4, overflow: 1, ...textOptions });
  b.text(`SkillBar/Count${slot}`, '', { ...at(62, -15), rect_size: [30, 22], size: 20, bold: true, alignment: 4, ...textOptions });
  b.text(`SkillBar/Cd${slot}`, '', { ...at(0, 0), rect_size: [SLOT, SLOT], size: 36, bold: true, alignment: 4, enable: false, ...textOptions });
  for (const part of ['Key', 'Name', 'Count', 'Cd']) {
    b.patchComponent(`SkillBar/${part}${slot}`, 'MOD.Core.TextGUIRendererComponent', { RaycastTarget: false });
  }
  b.patchComponent(`SkillBar/Slot${slot}`, 'MOD.Core.TextGUIRendererComponent', { RaycastTarget: false });
}
b.write(uiFile, {
  lint_verbose: true,
  bind: { mlua: script, props: { skillBar: 'SkillBar' } },
});
