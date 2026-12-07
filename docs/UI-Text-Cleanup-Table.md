# UI 文字清理清單（Table）

> 建立日期：2026-12-04  
> 分支：`refactor/ui-text-cleanup`  
> 用途：整理目前玩家端介面中影響遊戲性、資訊重複、過於工程化或說明書式的文字 UI，方便逐項決定「移除 / 隱藏 / 精簡 / 保留」並交由開發或 Agent 執行。

## 欄位說明

- **建議等級**：`P1（強烈建議移除）` / `P2（平時隱藏，僅異常顯示）` / `P3（視體驗取捨）`
- **決定**：預設留空或標註 `[ ]`，可改為 `執行` / `保留` / `改寫：<文案>`

---

## 一、大廳與配對（`FormationGroup.ui` Lobby、`MatchGroup.ui` Match）

| ID       | 建議等級 | 畫面     | 目前文字 / 行為                                | 問題說明                                    | 建議修改方式                                  | 決定 | `.ui` 實體路徑                                                       | 關聯腳本                      |
| -------- | -------- | -------- | ---------------------------------------------- | ------------------------------------------- | --------------------------------------------- | ---- | -------------------------------------------------------------------- | ----------------------------- |
| `LOB-01` | P1       | 大廳     | `確認出戰隊伍，整備下一場對戰`                 | 純裝飾口號，按鈕本身已清楚說明流程          | 移除實體                                      | [x]  | `/ui/FormationGroup/Lobby/Subtitle`                                  | `FormationLobby.mlua`         |
| `LOB-02` | P1       | 大廳     | `單擊選組 · 雙擊整備`                          | 常駐操作教學，下方已有「編輯隊伍」大按鈕    | 移除實體                                      | [x]  | `/ui/FormationGroup/Lobby/SelectionHint`                             | `FormationLobby.mlua`         |
| `LOB-03` | P1       | 大廳     | `指揮官`                                       | 固定寫死稱號，無階級系統，純佔行            | 移除實體                                      | [ ]  | `/ui/FormationGroup/Lobby/Identity/Title`                            | `FormationLobbyIdentity.mlua` |
| `LOB-04` | P1       | 大廳     | `玩家代碼：xxxx`                               | 系統內部識別碼（GM/除錯用途），無玩家遊戲性 | 移除實體並移除 `UpdateIdentity` 寫入          | [ ]  | `/ui/FormationGroup/Lobby/Identity/Profile`                          | `FormationLobbyIdentity.mlua` |
| `LOB-05` | P1       | 大廳     | `後方 ← 隊伍站位（自動縮放） → 前線`           | 「（自動縮放）」為工程實作細節              | 移除實體，或精簡為 `後方 ← → 前線`            | [x]  | `/ui/FormationGroup/Lobby/Command/Field/Direction`                   | `FormationLobby.mlua`         |
| `LOB-06` | P2       | 大廳     | 常駐 `已儲存    xxx`                           | 平時正常不需常駐狀態條佔 400×112 區塊       | 正常態隱藏，僅在讀取中／異常／需確認時顯示    | [x]  | `/ui/FormationGroup/Status`                                          | `FormationLobby.mlua`         |
| `MAT-01` | P1       | 大廳配對 | `本機配對\n...` / `線上配對\n...`              | 測試／正式環境標籤對玩家無意義              | 移除 `mode .. "\n"` 前綴                      | [x]  | `/ui/MatchGroup/Match/Status`（首行 `mode`）                         | `MatchFlowInput.mlua`         |
| `MAT-02` | P1       | 大廳配對 | `本局隊伍：尚未開始` / `...\n本局隊伍已固定。` | IDLE 時佔空間；「已固定」為規則書口吻       | 移除實體並移除對應更新                        | [x]  | `/ui/MatchGroup/Match/FixedSummary`（與 `BattleMatch/FixedSummary`） | `MatchFlowInput.mlua`         |
| `MAT-03` | P2       | 大廳配對 | `選好已儲存的出戰隊伍後，即可開始配對`         | 與「開始配對」按鈕文字重複                  | IDLE 正常態清空／隱藏，僅排隊計時與錯誤時顯示 | [x]  | `/ui/MatchGroup/Match/Status`（IDLE 文案）                           | `MatchFlowState.mlua`         |

---

## 二、隊伍整備 / 編輯器（`FormationGroup.ui` Editor）

| ID       | 建議等級 | 畫面     | 目前文字 / 行為                                                                                      | 問題說明                                                    | 建議修改方式                                          | 決定 | `.ui` 實體路徑                                                                   | 關聯腳本                                            |
| -------- | -------- | -------- | ---------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- | ----------------------------------------------------- | ---- | -------------------------------------------------------------------------------- | --------------------------------------------------- |
| `EDT-01` | P1       | 隊伍整備 | `選好怪物卡後移動滑鼠預覽，左鍵部署；先按右鍵取消預覽，才能點場上單位移動，未預覽時右鍵單位可移除。` | 46 字長篇說明常駐（寬 944px），嚴重干擾佈陣沉浸感           | 移除實體（或縮至 8 字內短詞）                         | [x]  | `/ui/FormationGroup/Editor/Help`                                                 | `FormationLobby.mlua`                               |
| `EDT-02` | P1       | 隊伍整備 | `詳細資訊` 按鈕、`MonsterId：xxx`、`(1.25, -0.40)` 座標列表                                          | 開發期驗證座標與 ID 的除錯面板，對玩家無遊戲性              | 移除整個面板與按鈕（或改為僅 `IsMakerPlay()` 顯示）   | [ ]  | `/ui/FormationGroup/Editor/ToggleUnits`、`/ui/FormationGroup/Editor/Units/*`     | `FormationLobby.mlua`、`FormationCatalogCards.mlua` |
| `EDT-03` | P1       | 隊伍整備 | `第 1 組 · 已儲存 3 / 6　出戰隊伍：第 1 組`                                                          | 與上方 5 組按鈕（人數、高亮、出戰徽章）及 `Roster` 三重重複 | 移除實體並移除 `SetText("Editor/Summary", ...)`       | [x]  | `/ui/FormationGroup/Editor/Summary`                                              | `FormationLobby.mlua`                               |
| `EDT-04` | P1       | 隊伍整備 | `編輯隊伍`、`怪物目錄`                                                                               | 顯而易見的區塊標籤，無額外資訊量                            | 移除實體                                              | [ ]  | `/ui/FormationGroup/Editor/Title`、`/ui/FormationGroup/Editor/CatalogDock/Title` | `FormationLobby.mlua`                               |
| `EDT-05` | P1       | 隊伍整備 | `隊伍 0 / 6 · 可重複部署`                                                                            | 「· 可重複部署」是規則說明，不需常駐                        | 精簡為 `0 / 6`（或 `隊伍 0 / 6`）                     | [x]  | `/ui/FormationGroup/Editor/Roster`                                               | `FormationLobby.mlua`                               |
| `EDT-06` | P2       | 隊伍整備 | 常駐 `已儲存    xxx`（寬 944px）                                                                     | 「儲存隊伍」按鈕可按與否已明確表達是否變更                  | 正常態隱藏，僅在錯誤／讀取中／操作被拒時顯示          | [x]  | `/ui/FormationGroup/EditorControls/Status`                                       | `FormationLobby.mlua`                               |
| `EDT-07` | P3       | 隊伍整備 | 滑鼠移過卡片彈出與 `Editor/Intel` 完全相同的屬性卡                                                   | 兩處欄位 100% 重複，浮動大框容易遮擋視線                    | 擇一保留：移除 `CardTooltip`（或移除 `Editor/Intel`） | [ ]  | `/ui/FormationGroup/CardTooltip`（對比 `Editor/Intel`）                          | `FormationCatalogCards.mlua`                        |

---

## 三、戰鬥中與結算（`BattleGroup.ui`、`MatchGroup.ui` BattleResult）

| ID       | 建議等級 | 畫面       | 目前文字 / 行為                                                        | 問題說明                                                     | 建議修改方式                                                 | 決定 | `.ui` 實體路徑                                                                                          | 關聯腳本                                     |
| -------- | -------- | ---------- | ---------------------------------------------------------------------- | ------------------------------------------------------------ | ------------------------------------------------------------ | ---- | ------------------------------------------------------------------------------------------------------- | -------------------------------------------- |
| `BAT-01` | P1       | 戰鬥 HUD   | `雙方隊伍自動交戰` / `選擇怪物，組成你的隊伍`                          | 戰鬥畫面本身已說明正在交戰，副提示純多餘                     | 移除實體並移除 `phaseHint` 更新                              | [x]  | `/ui/BattleGroup/BattleHud/PhaseHint`                                                                   | `BattleUIController.mlua`                    |
| `BAT-02` | P3       | 戰鬥 HUD   | `戰鬥進行中`、`我方存活`、`敵方存活`                                   | 頂部 HUD 可進一步輕量化，減少遮擋戰場                        | 戰鬥中隱藏 `PhaseText`，標籤精簡為 `我方` / `敵方` 或色塊    | [x]  | `/ui/BattleGroup/BattleHud/PhaseText`、`PlayerLabel`、`EnemyLabel`                                      | `BattleUIController.mlua`                    |
| `BAT-03` | P1       | 戰鬥結算   | `你的隊伍取得了勝利` / `調整隊伍，迎接下一次挑戰` / `雙方隊伍同時退場` | 上方已有 52pt 大字「戰鬥勝利／失敗／平手」，套話描述純佔高度 | 移除三個 `Description` 實體                                  | [x]  | `/ui/BattleGroup/BattleResultPanel/Window/ResultWin`（與 `ResultLose`、`ResultDraw`）下的 `Description` | `BattleUIController.mlua`                    |
| `BAT-04` | P1       | 戰鬥結算   | `戰鬥結果` / `本局怪物經驗`                                            | 與大字勝敗標題重複                                           | 僅在經驗結算「處理中… / 結算失敗」或測試模式時顯示，其餘隱藏 | [x]  | `/ui/BattleGroup/BattleResultPanel/Window/Caption`                                                      | `BattleUIController.mlua`                    |
| `BAT-05` | P2       | 戰鬥結算   | `可返回大廳繼續整備或再次配對` / `戰鬥已結束，可返回城鎮繼續行動`      | 下方按鈕已寫「返回大廳／返回 XX」，正常態完全重複            | 正常態清空／隱藏，僅在「XX 已失守」或返回失敗時顯示          | [x]  | `/ui/MatchGroup/BattleResult/Status`                                                                    | `MatchFlowState.mlua`、`MatchFlowInput.mlua` |
| `BAT-06` | P3       | 戰鬥技能欄 | `瞄準中【XX】　點擊戰場施放｜右鍵 / Esc 取消`                          | 已有取消按鈕與戰場範圍圓圈，每次瞄準跳長句略囉嗦             | 精簡為 `【XX】點擊戰場施放` 或僅無效位置／失敗時顯示         | [x]  | `/ui/BattleGroup/SkillBar/AimBanner/AimText`                                                            | `PlayerSkillInput.mlua`                      |
| `BAT-07` | P3       | 戰鬥技能欄 | 每格同時擠 `Key` + `Tag` + `Count` + `Name`（4 組文字）                | 108×108 格子文字密度偏高，滑鼠懸停已有完整 Tooltip           | 評估移除 `Tag1~4`（保留熱鍵、次數、冷卻、名稱）              | [x]  | `/ui/BattleGroup/SkillBar/SlotGroup1~4/Tag1~4`                                                          | `PlayerSkillInput.mlua`                      |

---

## 四、國戰城鎮與大地圖（`FactionWarGroup.ui`、`WorldMapGroup.ui`）

| ID       | 建議等級 | 畫面         | 目前文字 / 行為                                                                   | 問題說明                                                     | 建議修改方式                                                                  | 決定 | `.ui` 實體路徑                                                      | 關聯腳本               |
| -------- | -------- | ------------ | --------------------------------------------------------------------------------- | ------------------------------------------------------------ | ----------------------------------------------------------------------------- | ---- | ------------------------------------------------------------------- | ---------------------- |
| `WAR-01` | P1       | 國戰大地圖   | `高雄 38 區｜滾輪縮放・拖曳移動`                                                  | 實際只有 4 座國戰城，寫「38 區」易誤導；縮放拖曳不需常駐教學 | 移除實體                                                                      | [ ]  | `/ui/WorldMapGroup/Overlay/Window/MapHint`                          | `FactionWarMapUI.mlua` |
| `WAR-02` | P1       | 國戰大地圖   | `按 M 鍵或右上角按鈕關閉`                                                         | 已有明顯關閉鈕與「大地圖 (M)」提示                           | 移除實體                                                                      | [x]  | `/ui/WorldMapGroup/Overlay/Window/Hint`                             | `FactionWarMapUI.mlua` |
| `WAR-03` | P1       | 國戰大地圖   | `傳送門相連｜兩色長度按兵力比例\n同立場為單色・主城兵力固定 100`                  | 兩行規則說明書佔 64px 高度（進攻確認視窗已會提示主城規則）   | 移除實體                                                                      | [x]  | `/ui/WorldMapGroup/Overlay/Window/Side/Note`                        | `FactionWarMapUI.mlua` |
| `WAR-04` | P2       | 國戰大地圖   | `戰況變動時自動更新・12 秒前同步`                                                 | 每秒跳動像工程監控儀表板，分散注意力                         | 正常同步時隱藏，僅在讀取中／斷線失敗時顯示                                    | [ ]  | `/ui/WorldMapGroup/Overlay/Window/Side/Status`                      | `FactionWarMapUI.mlua` |
| `WAR-05` | P2       | 國戰大地圖   | `城鎮兵力（由北到南）`、`你的陣營`                                                | 「（由北到南）」為規格用語；「你的陣營」可與陣營名稱精簡合併 | 精簡為 `城鎮兵力`（選目標時 `選擇進攻目標`）；`FactionLabel` 可移除或單行合併 | [x]  | `/ui/WorldMapGroup/Overlay/Window/Side/Header`、`Side/FactionLabel` | `FactionWarMapUI.mlua` |
| `WAR-06` | P1       | 國戰城鎮     | `只能查看，不能在這裡更換或修改`（與 `Hint`「要更換出戰隊伍，請找大廳 NPC」重複） | 同視窗兩段話講同一件事                                       | 移除 `Note`，只保留 `Hint`                                                    | [x]  | `/ui/FactionWarGroup/TeamPreview/Window/Note`                       | `FactionWarTeam.mlua`  |
| `WAR-07` | P2       | 國戰陣營選擇 | `請選擇國戰陣營。`                                                                | 標題「加入國戰」＋ A/B 按鈕已自明                            | 正常選擇狀態清空／隱藏，僅讀取中／錯誤時顯示                                  | [x]  | `/ui/FactionWarGroup/FactionChoice/Window/Status`                   | `FactionWarUI.mlua`    |
| `WAR-08` | P3       | 國戰大地圖   | 34 個非遊戲行政區名稱 + `台灣海峽`                                                | 屬地理氛圍裝飾，但可能干擾 4 座國戰城辨識                    | 視美術取捨：保留 / 調淡 / 移除                                                | [ ]  | `/ui/WorldMapGroup/Overlay/Window/Map/Content/Places/*`、`Sea`      | `FactionWarMapUI.mlua` |

---

## 備註：非一般玩家介面（本次不列入清理）

- `ui/GMPanelGroup.ui`（GM 管理工具）
- `ui/TestBattleGroup.ui`（GM 測試戰場）
- `ui/MonsterDexGroup.ui`（僅 Maker Play 開啟之素材驗收圖鑑）
- `/ui/BattleGroup/DeploymentPanel`（舊版 POC 部署面板）
