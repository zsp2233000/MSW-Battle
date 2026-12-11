#!/usr/bin/env node
'use strict';

const { existsSync } = require('node:fs');
const { UIBuilder } = require('../../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');
const { solid } = require('../worldmap/ruids.json');

const sprite = 'MOD.Core.SpriteGUIRendererComponent';
const text = 'MOD.Core.TextGUIRendererComponent';
const uiButton = 'MOD.Core.ButtonComponent';
const fallback = '1705e3c5b2c146ac9a699f96fb067408';

const BASE_FRAME = 'ac319875b43f40ea86a069c468a1a26e';
const CARD_BUTTON = {
  normal: '9505617fb63c447c8ff9c15c18d88064',
  highlighted: '398dfdb46d534ea2a2373e4f5d29ae2a',
  pressed: '1016088c7aca43c78cdd06c01645ab1b',
};
const X_BUTTON = {
  normal: 'e01ef74a1ecf444bbb013c4313a8d0a9',
  highlighted: 'f24a6333e4df404795e922ec2966e997',
  pressed: '5952570d481245a9a4fbe562f3c030c5',
};

const TEXT_OUTLINE = {
  OutlineColor: { r: 0, g: 0, b: 0, a: 0.7 },
  OutlineWidth: 0.2,
  FaceDilate: 0.2,
};
const DARK_CHIP_RGBA = { r: 0x24 / 255, g: 0x17 / 255, b: 0x0e / 255, a: 1 };

const rect = (x, y, w, h) => ({ pos: [x, y], rect_size: [w, h] });
const spriteSwap = (set) => ({
  Transition: 2,
  ImageRUIDs: {
    HighlightedSprite: { DataId: set.highlighted },
    PressedSprite: { DataId: set.pressed },
    SelectedSprite: { DataId: set.normal },
    DisabledSprite: { DataId: set.pressed },
  },
});

const box = (b, path, bounds, color, more = {}) => {
  b.sprite(path, { ...bounds, image_ruid: solid, sprite_type: 1, color, ...more });
};

const label = (b, path, value, bounds, size, more = {}) => {
  const { bgColor, ...textOpts } = more;
  b.text(path, value, { ...bounds, size, color: '#F5EBDA', ...textOpts });
  b.patchComponent(path, text, { RaycastTarget: false, IsRichText: false, ...TEXT_OUTLINE });
  if (bgColor) {
    b.patchComponent(path, sprite, {
      ImageRUID: { DataId: solid },
      Type: 1,
      Color: bgColor,
    });
  }
};

const cardButton = (b, path, value, bounds, more = {}) => {
  const { bold, ...rectOpts } = bounds;
  const { bold: moreBold, ...extraOpts } = more;
  b.button(path, value, {
    ...rectOpts,
    image_ruid: CARD_BUTTON.normal,
    sprite_type: 1,
    font_size: 26,
    color: '#FFFFFF',
    bg_color: '#FFFFFF',
    ...extraOpts,
  });
  b.patchComponent(path, uiButton, spriteSwap(CARD_BUTTON));
  b.patchComponent(path, text, { ...TEXT_OUTLINE, ...(bold || moreBold ? { FontStyle: 1 } : {}) });
};

const iconButton = (b, path, bounds, set) => {
  b.button(path, '', {
    ...bounds,
    image_ruid: set.normal,
    sprite_type: 0,
    font_size: 24,
    color: '#FFFFFF',
    bg_color: '#FFFFFF',
  });
  b.patchComponent(path, uiButton, spriteSwap(set));
  b.patchComponent(path, text, TEXT_OUTLINE);
};

// 1. Persistent HUD entry group (sits above FormationGroup=3 opaque lobby background; auto-hidden on modals).
const entryGroupPath = 'ui/SkillManagementEntryGroup.ui';
const entry = existsSync(entryGroupPath)
  ? UIBuilder.load(entryGroupPath)
  : new UIBuilder('SkillManagementEntryGroup', 12);
entry.patchComponent('SkillManagementEntryGroup', 'MOD.Core.UIGroupComponent', {
  GroupType: 1,
  GroupOrder: 12,
  DefaultShow: true,
});

cardButton(entry, 'Open', '技能管理', {
  ...rect(80, 40, 360, 88),
  anchor: 'bottom-left',
  pivot: [0, 0],
  enable: false,
});
cardButton(entry, 'TownOpen', '技能管理', {
  ...rect(-250, -254, 210, 88),
  anchor: 'top-right',
  pivot: [1, 1],
  enable: false,
  bold: true,
});
entry.patch('Open', { display_order: 0 });
entry.patch('TownOpen', { display_order: 1 });
entry.write(entryGroupPath, {
  lint_verbose: true,
  bind: {
    mlua: 'RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua',
    props: { openButton: 'Open', townButton: 'TownOpen' },
  },
});

// 2. Modal editor group (unique GroupOrder above SkillManagementEntryGroup=12 and all occupied 0..11 groups; closes when other modals open).
const modalGroupPath = 'ui/SkillManagementGroup.ui';
const modal = existsSync(modalGroupPath)
  ? UIBuilder.load(modalGroupPath)
  : new UIBuilder('SkillManagementGroup', 13);
modal.patchComponent('SkillManagementGroup', 'MOD.Core.UIGroupComponent', {
  GroupType: 1,
  GroupOrder: 13,
  DefaultShow: true,
});
for (const obsolete of ['Open', 'TownOpen', 'Overlay/Window/Handbook']) {
  if (modal.find(obsolete)) modal.remove(obsolete);
}

modal.empty('Overlay', { anchor: 'stretch', pos: [0, 0], rect_size: [1920, 1080], enable: false });
modal.patch('Overlay', { display_order: 0 });

box(modal, 'Overlay/Input', rect(0, 0, 1920, 1080), '#000000', {
  anchor: 'stretch',
  alpha: 0.55,
  raycast: true,
});
if (!modal.hasComponent('Overlay/Input', 'MOD.Core.UITouchReceiveComponent')) {
  modal.addComponent('Overlay/Input', 'MOD.Core.UITouchReceiveComponent');
}
modal.patch('Overlay/Input', { display_order: 0 });

const w = 'Overlay/Window';
box(modal, w, rect(0, 0, 1200, 800), '#1F130A', { alpha: 0.95 });
modal.patch(w, { display_order: 1 });

modal.sprite(`${w}/Frame`, {
  anchor: 'stretch',
  pos: [0, 0],
  rect_size: [100, 100],
  image_ruid: BASE_FRAME,
  sprite_type: 1,
  color: '#FFFFFF',
  raycast: false,
});
modal.patchComponent(`${w}/Frame`, sprite, { FillCenter: false });
modal.patch(`${w}/Frame`, { display_order: 0 });

label(modal, `${w}/Title`, '技能管理', rect(0, 332, 420, 58), 40, { bold: true, color: '#FFFFFF' });
iconButton(modal, `${w}/Close`, {
  ...rect(-16, -12, 88, 96),
  anchor: 'top-right',
  pivot: [1, 1],
}, X_BUTTON);

const library = `${w}/Library`;
box(modal, library, rect(-254, -12, 600, 452), '#1B110B');
label(modal, `${w}/LibraryTitle`, '技能庫', rect(-416, 245, 270, 38), 29, {
  bold: true,
  alignment: 3,
  color: '#EEC78F',
});
label(modal, `${w}/KeyTitle`, '快捷鍵位', rect(182, 245, 200, 38), 29, {
  bold: true,
  alignment: 3,
  color: '#EEC78F',
});

for (let i = 1; i <= 4; i++) {
  const y = 165 - (i - 1) * 110;
  const row = `${library}/Row${i}`;
  box(modal, row, rect(0, y, 574, 100), '#442E1E');
  modal.patch(row, { display_order: i - 1 });
  modal.sprite(`${row}/Icon`, {
    ...rect(-233, 0, 66, 66),
    image_ruid: fallback,
    color: '#FFFFFF',
    sprite_type: 0,
    enable: false,
  });
  modal.patch(`${row}/Icon`, { display_order: 0 });
  label(modal, `${row}/Name`, '', rect(-30, 21, 315, 42), 26, {
    bold: true,
    alignment: 3,
    overflow: 1,
    bestfit: true,
    min_size: 24,
    max_size: 26,
  });
  modal.patch(`${row}/Name`, { display_order: 1 });
  label(modal, `${row}/Detail`, '', rect(35, -21, 445, 36), 24, {
    alignment: 3,
    color: '#DCCAB5',
    overflow: 1,
    bestfit: true,
    min_size: 24,
    max_size: 24,
  });
  modal.patch(`${row}/Detail`, { display_order: 2 });
  label(modal, `${row}/Badge`, '', rect(221, 21, 106, 36), 24, {
    bold: true,
    color: '#EEC78F',
    overflow: 1,
    bestfit: true,
    min_size: 24,
    max_size: 24,
    bgColor: DARK_CHIP_RGBA,
  });
  modal.patch(`${row}/Badge`, { display_order: 3 });

  const slot = `${w}/Slot${i}`;
  box(modal, slot, rect(316, y - 12, 468, 100), '#442E1E');
  label(modal, `${slot}/Key`, `${i}`, rect(-176, 0, 62, 58), 40, {
    bold: true,
    color: '#EEC78F',
    bgColor: DARK_CHIP_RGBA,
  });
  modal.patch(`${slot}/Key`, { display_order: 0 });
  modal.sprite(`${slot}/Icon`, {
    ...rect(-95, 0, 64, 64),
    image_ruid: fallback,
    color: '#FFFFFF',
    sprite_type: 0,
    enable: false,
  });
  modal.patch(`${slot}/Icon`, { display_order: 1 });
  label(modal, `${slot}/Name`, '', rect(85, 0, 250, 45), 27, {
    alignment: 3,
    overflow: 1,
    bestfit: true,
    min_size: 24,
    max_size: 27,
  });
  modal.patch(`${slot}/Name`, { display_order: 2 });
}

cardButton(modal, `${w}/Up`, '▲', rect(-347, -293, 88, 88));
cardButton(modal, `${w}/Down`, '▼', rect(-161, -293, 88, 88));
label(modal, `${w}/Count`, '', rect(-254, -293, 96, 42), 24, {
  color: '#EEC78F',
  overflow: 1,
  bestfit: true,
  min_size: 24,
  max_size: 24,
});
label(modal, `${w}/Status`, '', rect(145, -293, 470, 76), 24, {
  alignment: 3,
  color: '#EEC78F',
  overflow: 1,
  bestfit: true,
  min_size: 24,
  max_size: 24,
});
cardButton(modal, `${w}/Retry`, '重新載入', rect(470, -293, 163, 88));
modal.patch(`${w}/Retry`, { enable: false });

box(modal, 'Overlay/Ghost', rect(0, 0, 192, 50), '#442E1E', { enable: false });
modal.patch('Overlay/Ghost', { display_order: 2 });
modal.sprite('Overlay/Ghost/Icon', {
  ...rect(-72, 0, 36, 36),
  image_ruid: fallback,
  color: '#FFFFFF',
  sprite_type: 0,
  enable: false,
});
modal.patch('Overlay/Ghost/Icon', { display_order: 0 });
label(modal, 'Overlay/Ghost/Name', '', rect(22, 0, 135, 46), 24, {
  alignment: 3,
  overflow: 1,
  bestfit: true,
  min_size: 24,
  max_size: 24,
});
modal.patch('Overlay/Ghost/Name', { display_order: 1 });

// Keep Overlay/Window/Frame first among Window children in serialization order as well as displayOrder.
const windowChildrenOrder = [
  `${w}/Frame`,
  `${w}/Title`,
  `${w}/Close`,
  library,
  `${w}/LibraryTitle`,
  `${w}/KeyTitle`,
  `${w}/Slot1`,
  `${w}/Slot2`,
  `${w}/Slot3`,
  `${w}/Slot4`,
  `${w}/Up`,
  `${w}/Down`,
  `${w}/Count`,
  `${w}/Status`,
  `${w}/Retry`,
];
windowChildrenOrder.forEach((p, idx) => {
  modal.patch(p, { display_order: idx });
});

modal.write(modalGroupPath, {
  lint_verbose: true,
  bind: {
    mlua: 'RootDesk/MyDesk/Combat/PlayerSkillManagement.mlua',
    props: { overlay: 'Overlay' },
  },
});
