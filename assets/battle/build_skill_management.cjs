#!/usr/bin/env node
'use strict';

const { existsSync } = require('node:fs');
const { UIBuilder } = require('../../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');
const group = 'ui/SkillManagementGroup.ui';
const b = existsSync(group) ? UIBuilder.load(group) : new UIBuilder('SkillManagementGroup', 6);
b.patchComponent('SkillManagementGroup', 'MOD.Core.UIGroupComponent', { GroupOrder: 6 });
const sprite = 'MOD.Core.SpriteGUIRendererComponent';
const text = 'MOD.Core.TextGUIRendererComponent';
const { solid } = require('../worldmap/ruids.json');
const fallback = '1705e3c5b2c146ac9a699f96fb067408';
const rect = (x, y, w, h) => ({ pos: [x, y], rect_size: [w, h] });
const box = (path, bounds, color, more = {}) => b.sprite(path, { ...bounds, image_ruid: solid, sprite_type: 0, color, ...more });
const label = (path, value, bounds, size, more = {}) => {
  b.text(path, value, { ...bounds, size, color: '#F5EBDA', ...more });
  b.patchComponent(path, text, { RaycastTarget: false, IsRichText: false });
};
const button = (path, value, bounds) => b.button(path, value, {
  ...bounds, image_ruid: solid, sprite_type: 0, font_size: 28, bg_color: '#805036',
});

const lobby = UIBuilder.load('ui/FormationGroup.ui');
const edit = lobby.getComponent('Lobby/Edit', sprite);
const uiButton = 'MOD.Core.ButtonComponent';
b.button('Open', '技能管理', {
  ...rect(748, -28, 180, 88), anchor: 'top-left', pivot: [0, 1], enable: false,
  image_ruid: edit.ImageRUID.DataId, bg_color: edit.Color, font_size: 32,
});
b.patchComponent('Open', uiButton, { Colors: lobby.getComponent('Lobby/Edit', uiButton).Colors });

const CARD_BUTTON = { normal: '9505617fb63c447c8ff9c15c18d88064', highlighted: '398dfdb46d534ea2a2373e4f5d29ae2a', pressed: '1016088c7aca43c78cdd06c01645ab1b' };
b.button('TownOpen', '技能管理', {
  ...rect(-24, -254, 210, 88), anchor: 'top-right', pivot: [1, 1], enable: false,
  image_ruid: CARD_BUTTON.normal, bg_color: '#FFFFFF', color: '#FFFFFF', font_size: 26,
});
b.patchComponent('TownOpen', uiButton, {
  Transition: 2,
  ImageRUIDs: {
    HighlightedSprite: { DataId: CARD_BUTTON.highlighted },
    PressedSprite: { DataId: CARD_BUTTON.pressed },
    SelectedSprite: { DataId: CARD_BUTTON.normal },
    DisabledSprite: { DataId: CARD_BUTTON.pressed },
  },
});
b.patchComponent('TownOpen', text, { OutlineColor: { r: 0, g: 0, b: 0, a: 0.7 }, OutlineWidth: 0.2, FaceDilate: 0.2, FontStyle: 1 });
b.patch('Open', { display_order: 0 });
b.patch('TownOpen', { display_order: 1 });

b.empty('Overlay', { ...rect(0, 0, 1920, 1080), enable: false });
b.patch('Overlay', { display_order: 2 });
box('Overlay/Input', rect(0, 0, 1920, 1080), '#110E13', { alpha: 0.72, raycast: true });
b.addComponent('Overlay/Input', 'MOD.Core.UITouchReceiveComponent');
const w = 'Overlay/Window';
box(w, rect(0, 0, 1200, 800), '#30251F');
label(`${w}/Title`, '技能管理', rect(-320, 337, 420, 58), 42, { bold: true, alignment: 3 });
label(`${w}/Handbook`, '拖入鍵位裝備；被換下的技能可點另一格放入，或按右鍵／Esc 取消。拖回技能庫可卸下。', rect(-108, 278, 960, 42), 21, { alignment: 3 });
button(`${w}/Close`, '關閉', rect(490, 330, 148, 88));
const library = `${w}/Library`;
box(library, rect(-254, -12, 600, 452), '#1E1917');
label(`${w}/LibraryTitle`, '技能庫', rect(-416, 245, 270, 38), 29, { bold: true, alignment: 3 });
label(`${w}/KeyTitle`, '快捷鍵位', rect(169, 245, 200, 38), 29, { bold: true, alignment: 3 });
for (let i = 1; i <= 4; i++) {
  const y = 165 - (i - 1) * 110;
  const row = `${library}/Row${i}`;
  box(row, rect(0, y, 574, 100), '#46392E');
  b.sprite(`${row}/Icon`, { ...rect(-233, 0, 66, 66), image_ruid: fallback, color: '#FFFFFF', sprite_type: 0, enable: false });
  label(`${row}/Name`, '', rect(-30, 21, 315, 42), 26, { bold: true, alignment: 3, overflow: 1 });
  label(`${row}/Detail`, '', rect(35, -21, 445, 34), 22, { alignment: 3, color: '#E6CDB2' });
  label(`${row}/Badge`, '', rect(221, 21, 106, 34), 22, { color: '#F3C476' });
  const slot = `${w}/Slot${i}`;
  box(slot, rect(316, y - 12, 468, 100), '#503C31');
  label(`${slot}/Key`, `${i}`, rect(-176, 0, 62, 58), 40, { bold: true, color: '#F3C476' });
  b.sprite(`${slot}/Icon`, { ...rect(-95, 0, 64, 64), image_ruid: fallback, color: '#FFFFFF', sprite_type: 0, enable: false });
  label(`${slot}/Name`, '', rect(85, 0, 250, 45), 27, { alignment: 3, overflow: 1 });
}
button(`${w}/Up`, '▲', rect(-347, -293, 88, 88));
button(`${w}/Down`, '▼', rect(-161, -293, 88, 88));
label(`${w}/Count`, '', rect(-254, -293, 96, 42), 20);
label(`${w}/Status`, '', rect(150, -293, 480, 76), 23, { alignment: 3, color: '#F3C476' });
button(`${w}/Retry`, '重新載入', rect(470, -293, 163, 88));
b.patch(`${w}/Retry`, { enable: false });
box('Overlay/Ghost', rect(0, 0, 192, 50), '#805036', { enable: false });
b.sprite('Overlay/Ghost/Icon', { ...rect(-72, 0, 36, 36), image_ruid: fallback, color: '#FFFFFF', sprite_type: 0, enable: false });
label('Overlay/Ghost/Name', '', rect(22, 0, 135, 46), 22, { alignment: 3, overflow: 1 });
// Existing files may have appended TownOpen after Overlay; Maker draws serialized siblings in order.
const townOpen = b.find('TownOpen');
const overlay = b.find('Overlay');
const townIndex = b.entities.indexOf(townOpen);
const overlayIndex = b.entities.indexOf(overlay);
if (townIndex > overlayIndex) {
  b.entities.splice(townIndex, 1);
  b.entities.splice(overlayIndex, 0, townOpen);
}
b.write(group, { lint_verbose: true, bind: { mlua: 'RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua', props: { overlay: 'Overlay', openButton: 'Open', townButton: 'TownOpen' } } });
