# 鼠须管与 Hammerspoon

当前配置使用鼠须管简体、朙月拼音简化字和鼠须管自带的 librime-lua。安装时在 macOS「系统设置 → 键盘 → 文字输入」添加鼠须管简体，运行 `./rime/setup.sh`，重新部署鼠须管，再重载 Hammerspoon（⌃⌥⌘R）。

Hammerspoon 启动时选择鼠须管并设为英文。切换应用时，如果系统选了其他输入源，会尝试选回鼠须管。进入 `macos/hammerspoon/init.lua` 中 `keyBindExcludeApps` 列出的终端、编辑器等应用时回到英文，其他应用沿用当前中英文模式。macOS 密码框可临时使用系统指定的键盘。

| 操作 | Hammerspoon Lua | 终端 |
| --- | --- | --- |
| 英文，单按左 ⌘（F18） | `MyConf.toEnIM()` | `open -g hammerspoon://toEnIM` |
| 中文，单按右 ⌘（F19） | `MyConf.toZhIM()` | `open -g hammerspoon://toZhIM` |
| 查询，⌃⌘I 也会显示模式 | `MyConf.getIM()` | `open -g hammerspoon://getIM`（弹窗） |

左右 ⌘ 依赖 Karabiner 的现有映射。Vim 的 URL 和 SSH 下的 OSC 52 `toEnIM()` 继续可用。

设置函数返回 `true` 表示已经是该模式或请求已提交，失败返回 `false, 原因`。查询函数返回 `模式, 状态, 待切换目标`。需要确认结果时，请在鼠须管收到下一个真实按键后查询。

- `"en", "confirmed"` 或 `"zh", "confirmed"` 表示 Rime 已回报英文或中文。
- `nil, "pending", "en"` 或 `nil, "pending", "zh"` 表示正在等待 Rime 处理。
- `nil, "inactive"` 表示当前输入源不是鼠须管简体，`nil, "unknown"` 表示尚无回报。

`mylib/squirrel.lua` 向 `~/Library/Rime/.hs-ime.request` 原子写入 `en` 或 `zh`。`rime.lua` 在 `ascii_composer` 之前应用最新请求，并把 `ascii_mode` 的实际变化（包括单按 Shift）写到 `.hs-ime.state`。这两个文件只保存模式，不保存输入内容。

所有应用都使用同一套切换流程。Hammerspoon 只提交目标模式，不向前台应用发送按键。鼠须管在处理下一个真实按键之前先应用请求，因此首键直接使用新模式。此前查询会显示 `pending`，连续切换以最后一次请求为准。组词时切到英文会保留并提交未选词的原始拼音。
