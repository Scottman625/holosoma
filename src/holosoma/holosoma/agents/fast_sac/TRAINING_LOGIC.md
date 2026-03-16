# FastSAC Agent 訓練邏輯說明

本文件說明 `fast_sac_agent.py` 的訓練流程與主要元件，供維護與除錯時參考。

---

## 1. 檔案角色與相依

- **入口**：訓練由 `train_agent.py` 啟動，建立環境與 `FastSACAgent` 後呼叫 `agent.learn()`。
- **本檔**：`fast_sac_agent.py` 實作 FastSAC 演算法、環境包裝、以及完整訓練迴圈（rollout、replay、更新、記錄、存檔）。

主要相依模組：
- `fast_sac.py`：Actor / Critic 網路（含 CNN 版）
- `fast_sac_utils.py`：`SimpleReplayBuffer`、`EmpiricalNormalization`、存檔工具
- `config_types/algo.py`：`FastSACConfig` 與所有演算法參數

---

## 2. 高層結構

```
FastSACEnv          → 包裝 BaseTask，提供 actor/critic 觀測鍵與 step/reset 介面
FastSACAgent        → 主演算法：setup → learn() 迴圈
  ├── setup()       → 建立網路、optimizer、replay buffer、normalizer
  ├── learn()       → 主迴圈：rollout → 存 buffer → sample → update_main / update_pol
  ├── _update_main  → Critic（Q）與 α 更新
  ├── _update_pol   → Actor（policy）更新
  └── _sample_and_prepare_batches → 一次大 batch 取樣、正規化、再切成多個小 batch
```

---

## 3. FastSACEnv（環境包裝）

- **目的**：將 `BaseTask` 的 `obs_dict` 依 config 的 `actor_obs_keys` / `critic_obs_keys` 合併成單一向量，並統一 step 回傳格式。
- **主要方法**：
  - `reset()`：回傳 actor 觀測向量。
  - `reset_with_critic_obs()`：回傳 `(actor_obs, critic_obs)`，供 `learn()` 初始化使用。
  - `step(actions)`：執行一步，回傳 `(actor_obs, rewards, dones, infos)`；`infos` 內含 `observations.critic`、`observations.final`、`time_outs` 等，供存 transition 與 bootstrap 使用。
- **Action 縮放**：`_compute_action_boundaries()` 依 robot 的 joint limits 與 default 計算每軸 scale，使 actor 輸出的 ±1 對應到關節極限；若 config 使用 `use_tanh`，會用 `_action_boundaries` 作為 `action_scale`。

---

## 4. FastSACAgent.setup()

在 `learn()` 之前執行一次，負責建好所有訓練所需元件。

### 4.1 觀測維度與索引

- 從 `env.observation_manager` 取得各 key 的維度與 history length。
- 依 `actor_obs_keys` / `critic_obs_keys` 計算：
  - `actor_obs_dim`、`critic_obs_dim`
  - `actor_obs_indices`、`critic_obs_indices`（每個 key 的 start/end/size），供 Actor/Critic 與 ONNX 使用。

### 4.2 觀測正規化

- 若 `args.obs_normalization`：使用 `EmpiricalNormalization(shape=...)`（actor / critic 各一）。
- 否則：`nn.Identity()`。

### 4.3 網路與優化器

- **Actor**：`Actor` 或 `CNNActor`，輸入為 actor 觀測、輸出為動作（可選 tanh + per-joint scale/bias）。
- **Critic**：`Critic` 或 `CNNCritic`，分佈式 Q（num_atoms, v_min, v_max），雙 Q 可選。
- **Target Q**：`qnet_target`，初始為 `qnet` 的 copy，之後用 soft update（tau）。
- **Policy**：`self.policy = self.actor.explore`（採樣用）。
- **Optimizers**：AdamW for qnet、actor、以及 `log_alpha`（α 可自動調）。

### 4.4 Replay Buffer

- `SimpleReplayBuffer`，維度依 `actor_obs_dim`、`critic_obs_dim`、`n_act`。
- 可設 `storage_device="cpu"`（當 `replay_buffer_on_cpu` 且 device 為 cuda）以節省 VRAM；sample 時再搬到訓練 device。

### 4.5 其他

- 若 `use_symmetry`：建立 `SymmetryUtils`，在 `_sample_and_prepare_batches` 中做觀測/動作的對稱擴充。
- 多 GPU 時：`_synchronize_model_parameters()` 廣播 actor、qnet、log_alpha 從 rank 0。

---

## 5. 主訓練迴圈：learn()

### 5.1 編譯與 Eager 選擇

- 若 `args.compile` 且 CUDA 可用且 `_triton_available()`：
  - `update_main`、`update_pol`、`policy`、`normalize_obs`、`normalize_critic_obs` 使用 `torch.compile(...)`。
- 否則使用 eager（不 compile），並打 log 說明原因（例如 Triton 不可用）。

### 5.2 初始化

- `obs, critic_obs = env.reset_with_critic_obs()`。
- `dones = None`；進度條與若干 metrics 初始化。

### 5.3 單次迭代（每 step）流程

每次 `self.global_step` 對應一次「收集一輪 env 步數 + 可選的多次更新」。

1. **多 GPU**：若啟用 curriculum，先 `_synchronize_curriculum_metrics()`。

2. **Rollout（收集資料）**  
   - `norm_obs = normalize_obs(obs, update=False)`  
   - `actions = policy(obs=norm_obs, dones=dones)`  
   - `next_obs, rewards, dones, infos = env.step(actions.float())`  
   - 用 `infos` 更新 episode 統計（logging_helper）。  
   - 處理 truncation：  
     - `true_next_obs` / `true_next_critic_obs` 在 time_out 時用 `final` 觀測，否則用 `next_obs` / `next_critic_obs`。  
   - 組裝 `transition`（observations, actions, next.rewards/dones/truncations, critic_observations, next.critic_observations）。  
   - `rb.extend(transition)`。  
   - 更新 `obs`, `critic_obs` 為下一步。

3. **學習（僅當 `global_step > learning_starts`）**  
   - `batch_size` 依 `args.batch_size`、`num_envs`、`gpu_world_size` 計算。  
   - `_sample_and_prepare_batches(batch_size, num_updates, normalize_obs, normalize_critic_obs)`：  
     - 一次從 buffer sample 一大份（batch_size × num_updates × num_envs，對稱擴充時再乘 2）。  
     - 可選做 symmetry 擴充。  
     - 對整份做一次 `normalize_obs` / `normalize_critic_obs`。  
     - 切成 `num_updates` 個小 batch，每個小 batch 給一次 update。  
   - 對每個小 batch：  
     - 一律呼叫 `update_main(data)`（更新 Q 與可選的 α）。  
     - 依 `policy_frequency` 與 `num_updates` 決定是否呼叫 `update_pol(data)`（更新 actor）。  
   - 將傳回的 loss / grad norm / entropy 等送入 `training_metrics` 累積。  
   - 每隔若干 step 做 **target 更新**：`qnet_target = tau * qnet + (1 - tau) * qnet_target`。

4. **記錄與存檔**  
   - 每 `logging_interval`：用 `training_metrics.mean_and_clear()` 得到平滑後的 loss_dict，交給 `logging_helper.post_epoch_logging`。  
   - 每 `save_interval`：主 process 呼叫 `save()` 與 `export()`（ONNX）。

5. **步數與結束**  
   - 若 `global_step >= num_learning_iterations` 則 break。  
   - 否則 `global_step += 1`，pbar 更新。  
   - 迴圈結束後主 process 再存一次最終 model 與 ONNX。

---

## 6. 更新邏輯

### 6.1 _update_main（Critic + 可選 α）

- **輸入**：一個 batch 的 `TensorDict`（observations, critic_observations, actions, next.*, effective_n_steps）。
- **Q 目標**：  
  - 用 `actor.get_actions_and_log_probs(next_observations)` 得到 next actions 與 log π。  
  - `qnet_target.projection(...)` 得到 target 分佈，再 `get_value` 得到 target values。  
  - bootstrap 用 `(truncations | ~dones)`；折扣為 `gamma^effective_n_steps`。  
- **Q loss**：cross-entropy between current Q log-probs 與 target 分佈（分佈式 Q 的標準做法）。  
- **反向傳播**：Q 優化器 step；多 GPU 時先 `_all_reduce_model_grads(qnet)`。  
- **α（可選）**：若 `use_autotune`，用 `-log_alpha * (log_probs + target_entropy)` 更新 `log_alpha`。  
- **回傳**：rewards.mean()、critic_grad_norm、qf_loss、qf_max/min、alpha_loss 等供 log。

### 6.2 _update_pol（Actor）

- **輸入**：同一個 batch（已含正規化後的 observations / critic_observations）。
- **Actor loss**：  
  - `actions, log_probs = actor.get_actions_and_log_probs(observations)`  
  - Q 值：`qnet(critic_observations, actions)` 再轉成 value。  
  - loss = `(alpha * log_probs - Q).mean()`（SAC 的 policy 目標）。  
- **反向傳播**：actor 優化器 step；多 GPU 時 `_all_reduce_model_grads(actor)`。  
- **回傳**：actor_grad_norm、actor_loss、policy_entropy、action_std 等供 log。

---

## 7. _sample_and_prepare_batches

- **目的**：減少 sample 與 normalizer 呼叫次數——一次取大 batch，正規化一次，再切成多個小 batch。
- **流程**：  
  1. `large_batch_size = batch_size * num_updates`（再乘 num_envs 與對稱倍數）。  
  2. `large_data = self.rb.sample(large_batch_size)`。  
  3. 若 `use_symmetry`：用 `SymmetryUtils` 對 obs/actions 做擴充，並對 next.* 等欄位做對應 repeat。  
  4. 對整份 large_data 做一次 `normalize_obs` / `normalize_critic_obs`。  
  5. 依 `samples_per_update` 切成 `num_updates` 個 `TensorDict`，依序 append 到 `prepared_batches`。  
- **回傳**：`list[TensorDict]`，長度 `num_updates`，每個元素已是正規化後、可直接餵給 `update_main` / `update_pol`。

---

## 8. 多 GPU 與 Gradient / 參數同步

- **初始化**：`_synchronize_model_parameters()` 從 rank 0 廣播 actor、qnet、log_alpha；qnet_target 再從 qnet 載入。  
- **每次更新**：  
  - `_all_reduce_model_grads(model)` 將該 model 的梯度做 all-reduce 並除以 world_size。  
  - 僅在 backward 之後、optimizer step 之前呼叫。  
- **Curriculum**：每步 rollout 前可 `_synchronize_curriculum_metrics()`，確保各 process 的 curriculum 狀態一致。

---

## 9. 存檔、載入與推論

- **save(path)**：透過 `save_params` 存 global_step、actor、qnet、qnet_target、log_alpha、兩個 normalizer、三個 optimizer、scaler、config、以及可選的 env_state / metadata。  
- **load(ckpt_path)**：載入上述內容並還原 env_state（若有）。  
- **get_inference_policy(device)**：回傳一函式，輸入 obs dict（含 `actor_obs`），內部做正規化後呼叫 actor，回傳動作。  
- **export(onnx_file_path)**：用 `actor_onnx_wrapper`（actor + obs_normalizer）匯出 ONNX，並附加 dof_names、kp/kd、command_ranges、URDF 等 metadata。

---

## 10. 重要 config 對應（algo）

| 項目 | 說明 |
|------|------|
| `actor_obs_keys` / `critic_obs_keys` | 觀測鍵，決定 env 包裝與網路輸入維度 |
| `buffer_size` / `replay_buffer_on_cpu` | Replay 大小與是否放 CPU |
| `learning_starts` | 開始更新前的純 rollout 步數 |
| `batch_size` / `num_updates` | 每次 step 取的總 sample 數與切成的 update 次數 |
| `policy_frequency` | 每幾次 update 更新一次 actor |
| `tau` | Q target soft update 係數 |
| `gamma` / `num_steps` | 折扣與 n-step（buffer 內 effective_n_steps） |
| `compile` | 是否使用 torch.compile（需 Triton 時才真正啟用） |
| `obs_normalization` | 是否使用 EmpiricalNormalization |
| `use_autotune` | 是否自動調整 α |
| `use_symmetry` | 是否在 sample 時做對稱擴充 |
| `max_grad_norm` | 梯度裁剪上限；**設為 0 時不裁剪，且日誌中的 actor/critic_grad_norm 會固定為 0.0**（見下方設定檔說明） |

---

## 11. 設定檔位置（哪裡改參數）

FastSAC 的演算法參數來自 **Tyro 組裝的 ExperimentConfig**，層級如下。

| 層級 | 檔案 | 說明 |
|------|------|------|
| **型別預設** | `holosoma/config_types/algo.py` | `FastSACConfig` 的 dataclass 預設值（如 `max_grad_norm: float = 1.0`）。 |
| **Algo 預設** | `holosoma/config_values/algo.py` | `fast_sac` 預設實例（`FastSACAlgoConfig`），會覆寫型別預設。 |
| **實驗預設** | `holosoma/config_values/loco/t1/experiment.py` 等 | 例如 `t1_29dof_fast_sac` 用 `replace(algo.fast_sac.config, num_learning_iterations=100000, use_symmetry=True)`，只覆寫部分欄位；**未覆寫的參數（如 `max_grad_norm`）沿用 `algo.fast_sac`**。 |
| **指令列** | 執行時 | 例如 `--algo.config.max_grad_norm 10`、`--training.num_envs 512` 可覆寫對應欄位。 |

**`exp:t1-29dof-fast-sac`** 會載入 `t1_29dof_fast_sac`，其 algo 來自 `algo.fast_sac`，僅覆寫 `num_learning_iterations` 與 `use_symmetry`。因此若未在指令列指定 `max_grad_norm`，會使用 `config_values/algo.py` 裡 `fast_sac` 的 `max_grad_norm`（目前預設已改為 `1.0`，以讓日誌顯示真實梯度範數）。

**為何梯度範數曾一直顯示 0.0**：當 `max_grad_norm <= 0` 時，`_update_main` / `_update_pol` 會走 `else` 分支，不回傳 `clip_grad_norm_` 的結果，而是硬編碼 `torch.tensor(0.0, ...)`，因此日誌中的 `actor_grad_norm` / `critic_grad_norm` 永遠為 0；這不代表梯度真的是零，只是未計算、未記錄。

---

## 12. 「成功」／獎勵定義在哪裡（環境端）

FastSAC 只做「把總獎勵最大化」，**真正的「成功」與獎勵形狀是在環境端**，由 **RewardManager + 獎勵設定** 決定。

### 12.1 架構與呼叫鏈

| 層級 | 檔案 | 說明 |
|------|------|------|
| **Task 建立** | `holosoma/envs/base_task/base_task.py` | 用 `tyro_config.reward` 建 `RewardManager(cfg, self, device)`；每步在 `_compute_reward()` 裡呼叫 `self.rew_buf[:] = self.reward_manager.compute(self.dt)`。 |
| **獎勵設定型別** | `holosoma/config_types/reward.py` | `RewardManagerCfg`（`terms: dict[str, RewardTermCfg]`）、`RewardTermCfg`（`func`, `params`, `weight`, `tags`）。 |
| **獎勵加總** | `holosoma/managers/reward/manager.py` | `RewardManager`：對每個 term 呼叫對應的 func、乘上 `weight * dt` 後加總；並維護 episode 各 term 的 sum 供 log。 |
| **實驗用獎勵預設** | `holosoma/config_values/loco/t1/reward.py` | T1 的 `t1_29dof_loco`、`t1_29dof_loco_fast_sac` 等，定義「有哪些 term、權重、參數」。 |
| **單一 term 實作** | `holosoma/managers/reward/terms/locomotion.py` | 各 reward 函式／類別：如 `tracking_lin_vel`、`tracking_ang_vel`、`alive`、`penalty_orientation`、`penalty_action_rate`、`pose`、`feet_phase` 等。 |

你用的 **`exp:t1-29dof-fast-sac`** 會帶入 **`reward.t1_29dof_loco_fast_sac`**（見 `config_values/loco/t1/experiment.py`），裡面的 terms 就是「成功」的具體定義。

### 12.2 T1 FastSAC 獎勵對應（你提到的幾類）

| 類型 | 對應 term | 設定檔 | 實作 |
|------|------------|--------|------|
| **目標獎勵**（速度跟隨） | `tracking_lin_vel`、`tracking_ang_vel` | `reward.py` 中 `weight=2.0` / `1.5`，`params={"tracking_sigma": 0.25}` | `locomotion.py`: `tracking_lin_vel` / `tracking_ang_vel`（exp(-error/sigma)） |
| **姿態懲罰**（身體別歪） | `penalty_orientation` | `weight=-10.0` | `locomotion.py`: `penalty_orientation`（projected gravity xy 的平方和） |
| **能量／平滑懲罰**（動作別太猛） | `penalty_action_rate` | `weight=-2.0` | `locomotion.py`: `penalty_action_rate`（相鄰步 action 差平方和） |
| **存活獎勵**（沒倒就給分） | `alive` | `weight=10.0`（FastSAC 版） | `locomotion.py`: `alive`（每步回傳 1） |

此外還有：`feet_phase`（步態抬腳）、`pose`（偏離預設關節姿態的懲罰）、`penalty_ang_vel_xy`、`penalty_close_feet_xy`、`penalty_feet_ori` 等，都在 **`config_values/loco/t1/reward.py`** 的 `t1_29dof_loco_fast_sac.terms` 裡列出來，每個 term 的 `func` 指向 **`managers/reward/terms/locomotion.py`** 裡的同名函式。

### 12.3 要改「成功」定義時

- **改權重或開關某個 term**：改 **`config_values/loco/t1/reward.py`** 裡對應的 `RewardTermCfg(weight=..., ...)`，或透過實驗 preset / 指令列覆寫 reward config。
- **改某個 term 的公式或參數**：改 **`managers/reward/terms/locomotion.py`** 裡對應的函式，或改該 term 的 `params`（例如 `tracking_sigma`、`pose_weights`）。
- **加新 term**：在 `reward.py` 的 `terms` 裡加一筆 `RewardTermCfg`，`func` 指向新函式或既有函式；新邏輯可寫在 `locomotion.py` 或新檔再在 `func` 裡用 `"module:name"` 引用。

以上即為 `fast_sac_agent.py` 的訓練邏輯與資料流說明；實作細節以程式碼為準。
