# 宣传片录制工具

宣传片是游戏实机录的：`trailer.gd` 按时间轴把游戏真实地演一遍，Godot 的 Movie Maker 按固定帧率逐帧写出画面和声音，所以机器卡不卡都不影响成片，同一个命令重录结果一样。

画面里的数值都是游戏逻辑算出来的。光标和拖动中的牌影是脚本画的，因为 Movie Maker 录不到系统鼠标。放牌、重算、嫌疑、台词都走游戏自己的接口。

## 步骤

1. **选局**（可选，已经选好了：种子 1534）

   ```
   godot --headless --path . -s res://tools/trailer/seed_search.gd -- --from=1 --count=2000 --min-filled=6 --min-season=1
   ```

   这一步用贪心 bot 打很多局，找一个合适的「展示回合」。条件有三个：
   - 表上已经有几张牌；
   - 贪心这一回合正常放牌、重算；
   - 手里有一张假账牌，放下去会把嫌疑推过审计员说话的那条线，但不到被抓的阈值。

2. **录制**

   录制时会弹出一个 1920×1080 的窗口，不要最小化它。窗口最小化时引擎不画新帧，脚本会报错退出。

   ```
   godot --path . -s res://tools/trailer/trailer.gd --write-movie <绝对路径>/f.png --fixed-fps 30 --resolution 1920x1080 -- --lang=zh --seed=1534 --turns=18 --fake=inflate --cell=2
   ```

   英文版把 `--lang=zh` 换成 `--lang=en`。

3. **剪辑**

   ```
   python tools/trailer/cut.py <录制目录> <输出目录>
   ```

   录制时，准备和切场的帧都铺了品红幕布。这一步删掉整帧品红的帧，连同对应的音频一起删；再把峰值统一到 -1 dBFS。

4. **合成**

   不需要单独装 ffmpeg，用 Blender 合成：

   ```
   blender -b --factory-startup --python tools/trailer/encode.py -- <输出目录>/keep.txt <输出目录>/cut.wav out.mp4
   ```
