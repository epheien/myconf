# 鼠须管与 Hammerspoon

输入源是鼠须管简体，方案是朙月拼音简化字。新会话默认西文。Hammerspoon 启动时请求西文，切换到 `keyBindExcludeApps` 里的应用时也会请求西文。其他应用激活时只选回鼠须管，保留该输入会话的模式。

## 安装

1. 在 macOS「系统设置 → 键盘 → 文字输入」添加鼠须管简体。从仓库根目录运行 `./rime/setup.sh`，在鼠须管菜单中重新部署。需要带 librime-lua 的鼠须管。
2. 确认 `~/.hammerspoon` 指向 `macos/hammerspoon`，允许 Hammerspoon 使用辅助功能并设为登录时启动。按 ⌃⌥⌘R 重载。
3. 将 `macos/karabiner.json` 中单按左、右 Command 的两条规则合入当前 Karabiner 配置，保留本机设备映射。Karabiner 只在单按左、右 ⌘ 松开时分别发出 F18、F19，按下 ⌘ 时若已按住其他修饰键（Caps Lock 除外），或按住 ⌘ 后再按其他键，均保留原组合键行为。

Hammerspoon 通过 `hs.eventtap` 全局拦截 F18、F19 的按下、重复和释放，首次按下就直接调用切换接口。两个功能键专用于切换，带 Fn 也会拦截。此路径不启动 shell 或 `open`。如果 Hammerspoon 退出或系统暂停了监听，功能键可能传给前台应用。

## 使用

| 操作 | Hammerspoon Lua | 外部调用（保持当前应用在前台） |
| --- | --- | --- |
| 单按左 ⌘，西文 | `MyConf.toEnIM()` | `open -g hammerspoon://toEnIM` |
| 单按右 ⌘，中文 | `MyConf.toZhIM()` | `open -g hammerspoon://toZhIM` |
| 查询，亦可按 ⌃⌘I | `MyConf.getIM()` | `open -g hammerspoon://getIM` |
| 查看最近十次切换 | `MyConf.ime.report()` | `open -g hammerspoon://imeDebug` |

切换时由鼠须管提供原生反馈。Hammerspoon 仅在主动查询时显示模式和会话号。Vim 的 URL 和 SSH 下的 OSC 52 剪贴板指令 `toEnIM()` 继续可用。手动按 Shift 仍走鼠须管的原配置。

## 分层排查

先在有光标的窗口里单按右 ⌘，输入 `ni` 并按空格选字。再单按左 ⌘ 输入 `ab`。有问题时再打开 `imeDebug`。打开控制台会改变前台应用，在控制台直接调用 `getIM()` 查到的是控制台自己的会话。

```text
10:12:30  782  right_command→zh  read(#4 en)  set(#4 en→zh)  verify(#4 zh)  confirmed  27ms
10:12:31  782  right_command→zh  read(#4 zh)  confirmed  10ms
```

| 位置 | 单独验证 | 如何判断 |
| --- | --- | --- |
| Karabiner → `mylib/squirrel-keys.lua` | 查看 `MyConf.imeKeys:isEnabled()` 并对比单按 ⌘ 和直接打开切换 URL | 监听应为 `true`。单按对应 `left_command` 或 `right_command`，外部调用显示 `url`。若只有 URL 生效，检查当前 Karabiner 配置的 F18/F19 映射和系统安全输入状态。 |
| `mylib/squirrel.lua` | 在目标窗口按 ⌃⌘I | `inactive` 表示未选中鼠须管简体，`secure` 表示系统开启安全输入，`busy` 表示修饰键未释放或等待超时。 |
| `mylib/squirrel-bridge.lua` | 查看 `hs.inspect(MyConf.ime.history())` 中的步骤和编号 | `read(timeout)` 表示当前请求未收到匹配回执。先确认有输入焦点，再检查方案是否已部署 `lua_processor@hs_ime`。`read` 正常但持续 `set(timeout)` 时，运行下方的实机测试，检查右 Control 是否夹带其他修饰键，前台应用是否收到意外的 Shift。 |
| `rime.lua` | 比较 `read`、`set`、`verify` 中的会话号与模式 | 同一会话已达目标时只有 `read`。换应用或换会话会报告 `focus_changed` 或 `session_changed`。回读与目标不同会报告 `verify_failed`。 |

历史只保存在内存中，重载即清空。记录时间、进程号、来源、目标、各步骤的回执和耗时，不记录输入文字。若有多次切换，可检查刚确认后是否又出现 `activation→en`、`osc52→en` 或其他请求。

## 接口约定

- `MyConf.getIM()` 同步读取，最多轮询 60 ms。成功返回 `mode, "confirmed", nil, session`，其中 `mode` 为 `"en"` 或 `"zh"`。切换中返回 `nil, "pending", target`，其他失败返回 `nil, reason`。不使用上次查询的结果。
- `MyConf.toEnIM(callback)` 和 `MyConf.toZhIM(callback)` 异步执行。返回 `true` 仅表示接收了请求，立即拒绝时返回 `false, reason`。可选回调接收 `mode, status, trace`。只有 `confirmed` 表示已确认。后来的显式请求会替换目标，旧回调收到 `nil, "superseded"`。初读或回读期间收到新请求时，会重新查询当前输入框。若切换请求已发出且尚未收到回执，会先等回执，再核对最新目标。
- `MyConf.ime.diagnostics()` 返回系统输入源、正在进行的请求和上次切换结果，不触发查询。原始记录可查 `MyConf.ime.history()`。

Hammerspoon 只向前台应用投递右 Control，唤起当前输入会话。按下事件只带 Control 标记，释放事件清空标记，避免继承其他合成事件的 ⌘。即使应用重复转发事件或只转发释放事件，Rime 在同一会话内也只处理一次该编号。

初读与目标不同时，Rime 复核会话号与当前模式，在引擎内先用没有切换绑定的左 Control 释放事件重置残留的修饰键状态，再处理一对左 Shift 按下和释放事件，读取实际模式并回报。当前方案的 `Control_L` 和 `Control_R` 都是 `noop`。应用不会收到这个 Shift。Hammerspoon 再向同一会话查询一次，核对最终结果。每一步最多等 200 ms，新窗口首次读取超时只补读一次，不重发 Shift。

当前方案的左 Shift 使用 `inline_ascii`。组词中切到西文会保留拼音，例如输入 `ni` 后单按左 ⌘，再输入 `a` 并回车，会提交 `nia` 并自动回到中文。没有组词时切到西文会保持西文。手动按右 Shift 仍使用原有的 `commit_text`。

两端通过 `~/Library/Rime/.hs-ime.request` 和 `.hs-ime.reply` 交换临时消息，按编号匹配并清理。请求字段依次为编号、Unix 秒、`get/en/zh`、会话号（初读为 0），回执为编号、会话号、原模式、实际模式、处理状态。普通字符键不访问文件。

## 回归测试

在仓库根目录运行 `./rime/tests/run.sh`（Lua 5.3+）。测试在临时 HOME 中加载实际的两端 Lua 模块，用模拟的输入会话、时钟和按键投递检查 F18/F19 拦截、重复与释放、独立会话、幂等、快速反向切换、丢失回执和焦点变化。测试不向系统发键。错误分支会输出预期的 `[squirrel]` 诊断，每组通过时输出 `PASS`。

在 macOS 上运行 `swift rime/tests/live.swift` 可验证已加载的配置。测试会短暂打开独立文本框，通过外部调用 URL 检查组词选字、西文直接上屏、重复请求、修饰键标记以及组词中切入临时西文后回到中文的行为。失去焦点或收到外部字符键时会中止。这个测试覆盖 URL 到实际输入的路径，实体 ⌘ 经 Karabiner 到 Hammerspoon 的按键路径可按上面的分层排查方法验证。
