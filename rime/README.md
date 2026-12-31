# Hammerspoon 输入法切换

`macos/hammerspoon/init.lua` 在加载时按系统主版本选择一个模块。两套方案共用左右 ⌘、应用规则、Vim URL 和 OSC 52 入口。

| 系统 | 模块 | 切换方式 |
| --- | --- | --- |
| macOS 12 及以下 | `mylib/ime-legacy.lua` | 在 ABC 和中文输入源之间切换 |
| macOS 13 及以上 | `mylib/squirrel.lua` | 在鼠须管内切换中英文，中文时显示顶部红条 |

## 安装

1. 确认 `~/.hammerspoon` 指向 `macos/hammerspoon`，允许 Hammerspoon 使用辅助功能并设为登录时启动。
2. 将 `macos/karabiner.json` 中单按左、右 Command 的两条规则合入当前 Karabiner 配置，保留本机设备映射。Karabiner 在单按左、右 ⌘ 松开时分别发送 F18、F19，组合键仍使用原来的 ⌘。
3. 按下方对应版本配置输入源，完成后按 ⌃⌥⌘R 重载 Hammerspoon。

### macOS 12 及以下

添加 ABC 和一个中文输入源，在系统键盘设置中启用 Caps Lock 切换输入源，先确认手动轻按 Caps Lock 能来回切换。无需安装鼠须管或运行 `rime/setup.sh`。

旧方案沿用 `0755393` 的判断方式，将 ABC 识别为西文，其他输入源视为中文。F18/F19 在松开时检查当前模式，按需模拟一次 Caps Lock。同方向一秒内去重，反向切换不等待。进入 `keyBindExcludeApps` 中的应用时直接选择 ABC。重载配置或激活普通应用时保留当前输入源。

按 ⌃⌘I 可查看实际输入源 ID。`MyConf.getIM()` 返回 `en` 或 `zh` 和查询状态，切换接口可传入回调接收模式及状态。旧方案的 `imeDebug` 显示输入源 ID，不使用 Rime 会话、通信文件或红条。

### macOS 13 及以上

在 macOS「系统设置 → 键盘 → 文字输入」添加鼠须管简体。从仓库根目录运行 `./rime/setup.sh`，在鼠须管菜单中重新部署。需要带 librime-lua 的鼠须管。

输入源是鼠须管简体，方案是朙月拼音简化字。所有应用和输入框共用一个中英文模式，启动时默认西文。进入 `keyBindExcludeApps` 中的终端、编辑器等应用时，Hammerspoon 会请求切到西文。其他应用沿用最后一次切换的模式。例如微信中文 → 终端西文 → 回到微信仍为西文。

## 鼠须管按键路径

- 在 `luna_pinyin_simp.custom.yaml` 中，F18 通过 `set_option: ascii_mode` 固定西文，F19 通过 `unset_option: ascii_mode` 固定中文。`key_binder` 排在 `ascii_composer` 前面，确保空闲西文状态下也能处理 F19。方案还匹配 Caps Lock 开启时的两个功能键。
- kitty 和 Ghostty 在输入法处理完功能键后仍可能写出转义序列。Hammerspoon 使用 `hs.eventtap` 在所有应用中拦截 F18、F19 的按下、重复与释放，只转发首次按下。两个功能键专用于切换。Hammerspoon 退出或监听被系统暂停时，终端可能直接收到它们。
- Hammerspoon 将键名发给当前会话。Rime 在引擎内执行同一个原生绑定并回报实际模式。已达目标时只回报模式。一次单按通常只需一次请求，不启动 shell，不依赖 Shift 或 Control。

## 使用

| 操作 | Hammerspoon Lua | 外部调用（保持当前应用在前台） |
| --- | --- | --- |
| 单按左 ⌘，西文 | `MyConf.toEnIM()` | `open -g hammerspoon://toEnIM` |
| 单按右 ⌘，中文 | `MyConf.toZhIM()` | `open -g hammerspoon://toZhIM` |
| 查询，亦可按 ⌃⌘I | `MyConf.getIM()` | `open -g hammerspoon://getIM` |
| 查看诊断信息 | `MyConf.ime.report()` | `open -g hammerspoon://imeDebug` |

Vim 的 URL 和 SSH 下的 OSC 52 剪贴板指令 `toEnIM()` 在两个版本上都可用。使用鼠须管时，切换由鼠须管提供原生反馈，Hammerspoon 仅在主动查询时显示模式和会话号。手动按 Shift 仍走鼠须管的原配置。

### 中文状态色条

鼠须管简体处于中文模式时，每块屏幕顶端显示一条红色半透明色条，鼠标可穿透。西文、其他输入源、安全输入、锁屏或屏幕休眠时隐藏。可在 `macos/hammerspoon/mylib/squirrel-edge.lua` 顶部调整高度（默认 5 pt）和颜色（默认 `#FE0000`，不透明度 40%）。

单按 ⌘ 或调用切换接口时，色条读取鼠须管的实际回执。手动 Shift 切换、临时西文提交等变化由 Rime 的 `ascii_mode` 通知同步。切换应用、窗口或输入框时保留已确认的全局模式，焦点稳定后只读一次当前会话，更新色条的会话号。前后都是中文时，色条会持续显示。切换请求优先于这次查询。若新模式先于旧回执到达，色条保留最新模式。锁屏或屏幕休眠时暂停查询，唤醒且解锁后再恢复。

## 鼠须管分层排查

先在有光标的窗口里单按右 ⌘，输入 `ni` 并按空格选字。再单按左 ⌘ 输入 `ab`。可按 ⌃⌘I 查询当前会话。排查切换时先在目标窗口触发请求再打开 `imeDebug`，控制台有自己的会话。

```text
10:12:30  782  url→zh  read(#4 en)  set(#4 en→zh)  verify(#4 zh)  confirmed  27ms
10:12:31  782  left_command→en  key(#4 zh→en)  confirmed  10ms
```

| 位置 | 单独验证 | 如何判断 |
| --- | --- | --- |
| Karabiner → `mylib/squirrel-keys.lua` | 检查 `MyConf.imeKeys:isEnabled()`、当前 Karabiner 配置和 `imeDebug` | 监听应为 `true`。单按应显示 `left_command` 或 `right_command`。原始键名见 `MyConf.ime.history()` 中的 `steps[].op`。 |
| `mylib/squirrel-edge.lua` | 查看 `imeDebug` 中的 `Rime edge` 或 `MyConf.imeEdge.status()` | `mode` 和 `session` 是色条当前采用的模式和会话号，`screens` 是绘制色条的屏幕数。手动 Shift 后可对照 `~/Library/Rime/.hs-ime.mode`。 |
| `key_binder` | 检查编译后的 `build/luna_pinyin_simp.schema.yaml` 或执行下方实机测试 | 回执为 `mismatch` 时检查 F18、F19 的绑定和处理器顺序。 |
| `mylib/squirrel.lua` | 在目标窗口按 ⌃⌘I | `inactive` 表示未选中鼠须管简体，`secure` 表示系统开启安全输入，`busy` 表示修饰键未释放或等待超时。 |
| `mylib/squirrel-bridge.lua` | 查看 `hs.inspect(MyConf.ime.history())` 中的步骤和编号 | `read(timeout)` 表示当前请求未收到匹配回执。先确认有输入焦点，再检查方案是否已部署 `lua_processor@hs_ime`。`read` 正常但持续 `set(timeout)` 时，运行下方的实机测试，检查右 Command 是否夹带其他修饰键，前台应用是否收到意外的 Shift。 |
| `rime.lua` | 比较 `read`、`set`、`verify` 中的会话号与模式 | 自动化请求在同一会话已达目标时只有 `read`。换应用或换会话会报告 `focus_changed` 或 `session_changed`。回读与目标不同会报告 `verify_failed`。 |

历史只保存在内存中，重载即清空。记录时间、进程号、来源、目标、各步骤的回执和耗时，不记录输入文字。若有多次切换，可检查刚确认后是否又出现 `activation→en`、`osc52→en` 或其他请求。

## 鼠须管接口约定

- `MyConf.getIM()` 同步读取，最多轮询 60 ms。成功返回 `mode, "confirmed", nil, session`，其中 `mode` 为 `"en"` 或 `"zh"`。切换中返回 `nil, "pending", target`，其他失败返回 `nil, reason`。不使用上次查询的结果。
- `MyConf.toEnIM(callback)` 和 `MyConf.toZhIM(callback)` 异步执行。返回 `true` 仅表示接收了请求，立即拒绝时返回 `false, reason`。可选回调接收 `mode, status, trace`。只有 `confirmed` 表示已确认。后来的显式请求会替换目标，旧回调收到 `nil, "superseded"`。初读或回读期间收到新请求时，会重新查询当前输入框。自动化设置已发出时，后续自动化请求会先等回执，再核对最新目标。手动 F18、F19 始终向当前输入框发起独立请求，不继承上一个输入框的会话号。
- `MyConf.ime.diagnostics()` 返回系统输入源、正在进行的请求和上次切换结果，不触发查询。原始记录可查 `MyConf.ime.history()`。

Hammerspoon 通过系统辅助功能的 `AXFocusedApplication` 确定键盘焦点所属进程。聚焦、Alfred 等面板打开时，左右 ⌘ 和主动查询发给面板。自动切西文时，每一步都要确认触发规则的应用仍在前台并持有键盘焦点。系统未提供焦点进程时使用前台应用。若焦点进程已退出或在操作中改变，返回 `focus_changed`。`imeDebug` 的进程号对应此次请求的目标。

传输时 Hammerspoon 只向目标进程投递右 Command 的按下与释放事件，唤起输入会话，不经过 Karabiner 的实体键映射。鼠须管没有为右 Command 绑定切换动作。`lua_processor@hs_ime` 只拦截有有效请求的右 Command 和配对的释放事件。即使客户端重复转发或只转发释放事件，同一会话也只处理一次该编号。

按键请求 `F18`、`F19` 直接使用当前输入会话。Vim、应用自动化等调用的 `en`、`zh` 请求先读当前模式，在需要切换时复核会话号，执行对应的 F18 或 F19，再回读一次。每步最多等 200 ms，普通自动化首次读取超时补读一次。应用刚启动时输入框可能尚未就绪，应用激活请求的初读最多补读三次。手动切换优先，超时不会重发切换键。

**组词中按左 ⌘ 会保留未提交的拼音。** 例如输入 `ni` 后单按左 ⌘，再输入 `a` 并回车，提交 `nia` 后保持西文。自动化切换到西文也有相同行为。手动左 Shift 仍使用 `inline_ascii`，提交后自动回到中文。右 Shift 仍使用 `commit_text`。

两端通过 `~/Library/Rime/.hs-ime.request` 和 `.hs-ime.reply` 交换临时消息，按编号匹配并清理。请求字段依次为编号、Unix 秒、操作（`get/en/zh/F18/F19`）、会话号（初读和按键请求为 0），回执为编号、会话号、原模式、实际模式、处理状态。应用激活和主动查询都用 `get` 读取模式。只有激活规则要求西文且当前为中文时，Hammerspoon 才会继续请求切换并回读。

Rime 为每个输入会话维护独立的 `ascii_mode`。`rime.lua` 在新会话初始化时继承全局模式。当前会话真正切换中英文时，立即更新其他模式不同的会话。关闭会话时移除对应的引用。焦点交接、查询和普通字符输入都不补写模式，原生切换提示保持启用。

`luna_pinyin_simp.custom.yaml` 取消了新会话的固定西文重置。`squirrel.custom.yaml` 覆盖内置的 `app_options`，保留行内编辑兼容设置，移除按应用写入 `ascii_mode` 的规则。进入哪些应用时自动切西文由 Hammerspoon 的 `keyBindExcludeApps` 决定。

MacVim 保留 `no_inline: true`，并设置 `vim_mode: false`。进入 MacVim 时，Hammerspoon 仍会按需切到西文。退出插入模式时由编辑器侧处理，鼠须管不再根据 Esc、Ctrl+[ 或 Ctrl+C 切到西文。

Rime 仅在进入另一会话或当前会话模式变化时更新 `.hs-ime.mode`，字段依次为变化序号、会话号和模式。文件不含输入内容。同一会话中的普通字符键不读写状态文件。

## 回归测试

在仓库根目录运行 `./rime/tests/run.sh`（Lua 5.3+）。测试在临时 HOME 中模拟不同系统版本加载 Hammerspoon 入口，检查模块隔离、旧版输入源切换和防重复逻辑。随后加载实际的鼠须管和 Hammerspoon 模块，用模拟的输入会话、时钟和按键投递检查按键拦截、单次转发、全局模式继承、焦点交接时的模式写入次数、终端往返、冷启动、弹出面板接管键盘焦点、跨会话回执校验、幂等、快速反向切换、丢失回执和焦点变化。另用模拟画布验证色条显隐、多屏布局、锁屏与输入源变化。测试不向系统发键。错误分支会输出预期的 `[squirrel]` 诊断，每组通过时输出 `PASS`。

使用鼠须管时可运行 `swift rime/tests/live.swift`。测试先向独立输入框的输入上下文投递 F18、F19，绕过全局按键监听，检查原生定向切换、重复按键和组词保留。再通过 URL 检查自动化切换、修饰键标记及提交后保持西文的行为。失去焦点或收到外部字符键时会中止。测试不经过实体 ⌘ 和 Karabiner。
