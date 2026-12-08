# 配對流程只有一份，本機與原生配對是同一條 seam 後的兩個 adapter

`MatchFlow` 擁有「排隊、取消、等對手、交接、入場、返回」整條流程；怎麼找到對手、怎麼取消、配對結果長什麼樣，由 `MatchQueueLocal`（Maker 的行程內 FIFO）與 `MatchQueueNative`（原生 `MatchmakingService`）各自負責，流程不再為排隊、取消、等對手、續約分岔。`MatchFlow` 內只剩 `OnBeginPlay`（選 adapter）與 `Player`（取得玩家與發布環境的測試帳號限制）還讀 `Environment:IsMakerPlay()`，`tests/match_queue_contract.test.cjs` 只允許這兩處。房間移動是另一條獨立的 seam（`MatchTransfer`），因為它在 Maker 與發布環境用的是同一個原生服務，只有測試需要讓它失敗。

故障注入不放在流程裡。`MatchFaults` 是包住當下 adapter 的測試用 adapter：預設完全轉送，只在探針用 `ConfigureCancel`／`ConfigureTransfer`／`ConfigureWithdraw` 啟動後才失敗，且只在 Maker 可啟動。不要為了測試某條失敗路徑，在 `MatchFlow` 或正式 adapter 裡加旗標。

票券記錄寫入它的 adapter（`ticket.data.adapter`，只會是 `local` 或 `native`）。重新登入或重啟 Maker 後，流程把「這張儲存的票券還有沒有人負責」交給 adapter 的 `Reclaim` 判斷（`HELD`、`RENEW`、`FAIL`、`CANCEL`、`RETURN` 或 `nil` 繼續），不自己比對環境與字串。

新增第三種配對來源，只要實作 `MatchQueueLocal` 已有的十一個方法，並讓 `tests/match_queue_contract.test.cjs` 的 port 清單涵蓋它；不改 `MatchFlow`。

這個決定不改變 ADR 0003 的交接內容，也沒有驗證發布環境：原生 adapter 的行為搬動後只以純規則探針與 Maker 內的流程探針驗證，兩個真實帳號與跨 WorldInstance 的配對仍須另外驗收。

## 補記：玩家階段、轉換與執行環境

- `MatchFlow` 每位玩家只保留一份紀錄，持有目前階段、離線狀態、登入／回復旗標與命名計時器。階段另持有 `FormationHandoff` 給的票券，不在票券上寫暫態欄位。計時回呼先比對所屬紀錄及計時器身分；結束一次配對只清該次工作，離開或關房會清掉對應的全部計時器。
- `FormationHandoff` 的轉換先確認／對帳先前候選寫入，才允許下一步；返回與關閉可重試，已對帳的傳送標記不會再授權一次跨服移動。需要根據已確認狀態做判斷的流程仍可用 `Ready`，不必知道 CAS 或票券版本欄位。
- `MatchRuntime` 接管伺服器時鐘、計時、房間建立及跨實例就緒通知；原有 `MatchTransfer` 仍負責實際移動。Fengari 可替換執行環境和佇列 adapter，控制取消、回呼、逾時與斷線的交錯，不必跑 Maker 才能重現。
