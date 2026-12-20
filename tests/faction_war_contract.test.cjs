const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const { MapBuilder } = require('../.agents/skills/msw-general/scripts/map/msw_map_builder.cjs');
const { ModelBuilder } = require('../.agents/skills/msw-general/scripts/model/msw_model_builder.cjs');
const { UIBuilder } = require('../.agents/skills/msw-ui-system/scripts/msw_ui_builder.cjs');

test('the four MapleTile towns retain their ground, arrival points and authored one-hop connections', () => {
  const towns = {
    nanzih: ['zuoying'],
    zuoying: ['nanzih', 'gushan'],
    gushan: ['zuoying', 'yancheng'],
    yancheng: ['gushan'],
  };

  for (const [id, neighbors] of Object.entries(towns)) {
    const map = MapBuilder.read(`map/${id}.map`);
    assert.equal(map.getTileMapMode(), 0, id);
    assert.equal(map.getMapInfo().IsInstanceMap, false, id);
    assert.ok(map.component('TileMap', 'MOD.Core.TileMapComponent'), id);
    assert.equal(map.find('RectTileMap'), null, id);
    const exits = map.listEntities().filter(entity => entity.name.startsWith('Gate_'));
    assert.deepEqual(exits.map(exit => exit.name.slice('Gate_'.length)).sort(), neighbors.sort(), id);
    for (const exit of exits) {
      assert.ok(map.component(exit.name, 'MOD.Core.InteractionComponent'), exit.path);
      assert.ok(map.component(exit.name, 'MOD.Core.SpriteRendererComponent').SpriteRUID, exit.path);
    }
    if (id !== 'zuoying') {
      const ground = assertLevelPlatform(map, id);
      for (const name of ['TownArrival', 'SpawnLocation', ...exits.map(exit => exit.name)]) {
        const { x, y } = position(map, name);
        assert.ok(x > ground.StartPoint.x && x < ground.EndPoint.x, name);
        assert.ok(y >= ground.StartPoint.y && y - ground.StartPoint.y < 0.5, name);
      }
    }
  }
});

const core = (map, entity, component) => map.component(entity, `MOD.Core.${component}`);
const position = (map, entity) => core(map, entity, 'TransformComponent').Position;
const groundY = ({ StartPoint: start, EndPoint: end }, x) =>
  start.y + (end.y - start.y) * (x - start.x) / (end.x - start.x);
const epsilon = 0.0001;

function assertSupported(map, name, footholds) {
  const { x, y } = position(map, name);
  const ground = footholds.find(({ StartPoint, EndPoint }) => x >= StartPoint.x && x <= EndPoint.x);
  assert.ok(ground, `${name} has ground at x=${x}`);
  const clearance = y - groundY(ground, x);
  assert.ok(clearance >= -epsilon && clearance < 0.2, `${name} is at foot level (${clearance})`);
}

function assertLevelPlatform(map, id) {
  const platforms = map.listEntities().filter(entity => core(map, entity.path, 'CustomFootholdComponent'));
  assert.deepEqual(platforms.map(platform => platform.name), ['TownPlatform'], id);
  const [platform] = platforms;
  const [ground] = map.getFootholds();
  assert.equal(map.getFootholds().length, 1, id);
  assert.equal(ground.OwnerId, platform.id, id);
  assert.deepEqual(ground.StartPoint, { x: -9, y: -0.45 }, id);
  assert.deepEqual(ground.EndPoint, { x: 9, y: -0.45 }, id);
  const [edges] = core(map, platform.name, 'CustomFootholdComponent').edgeLists;
  assert.equal(edges.length, 2, id);
  assert.equal(edges[0].y, edges[1].y, id);
  const sprite = core(map, platform.name, 'SpriteRendererComponent');
  assert.ok(sprite.SpriteRUID, id);
  assert.equal(sprite.TiledSize.x, ground.Length, id);
  return ground;
}

test('Zuoying has a continuous, gently raised waterfront that supports every arrival and interaction', () => {
  const map = MapBuilder.read('map/zuoying.map');
  const bounds = core(map, 'zuoying', 'MapComponent');
  assert.equal(bounds.Gravity, 1);
  assert.equal(bounds.UseCustomBound, true);
  assert.ok(Math.abs(bounds.LeftBottom.x + 14.6) <= 0.3 && Math.abs(bounds.RightTop.x - 14.6) <= 0.3);
  assert.ok(bounds.LeftBottom.y <= -3.4 && bounds.RightTop.y >= 6.4);
  assert.equal(map.getMapInfo().tileCount, 0);
  const layers = Object.keys(core(map, 'zuoying', 'FootholdComponent').FootholdsByLayer);
  const ground = layers.flatMap(layer => map.getFootholds(layer)).sort((a, b) => a.StartPoint.x - b.StartPoint.x);
  assert.ok(ground.length >= 3 && ground[0].StartPoint.x <= -15 && ground.at(-1).EndPoint.x >= 15);
  const entities = map.listEntities();
  const terrainModels = categoryModels('Terrain');
  const localGround = entities.flatMap(entity => {
    const platform = core(map, entity.path, 'CustomFootholdComponent');
    if (!platform?.Enable) return [];
    const template = terrainModels.get(entity.modelId);
    assert.ok(template, `${entity.name} is an instance of a Terrain model`);
    assert.ok(ModelBuilder.read(template).hasComponent('MOD.Core.CustomFootholdComponent'), `${entity.name} inherits the foothold component`);
    const { Position, Scale, QuaternionRotation } = core(map, entity.path, 'TransformComponent');
    const angle = 2 * Math.atan2(QuaternionRotation.z, QuaternionRotation.w);
    const toWorld = ({ x, y }) => ({
      x: Position.x + x * Scale.x * Math.cos(angle) - y * Scale.y * Math.sin(angle),
      y: Position.y + x * Scale.x * Math.sin(angle) + y * Scale.y * Math.cos(angle),
    });
    return platform.edgeLists.flatMap(edges => edges.slice(1).map((end, i) => ({
      owner: entity.id, start: toWorld(edges[i]), end: toWorld(end),
    })));
  });
  assert.equal(ground.length, localGround.length, 'all editable platform edges are in the map foothold chain');
  const coincides = (a, b) => Math.hypot(a.x - b.x, a.y - b.y) < epsilon;
  for (const [i, segment] of ground.entries()) {
    const owner = entities.find(entity => entity.id === segment.OwnerId);
    assert.ok(owner && core(map, owner.path, 'CustomFootholdComponent')?.Enable, `${segment.Id} belongs to active custom ground`);
    assert.ok(core(map, owner.path, 'SpriteRendererComponent')?.SpriteRUID, `${owner.name} is paved`);
    const { StartPoint: start, EndPoint: end } = segment;
    assert.ok(localGround.some(edge => edge.owner === segment.OwnerId && coincides(edge.start, start) && coincides(edge.end, end)),
      `${segment.Id} agrees with the placed model's local edge`);
    assert.ok(end.x > start.x && Math.abs(end.y - start.y) <= 0.3501, 'walkable grade');
    assert.ok(start.y >= -0.46 && start.y <= -0.09 && end.y >= -0.46 && end.y <= -0.09, 'only waterfront-level ground');
    assert.equal(segment.PreviousFootholdId, ground[i - 1]?.Id ?? 0);
    assert.equal(segment.NextFootholdId, ground[i + 1]?.Id ?? 0);
    if (i > 0) {
      assert.ok(Math.abs(start.x - ground[i - 1].EndPoint.x) < epsilon, 'no horizontal gap or overlapping platform');
      assert.ok(Math.abs(start.y - ground[i - 1].EndPoint.y) < epsilon, 'junction can be crossed without jumping');
    }
  }
  const heightAt = x => groundY(ground.find(s => s.StartPoint.x <= x && s.EndPoint.x >= x), x);
  for (const x of [-11.5, 11.5]) {
    const rise = heightAt(0) - heightAt(x);
    assert.ok(rise >= 0.25 - epsilon && rise <= 0.35 + epsilon, 'the plaza is raised above both banks');
  }
  for (const anchor of ['TownArrival', 'SpawnLocation']) {
    assert.equal(position(map, anchor).x, 0, anchor);
    assertSupported(map, anchor, ground);
  }
  const interactions = Object.entries({ Gate_nanzih: -11.5, SkillUpgradeNpc: -4.4, LobbyNpc: -2.2, WarNpc: 2.2, Gate_gushan: 11.5 });
  for (const [i, [name, x]] of interactions.entries()) {
    assert.ok(Math.abs(position(map, name).x - x) <= 0.3, name);
    assertSupported(map, name, ground);
    for (const [other] of interactions.slice(0, i)) {
      assert.ok(Math.abs(position(map, name).x - position(map, other).x) > 1.7, `${name} vs ${other}`);
    }
  }
});

function categoryModels(category) {
  const folder = path.join('RootDesk/MyDesk/Models', category);
  return new Map(fs.readdirSync(folder).filter(file => file.endsWith('.model'))
    .map(file => [path.basename(file, '.model').toLowerCase(), path.join(folder, file)]));
}

test('Zuoying uses sourced static scenery and reuses models without adding actors or sounds', () => {
  const map = MapBuilder.read('map/zuoying.map');
  const entities = map.listEntities();
  const actors = ['Gate_gushan', 'Gate_nanzih', 'LobbyNpc', 'SkillUpgradeNpc', 'WarNpc'];
  assert.deepEqual(entities.filter(e => core(map, e.path, 'InteractionComponent')).map(e => e.name).sort(), actors);
  const otherTowns = ['nanzih', 'gushan', 'yancheng'].map(id => MapBuilder.read(`map/${id}.map`));
  for (const actor of actors) {
    const reference = otherTowns.find(town => town.find(actor)) ?? otherTowns[0];
    const counterpart = reference.find(actor) ? actor : 'Gate_zuoying';
    const counterpartModel = reference.listEntities().find(entity => entity.name === counterpart).modelId;
    assert.equal(entities.find(entity => entity.name === actor).modelId, counterpartModel, actor);
    const box = core(map, actor, 'InteractionComponent').BoxSize;
    const referenceBox = core(reference, counterpart, 'InteractionComponent').BoxSize;
    assert.deepEqual([box.x, box.y], [referenceBox.x, referenceBox.y], actor);
    assert.equal(core(map, actor, 'SpriteRendererComponent').SpriteRUID, core(reference, counterpart, 'SpriteRendererComponent').SpriteRUID, actor);
  }
  const scenery = entities.filter(e => map.find(e.path).jsonString.visible && !actors.includes(e.name) && core(map, e.path, 'SpriteRendererComponent'));
  assert.ok(scenery.length > 7, 'scenery in addition to the walking surface');
  const catalog = require('./fixtures/zuoying_sprites.json');
  const verified = new Map(catalog.map(asset => [asset.id, asset]));
  const background = core(map, 'Background', 'BackgroundComponent');
  assert.equal(background.Enable, true);
  assert.equal(background.Type, 5, 'use the native Sprite for the camera background');
  assert.match(background.SpriteRUID, /^[a-f0-9]{32}$/);
  assert.equal(map.find('NativeDuskSky'), null);
  const parallax = 'script.ZuoyingBackgroundParallax';
  const scenerySprites = [
    ['LotusPondDistantShore', 'b105356033e64ba9821844c47d2f0a48'],
    ['LotusPondTwinPagodas', '8cceb4ace95342f18064bc5ad358f216'],
    ['LotusPondPavilion', '65dedb281e88492eaf4a57050d085726'],
  ];
  const scenerySpriteNames = new Set(scenerySprites.map(([name]) => name));
  const bridgeOrder = core(map, 'BridgePlaza', 'SpriteRendererComponent').OrderInLayer;
  const water = core(map, 'LakeColour', 'SpriteRendererComponent');
  assert.equal(water.Enable, true);
  let previousOrder = water.OrderInLayer;
  for (const [name, ruid] of scenerySprites) {
    const sprite = core(map, name, 'SpriteRendererComponent');
    assert.equal(sprite.Enable, true, name);
    assert.equal(sprite.SpriteRUID, ruid, name);
    assert.ok(sprite.OrderInLayer > previousOrder && sprite.OrderInLayer < bridgeOrder, name);
    previousOrder = sprite.OrderInLayer;
    const { Scale } = core(map, name, 'TransformComponent');
    assert.ok(Math.abs(Scale.x - Scale.y) < epsilon, `${name} keeps its aspect ratio`);
    const scroll = map.component(name, parallax);
    if (name === 'LotusPondDistantShore') assert.equal(scroll.ParallaxFactor, 0.25, name);
    else assert.equal(scroll, null, `${name} stays at its map position`);
  }
  for (const name of ['DuskCloudEast', 'DuskCloudHigh', 'DuskCloudWest', 'BanpingRidgeEast', 'BanpingRidgeWest',
    'LotusPagodaDragon', 'LotusPagodaTiger', 'PavilionCarvedPostEast', 'PavilionCarvedPostWest', 'PavilionIncenseTable', 'PavilionTileRoof']) {
    assert.equal(core(map, name, 'SpriteRendererComponent').Enable, false, `${name} no longer overlays the new background`);
  }
  const byModelId = new Map([...categoryModels('MapObjects'), ...categoryModels('Terrain')]);
  const firstByRuid = new Map();
  const verifiedModels = new Set();
  for (const entity of entities) {
    assert.doesNotMatch(entity.componentNames, /Sound|Audio|Particle|Skeleton|Climbable|Ladder|Rope/);
    if (!actors.includes(entity.name)) {
      const behavior = entity.componentNames.split(',').filter(type => /script\.|NPCComponent|AvatarRendererComponent/.test(type));
      assert.deepEqual(behavior, entity.name === 'LotusPondDistantShore' ? [parallax] : [], entity.name);
    }
  }
  for (const entity of scenery) {
    const { SpriteRUID, SortingLayer } = core(map, entity.path, 'SpriteRendererComponent');
    assert.match(SpriteRUID, /^[a-f0-9]{32}$/, entity.path);
    assert.match(entity.path, /^\/maps\/zuoying\/[^/]+$/, 'scenery is not nested in the tile container');
    assert.equal(SortingLayer, 'MapLayer0', entity.name);
    if (scenerySpriteNames.has(entity.name)) continue; // Creator-uploaded sprites, not in the official asset catalog.
    assert.equal(verified.get(SpriteRUID)?.type, 'sprite', `${entity.path} has an official static sprite`);
    assert.match(verified.get(SpriteRUID).category, /^(background|foothold|object)$/);
    const first = firstByRuid.get(SpriteRUID);
    if (!first) firstByRuid.set(SpriteRUID, entity);
    else {
      assert.equal(entity.modelId, first.modelId, 'repeated scenery shares a model');
      if (verifiedModels.has(entity.modelId)) continue;
      const filename = byModelId.get(entity.modelId);
      assert.ok(filename, `${entity.path} uses a reusable authored model`);
      assert.equal(ModelBuilder.read(filename).getValue('MOD.Core.SpriteRendererComponent', 'SpriteRUID'), SpriteRUID);
      verifiedModels.add(entity.modelId);
    }
  }
});

test('Zuoying shore rocks are non-blocking, and foreground accents are drawn in front of world actors', () => {
  const map = MapBuilder.read('map/zuoying.map');
  const scenery = map.listEntities();
  const actors = ['WarNpc', 'LobbyNpc', 'SkillUpgradeNpc', 'Gate_nanzih', 'Gate_gushan']
    .map(name => core(map, name, 'SpriteRendererComponent'));
  const worldLayer = actors[0].SortingLayer;
  assert.ok(actors.every(actor => actor.SortingLayer === worldLayer));
  const actorOrder = Math.max(4, ...actors.map(actor => actor.OrderInLayer));
  for (const family of ['LowBankRailing', 'ShoreStoneLantern', 'EmptyVendorCart', 'WillowFringe']) {
    const accents = scenery.filter(entity => entity.name.startsWith(family));
    assert.ok(accents.length > 0, family);
    for (const accent of accents) {
      const { visible, enable } = map.find(accent.path).jsonString;
      const sprite = core(map, accent.path, 'SpriteRendererComponent');
      assert.ok(visible && enable && sprite.Enable, `${accent.name} renders`);
      assert.equal(sprite.SortingLayer, worldLayer, accent.name);
      assert.ok(sprite.OrderInLayer > actorOrder, accent.name);
      assert.equal(core(map, accent.path, 'CustomFootholdComponent'), null, accent.name);
    }
  }
  const rock = scenery.find(entity => entity.name === 'LotusLakeRocks');
  assert.ok(rock && position(map, rock.path).x > 6.5 && position(map, rock.path).x < 15, 'rock cluster in the east water');
  assert.equal(core(map, rock.path, 'CustomFootholdComponent'), null);
});

test('lobby entry, faction selection, and the shared town HUD are authored', () => {
  const war = UIBuilder.read('ui/FactionWarGroup.ui');
  assert.ok(war.hasComponent('LobbyEntry', 'MOD.Core.ButtonComponent'));
  assert.equal(war.find('LobbyEntry').jsonString.enable, false);
  assert.equal(war.find('FactionChoice').jsonString.enable, false);
  assert.equal(war.find('TownHUD').jsonString.enable, false);
  for (const button of ['A', 'B', 'Close']) {
    assert.ok(war.hasComponent(`FactionChoice/Window/${button}`, 'MOD.Core.ButtonComponent'));
  }
  assert.ok(war.hasComponent('TownHUD/Strength', 'MOD.Core.TextGUIRendererComponent'));
  assert.equal(war.getComponent('TownHUD', 'MOD.Core.UITransformComponent').AnchorsMin.y, 1);
});
