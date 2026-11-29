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
    'TargetType', 'Damage', 'HitDelaySeconds', 'CooldownSeconds', 'UsesPerMatch',
    'Radius', 'ControlType', 'StunSeconds', 'KnockbackDistance', 'SlowRatio', 'SlowSeconds',
  ]);
});

test('the first skill carries the #134 test values: field damage 20, hits after 0.25 s, 14 s cooldown, 2 uses', () => {
  const { rows } = csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv');
  assert.equal(rows.length, 1, 'only the field damage skill ships with #135');
  const first = rows[0];
  assert.equal(first.SkillId, 'skill_field_damage');
  assert.equal(first.Slot, '1');
  assert.equal(first.TargetType, 'FIELD');
  assert.equal(Number(first.Damage), 20);
  assert.equal(Number(first.HitDelaySeconds), 0.25);
  assert.equal(Number(first.CooldownSeconds), 14);
  assert.equal(Number(first.UsesPerMatch), 2);
  assert.equal(first.ControlType, 'NONE', 'a pure damage skill adds no control');
  assert.equal(first.Radius, '', 'a field skill has no radius');
});

test('the designer owns name and RUIDs: they may be blank, and a filled RUID is a 32 digit hex id', () => {
  for (const row of csvRows('RootDesk/MyDesk/Data/PlayerSkillData.csv').rows) {
    for (const column of ['IconRUID', 'CastEffectRUID', 'HitEffectRUID', 'PreHitEffectRUID', 'CastSoundRUID']) {
      assert.ok(row[column] === '' || /^[0-9a-f]{32}$/i.test(row[column]), `${row.SkillId} ${column}`);
    }
  }
});
