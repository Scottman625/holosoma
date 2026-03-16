# Episode length 兩種指標說明

訓練 log 裡會出現兩個容易混淆的 episode length 指標，定義與用途不同，不應混用或單看一個下結論。

---

## 1. `Train/mean_episode_length`（console 顯示為 "Mean episode length"）

| 項目 | 說明 |
|------|------|
| **來源** | `LoggingHelper.lenbuffer`（`logging_utils.py`） |
| **定義** | 一個 **deque(maxlen=100)**，只會塞入「**在本次 rollout 中剛結束**」的 episode 的長度。每次 `update_episode_stats` 時，若有 `dones > 0`，就把該 env 的 `cur_episode_length` 推入 `lenbuffer`。 |
| **輸出** | `statistics.mean(self.lenbuffer)`，即 **最近最多 100 筆「已結束 episode」長度的平均**。 |
| **特性** | **變動大、容易跳**：因為 (1) 每 iteration 結束的 episode 數與長度分佈不同；(2) 若某次只有少數極短 episode 結束，mean 會偏小；(3) 若某次有很多較長 episode 結束，mean 會偏大。所以會出現 1.x 和 14.x 之間跳動是正常的。 |
| **用途** | 看「最近完成的那批 episode」的長度分布，**不適合當成整體存活/課程的唯一指標**。 |

---

## 2. `Env/average_episode_length`

| 項目 | 說明 |
|------|------|
| **來源** | 環境的 `log_dict["average_episode_length"]`，由 **curriculum** 的 `AverageEpisodeLengthTracker`（`managers/curriculum/terms/locomotion.py`）維護。 |
| **定義** | **指數移動平均（EMA）**：每次有 env 重置、episode 結束時，用該批結束的 episode 長度更新 `average_episode_length = old * (1 - weight) + current_batch_mean * weight`，`weight` 與本批結束數量有關。 |
| **輸出** | 環境每步把 tracker 的 `get_average()` 放進 `to_log` → logging 端前綴成 `Env/average_episode_length`。 |
| **特性** | **平滑、穩定**：代表長期以來的平均 episode 長度，不會因為單一 iteration 結束的 episode 數多寡而劇烈起伏。 |
| **用途** | **較適合當作「整體存活/課程進度」的指標**，也是 penalty curriculum 用來調 scale 的依據。 |

---

## 為何兩者會差很多？

- **Mean episode length**：只看「最近 100 個結束的 episode」的平均，且這 100 個是**跨多個 iteration 累積**的；每 iteration 結束的 episode 數與長度不一，所以 mean 會隨機波動（例如 1.25、14、6、11 交錯）。
- **Env/average_episode_length**：是**全時段的指數移動平均**，更新步長小，所以數值穩定在 11～15 左右。

因此：

- 不應單看 **Mean episode length = 1.25** 就斷定「全都秒死」。
- 應以 **Env/average_episode_length** 為主看「整體存活/課程」趨勢；**Mean episode length** 當作輔助，理解最近完成的那批 episode 長度即可。

---

## 對應程式位置

| 指標 | 寫入 / 計算位置 |
|------|------------------|
| `Train/mean_episode_length` | `holosoma/agents/modules/logging_utils.py`：`update_episode_stats` 推入 `lenbuffer`；`_logging_to_writer` / `_create_console_output` 用 `mean(lenbuffer)`。 |
| `Env/average_episode_length` | `holosoma/envs/locomotion/locomotion_manager.py`：`_update_log_dict()` 從 `AverageEpisodeLengthTracker.get_average()` 讀取；tracker 在 `holosoma/managers/curriculum/terms/locomotion.py` 的 `AverageEpisodeLengthTracker.update()` 裡做 EMA。 |
