# #176 即時出兵完整對局與平衡驗收紀錄（T9）

> 對應 Parent Spec：[#167 `[Spec] GM 測試戰場：即時出兵、手牌輪替與主堡攻防（玩家對電腦）`](BattlePOC-LeafTrial.md)  
> 驗證日期：2026-12-25（2026-12-26 重構與審查修正後複驗） · 分支：`feat/leaf-trial` · 地圖模式：`testbattle.map`（`TileMapMode = 1` RectTile）

本文件保留 #176（T9）可重跑的驗收步驟、實測數據、回歸結果與待確認的玩家評估項目。無須新增正式存檔或分析系統。

---

## 1. 可重跑驗收步驟

### 1.1 離線整合與對照對局（無須 Maker）

```sh
# T9 完整對局對照、援軍攔截、核心不變量與零寫檔整合驗證（104 checks）
node tests/realtime_trial_integration_local.cjs | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -

# 相關靜態與 UI 契約測試（80 tests）
node --test tests/test_battle_contract.test.cjs tests/player_skill_contract.test.cjs tests/match_flow_contract.test.cjs tests/match_queue_contract.test.cjs tests/matched_absent_contract.test.cjs tests/formation_contract.test.cjs tests/gm_panel_contract.test.cjs tests/town_skill_loadout_contract.test.cjs tests/player_skill_data_contract.test.cjs

# 原布陣試打、正式配對、守衛戰、國戰、玩家技能與經濟回歸（12 個 Fengari 套件）
for s in test_battle_local test_battle_deployment_probe_local player_skill_session_local player_skill_local battle_projection_local player_skill_loadout_local matched_skill_loadout_local matched_absent_local faction_war_skill_loadout_local match_status_local player_economy_local placement_preview_local; do
  node "tests/${s}.cjs" | npm exec --yes --package=fengari-node-cli@0.1.0 -- fengari -
done
```

### 1.2 Maker Play 實機驗收

1. 確認 Edit Mode → `maker_refresh_workspace` → `maker_build_logs`（要求 **0 Error**）→ `play`。
2. 在 `server_main` 執行 [`tests/test_battle_deployment_storage_runtime_probe.lua`](../tests/test_battle_deployment_storage_runtime_probe.lua)（`STEP = 'BEFORE'`），記錄預存編隊、技能配置、怪物養成、楓幣與技能等級、配對交接、缺席結算與國戰盤面快照（期待 `[VRF][TestBattleStorageProbe] BEFORE_PASS`）。
3. 在 `client` 執行 `node tests/test_battle_probe.cjs realtime --step=ENTER`，由 GM 面板按鈕進入 `testbattle` 個人實例房。
4. 在 `client` 執行 `node tests/test_battle_probe.cjs realtime --step=ROUND1`（或手動操作）：
   - 開啟即時出兵選牌器（0/6 → 5/6 開始停用 → 6/6 啟用）→ 開局洗牌空場（5 葉、雙堡 800 HP、180 秒）。
   - 選手牌 → 點右半場被擋顯示「請改選左側地面」且零扣費零換牌 → Esc 取消且零扣費零換牌 → 點左半場可行走地面成功生成、扣費並僅補原位（保留第 2、3 格）。
   - 玩家技能瞄準 → Esc 取消（零扣費）→ 對敵方主堡座標確認施放（共用楓葉扣費、不換怪物手牌、主堡血量維持 800 免疫）。
   - 進行即時援軍攻防至自然 `RESULT`，驗證結果頁按鈕（`同牌組重打`、`重新選牌`、`離開測試戰場`）並輸出 AC5 數據（`R1_PASS`）。
5. 在 `client` 執行 `node tests/test_battle_probe.cjs realtime --step=ROUND2_3`：
   - 點 `同牌組重打` 打第二局（無防禦基準）至自然 `RESULT`（`R2_PASS`）；
   - 點 `重新選牌` 確認自動重開 `已選 0 / 6` 並更換另一組六張開第三局（`R3_OPEN`）；
   - 點 `離開測試戰場` 回到出發地並確認 `list_contexts` 無殘留 `testbattle` 實例（`LEAVE_PASS`）。
6. 在 `server_main` 執行 [`tests/test_battle_deployment_storage_runtime_probe.lua`](../tests/test_battle_deployment_storage_runtime_probe.lua)（`STEP = 'AFTER'`），驗證所有持久存檔與盤面位元組完全一致（期待 `AFTER_PASS`）。
7. 檢查 `maker_console_logs`（server / client 皆為 **0 `LEA-` Runtime Error**）後執行 `stop`。

---

## 2. 實測紀錄（區分「實測結果」與「調整建議」）

### 2.1 離線對照對局實測（同隨機種子 `seed=20261225`，正式 Lv.1 `MonsterData.csv`／`SkillData.csv`，含完整 `AttackPoiseActive`）

共用起手洗牌：
- 玩家起手：`monster_warrior`（短刃龍戰士）、`monster_star_pixie`（星光精靈）、`monster_oak_beetle`（橡木甲蟲）
- 電腦起手：`monster_metal_beetle`（金屬甲蟲）、`monster_dark_centaur`（暗黑半人馬）、`monster_warrior`（短刃龍戰士）

| 情境 | 玩家起手 | 首次攻堡（我方／敵方） | 援軍攔截與前進觀察 | 出兵支出 | 技能支出 | 電腦出兵支出／施法 | 終局時間 | 結果（雙堡 HP） | 平手原因 |
| --- | --- | --- | --- | ---: | ---: | --- | ---: | --- | --- |
| `RESERVE`（留費援軍，純出兵） | 短刃、星光、橡木 | `47.95s`／無 | 成功部署並引開敵軍（`pulled=true`），首次受攻堡較資源不足延後 39.95 秒 | 33 葉 | 0 葉 | 35 葉／0 次 | `63.20s` | `LOSE`（0 / 800） | 無 |
| `RESERVE_WITH_SKILLS`（留費＋高頻施法） | 短刃、星光、橡木 | `14.85s`／無 | 成功部署並引開首波（`pulled=true`），但過量投資低傷 Lv.1 技能導致場上單位不足、未轉入反推（`resumedMarch=false`） | 7 葉 | 13 葉 | 24 葉／0 次 | `39.35s` | `LOSE`（0 / 800） | 無 |
| `COUNTER_PUSH`（留費援軍＋前後排反推） | 短刃、星光、橡木 | `60.15s`／無 | 成功部署並引開攻勢（`pulled=true`），清敵當下存活防線恢復推進（`resumedMarch=true`），首次受攻堡較資源不足延後 52.15 秒 | 41 葉 | 0 葉 | 41 葉／0 次 | `75.40s` | `LOSE`（0 / 800） | 無 |
| `STARVED`（前期錯路耗費、資源不足） | 短刃、星光、橡木 | `8.00s`／無 | 危機時嘗試出兵遭拒 `NO_LEAVES`（未扣費、未換牌），無法引開攻堡者（`pulled=false`、`resumedMarch=false`） | 4 葉 | 0 葉 | 22 葉／0 次 | `35.95s` | `LOSE`（0 / 800） | 無 |
| 專項攻堡出手中攔截驗證（`seed=4242`） | 固定測試場景 | 攻堡已出手途中部署 | 正在出手中（`HasCommittedStrike=true`、`AttackPoiseActive=true`）的敵兵先完成該記攻堡，隨即轉向援軍且轉向後對主堡傷害為 **0**；清敵後參與攔截的存活單位恢復朝敵堡前進（`x` 推進 `> 1.0`） | 7 葉 | 0 葉 | 固定攻堡者／0 次 | 攔截驗證完成 | 主堡僅受該記已出手傷害 | 無 |

> 註：2026-12-26 審查修正移除即時模式中敵方單位額外的 `0.12s` 開局延遲（雙方在即時模式均為 `0s`），並重新跑完上述同種子對照對局（`104 checks` 全部通過）。

### 2.2 Maker Play 實機實測紀錄（2026-12-25，Build 0 Error，Runtime 0 `LEA-`）

- **T9 實機發現並修復之實作缺陷**：`TestBattleRoom:CheckSummonPoint` 原標註 `@ExecSpace("ServerOnly")`，導致 `TestBattleUI:HandleBattlefieldClick`（`ClientOnly`）在實機呼叫時靜默回傳 `nil`，使所有左半場點地出兵都被誤判 `blocked = true`。移除 `@ExecSpace("ServerOnly")` 並補上靜態契約檢查後，實機點地出兵、半場阻擋提示與伺服器落點驗證全面一致。

| 局次 | 模式與操作 | 玩家起手 | 首次攻堡（我方／敵方） | 援軍攔截與演出觀察 | 出兵支出 | 技能支出 | 電腦表現 | 終局時間 | 結果（雙堡 HP） | 平手原因 |
| --- | --- | --- | --- | --- | ---: | ---: | --- | ---: | --- | --- |
| Round 1（`gen=2`） | 選 6 張開局、半場阻擋／取消、點地出兵、技能瞄準／取消／施放、留費援軍（10 次援軍） | 星光精靈、橡木甲蟲、菇菇寶貝 | `46s`／無 | 實機記錄 86 筆 `[VRF][Intercept]` 目標切換、147 筆傷害數字與 15 次 `FLASH_START PlayerCastle`；較無防禦對照局延後 38 秒受攻堡 | 34 葉 | 2 葉（鍵 2 破陣強風） | 正常出兵、0 次施法 | `68s`（剩 `112s`） | `LOSE`（0 / 800） | 無 |
| Round 2（`gen=3`） | 結果頁點 `同牌組重打`，無操作對照基準 | 星光精靈、菇菇寶貝、短刃龍戰士（重新洗牌） | `8s`／無 | 無援軍攔截；舊單位、舊特效、舊手牌與計時均無殘留 | 0 葉 | 0 葉 | 正常出兵、0 次施法（三局合計 21 次出兵） | `30s`（剩 `150s`） | `LOSE`（0 / 800） | 無 |
| Round 3（`gen=5`） | 結果頁點 `重新選牌`（自動重開 `已選 0 / 6`）、改選另一組 6 張開局後直接點 `離開測試戰場` | 月光精靈、短刃龍戰士、日光精靈 | 無／無 | 開局雙堡 800/800、5 葉、空場；離場回到 `zuoying`、實例房回收（`list_contexts` 僅餘 `server_main`、`client`） | 0 葉 | 0 葉 | 未進入終局即離場（0 次施法） | 未終局離場 | 無（離場回收） | 無 |

- **2026-12-26 審查重構後 Maker Play 複驗（Build `total=211, errors=0`，Runtime `0 LEA-`）**：
  - 拆分 `RealtimeTrialConfig`、`RealtimeTrialAI`、`TestBattleRealtimeHUD` 三個 `@Logic` 並完成審查修正後，實機重測 `ReviewFix2` 探針全段通過：
    1. `STEP1_HINTS_PASS`：右半場阻擋顯示「請改選左側地面」、左半場不可行走格顯示「此位置不可行走」。
    2. `STEP2_STOP_REOPEN_PASS`：即時對戰中途點停止後回報「已停止即時出兵，請重新選牌」並自動重開 `已選 0 / 6` 選牌器。
    3. `STEP3_SUMMON_PASS`：左半場點地出兵成功並回報 `SummonFeedback = ADDED`。
    4. `STEP4_RESULT_PASS`：自然終局結算視窗正確顯示主堡血量與剩餘秒數（`玩家主堡血量 0 / 800`、`電腦主堡血量 800 / 800`、`即時出兵 · 剩餘 149 秒 · 不計入正式結算`）。
    5. `STEP5_EDIT_PASS` + 離場回收：賽後點 `重新選牌` 重開乾淨 `0 / 6` 選牌器且無舊布陣怪物殘留；點 `離開測試戰場` 後伺服器記錄 `reclaimed room=...`，`list_contexts` 僅餘 `server_main`、`client`。

### 2.3 實測觀察摘要 vs 調整建議（明確區分）

**實測結果（已觀察的事實）**：
1. **留費援軍對守堡有效**：無論離線同種子對照（`8.00s → 47.95s / 60.15s`）或 Maker 實機對照（`8s → 46s`），預留楓葉並於攻勢路徑部署援軍確實能引開攻堡者並大幅延後主堡受損；清掉威脅後，存活單位會自動恢復朝敵方主堡推進。
2. **資源不足時防守會明顯斷檔**：前期誤花楓葉時，危機下出兵被拒 `NO_LEAVES`（不扣費不換牌），敵軍在 `8s` 左右即可開始攻堡並於 `30s–36s` 破堡。
3. **電腦節奏與 Lv.1 技能成本現象**：電腦每秒檢查一次、從第 1 秒起即持續把楓葉轉化為場上怪物；若玩家等敵兵深入我方半場才出手，容易在 10 葉上限溢流或場上累積量落後。此外，頻繁使用 Lv.1 技能（`RESERVE_WITH_SKILLS` 支出 13 葉技能、7 葉出兵）會因單次 Lv.1 技能傷害（10–20）相對 Lv.1 怪物血量（220–520）較低，反而更快失去前排。

**調整建議（僅供後續討論，未改動數值，非已定案結論）**：
1. 供玩家試玩後評估：若玩家普遍感到電腦前期持續壓兵過快，可檢視電腦決策間隔（目前 `1s`）或起手延遲，而不是急著改動怪物本體數值。
2. 供玩家試玩後評估：觀察 Lv.1 技能（特別是控場技 `震盪衝擊` 2 葉、`破陣強風` 2 葉、`高空箭` 1 葉與 `天怒` 3 葉）在實戰中是否多用於保前排／拖時間而非打傷害，再決定是否微調試玩技能楓葉費用。
3. 本輪為人機單人試玩，**不以人機勝率推論真人對戰平衡**（電腦不施法且依固定規則出兵）。

---

## 3. 核心不變量與回歸矩陣（AC3 / AC4）

| 項目 | 驗證方式 | 結果 |
| --- | --- | --- |
| 空場不敗／清光一方怪物不結束 | `realtime_trial_integration_local.cjs` + Maker Round 1/2/3 | PASS |
| 技能與出兵競用 2 葉（雙順序各至多成功 1 筆、不透支） | `realtime_trial_integration_local.cjs` + `player_skill_session_local.cjs` | PASS |
| 雙方合法出兵、電腦 0 施法、電腦不偷看玩家隱藏手牌 | `realtime_trial_integration_local.cjs` + Maker 21 次出兵 / 0 施法 | PASS |
| 單堡破堡、同批雙破、180 秒（1 vs 800 平手）、恰在 180.0 秒破堡、逾時投射物取消與唯一結果 | `realtime_trial_integration_local.cjs` + `player_skill_session_local.cjs` | PASS |
| 重打與離場零殘留（舊怪物、飛行中投射物、待命中技能、選點、電腦計時、時鐘、過期局次請求） | `realtime_trial_integration_local.cjs` + `test_battle_deployment_probe_local.cjs` + Maker Round 1→2→3→Leave | PASS |
| 原布陣試打回歸 | `test_battle_local.cjs` + `test_battle_deployment_probe_local.cjs` + `test_battle_contract.test.cjs` | PASS |
| 正式配對回歸（含缺席與本局技能配置） | `match_status_local.cjs` + `matched_skill_loadout_local.cjs` + `matched_absent_local.cjs` + 契約測試 | PASS |
| 守衛戰與國戰回歸 | `faction_war_skill_loadout_local.cjs` + `town_skill_loadout_contract.test.cjs` | PASS |
| 玩家養成／經濟零變動（試玩前後比對編隊、技能配置、怪物等級、楓幣／技能等級、交接、缺席、國戰盤面） | Maker `BEFORE_PASS` (`origin=zuoying shooterLv=1 warriorLv=1 mesos=130 hasLoadout=true`) → 3 局試玩 → `AFTER_PASS`（零變動）+ 離線 `_DataStorageService` Spy（0 寫入） | PASS |

---

## 4. 玩家實機體驗評估（AC6 — 待確認）

> **目前尚未取得玩家實際遊玩回饋，以下三項一律列為 `待確認`，不代替玩家宣告通過。**

| 評估項目 | 觀察重點 | 狀態 | 玩家回饋與後續記錄 |
| --- | --- | --- | --- |
| 手牌可讀性 | 三張手牌、楓葉費用、補牌位置、手牌與技能列同時閱讀是否清晰 | **待確認** | *(待玩家實機試玩後填寫)* |
| 救援反應時間 | 敵兵接近主堡時，選卡 → 選左半場落點 → 怪物登場攔截的體感是否來得及 | **待確認** | *(待玩家實機試玩後填寫)* |
| 反攻機會 | 靠留費援軍與技能守住一波後，存活怪物推進並組織反攻的體感是否成立 | **待確認** | *(待玩家實機試玩後填寫)* |
