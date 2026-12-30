// swift rime/tests/live.swift
// 只向自己的 NSTextInputContext 传递测试字符。焦点变化或用户按键时立即中止。
import AppKit

let previous = NSWorkspace.shared.frontmostApplication
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 390, height: 80),
                      styleMask: [.titled], backing: .buffered, defer: false)
let field = NSTextView(frame: window.contentView!.bounds)
field.font = .systemFont(ofSize: 20)
window.title = "鼠须管切换测试 · 请勿输入 · 自动关闭"
window.contentView = field
window.center()
var reads = 0

func finish(_ error: String? = nil) -> Never {
    if let error = error { print("FAIL", error) }
    if app.isActive { previous?.activate(options: []) }
    exit(error == nil ? 0 : 1)
}

func request(_ english: Bool) {
    let url = english ? "toEnIM" : "toZhIM"
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-g", "hammerspoon://" + url]
    do { try process.run() } catch { finish(error.localizedDescription) }
}

func typeKey(_ key: CGKeyCode, _ literal: String) {
    let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true)!
    event.flags = []
    guard let context = field.inputContext, let input = NSEvent(cgEvent: event) else {
        finish("无法取得测试输入框的输入上下文")
    }
    if !context.handleEvent(input) { field.insertText(literal, replacementRange: field.selectedRange()) }
}

// 只交给当前测试输入框，绕过全局按键监听，直接验证鼠须管的原生绑定。
func nativeMode(_ english: Bool) {
    let name = english ? "F18" : "F19"
    let event = CGEvent(keyboardEventSource: nil, virtualKey: english ? 79 : 80, keyDown: true)!
    event.flags = .maskSecondaryFn
    guard let input = NSEvent(cgEvent: event), field.inputContext?.handleEvent(input) == true
    else { finish("鼠须管未接收 " + name) }
}

var stage = -3
var candidate = ""
func advance() {
    guard app.isActive, window.isKeyWindow, window.firstResponder === field else { finish("测试窗口失去焦点") }
    switch stage {
    case -3:
        nativeMode(true)
        nativeMode(false)
        nativeMode(false)
    case -2:
        typeKey(45, "n")
        typeKey(34, "i")
        guard field.hasMarkedText() else { finish("重复 F19 后未进入中文组词") }
        nativeMode(true)
        nativeMode(true)
        guard field.hasMarkedText() else { finish("F18 清除了未提交的拼音") }
        typeKey(0, "a")
        typeKey(36, "\r")
    case -1:
        typeKey(11, "b")
        guard !field.hasMarkedText(), field.string == "niab" else { finish("F18 未保持西文或丢失拼音") }
        print("PASS 原生 F19、F18 定向切换，重复按键、保留组词、提交后保持西文")
        field.string = ""
        reads = 0
    case 0:
        request(true)
    case 1:
        guard reads > 0 else { finish("未观察到查询，检查 Hammerspoon 的 URL 入口") }
        print("PASS 收到查询")
        reads = 0
        request(false)
    case 2:
        guard reads >= 3 else { finish("缺少查询、切换或回读事件") }
        typeKey(45, "n")
        typeKey(34, "i")
        guard field.hasMarkedText() else { finish("ni 没有进入组词状态") }
        typeKey(49, " ")
    case 3:
        candidate = field.string
        guard !field.hasMarkedText(), candidate.range(of: "[一-龥]", options: .regularExpression) != nil else {
            finish("未选出中文候选")
        }
        print("PASS 中文组词、空格选字")
        reads = 0
        request(false)
    case 4:
        guard reads == 1 else { finish("重复请求中文时未按预期只查询一次") }
        reads = 0
        request(true)
    case 5:
        guard reads >= 3 else { finish("切西文缺少查询、切换或回读事件") }
        reads = 0
        typeKey(0, "a")
        request(true)
    case 6:
        typeKey(11, "b")
        guard !field.hasMarkedText(), field.string == candidate + "ab" else { finish("西文未直接上屏") }
        guard reads == 1 else { finish("重复请求西文时未按预期只查询一次") }
        print("PASS 西文直接上屏，重复请求只查询，前台未收到 Shift")
        request(false)
    case 7:
        typeKey(45, "n")
        typeKey(34, "i")
        guard field.hasMarkedText() else { finish("未进入中文组词状态") }
        request(true)
    case 8:
        guard field.hasMarkedText() else { finish("原生 F18 未保留组词") }
        typeKey(0, "a")
        typeKey(36, "\r")
    default:
        guard field.string == candidate + "abnia" else { finish("未保留原始的 nia") }
        typeKey(45, "n")
        guard !field.hasMarkedText(), field.string == candidate + "abnian" else { finish("提交后未保持西文") }
        print("PASS 组词中保留 ni，追加 a 并回车提交 nia，继续保持西文")
        finish()
    }
    stage += 1
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { advance() }
}

let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
    if event.type == .keyDown { finish("收到外部按键，已停止") }
    if event.keyCode == 56 || event.keyCode == 60 { finish("前台应用意外收到 Shift") }
    if event.keyCode == 54 {
        let flags = event.modifierFlags.intersection([.command, .option, .shift, .control, .function, .capsLock])
        guard flags.isEmpty || flags == .command else { finish("右 Command 事件夹带额外修饰键") }
        if flags == .command { reads += 1 }
    }
    return event
}
app.finishLaunching()
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(field)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { advance() }
app.run()
