# Windows 导出

目标：产出一个**单文件** `CookedBooks.exe`（.pck 内嵌），发给试玩者解压即玩，不需要装 Godot。

## 1. 一次性准备：安装导出模板

```
tools\install_export_templates.cmd
```

- 从 GitHub release `godotengine/godot@4.7.2-stable` 下载 `Godot_v4.7.2-stable_export_templates.tpz`（约 1.3 GB，`curl -C -` 断点续传；GitHub 失败时退到 `downloads.tuxfamily.org` 镜像，该镜像可能已停用）。
- 用同一 release 的 `SHA512-SUMS.txt` 校验 SHA512，不符则中止。
- 只解压 Windows 需要的三个文件到 `%APPDATA%\Godot\export_templates\4.7.2.stable\`：
  - `windows_release_x86_64.exe`（导出用）
  - `windows_debug_x86_64.exe`（release 导出也会检查它存在，缺了会报配置错误）
  - `version.txt`（内容必须是 `4.7.2.stable`，与编辑器版本串一致）
- 已装好则直接跳过；`/force` 强制重装。下载包缓存在 `%LOCALAPPDATA%\Temp\godot_export_templates_4.7.2\`，确认装好后可删掉回收 1.3 GB。
- **升级 Godot 版本时**：改脚本里的 `VER`、`tools\export.cmd` 里的 `TPL_DIR`，重跑。模板版本必须与编辑器完全一致。

### 手动安装（脚本跑不通时）

1. 浏览器打开 <https://github.com/godotengine/godot/releases/tag/4.7.2-stable>，下载 `Godot_v4.7.2-stable_export_templates.tpz` 和 `SHA512-SUMS.txt`。
2. PowerShell 校验：`(Get-FileHash -Algorithm SHA512 .\Godot_v4.7.2-stable_export_templates.tpz).Hash`，与 `SHA512-SUMS.txt` 对应行比对（忽略大小写）。
3. 把 `.tpz` 改名为 `.zip` 解压，把 `templates\` 里的上述三个文件复制到 `%APPDATA%\Godot\export_templates\4.7.2.stable\`。
4. 或者：打开编辑器 → 编辑器 → 管理导出模板 → 从文件安装，选这个 `.tpz`。

## 2. 导出

```
tools\export.cmd            导出 + 冒烟测试
tools\export.cmd /nocheck   只导出
```

做的事：

1. 删除旧的 `build\CookedBooks.exe`（防止导出失败时误用旧包），执行
   `godot --headless --path <repo> --export-release "Windows Desktop" <repo>\build\CookedBooks.exe`，导出失败时退出码原样透传。
2. 冒烟测试：把 exe **单独**复制到空目录 `%LOCALAPPDATA%\Temp\cb_export_check\`（旁边没有 `project.godot`、没有 `data\`，证明资源确实内嵌），以 `--quit-after 120` 启动（跑 120 帧后自动退出，会弹出窗口约 2 秒），超过 60 秒未退出则强杀。要求退出码 0 且 stdout/stderr 中没有 `ERROR`。输出留在该目录的 `stdout.log` / `stderr.log`。

`build/` 已在 `.gitignore` 中。

### 导出预设要点（`export_presets.cfg`）

| 字段 | 值 | 原因 |
|---|---|---|
| `binary_format/embed_pck` | `true` | 单文件分发，试玩者不会把 .pck 弄丢 |
| `include_filter` | `data/*.json` | 数据表由 `FileAccess` 读取。实测 4.7.2 下 `.json` 即使不写这一项也会被导出（Godot 4 把 JSON 当资源），这里是显式保险 |
| `exclude_filter` | `research/*, tests/*, tools/*, prototype/*, docs/*, build/*` | 研究产物（含大量图片/CSV）和测试脚本不进包 |
| `application/modify_resources` | `false` | 不改写 exe 的图标/版本资源，从而不依赖 rcedit |
| `codesign/enable` | `false` | 没有代码签名证书 |
| `application/product_name` | `Cooked Books` | |

> 改了 `data/` 下的文件组织方式（例如新增非 `.json` 数据文件），记得同步 `include_filter`。
>
> `export_presets.cfg` 必须是 **无 BOM 的 UTF-8**。用 Windows PowerShell 5.1 的 `Set-Content -Encoding utf8` 改写会加 BOM，Godot 随即识别不到任何预设（报 `Invalid export preset name`）。

### 为什么冒烟测试要查 `ERROR`，只看退出码不够

实测：把 `data/` 排除在包外再导出，exe 启动后找不到 JSON，stderr 打出 `ERROR: GameController：无法打开 res://data/cards.json（File not found）`，但**退出码仍然是 0**。所以 `export.cmd` 同时检查退出码和输出里的 `ERROR`。

### 已知噪音

导出时会刷大量 `WARNING: UID duplicate detected ... research/sim/.../*.csv`：编辑器扫描到 `research/sim/` 下的 CSV 并当翻译文件导入。不影响导出结果（`research/*` 已排除），但拖慢扫描。可在 `research/` 下放一个空的 `.gdignore` 让 Godot 完全跳过该目录（尚未添加）。

## 3. 发给试玩者

打包：把 `build\CookedBooks.exe` 压成 zip（可附一份简短说明）。

给试玩者的说明（可直接复制）：

> 1. 解压 zip，双击 `CookedBooks.exe` 即可，无需安装。
> 2. 如果弹出「Windows 已保护你的电脑」（SmartScreen）：点 **更多信息 → 仍要运行**。这是因为游戏没有购买代码签名证书，不是病毒。
> 3. 需要支持 **OpenGL 3.3** 的显卡（近十年的独显/核显基本都支持）。打不开、黑屏或闪退时，请把显卡型号和 `%APPDATA%\Godot\app_userdata\Cooked Books\logs\godot.log` 发给我。
> 4. 存档/日志位置：`%APPDATA%\Godot\app_userdata\Cooked Books\`。

## 4. 兜底方案：模板装不上时

不导出，直接把引擎和工程一起打包，让引擎以「运行项目」模式启动：

```
CookedBooks\
  Godot_v4.7.2-stable_win64.exe     ← 编辑器 exe（非 _console 版，避免多一个黑窗口）
  game\                             ← 工程目录副本：project.godot、src\、data\、theme\、fonts\ 等
                                      （不要带 research\、tests\、tools\、.git\）
  run.cmd
```

`run.cmd`：

```bat
@echo off
cd /d "%~dp0"
if not exist "game\.godot\imported" "Godot_v4.7.2-stable_win64.exe" --headless --path game --import
start "" "Godot_v4.7.2-stable_win64.exe" --path game
```

缺点：包更大（编辑器 exe 约 180 MB）、首次启动要导入资源、试玩者能看到全部源码。只在导出链路坏掉时临时用。该方案未实测（尤其 `--import` 一步），用前自己跑一遍。
