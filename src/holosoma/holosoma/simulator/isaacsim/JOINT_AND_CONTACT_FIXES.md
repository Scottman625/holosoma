# Joint mapping 與 Contact sensor 對齊說明

訓練前必須確保 **(1) 關節名稱與順序** 和 **(2) contact sensor 涵蓋的 body** 都正確，否則 reward/termination 與動作語義會失真。

---

## 1. Joint mapping（關節名稱 → Isaac Sim index）

### 行為說明
- `load_assets()` 會依 **config 的 `robot_config.dof_names`** 逐個用名稱在 Isaac Sim 裡查 joint，得到 `dof_ids`。
- 每個 config 名稱必須在 USD 裡 **恰好對到一個 joint**；若某名稱對到 0 或多個，會直接 `ValueError`。
- 因此 **`robot_config.dof_names` 的順序與名稱必須和 USD/Isaac Sim 的 joint 名稱一致**（大小寫或拼字可略不同，但需能唯一對應）。

### 若出現 "Joint name 'X' must match exactly one joint"
- 表示在 Isaac Sim 裡找不到名為 `X` 的 joint，或該名稱對到多個 joint（例如 regex 配到多個）。
- **處理方式**：對照 USD/Isaac Sim 的 joint 名稱（啟動時可看 log 或 `print_prim_tree`），把 **config 的 `dof_names` 改成與 USD 完全一致**（或能唯一匹配的名稱）。
- 不要用「順序對齊」：一定要用 **名稱對齊**，否則會出現「config=Head_pitch -> isaacsim=Left_Elbow_Pitch」這類錯接。

### 驗證
- 啟動後若開 debug log，會印出 `DOF i: config=... -> isaacsim[...]=...`。
- 確認每個 config 名稱對到的 Isaac 名稱語義正確（頭→頭、腳→腳）；若有錯接，回去改 config 或 USD 的 joint 名稱。

---

## 2. Contact sensor 與 body 對應

### 行為說明
- Contact sensor 使用 `prim_path="/World/envs/env_.*/Robot/.*"` 等設定，會回報一組 **body 名稱**（`contact_sensor.body_names`）。
- 環境端用 **`robot_config.body_names`** 與這組名稱做對應；若某個 body 不在 `contact_sensor.body_names` 裡，該 body 的 contact force 會被當成 0，並打 warning：「Bodies missing from contact sensor」。

### 若出現大量 missing（例如 left_foot_link、right_foot_link）
- 代表 **contact sensor 回報的 body 名稱** 與 **config / USD 的 body 名稱** 不一致。
- 常見原因：
  - USD 裡 rigid body 的 prim 名稱與 config 的 `body_names` 不同（例如大小寫、後綴 `_link` / `_contact_point`）。
  - Contact sensor 掛的 prim path 或 pattern 沒涵蓋到腳/身體的 prim。
  - 不同 asset（如 H1、G1、T1）的 naming 不同，config 仍用舊的 body 名稱。

### 處理方式
1. **查實際名稱**：啟動後在 log 或程式中印出 `contact_sensor.body_names`，看 Isaac Sim 實際回報了哪些 body。
2. **對齊 config**：把 **`robot_config.body_names`** 改成與 `contact_sensor.body_names` 一致（至少涵蓋腳、需要接觸的 link）。
3. **或改 USD/Contact 設定**：在 USD 或 ContactSensor 設定裡，讓 sensor 涵蓋的 prim 名稱與 config 的 `body_names` 一致。

### 驗證
- 腳著地時，對應腳的 contact force 應 > 0；離地時應 ≈ 0。
- 若永遠為 0，表示該 body 仍未被 contact sensor 正確涵蓋或名稱仍對不上。

---

## 3. 建議順序
1. 先修 **joint mapping**：確保每個 config DOF 名稱在 Isaac 裡唯一對應到正確關節。
2. 再修 **contact sensor**：確保 `body_names` 與 sensor 回報一致，至少腳部有正確 contact。
3. 再依 reward / termination / curriculum 調參。
