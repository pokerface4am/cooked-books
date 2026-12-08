# boss.glb — 程序化建模的老板角色

完全由 `tools/model_boss.py`（Blender bpy 脚本）用代码生成：无现成模型、无贴图、无 AI 出图。
PSX 风格：884 三角面、平直着色（flat shading）、8 种纯色材质、硬绑定（每个顶点只绑 1 根骨骼，权重 1.0）。

## 规格

| 项 | 值 |
|---|---|
| 根节点 | `Boss`（由 `boss.glb.import` 的 `nodes/root_name="Boss"` 设定） |
| 节点树 | `Boss / BossRig / Skeleton3D / BossMesh`，`Boss / AnimationPlayer` |
| 尺寸 | 高 1.818 m（含头发），宽 0.66 m（双手），脚底在原点 y=0 |
| 朝向 | 面朝 +Z（Godot 中），+Y 向上，单位米 |
| 面数 | 884 三角面，522 顶点（导出 flat 法线后顶点会被拆分，属正常） |
| 材质 | Suit #2a2a30、Shirt #e6e3da、Tie #7a1c1c、Skin #d9a883、Hair #3a322c、Shoe #17120f、Feature #1c1412（眼/眉/纽扣）、Mouth #4a1f1c |

## 动画（30 fps，逐帧烘焙，首尾帧相同，可无缝循环）

| 名字 | 时长 | 内容 |
|---|---|---|
| `Walk` | 1.0 s | 双腿交替（支撑相匀速后移，摆动相屈膝抬脚）、手臂反向摆、骨盆扭转、胸反扭、身体随支撑腿自动起伏 |
| `Idle` | 2.0 s | 一次呼吸起伏（胸/肩）、头缓慢左右转 + 微点头、重心微晃 |
| `Talk` | 1.5 s | 点头 3 次、头左右微转、嘴（Jaw 骨缩放）开合约 5 次后停顿、右手抬到胸前比划再放下 |

- 动画名就是 `Walk` / `Idle` / `Talk`，没有 `Armature|` 前缀。
- **循环**：glTF 没有循环标志，导入后 `loop_mode` 为 0；`src/office/boss.gd` 运行时会设为 `LOOP_LINEAR`。
  如果想在导入阶段就设好，可以在编辑器「导入」面板里给三条动画勾选循环（注意 Godot 会把 `.import` 的
  `_subresources` 展开成约 200 KB 的默认值，所以仓库里默认不这么做）。
- **Walk 的地面速度**：动画速度 1.0 时，支撑脚相对身体平均后移 **约 1.05 m/s**（最小与最大分别约 0.92 / 1.13），
  与 `boss.gd` 的 `walk_speed := 1.05` 吻合，`walk_anim_speed` 保持 1.0 时脚基本不打滑。
  改 `walk_speed` 时按比例改 `walk_anim_speed`（例如走 1.3 m/s → 动画速度 ≈ 1.24）。
- 所有动画都对全部 21 根骨骼打了关键帧（`.import` 里 `animation/remove_immutable_tracks=false`），
  所以从 Talk 切回 Idle/Walk 时嘴巴一定会合上，不会留在上一个动画的姿态。

## 骨骼（21 根，父 → 子）

```
Root
└─ Hips
   ├─ Spine ─ Chest ─┬─ Neck ─ Head ─ Jaw（只带嘴，Talk 时沿竖直方向缩放 = 张嘴）
   │                 ├─ Shoulder_L ─ UpperArm_L ─ LowerArm_L ─ Hand_L
   │                 └─ Shoulder_R ─ UpperArm_R ─ LowerArm_R ─ Hand_R
   ├─ UpperLeg_L ─ LowerLeg_L ─ Foot_L
   └─ UpperLeg_R ─ LowerLeg_R ─ Foot_R
```

`_L` 是角色自己的左边（Godot 中 +X 一侧，面朝 +Z 时在画面右侧）。`Root` 不动，可以挂东西或以后做根运动。
`Head` 骨骼的头部在 y≈1.57 m，头顶约 1.82 m；眼睛高度约 1.69 m（`boss.gd` 的 `HEAD_HEIGHT` 可用 1.6~1.7）。

## 如何重跑

1. 安装（一次）：下载 Blender 4.5 LTS 便携 zip（`blender-4.5.14-windows-x64.zip`，约 400 MB，
   https://download.blender.org/release/Blender4.5/），解压到
   `%LOCALAPPDATA%\Programs\blender-portable\`，不需要管理员。也可以设环境变量 `BLENDER` 指向任何 4.x 的 `blender.exe`。
2. 生成：`tools\model_boss.cmd`（等价于 `blender --background --factory-startup --python tools\model_boss.py`），
   覆盖写 `assets\3d\characters\boss.glb`；可选 `--out 其他路径.glb`。
3. 导入并检查：
   ```
   tools\godot.cmd --headless --path . --import
   tools\godot.cmd --headless --path . -s res://tests/model_check.gd
   ```
   `model_check.gd` 断言：根节点 `Boss`、三条动画存在且时长正确、首尾帧一致、高度 1.7~1.9 m、脚底在原点、
   三角面 < 2000、面朝 +Z。退出码 0 = 通过。

## 改模型的入口（`tools/model_boss.py`）

- 颜色：`COLORS`；骨骼位置：`BONES`；躯干轮廓（肚子、肩宽）：`torso_rings()`；头和脸：`build_head()`。
- 动画是 `pose_walk / pose_idle / pose_talk(t)` 三个函数，`t ∈ [0,1)` 为循环相位，返回各骨骼相对静止姿态的
  旋转（按 Blender 世界轴给角度）与位移；`ANIMS` 里定义帧数。步幅 `STRIDE_DEG` 与 `WALK_SPEED` 要一起调。
- 每个部件是「一圈圈截面（八边形倒角矩形或六边形）放样」，每圈指定一根骨骼，所以关节处是拉伸而不是裂缝。
