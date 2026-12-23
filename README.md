# MonsterData

[`MonsterData.csv`](RootDesk/MyDesk/Data/MonsterData.csv) 是怪物資料的可讀、可版本控制清單。每列描述一種可重用的怪物設定：穩定 ID、顯示名稱、模型、戰鬥數值，以及動畫、命中特效和音效 RUID。

## 執行時如何讀取

[`BattleSession`](RootDesk/MyDesk/Combat/BattleSession.mlua) 透過 `_DataService:GetTable("MonsterData")` 讀取名為 `MonsterData` 的伺服器 UserDataSet。資料載入時會檢查欄位、每列內容與固定敵軍引用；資料不合法時，戰鬥會停止並記錄 `CONFIG_ERROR`。

CSV 是方便編輯與檢視的檔案；執行時讀取的是 Maker 中的 UserDataSet，不是磁碟上的 CSV 路徑。修改 CSV 後，請同步匯入或更新 Maker 的 `MonsterData` UserDataSet，並確認欄位名稱和資料列一致。[`MonsterData.userdataset`](RootDesk/MyDesk/Data/MonsterData.userdataset) 是 UserDataSet 資源描述，不是資料列內容；請勿用它代替 CSV 編輯表格資料。

## 特效偏移（EffectOffsetData）

特效素材的錨點不一致（例如三隻精靈的命中特效錨點在圖片中心，其他怪物在底部），所以特效的位置修正以**特效素材**為單位登記在另一張伺服器專用資料表 [`EffectOffsetData.csv`](RootDesk/MyDesk/Data/EffectOffsetData.csv)（資源描述 [`EffectOffsetData.userdataset`](RootDesk/MyDesk/Data/EffectOffsetData.userdataset)）。不要為了修位置去改美術。

- 欄位：`EffectRUID`（32 位十六進位）、`OffsetX`、`OffsetY`，單位與攻擊範圍相同（世界單位）。X 正為畫面右方、不隨出手朝向翻轉，Y 正為往上。同一個 RUID 不論當作出手特效、命中特效或投射物都套同一組偏移；投射物只影響球的起點，飛行路線不變。
- `MonsterCatalog:Load` 在讀完 `MonsterData` 後一併讀取。RUID 空白、不是 32 位十六進位、重複，或偏移不是有限數字，整張表載入失敗（和 `MonsterData` 同一條 `CONFIG_ERROR` 路徑）。資料表不存在或沒有列不是錯誤（全部偏移為零）；登記了但沒有任何怪物使用的 RUID 直接忽略；沒登記的特效偏移為 (0, 0)。
- 戰鬥端由伺服器解出偏移，連同特效 RUID 一起廣播（`BattleHitEffectPresentation:PlayHitEffect/PlayAttackEffect`），用戶端以 `PlayEffectAttached` 的 localPosition 套用；圖鑑列帶有 `attackEffectOffsetX/Y`、`hitEffectOffsetX/Y`、`projectileOffsetX/Y`，明細清單多一列「特效偏移」（三者全為零時顯示未設定）。
- 目前只登記了三隻精靈的命中特效（`OffsetY = 0.4`），那是初估值，請在戰鬥中目視調整。修改 CSV 後同樣要同步到 Maker 的 `EffectOffsetData` UserDataSet。

## 玩家技能（SkillData）

大廳「技能管理」由伺服器載入同一張 `SkillData`，列出所有已推出的技能。技能配置按玩家保存，不綁編隊；`Slot` 欄仍保留給舊戰鬥流程，僅要加入技能庫的列可留空，不占既有 `1`–`4`。`SkillId` 與 `DisplayName` 不可含 Tab 或換行。正式配對開始時，伺服器封存玩家的四格配置和每招技能等級；之後的修改不會影響本局。測試戰場一律使用 Lv1。

配對對局（大廳配對、國戰真人戰、守衛戰）中，真人參戰者在戰鬥階段可從畫面下方按鈕或 `1`–`4` 鍵施放的技能，放在伺服器專用資料表 [`SkillData.csv`](RootDesk/MyDesk/Data/SkillData.csv)（資源描述 [`SkillData.userdataset`](RootDesk/MyDesk/Data/SkillData.userdataset)）。規格見 [#134](https://github.com/zsp2233000/MSW-Battle/issues/134)，第 1 招（全場純傷害）是 [#135](https://github.com/zsp2233000/MSW-Battle/issues/135)，第 4 招沿用 [#137](https://github.com/zsp2233000/MSW-Battle/issues/137) 的選點操作，並在 [#138](https://github.com/zsp2233000/MSW-Battle/issues/138) 加入緩速；第 2 招是 [#139](https://github.com/zsp2233000/MSW-Battle/issues/139) 的選點暈眩，第 3 招是 [#140](https://github.com/zsp2233000/MSW-Battle/issues/140) 的選點擊退。

- 必要欄位：`SkillId`（穩定 ID，非空、不可重複）、`Slot`（舊戰鬥鍵位，可留空；非空須為 1–4 的整數且不可重複）、`DisplayName`、`IconRUID`、`CastEffectRUID`、`HitEffectRUID`、`PreHitEffectRUID`（命中前特效：全場技送出時播在每隻存活敵方怪物附近，選點技送出時在落點播一次，到命中為止）、`CastSoundRUID`（施放音效）、`TargetType`（`FIELD` 全場或 `POINT` 選點）、`Damage`（Lv1 時每個目標的基礎傷害，非負整數，0 合法）、`DamagePerLevel`（必填非負整數，0 合法；實際傷害為 `Damage + DamagePerLevel × (技能等級 - 1)`）、`HitDelayFrames`（命中前特效動畫的影格數：播完這麼多影格後命中，時間取各影格自己的 Delay 加總；沒有命中前特效時一影格為 1/60 秒；0 為送出即命中，超過片段影格數會被拒絕）、`CooldownSeconds`（該招個別冷卻，非負秒數）、`UsesPerMatch`（每場次數上限，正整數）、`Radius`（選點半徑，世界單位，`POINT` 必填且為正數，`FIELD` 留空）、`ControlType`（`NONE`／留空、`STUN`、`KNOCKBACK`、`SLOW`），以及按類型使用的控場數值：`StunSeconds`（秒，正數）、`KnockbackDistance`（世界單位，正數）、`SlowRatio`（分數，`0.30` 表示 30%，大於 0 且不超過 1）與 `SlowSeconds`（秒，正數）。
- 名稱與素材由設計者填：`DisplayName`、`IconRUID`、`CastEffectRUID`、`HitEffectRUID`、`PreHitEffectRUID`、`CastSoundRUID` 可以空白，缺少時傷害、冷卻與次數完全不變（沒有特效就不播）。非空的 RUID 必須是 32 位十六進位；施放、命中和命中前特效必須是動畫片段（`AnimationClip`），施放音效必須是音訊（`AudioClip`），圖示只檢查格式。特效的位置修正沿用 `EffectOffsetData`（以特效素材登記）；施放特效播在施放者的可見角色所在的位置，直立、不隨視角鏡像翻轉。
- 暈眩先結算傷害，只套在仍存活的敵人身上：期間不走位、不發起攻擊，尚未打出的一擊被打斷（畫面上攻擊動畫改為受擊再待機）；已發射的球照常飛到並結算（ADR 0007 的出手者死亡、離場與戰鬥結果仍會讓球消失）。同一步裡先結算的怪物直接命中不撤回。重複暈眩保留較晚的到期時間，不疊加；暈眩與緩速各自倒數，暈眩結束時緩速還在就按緩速走。
- 擊退也是先結算傷害，只推仍存活的敵人：由落點朝敵人的站位點往外推 `KnockbackDistance`（斜向也一樣），方向只看落點，不看施放者的角色在哪裡；正好站在圓心的敵人，往它自己隊伍的開場側推（主場 `PLAYER` 往左、客場 `ENEMY` 往右）。位移沿用怪物擊退的同一條規則（`BattleUnitMotion` 的 `PushAway`）：停在障礙格前最後一個可通行點、不超出戰場矩形；正在出手、有攻擊霸體的敵人照扣血但不位移。障礙不擋圓內的傷害，只擋位移。
- 共同冷卻固定 1 秒，不在表內，由 `PlayerSkillCaster.SharedCooldownSeconds` 決定；它與各招的個別冷卻並存，兩者都從成功送出的那一刻起算。
- `BattleSession:LoadPlayerSkills` 和大廳技能管理都使用 `PlayerSkillCatalog:Load` 載入這張表。欄位缺漏、重複的 `SkillId` 或 `Slot`、數值不合法（傷害為負、`Slot` 不在 1–4、半徑非正、`SlowRatio` 寫成 30 而不是 0.30…）、`TargetType` 或 `ControlType` 不認識、RUID 格式或類型不符，整張表載入失敗，戰鬥停止並記錄 `CONFIG_ERROR`（和 `MonsterData` 同一條路徑）；資料表不存在也一樣。客戶端不提供任何數值。
- `STUN`、`KNOCKBACK` 和 `SLOW` 只支援選點技（`POINT`）；全場的控場列會被驗證，但不能施放（`UNSUPPORTED`）。目前四列：`skill_field_damage`（第 1 鍵，對每個存活敵人造成 20 點傷害，個別冷卻 14 秒、每場 2 次）；`skill_point_stun`（第 2 鍵，半徑 1.4、固定傷害 12、暈眩 1 秒，個別冷卻 12 秒、每場 2 次；命中影格 8，約 0.48 秒；#134 的 0.45 秒落在第 7 格（0.42 秒）與第 8 格之間，兩者一樣近，取較晚的第 8 格）；`skill_point_knockback`（第 3 鍵，半徑 1.4、固定傷害 15、由落點往外擊退 0.8，個別冷卻 9 秒、每場 2 次；命中影格 6，約 0.36 秒，最接近 #134 的 0.35 秒）；`skill_point_damage`（第 4 鍵，半徑 1.6、固定傷害 10、走位減速 30% 持續 2.5 秒，個別冷卻 8 秒、每場 3 次）。第 4 招保留原本特效與命中影格；第 2、3 招的五個 RUID 沿用第 4 招，名稱留給設計者填（空白時按鈕顯示「技能 2」、「技能 3」）。調整表格後要同步到 Maker 的 `SkillData` UserDataSet。

底部技能列（`ui/BattleGroup.ui` 的 `SkillBar`，`PlayerSkillInput` 繪製）固定四格、依 `1`–`4` 排列，只在正式配對或測試戰場的戰鬥階段顯示給可施放技能的本人。每格顯示鍵位、圖示、名稱、剩餘次數；冷卻中蓋暗色遮罩並顯示離真正可施放的秒數（共同與個別冷卻較長者，無條件進位），次數用完以灰色遮罩加「用完」標示（有無圖示都一樣）且按鈕與鍵都不送出；表內沒有該 `Slot` 的格子只留鍵位，不蓋遮罩、不施放；尚未實作的控場列會顯示名稱與圖示，但標為尚未實作（灰色遮罩），客戶端也不送出請求。`DisplayName` 不可含 Tab 或換行（技能列用它們分隔資料，含有就整張表載入失敗）。`DisplayName` 空白時名稱區顯示介面備援文字「技能 N」（不寫回 CSV）；`IconRUID` 空白時不顯示圖示。畫面以 `PlayerSkillCaster` 驗證身分後推送給本人的技能列為準，對手看不到技能配置、等級或剩餘次數。客戶端只在缺少本局技能列時節流重試，收到後等伺服器推送，不憑本機輸入先扣次數或重開倒數。提示卡顯示本局的 `Lv.X` 和實際傷害。倒數以伺服器的可施放時刻為準；戰鬥步進每秒檢查時鐘差，超過 0.1 秒時重發狀態。選點技能（目前是第 2、3、4 格）按下去只進入瞄準，瞄準中按另一格選點技就換成那一格的亮框與半徑，每格的 `Aim` 亮框在該格被瞄準時亮起，見下面的「選點技能」。

施放入口是 `BattleSession:RequestCastPlayerSkill(slot)`（客戶端請求，施放者永遠是送出請求的玩家）和它呼叫的 `TryCastPlayerSkillForUser(userId, slot)`；規則在 `PlayerSkillCaster`，時鐘是戰鬥階段累積的步進時間（Maker 的 `BeginManualSimulation`／`AdvanceForTest` 同樣推進它）。驗收方式見 [tests/README.md](tests/README.md) 的「玩家技能 1（#135）」。

### 選點技能（#137）

按 `4`（或第 4 格按鈕）進入瞄準：該格亮框，游標處顯示一個瞄準圈（`PlayerSkillInput.RingRUID` 的圖，直徑是技能半徑的兩倍、單位為世界單位，畫在單位後面一點、地面前面，所以圈內的怪物看得見）。圈只畫在自己的畫面，不碰撞、不廣播，對手看不到。游標在戰場上的合法位置是亮青色，不合法（戰場外、障礙格、沒有地面）變紅（`InvalidRingRUID` 留空時用同一張圖著紅色），移到 HUD 上時圈暫時隱藏、瞄準保留。`Esc` 或右鍵取消（不扣次數）；按可用的 `1` 收起瞄準並直接放全場技；瞄準中再按 `4` 不做事；離開戰鬥或換一場對局時瞄準清除。

在合法地面按左鍵確認：客戶端把游標轉回戰場座標（客場看到的戰場是 `x → 1 - x` 的鏡射，所以客場的點先轉回來）並送出 `BattleSession:RequestCastPlayerSkillAt(slot, x, y, serial)`，此時預覽收起、等伺服器回覆。伺服器用 `FormationMapLayout:CheckPlacement(x, y, {}, "ARENA", 地圖的 RectTileMap)` 判斷圓心（`BattleSession:CheckSkillPoint`，客戶端預覽用同一條規則）：矩形最小邊含、最大邊不含，圓心要有可行走地面，障礙格、缺地面、外側都無效（不扣次數、回覆 `BAD_POINT`）；不看施放者位置、不看哪一方半場、不看附近有沒有單位。合法圓心靠邊時圈面可以越界。每次確認的結果用 `Client` RPC `ReceiveCastReply(matchKey, serial, accepted, reason)` 單獨回給送出者；客戶端只接受「正在等待的那一個序號、同一場對局」的回覆，舊局或舊序號的回覆不會重開瞄準，被拒絕就回到未瞄準（圈與亮框消失、可重新選招），次數與冷卻看同步的權威狀態；超過 `ConfirmTimeoutSeconds`（2 秒）沒有回覆也會放開。

命中時才取敵人當下的站位點：到圓心的距離 `<= 半徑`（含 `PointTolerance` 的浮點容差，壓線算命中，圖像大小無關），走進來才打到、走出去就閃過，落點固定、不追蹤。只傷害敵方存活單位；命中特效只在落點播一次（打空也播，次數照扣），命中前特效在送出時於落點播一次，兩者都經 `BattleView:PlayPointEffect`，依觀看者鏡射。`PlayerSkillCaster` 對選點技仍用同一套次數、共同冷卻與個別冷卻；命中延遲超過 1 秒時，共同冷卻結束後可以放另一招，上一招仍待命中也一樣。技能列定義多了兩欄（`TargetType`、`Radius`），客戶端靠它們決定哪一格要瞄準、圈多大。

第 4 招先扣血，只有命中後還活著的敵人才緩速。重複命中不累乘移速，而是保留較晚的到期時間；攻擊間隔、出手動畫、投射物速度與擊退不受影響。死亡與終局清除緩速。

## 怪物圖鑑

大廳的「怪物圖鑑」按鈕（只在 Maker Play 顯示）開啟一本書：左頁依資料表順序列出全部怪物，右頁上方是舞台、下方是所選怪物的資源明細，並可試播待機、移動、出手、受傷、死亡。設計取捨見 [ADR 0008](docs/adr/0008-monster-dex-local-playback.md)。

- `MonsterData` 維持 `serveronly`。圖鑑列由 `MonsterCatalog:GetDexRows()` 從已驗證的資料列組出，欄位對應如下：`MonsterId`→`monsterId`、`MonsterName`→`monsterName`、`Stand/Move/Attack/Hurt/DieAnimationRUID`→`standRuid`/`moveRuid`/`attackRuid`/`hurtRuid`/`dieRuid`、`AttackEffectRUID`/`AttackEffectFrame`→`attackEffectRuid`/`attackEffectFrame`、`HitEffectRUID`→`hitEffectRuid`、`AttackDamageFrame`→`attackDamageFrame`、`Attack/Hurt/DieSoundRUID`→`attackSoundRuid`/`hurtSoundRuid`/`dieSoundRuid`、`ProjectileRUID`/`ProjectileSpeed`→`projectileRuid`/`projectileSpeed`、`AttackRange`→`attackRange`；可空白的 RUID 以空字串送出。另有載入時算好的 `attackEffectDelay`、`impactDelay`、`attackDuration`（與戰鬥使用同一組值），以及模型的 `scaleX`/`scaleY`/`bodyOffsetX`/`bodyOffsetY`。圖鑑列不含生命、傷害、成長率等戰鬥數值。
- 新增或修改表現相關欄位（RUID、影格、`AttackRange`）後，圖鑑會自動讀到新值；若新增新的表現欄位，要同步更新 `GetDexRows`、明細清單 `DetailSpecs`、`monster_dex_runtime_probe.lua` 與契約測試。
- 入口與伺服器回覆都以 `Environment:IsMakerPlay()` 把關：發布版沒有按鈕，`MonsterDexService:RequestRows` 也不回覆。這只用 Node 契約測試檢查結構，Maker 內無法執行，發布後需人工確認（見 [tests/README.md](tests/README.md) 的目視清單）。

## 維護規則

- 保留標題列中的所有欄位名稱。即使某欄的值可空白，`BattleSession` 仍會要求該欄存在。
- 每列的欄位順序須與標題列一致；CSV 值含逗號時，請依 CSV 格式加上引號。
- `MonsterId` 必須非空且唯一，並視為穩定鍵。改名請改 `MonsterName`；若更改固定敵軍使用的 ID，也要同步調整 `BattleSession` 的敵軍 ID 設定。
- 目前固定敵軍各使用兩列：`monster_tank`（`TANK`）、`monster_warrior`（`ASSAULT`）、`monster_shooter`（`SHOOTER`）。更換 ID 時，記得更新相應的 `EnemyMonsterId1`～`EnemyMonsterId6`。
- `MonsterType` 只接受 `TANK`、`ASSAULT`、`SHOOTER`。固定敵軍的六個 ID 也會依位置要求相符的種類。
- `ModelId` 必須是專案內可生成的 Model ID；`MonsterName` 與 `ModelId` 不可空白。
- 數值欄位都必須提供有效數字，以下另列可用範圍。空白不會自動沿用其他列或程式預設值。
- `StandAnimationRUID`、`MoveAnimationRUID`、`AttackAnimationRUID`、`HurtAnimationRUID`、`DieAnimationRUID` 目前都必須非空。載入器會確認資源類型、載入攻擊與受擊動畫，並驗證影格與播放時間。
- `AttackEffectRUID`、`HitEffectRUID`、`AttackSoundRUID`、`HurtSoundRUID`、`DieSoundRUID` 可以留空。CSV 中用空欄表示，不必填 `TBD`。這五欄的空值會正規化為空字串。
- `AttackEffectRUID` 留空時不顯示出手特效；填值時必須為 AnimationClip。播放時間由 `AttackEffectFrame` 決定，不另用秒數欄。
- `HitEffectRUID` 留空時不顯示命中特效。任一音效欄留空時，只略過該音效。
- 非空動畫與音效 RUID 必須符合資源類型；無法載入攻擊或受擊動畫時，沿用 `CONFIG_ERROR` 流程。

## 欄位說明

| 欄位                      | 用途與驗證                                                                 |
| ------------------------- | -------------------------------------------------------------------------- |
| `MonsterId`               | 穩定、唯一的識別鍵；固定敵軍設定會引用它。                                 |
| `MonsterName`             | 顯示名稱；可修改，不影響以 `MonsterId` 查找。                              |
| `MonsterType`             | `TANK`、`ASSAULT` 或 `SHOOTER`，決定戰鬥行為與攻擊器。                     |
| `ModelId`                 | 生成時使用的專案 Model ID；不可空白。                                      |
| `MaxHp`                   | 最大生命值；正整數。                                                       |
| `MaxHpGrowthRate`         | 每級最大生命成長率；Lv1 基礎值的比例，有限數字且大於或等於 0。初始三隻怪物皆為 `0.035`。 |
| `MoveSpeed`               | 移動速度；大於 0。                                                         |
| `AttackDamageMin`         | 傷害區間下限；正整數，每個命中目標各自等機率抽取整數，包含上下限。                       |
| `AttackDamageMax`         | 傷害區間上限；正整數，不可小於下限。                       |
| `AttackDamageGrowthRate`  | 每級傷害成長率；上下限共用，有限數字且大於或等於 0。初始三隻怪物皆為 `0.035`。 |
| `AttackIntervalSeconds`   | 攻擊間隔秒數；大於 0。                                                     |
| `AttackRange`             | 從身體中心往前延伸的水平射程，必須大於 0；與目標受擊碰撞框重疊即在範圍內。 |
| `AttackRangeY`            | 前方攻擊矩形從身體中心往上、往下各延伸的距離，必須大於 0。               |
| `AttackDamageFrame`       | 所有種類結算命中的影格；必填正整數，從 1 開始，不可超過攻擊動畫影格數。 |
| `RetargetIntervalSeconds` | 重新尋找目標的間隔秒數；大於 0。                                           |
| `HitStopDurationSeconds`  | 受擊停頓秒數；大於或等於 0。                                               |
| `KnockbackDistance`       | 坦克命中擊退距離；坦克必須大於 0，其他種類可填 `0`。                       |
| `StandAnimationRUID`      | 待機動畫 RUID；必填，也用於怪物選項肖像。                                  |
| `MoveAnimationRUID`       | 移動動畫 RUID；目前坦克展示會使用。必填。                                  |
| `AttackAnimationRUID`     | 攻擊動畫 RUID；所有種類必填。                                        |
| `HurtAnimationRUID`        | 受擊動畫 RUID；目前坦克展示會使用。必填。                                  |
| `DieAnimationRUID`        | 死亡動畫 RUID；目前坦克展示會使用。必填。                                  |
| `AttackEffectRUID`       | 出手時附著在攻擊者身上的特效 RUID；可空白。每次出手播放一次，揮空仍播放，依顯示實體同步朝向。觸發影格見 `AttackEffectFrame`。 |
| `AttackEffectFrame`      | 出手特效播放的攻擊動畫影格；必填正整數，從 1 開始，不可超過攻擊動畫影格數。第 1 格即出手當下。 |
| `ProjectileRUID`          | 投射物 AnimationClip RUID；可空白，空白時維持瞬發命中。填值時，戰士／射手在 `AttackEffectFrame` 發射一顆追蹤鎖定目標的球，抵達才結算傷害；`TANK` 不可填。見 [ADR 0007](docs/adr/0007-shooter-projectile-owned-by-attacker.md)。 |
| `ProjectileSpeed`         | 投射物飛行速度（世界單位／秒）；`ProjectileRUID` 非空時必須大於 0，空白時可留空，不隨怪物等級改變。 |
| `HitEffectRUID`           | 命中特效 RUID；可空白，空白時不顯示特效。                            |
| `AttackSoundRUID`         | 攻擊音效 RUID；可空白，空白時不播放攻擊音效。                              |
| `HurtSoundRUID`          | 受擊音效 RUID；可空白，空白時不播放受擊音效。                              |
| `DieSoundRUID`            | 死亡音效 RUID；可空白，空白時不播放死亡音效。                              |

## 數值規則摘要

- 所有種類：`MaxHp`、`AttackDamageMin`、`AttackDamageMax` 為正整數，且 Max ≥ Min；`MoveSpeed`、`AttackIntervalSeconds`、`AttackRange`、`AttackRangeY`、`RetargetIntervalSeconds` 必須大於 0；`HitStopDurationSeconds` 不可小於 0。
- 所有種類：`AttackDamageFrame` 必須介於 1 與攻擊 clip 影格數之間。
- 所有種類：`AttackEffectFrame` 必須介於 1 與攻擊 clip 影格數之間。第 1 格在出手當下播放；較晚的影格等到該影格，揮空仍播放，攻擊在該影格前被取消則不播放。
- 怪物等級為 Lv1–30，只有最大生命與傷害區間隨等級成長，各自套用 `floor(基礎值 × (1 + 成長率 × (等級 − 1)))`。成長率可為 0；不改變移動速度、攻擊間隔或攻擊範圍。
- 投射物：`ProjectileRUID` 與 `ProjectileSpeed` 兩欄必須存在；留空的怪物維持瞬發。球在 `AttackEffectFrame` 出發，追蹤出手時鎖定的目標，目標死亡或離場則消失；出手者死亡、戰鬥結果或重新配置時，在途的球一併丟棄且不造成傷害。
- `TANK`：`KnockbackDistance` 必須大於 0，其他種類可填 0。坦克的每次範圍攻擊共用一個攻擊間隔，每個目標各自抽取傷害。

三種怪物的走位、出手與命中共用前方矩形判定。水平範圍外直線接近，水平已重疊時只上下對齊；進入範圍後站定，出手朝向維持到攻擊動畫結束。命中影格不重新轉向。戰士與射手只打出手時鎖定的目標；坦克打命中影格時範圍內的所有敵方存活單位，每個目標一次，走路不造成傷害。坦克命中會擊退目標，不造成受擊停頓；目標正在攻擊時仍受傷害，但免疫擊退，攻擊不會因此中斷。擊退在 `KnockbackRecoveryDuration`（0.06 秒）內走完 `KnockbackDistance`；#140 之前最後一步的速度在同一步被歸零，實際只走約 0.70（設定 0.8），現在走滿設定距離，結束後下一步先把剩下的速度清掉，單位不會滑行。

坦克正式攻擊動畫為 `34dfeaf570954ce49503dc8100c2ddee`；命中影格為第 8 格，攻擊間隔為 5 秒，依專案負責人最新資料設定。

## 新增或修改資料列

1. 在 CSV 中新增或修改一列，保留原有標題與欄位順序。
2. 確認 `MonsterId` 唯一、`MonsterType` 合法、`ModelId` 可生成，且必要數值和動畫 RUID 已填妥。
3. 沒有要使用的命中特效或音效時，將對應的可選 RUID 儲存格留空；不要刪除欄位標題。
4. 將更新後的列同步至 Maker 的 `MonsterData` UserDataSet。只修改 CSV 不會改變執行時已匯入的 UserDataSet。
5. 若新怪物要加入固定敵軍，更新 `BattleSession` 對應的敵軍 ID，並確保 ID 的 `MonsterType` 符合該位置要求。
6. 在 Maker 刷新後檢查建置／執行紀錄中的 `CONFIG_ERROR`。發布前也要確認每個非空 RUID 都指向可用且類型相符的資源。

新增列會納入 `BattleSession` 的怪物資料查找與選項資料；固定敵軍名單則由 `BattleSession` 的 ID 設定決定，不會因新增資料列自動改變。
