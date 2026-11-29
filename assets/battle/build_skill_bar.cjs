#!/usr/bin/env node
'use strict';

// Adds the bottom skill bar (#135) to the existing BattleGroup UI file with the msw-ui-system UIBuilder, and nothing else: the HUD, the deployment panel
// and the result panel keep their entities. The bar is hidden until PlayerSkillInput finds the local player casting in a matched battle; slot 1 is its
// only button for now, centred (the four slot look and the cooldown/uses feedback belong to #136, which widens the bar). The button takes the deployment panel's start button style.
//
//   node assets/battle/build_skill_bar.cjs
//
// Run it again after a change here: it removes the bar and adds it again, and injects the entity ids into PlayerSkillInput. Maker imports a new subtree
// one level per refresh (tests/README.md, #117): after the script, refresh, bump a sibling's display order through the builder, refresh again, and so on
// until /ui/BattleGroup/SkillBar/Skill1 exists (look at the tree in Play before running the probe).

const path = require('node:path');
const { UIBuilder } = require('../../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

const uiFile = path.join(__dirname, '..', '..', 'ui', 'BattleGroup.ui');
const script = path.join(__dirname, '..', '..', 'RootDesk', 'MyDesk', 'Combat', 'PlayerSkillInput.mlua');
const SLOT = 96;

const b = UIBuilder.load(uiFile);
const start = 'DeploymentPanel/Actions/BtnStart';
const face = b.getComponent(start, 'MOD.Core.SpriteGUIRendererComponent');
const label = b.getComponent(start, 'MOD.Core.TextGUIRendererComponent');
const button = b.getComponent(start, 'MOD.Core.ButtonComponent');
if (b.find('SkillBar')) b.remove('SkillBar');

b.empty('SkillBar', { anchor: 'bottom-center', pos: [0, 24], rect_size: [SLOT, SLOT], enable: false });
b.button('SkillBar/Skill1', '1', {
  anchor: 'middle-left', pos: [0, 0], rect_size: [SLOT, SLOT], font_size: 44,
  image_ruid: face.ImageRUID.DataId, bg_color: '#FFFFFF', color: label.FontColor,
});
// The button shows its picture as it is: no tint in any state (the icon from PlayerSkillData replaces the face at run time).
const white = { r: 1, g: 1, b: 1, a: 1 };
b.patchComponent('SkillBar/Skill1', 'MOD.Core.ButtonComponent', {
  Colors: { ...button.Colors, NormalColor: white, HighlightedColor: white, PressedColor: white, SelectedColor: white, DisabledColor: white, ColorMultiplier: 1 },
});
b.patchComponent('SkillBar/Skill1', 'MOD.Core.TextGUIRendererComponent', { FontStyle: label.FontStyle });
b.write(uiFile, {
  lint_verbose: true,
  bind: { mlua: script, props: { skillBar: 'SkillBar', skill1Button: 'SkillBar/Skill1' } },
});
