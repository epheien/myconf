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
var shifts = 0
var reads = 0

func finish(_ error: String? = nil) -> Never {
    if let error = error { print("FAIL", error) }
    if app.isActive { previous?.activate(options: []) }
    exit(error == nil ? 0 : 1)
}

func request(_ english: Bool) {
    let url = english ? "toEnIM?from=left_command" : "toZhIM?from=right_command"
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

var stage = 0
var candidate = ""
func advance() {
    guard app.isActive, window.isKeyWindow, window.firstResponder === field else { finish("测试窗口失去焦点") }
    switch stage {
    case 0:
        request(true)
    case 1:
        guard reads > 0 else { finish("未观察到查询，检查 Hammerspoon 的 URL 入口") }
        print("PASS 收到查询")
        shifts = 0
        request(false)
    case 2:
        guard shifts == 1 else { finish("切中文应收到一次左 Shift，实际收到 \(shifts) 次") }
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
        request(false)
    case 4:
        guard shifts == 1 else { finish("重复请求中文时多发了 Shift") }
        request(true)
    case 5:
        guard shifts == 2 else { finish("切西文时 Shift 次数不符") }
        typeKey(0, "a")
        request(true)
    case 6:
        typeKey(11, "b")
        guard !field.hasMarkedText(), field.string == candidate + "ab" else { finish("西文未直接上屏") }
        guard shifts == 2, reads >= 7 else { finish("重复设置或缺少回读") }
        print("PASS 西文直接上屏，五次请求共两次左 Shift")
        request(false)
    case 7:
        typeKey(45, "n")
        typeKey(34, "i")
        guard field.hasMarkedText() else { finish("未进入中文组词状态") }
        request(true)
    case 8:
        guard shifts == 4, field.hasMarkedText() else { finish("左 Shift 提前提交了候选") }
        typeKey(0, "a")
        typeKey(36, "\r")
    default:
        guard field.string == candidate + "abnia" else { finish("未保留原始的 nia") }
        typeKey(45, "n")
        guard field.hasMarkedText() else { finish("结束临时西文后没有回到中文") }
        typeKey(53, "\u{1b}")
        print("PASS 组词中保留 ni，追加 a 并回车提交 nia，自动回到中文")
        finish()
    }
    stage += 1
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { advance() }
}

let monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
    if event.type == .keyDown { finish("收到外部按键，已停止") }
    if event.keyCode == 60 && event.modifierFlags.contains(.shift) { finish("意外收到右 Shift") }
    if event.keyCode == 56 && event.modifierFlags.contains(.shift) { shifts += 1 }
    if event.keyCode == 62 && event.modifierFlags.contains(.control) { reads += 1 }
    return event
}
app.finishLaunching()
window.makeKeyAndOrderFront(nil)
window.makeFirstResponder(field)
app.activate(ignoringOtherApps: true)
DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { advance() }
app.run()
