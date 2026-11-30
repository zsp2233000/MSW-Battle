const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

// #135: the first player skill is configured from PlayerSkillData.csv and its server-only UserDataSet, like MonsterData.
const read = p => fs.readFileSync(path.join(__dirname, '..', p), 'utf8');
const csvRows = file => {
  const [header, ...rows] = read(file).replace(/^﻿/, '').trim().split(/\r?\n/).map(line => line.split(','));
  return { header, rows: rows.map(cells => Object.fromEntries(header.map((name, i) => [name, cells[i]]))) };
};

test('PlayerSkillData is a server-only userdataset with its own id', () => {
  const meta = JSON.parse(read('RootDesk/MyDesk/Data/PlayerSkillData.userdataset'));
  assert.equal(meta.ContentProto.Json.name, 'PlayerSkillData');
  assert.equal(meta.ContentProto.Json.serveronly, true);
  assert.equal(meta.EntryKey, `userdataset://${meta.ContentProto.Json.id}`);
  for (const other of ['MonsterData', 'EffectOffsetData']) {
    const peer = JSON.parse(read(`RootDesk/MyDesk/Data/${other}.userdataset`));
    assert.notEqual(meta.ContentProto.Json.id, peer.ContentProto.Json.id, `its own dataset id, not ${other}'s`);
  }
});

test('the table keeps stable id, key, presentation columns apart from the numbers the designer tunes, and the columns of all four skills', () => {
  const { header } = csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv');
  assert.deepEqual(header, [
    'SkillId', 'Slot', 'DisplayName', 'IconRUID', 'CastEffectRUID', 'HitEffectRUID', 'PreHitEffectRUID', 'CastSoundRUID',
    'TargetType', 'Damage', 'HitDelayFrames', 'CooldownSeconds', 'UsesPerMatch',
    'Radius', 'ControlType', 'StunSeconds', 'KnockbackDistance', 'SlowRatio', 'SlowSeconds',
  ]);
});

test('the first skill carries the #134 test values: field damage 20, hits after 0.25 s, 14 s cooldown, 2 uses', () => {
  const { rows } = csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv');
  assert.deepEqual(rows.map(row => row.Slot), ['1', '2', '4'], 'the field damage skill, the point stun skill and the point slow skill ship, in slot order');
  const first = rows[0];
  assert.equal(first.SkillId, 'skill_field_damage');
  assert.equal(first.Slot, '1');
  assert.equal(first.TargetType, 'FIELD');
  assert.equal(Number(first.Damage), 20);
  assert.equal(Number(first.HitDelayFrames), 15);
  assert.equal(Number(first.CooldownSeconds), 14);
  assert.equal(Number(first.UsesPerMatch), 2);
  assert.equal(first.ControlType, 'NONE', 'a pure damage skill adds no control');
  assert.equal(first.Radius, '', 'a field skill has no radius');
});

test('slot 2 deals 12 damage in a 1.4-unit circle and stuns for 1 s, with the presentation of slot 4 (#139)', () => {
  const { rows } = csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv');
  const stun = rows.find(row => row.Slot === '2');
  const slow = rows.find(row => row.Slot === '4');
  assert.equal(stun.SkillId, 'skill_point_stun');
  assert.equal(stun.TargetType, 'POINT');
  assert.equal(stun.ControlType, 'STUN');
  assert.equal(Number(stun.Radius), 1.4);
  assert.equal(Number(stun.Damage), 12);
  assert.equal(Number(stun.StunSeconds), 1);
  assert.equal(Number(stun.CooldownSeconds), 12);
  assert.equal(Number(stun.UsesPerMatch), 2);
  // #134 asks for 0.45 s; the pre-hit clip of slot 4 has 0.06 s frames, so 7 (0.42 s) and 8 (0.48 s) are equally near: the tie goes to the later 8th.
  assert.equal(Number(stun.HitDelayFrames), 8);
  for (const column of ['IconRUID', 'CastEffectRUID', 'HitEffectRUID', 'PreHitEffectRUID', 'CastSoundRUID']) {
    assert.equal(stun[column], slow[column], `${column} is the one slot 4 shows`);
  }
  for (const column of ['KnockbackDistance', 'SlowRatio', 'SlowSeconds']) assert.equal(stun[column], '', `${column} belongs to a control type this skill does not have`);
});

test('slot 4 deals 10 damage in a 1.6-unit circle and slows by 30% for 2.5 s (#138)', () => {
  const { rows } = csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv');
  const point = rows.find(row => row.Slot === '4');
  assert.equal(point.SkillId, 'skill_point_damage');
  assert.equal(point.Slot, '4');
  assert.equal(point.TargetType, 'POINT');
  assert.equal(point.ControlType, 'SLOW');
  assert.equal(Number(point.Radius), 1.6);
  assert.equal(Number(point.Damage), 10);
  assert.equal(Number(point.SlowRatio), 0.30);
  assert.equal(Number(point.SlowSeconds), 2.5);
  assert.ok(Number.isInteger(Number(point.HitDelayFrames)) && Number(point.HitDelayFrames) >= 0);
  assert.equal(Number(point.CooldownSeconds), 8);
  assert.equal(Number(point.UsesPerMatch), 3);
  for (const column of ['StunSeconds', 'KnockbackDistance']) assert.equal(point[column], '', `${column} belongs to a control type this skill does not have`);
});

test('the designer owns name and RUIDs: they may be blank, and a filled RUID is a 32 digit hex id', () => {
  for (const row of csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv').rows) {
    for (const column of ['IconRUID', 'CastEffectRUID', 'HitEffectRUID', 'PreHitEffectRUID', 'CastSoundRUID']) {
      assert.ok(row[column] === '' || /^[0-9a-f]{32}$/i.test(row[column]), `${row.SkillId} ${column}`);
    }
  }
});
