# 表格做账 Cooked Books

[English](README.en.md)

夜里的办公室，一台米色电脑，一张季度工作底稿。在电子表格里打肉鸽构筑：把公式牌放进格子、串成引用链，按回车看利润一格格滚上去。做假账分数更高，但每次重算都会抬高审计嫌疑。

- **网页版（免费，电脑浏览器打开）**：https://pokerface4am.github.io/cooked-books/
- **Windows 版**：[Releases](https://github.com/pokerface4am/cooked-books/releases) 里下载 `CookedBooks-windows.zip`，解压后运行 `CookedBooks.exe`

![坐在电脑前做账](docs/shots/seated_4_busy.png)

## 玩法

- **表格构筑**：5 × 4 的表格，公式只能引用左边和上边的格子，每一次放牌都是位置上的取舍。36 张公式牌、13 个改规则的宏。
- **嫌疑条**：假账牌分更高，每次重算都推高嫌疑。阈值是公开的，按回车之前就能看到嫌疑会涨到多少。
- **审计**：一局两个会计年度、8 个季度，其中两季是审计季；4 条审计规则，审计员有 63 句会针对你打法的台词。
- **夜班办公室**：季与季之间可以起身走动。文件柜里的传真、墙上的打印报表、保险柜、碎纸篓，找到的东西会回到表格里。
- **生涯**：3 个档案位，每个档案位是一段职业生涯；每日挑战全员同一个种子。
- **中英双语**：设置里随时切换。

## 操作

| 场景 | 操作 |
|---|---|
| 站着 | WASD 走动 · 鼠标转头 · E 交互 · 对着椅子按 E 坐下 · Esc 暂停 |
| 坐在椅子上 | E 坐到电脑前 · Tab 起身 |
| 表格里 | 拖牌（或点牌再点格子）放牌 · 回车重算（按住加速） |

需要键盘和鼠标，手机和平板上玩不了。

| | |
|---|---|
| ![办公室](docs/shots/office_2_boss.png) | ![保险柜](docs/shots/safe_1.png) |

## 关于 Windows 版的提示

- exe 没有数字签名，第一次运行时 Windows 可能弹出「Windows 已保护你的电脑」，点「更多信息」→「仍要运行」。
- 少数杀毒软件会对 Godot 导出的 exe 误报。不放心的话可以玩网页版，或者按下面的步骤自己从源码导出。

## 怎么做出来的

这个游戏是用 Claude Code 做的。git 提交记录显示 2026 年 10 月 13 日做 Steam 类型调研，10 月 15 日到 17 日开发，共 60 个提交（公开仓库没有带上原始提交历史）。

- 没有手画的美术，也没有录音：老板的 3D 模型由 `tools/model_boss.py`（Blender 脚本）生成，全部音效和音乐由 `tools/gen_sfx.gd` 用代码合成。家具和另一个人物模型来自 Kenney 和 Quaternius 的 CC0 素材。
- 数值平衡靠 bot：`tools/sim.py` 让脚本 bot 批量跑局，`tools/llm_bot.py` 让 LLM 像新手玩家一样读规则打牌（见 `docs/dev/llm_bot.md`）。
- 设计文档在 `docs/design/cooked-books.md`，开头写了为什么做这个题材、考虑过又放弃了哪些方案。

## 从源码运行

1. 安装 [Godot 4.7.2](https://godotengine.org/)（项目用 GL Compatibility 渲染器）。
2. 用 Godot 打开 `project.godot`，按 F5 运行；或者在命令行里设置 `GODOT` 环境变量指向 Godot 可执行文件，然后运行 `tools\play.cmd`。
3. 测试：`tools\test.cmd`。导出：`tools\install_export_templates.cmd` 装导出模板，再 `tools\export.cmd`（Windows）。网页版导出见 `docs/dev/export.md`。

## 许可证

代码、数据和文档使用 [MIT](LICENSE)。第三方素材保留各自的许可证：家具（Kenney，CC0）、西装人物（Quaternius，CC0）、字体（Fusion Pixel / Ark Pixel / Cubic 11 / Galmuri，SIL OFL 1.1）。完整清单见 `LICENSE` 末尾和游戏里的「致谢」页。
